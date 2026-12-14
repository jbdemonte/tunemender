import Foundation
import AudioToolbox
import CoreAudio

/// What went wrong while reading a file: the status of the AudioToolbox call.
public struct AudioSourceError: Error {
    public let status: OSStatus

    public init(status: OSStatus) { self.status = status }
}

/// Samples to play, wherever they come from.
public protocol SampleSource: AnyObject, Sendable {
    var sampleRate: Double { get }
    /// The length in frames; an estimate for a source decoded as it plays, 0 when unknown.
    var frames: Int64 { get }
    func seek(to frame: Int64) throws
    /// Up to `count` frames; 0 at the end.
    func read(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int
    /// Lets go of what it holds (a file, a process). Reading afterwards gives 0.
    func close()
}

/// Reads the samples of a sound file, from an URL or from the whole file held in memory, as Float32
/// left and right at the sample rate of the file. One thread at a time: the caller keeps it under a lock.
public final class AudioSource: SampleSource, @unchecked Sendable {
    public let sampleRate: Double
    /// 1 or 2: what `read` gives. A file with more channels (5.1, 7.1) is mixed down to two.
    public let channels: Int
    /// How much of each channel of the file goes left and right; nil for a mono or stereo file.
    private let mix: [(left: Float, right: Float)]?
    /// Where the channels of a file with more than two are read before being mixed. Under the lock.
    private var scratch: [UnsafeMutablePointer<Float>] = []
    private var scratchFrames = 0
    /// The length of the file, in frames.
    public let frames: Int64
    public var duration: Double { Double(frames) / sampleRate }

    private var file: ExtAudioFileRef?
    private var audioFile: AudioFileID?
    /// The bytes of a file held in memory: the callbacks read from here.
    private let memory: MemoryFile?
    private let lock = NSLock()
    private var position: Int64 = 0

    /// Opens the file at `url`.
    public init(url: URL) throws {
        var opened: ExtAudioFileRef?
        let status = ExtAudioFileOpenURL(url as CFURL, &opened)
        guard status == noErr, let opened else { throw AudioSourceError(status: status) }
        do {
            let info = try AudioSource.configure(opened)
            file = opened
            audioFile = nil
            memory = nil
            sampleRate = info.sampleRate
            channels = info.channels
            mix = info.mix
            frames = info.frames
        } catch {
            ExtAudioFileDispose(opened)
            throw error
        }
    }

    /// Opens a file held in memory. `hint` is an AudioFileTypeID (0 = let the system find out).
    public convenience init(data: Data, hint: AudioFileTypeID) throws {
        try self.init(memory: MemoryFile(data), hint: hint)
    }

    convenience init(network: ServerBytes, hint: AudioFileTypeID) throws {
        try self.init(memory: MemoryFile(Data(), network: network), hint: hint)
    }

    private init(memory: MemoryFile, hint: AudioFileTypeID) throws {
        let opened = try AudioSource.open(memory, hint: hint)
        file = opened.file
        audioFile = opened.audioFile
        self.memory = memory
        sampleRate = opened.sampleRate
        channels = opened.channels
        mix = opened.mix
        frames = opened.frames
    }

    deinit {
        close()
    }

    /// Lets go of the file. Reading afterwards gives 0; calling it twice does nothing.
    public func close() {
        lock.lock()
        if let file { ExtAudioFileDispose(file); self.file = nil }
        if let audioFile { AudioFileClose(audioFile); self.audioFile = nil }
        scratch.forEach { $0.deallocate() }
        scratch = []
        scratchFrames = 0
        lock.unlock()
    }

    /// Moves the reading point. Clamped to 0...frames.
    public func seek(to frame: Int64) throws {
        let target = min(max(frame, 0), frames)
        lock.lock()
        defer { lock.unlock() }
        // At the end there is nothing left to read: the file is left where it is.
        guard target < frames else {
            position = frames
            return
        }
        guard let file else { throw AudioSourceError(status: OSStatus(kAudioFileNotOpenError)) }
        let status = ExtAudioFileSeek(file, target)
        guard status == noErr else { throw AudioSourceError(status: status) }
        position = target
    }

    /// Reads up to `count` frames into `left` and `right` (mono fills both). Returns the frames
    /// read; 0 at the end of the file.
    public func read(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int {
        guard count > 0 else { return 0 }
        lock.lock()
        defer { lock.unlock() }
        guard let file, position < frames else { return 0 }
        let wanted = UInt32(min(Int64(count), frames - position))
        guard wanted > 0 else { return 0 }
        if let mix { return try readMixed(file, wanted: wanted, mix: mix, left: left, right: right) }
        let channels = self.channels
        // A non-interleaved format wants one buffer per channel.
        let count2 = channels == 2 ? 2 : 1
        let byteCount = MemoryLayout<AudioBufferList>.size + (count2 - 1) * MemoryLayout<AudioBuffer>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        buffers.count = count2
        buffers[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: wanted * 4, mData: UnsafeMutableRawPointer(left))
        if count2 == 2 {
            buffers[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: wanted * 4, mData: UnsafeMutableRawPointer(right))
        }
        var actual = wanted
        let status = ExtAudioFileRead(file, &actual, list)
        guard status == noErr else { throw AudioSourceError(status: status) }
        if count2 == 1, actual > 0 { right.update(from: left, count: Int(actual)) }
        position += Int64(actual)
        return Int(actual)
    }

    /// Reads every channel of a file that has more than two, and mixes them down to left and right.
    /// Called under the lock.
    private func readMixed(_ file: ExtAudioFileRef, wanted: UInt32, mix: [(left: Float, right: Float)],
                           left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int {
        if scratchFrames < Int(wanted) || scratch.count != mix.count {
            scratch.forEach { $0.deallocate() }
            scratchFrames = max(Int(wanted), 16_384)
            scratch = mix.map { _ in UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames) }
        }
        let byteCount = MemoryLayout<AudioBufferList>.size + (mix.count - 1) * MemoryLayout<AudioBuffer>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        buffers.count = mix.count
        for index in mix.indices {
            buffers[index] = AudioBuffer(mNumberChannels: 1, mDataByteSize: wanted * 4, mData: UnsafeMutableRawPointer(scratch[index]))
        }
        var actual = wanted
        let status = ExtAudioFileRead(file, &actual, list)
        guard status == noErr else { throw AudioSourceError(status: status) }
        let count = Int(actual)
        for frame in 0..<count { left[frame] = 0; right[frame] = 0 }
        for (index, gain) in mix.enumerated() {
            let channel = scratch[index]
            if gain.left != 0 { for frame in 0..<count { left[frame] += channel[frame] * gain.left } }
            if gain.right != 0 { for frame in 0..<count { right[frame] += channel[frame] * gain.right } }
        }
        position += Int64(actual)
        return count
    }

    /// How much of each channel goes left and right, from what the file says its channels are: the
    /// usual mix (the centre and the surrounds 3 dB down, the bass channel left out), brought down
    /// as a whole so that the sum cannot clip.
    static func downmix(labels: [AudioChannelLabel]) -> [(left: Float, right: Float)] {
        let half: Float = 0.7071
        var gains: [(left: Float, right: Float)] = labels.map { label in
            switch label {
            case kAudioChannelLabel_Left: return (1, 0)
            case kAudioChannelLabel_Right: return (0, 1)
            case kAudioChannelLabel_Center, kAudioChannelLabel_Mono: return (half, half)
            case kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LFE2: return (0, 0)
            case kAudioChannelLabel_LeftSurround, kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RearSurroundLeft,
                 kAudioChannelLabel_LeftCenter, kAudioChannelLabel_LeftWide, kAudioChannelLabel_VerticalHeightLeft,
                 kAudioChannelLabel_TopBackLeft, kAudioChannelLabel_LeftTopMiddle, kAudioChannelLabel_LeftTopRear:
                return (half, 0)
            case kAudioChannelLabel_RightSurround, kAudioChannelLabel_RightSurroundDirect, kAudioChannelLabel_RearSurroundRight,
                 kAudioChannelLabel_RightCenter, kAudioChannelLabel_RightWide, kAudioChannelLabel_VerticalHeightRight,
                 kAudioChannelLabel_TopBackRight, kAudioChannelLabel_RightTopMiddle, kAudioChannelLabel_RightTopRear:
                return (0, half)
            default: return (0.5, 0.5)
            }
        }
        let loudest = max(gains.reduce(0) { $0 + $1.left }, gains.reduce(0) { $0 + $1.right })
        if loudest > 1 { gains = gains.map { ($0.left / loudest, $0.right / loudest) } }
        return gains
    }

    /// What the channels of the file are, in its order. When the file does not say, the order of
    /// a WAV file: left, right, centre, bass, then the surrounds by pairs.
    static func labels(of file: ExtAudioFileRef, channels: Int) -> [AudioChannelLabel] {
        func read(_ layout: UnsafePointer<AudioChannelLayout>) -> [AudioChannelLabel] {
            let count = Int(layout.pointee.mNumberChannelDescriptions)
            guard count > 0 else { return [] }
            let offset = MemoryLayout<AudioChannelLayout>.offset(of: \AudioChannelLayout.mChannelDescriptions) ?? 12
            let first = UnsafeRawPointer(layout).advanced(by: offset).assumingMemoryBound(to: AudioChannelDescription.self)
            return (0..<count).map { first[$0].mChannelLabel }
        }
        var found: [AudioChannelLabel] = []
        var size: UInt32 = 0
        var writable: DarwinBoolean = false
        if ExtAudioFileGetPropertyInfo(file, kExtAudioFileProperty_FileChannelLayout, &size, &writable) == noErr,
           size >= 12 {
            // A layout named by a tag alone is 12 bytes long, shorter than the structure with its first description.
            let raw = UnsafeMutableRawPointer.allocate(byteCount: max(Int(size), MemoryLayout<AudioChannelLayout>.size),
                                                       alignment: MemoryLayout<AudioChannelLayout>.alignment)
            raw.initializeMemory(as: UInt8.self, repeating: 0, count: max(Int(size), MemoryLayout<AudioChannelLayout>.size))
            defer { raw.deallocate() }
            if ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileChannelLayout, &size, raw) == noErr {
                let layout = raw.assumingMemoryBound(to: AudioChannelLayout.self)
                found = read(layout)
                if found.count != channels {
                    // Named by a tag or by a set of bits: the system spells the channels out.
                    var tag = layout.pointee.mChannelLayoutTag
                    var bitmap = layout.pointee.mChannelBitmap.rawValue
                    let byBits = tag == kAudioChannelLayoutTag_UseChannelBitmap
                    let property = byBits ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag
                    var spelled: UInt32 = 0
                    let asked = byBits ? AudioFormatGetPropertyInfo(property, 4, &bitmap, &spelled)
                                       : AudioFormatGetPropertyInfo(property, 4, &tag, &spelled)
                    if asked == noErr, spelled >= 12 {
                        let full = UnsafeMutableRawPointer.allocate(byteCount: max(Int(spelled), MemoryLayout<AudioChannelLayout>.size),
                                                                    alignment: MemoryLayout<AudioChannelLayout>.alignment)
                        full.initializeMemory(as: UInt8.self, repeating: 0, count: max(Int(spelled), MemoryLayout<AudioChannelLayout>.size))
                        defer { full.deallocate() }
                        let got = byBits ? AudioFormatGetProperty(property, 4, &bitmap, &spelled, full)
                                         : AudioFormatGetProperty(property, 4, &tag, &spelled, full)
                        if got == noErr { found = read(full.assumingMemoryBound(to: AudioChannelLayout.self)) }
                    }
                }
            }
        }
        if found.count == channels { return found }
        let usual: [AudioChannelLabel] = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center,
                                          kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround,
                                          kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight]
        return (0..<channels).map { $0 < usual.count ? usual[$0] : kAudioChannelLabel_Unknown }
    }

    /// The AudioFileTypeID for a file extension ("mp3", "m4a", "mp4", "aac", "flac", "wav",
    /// "wave", "aif", "aiff", "aifc", "caf"), 0 otherwise.
    public static func hint(forExtension ext: String) -> AudioFileTypeID {
        switch ext.lowercased() {
        case "mp3": return AudioFileTypeID(kAudioFileMP3Type)
        case "m4a", "mp4": return AudioFileTypeID(kAudioFileM4AType)
        case "aac": return AudioFileTypeID(kAudioFileAAC_ADTSType)
        case "flac": return AudioFileTypeID(kAudioFileFLACType)
        case "wav", "wave": return AudioFileTypeID(kAudioFileWAVEType)
        case "aif", "aiff": return AudioFileTypeID(kAudioFileAIFFType)
        case "aifc": return AudioFileTypeID(kAudioFileAIFCType)
        case "caf": return AudioFileTypeID(kAudioFileCAFType)
        default: return 0
        }
    }

    // MARK: Opening

    /// Opens the Data kept by `memory` and wraps it in an ExtAudioFile. The memory is held for the
    /// whole opening, since the callbacks read from it.
    private static func open(_ memory: MemoryFile, hint: AudioFileTypeID) throws
        -> (file: ExtAudioFileRef, audioFile: AudioFileID, sampleRate: Double, channels: Int, mix: [(left: Float, right: Float)]?, frames: Int64) {
        try withExtendedLifetime(memory) {
            var audioFile: AudioFileID?
            let status = AudioFileOpenWithCallbacks(Unmanaged.passUnretained(memory).toOpaque(),
                                                    AudioSource.readCallback, nil,
                                                    AudioSource.sizeCallback, nil,
                                                    hint, &audioFile)
            guard status == noErr, let audioFile else { throw AudioSourceError(status: status) }
            var opened: ExtAudioFileRef?
            let wrapped = ExtAudioFileWrapAudioFileID(audioFile, false, &opened)
            guard wrapped == noErr, let opened else {
                AudioFileClose(audioFile)
                throw AudioSourceError(status: wrapped)
            }
            do {
                let info = try configure(opened)
                return (opened, audioFile, info.sampleRate, info.channels, info.mix, info.frames)
            } catch {
                ExtAudioFileDispose(opened)
                AudioFileClose(audioFile)
                throw error
            }
        }
    }

    /// Asks the file its rate, its channels and its length, then asks the reader for Float32
    /// samples, not interleaved, in the same shape.
    private static func configure(_ file: ExtAudioFileRef) throws
        -> (sampleRate: Double, channels: Int, mix: [(left: Float, right: Float)]?, frames: Int64) {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &format)
        guard status == noErr else { throw AudioSourceError(status: status) }
        let channels = Int(format.mChannelsPerFrame)
        guard channels >= 1, channels <= 64 else { throw AudioSourceError(status: OSStatus(kAudioFileUnsupportedDataFormatError)) }
        // More than two channels: all of them are read, and mixed down to two by `read`.
        let mix = channels > 2 ? downmix(labels: labels(of: file, channels: channels)) : nil
        var client = AudioStreamBasicDescription(
            mSampleRate: format.mSampleRate,
            mFormatID: AudioFormatID(kAudioFormatLinearPCM),
            mFormatFlags: AudioFormatFlags(kAudioFormatFlagIsFloat) | AudioFormatFlags(kAudioFormatFlagIsPacked)
                | AudioFormatFlags(kAudioFormatFlagIsNonInterleaved),
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0)
        status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                         UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client)
        guard status == noErr else { throw AudioSourceError(status: status) }
        var frames: Int64 = 0
        var framesSize = UInt32(MemoryLayout<Int64>.size)
        status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &framesSize, &frames)
        guard status == noErr else { throw AudioSourceError(status: status) }
        return (format.mSampleRate, min(channels, 2), mix, frames)
    }

    // MARK: The callbacks of a file in memory

    /// The Data kept by the source, held by the AudioFileID through its client data.
    private final class MemoryFile {
        let data: Data
        let network: ServerBytes?
        var count: Int { network?.size ?? data.count }
        init(_ data: Data, network: ServerBytes? = nil) { self.data = data; self.network = network }
    }

    private static let readCallback: AudioFile_ReadProc = { client, position, request, buffer, actual in
        let pointer: UnsafeMutableRawPointer? = client
        let destination: UnsafeMutableRawPointer? = buffer
        let written: UnsafeMutablePointer<UInt32>? = actual
        guard let pointer, let destination, let written else {
            written?.pointee = 0
            return OSStatus(kAudioFileUnsupportedFileTypeError)
        }
        let file = Unmanaged<MemoryFile>.fromOpaque(pointer).takeUnretainedValue()
        if let network = file.network {
            do {
                written.pointee = UInt32(try network.read(from: Int(position), count: Int(request), into: destination))
                return noErr
            } catch {
                written.pointee = 0
                return OSStatus(kAudioFileUnspecifiedError)
            }
        }
        let total = file.data.count
        let start = Int(position)
        guard start >= 0, start < total else {
            written.pointee = 0
            return noErr
        }
        let amount = min(Int(request), total - start)
        file.data.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress, amount > 0 {
                destination.copyMemory(from: base + start, byteCount: amount)
            }
        }
        written.pointee = UInt32(amount)
        return noErr
    }

    private static let sizeCallback: AudioFile_GetSizeProc = { client in
        let pointer: UnsafeMutableRawPointer? = client
        guard let pointer else { return 0 }
        return Int64(Unmanaged<MemoryFile>.fromOpaque(pointer).takeUnretainedValue().count)
    }
}
