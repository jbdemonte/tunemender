import AVFoundation
import AudioToolbox
import TuneMenderCore

/// Four letters as the component description of an audio unit writes them.
private func fourCharacterCode(_ text: String) -> OSType {
    var value: OSType = 0
    for byte in text.utf8 { value = (value << 8) | OSType(byte) }
    return value
}

/// The crossfeed as the sound thread applies it. The strength is written on the main actor and read
/// as the buffers are filled: one word, never a lock, so that the sound thread never waits.
final class CrossfeedBox: @unchecked Sendable {
    /// Written on the main actor, read by the sound thread.
    var strength: Crossfeed.Strength = .off
    /// False when off or when mono plays: the samples then go through untouched.
    var active = false
    let enhancer = EnhancerDSP(rate: 48_000)
    private var crossfeed = Crossfeed(sampleRate: 48_000)

    /// The engine gave a new sample rate: the delay line and the low-pass are made for it.
    func setRate(_ rate: Double) {
        enhancer.reset(rate: rate)
        crossfeed = Crossfeed(sampleRate: rate, strength: strength)
    }

    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        if active {
            crossfeed.strength = strength
            crossfeed.process(left: left, right: right, count: count)
        }
        enhancer.process(left: left, right: right, count: count)
    }
}

/// A pass-through audio unit that runs the crossfeed inside the player's graph: after the room and
/// before the limiter, as the other effects do. Its render block never allocates or locks.
final class CrossfeedAudioUnit: AUAudioUnit {
    /// The component the engine asks for when it makes the node.
    static let component = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCharacterCode("cfdx"),
        componentManufacturer: fourCharacterCode("TMdr"),
        componentFlags: 0,
        componentFlagsMask: 0)

    private static var registered = false

    /// Makes the class known as an audio unit of the system, once.
    static func register() {
        guard !registered else { return }
        registered = true
        AUAudioUnit.registerSubclass(CrossfeedAudioUnit.self, as: component, name: "TuneMender Crossfeed", version: 1)
    }

    /// The crossfeed as the sound thread reads it.
    let box = CrossfeedBox()
    private var inputBusArray: AUAudioUnitBusArray!
    private var outputBusArray: AUAudioUnitBusArray!
    private var inputBus: AUAudioUnitBus!
    private var outputBus: AUAudioUnitBus!

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        // The engine changes these formats for the ones of the graph before the chain runs.
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inputBus = try AUAudioUnitBus(format: format)
        outputBus = try AUAudioUnitBus(format: format)
        try super.init(componentDescription: componentDescription, options: options)
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = 4_096
    }

    override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    override var outputBusses: AUAudioUnitBusArray { outputBusArray }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let rate = outputBus.format.sampleRate
        box.setRate(rate > 0 ? rate : 48_000)
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let box = self.box
        return { actionFlags, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pullInputBlock else { return kAudioUnitErr_NoConnection }
            // The input is pulled into the output: the sound goes on unchanged, then is processed.
            let status = pullInputBlock(actionFlags, timestamp, frameCount, 0, outputData)
            guard status == noErr else { return status }
            let buffers = UnsafeMutableAudioBufferListPointer(outputData)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            box.process(left: left, right: right, count: Int(frameCount))
            return noErr
        }
    }
}
