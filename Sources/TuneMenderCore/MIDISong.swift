import Foundation
import AVFoundation
import CryptoKit

/// Standard MIDI files, including the SMF payload of a RIFF MIDI container.
/// Validate lengths before AudioToolbox sees the sequence. Do no synthesis
/// while sorting files or displaying queue entries.
public struct MIDISong: Sendable {
    static let maxBytes = 8 * 1024 * 1024
    static let maxDuration = 30.0 * 60
    static let tail = 1.5
    let bytes: Data
    public let duration: Double
    public let title: String?

    enum Failure: Error { case malformed, tooLong, render }
    public init(file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.maxBytes + 1) else { throw Failure.malformed }
        try self.init(data: data)
    }

    init(data: Data) throws {
        guard data.count <= Self.maxBytes else { throw Failure.malformed }
        bytes = try Self.unwrap(data)
        title = try Self.validate(bytes)
        let sequence = AVAudioSequencer()
        try sequence.load(from: bytes, options: [])
        guard let length = sequence.tracks.map(\.lengthInSeconds).max(), length.isFinite, length > 0 else {
            throw Failure.malformed
        }
        guard length <= Self.maxDuration else { throw Failure.tooLong }
        duration = length + Self.tail
    }

    private static func unwrap(_ data: Data) throws -> Data {
        guard data.starts(with: "RIFF".utf8) else { return data }
        func length(_ offset: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        guard data.count >= 12, length(4) == data.count - 8,
              data[8..<12].elementsEqual("RMID".utf8) else { throw Failure.malformed }
        var start = 12
        while start + 8 <= data.count {
            let count = length(start + 4)
            let end = start + 8 + count
            guard end <= data.count else { throw Failure.malformed }
            if data[start..<start + 4].elementsEqual("data".utf8) {
                return data.subdata(in: start + 8..<end)
            }
            start = end + count % 2
        }
        throw Failure.malformed
    }

    private static func validate(_ data: Data) throws -> String? {
        var index = 0, end = data.count, events = 0
        var title: String?
        func byte() throws -> Int {
            guard index < end else { throw Failure.malformed }
            defer { index += 1 }
            return Int(data[index])
        }
        func field(_ size: Int) throws -> Int {
            var value = 0
            for _ in 0..<size { value = try value << 8 | byte() }
            return value
        }
        func variable() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let b = try byte()
                value = value << 7 | (b & 127)
                if b < 128 { return value }
            }
            throw Failure.malformed
        }
        guard try field(4) == 0x4D546864 else { throw Failure.malformed }
        let length = try field(4), format = try field(2), tracks = try field(2)
        guard length >= 6, 8 + length <= end, format <= 1, (1...256).contains(tracks),
              format == 1 || tracks == 1, try field(2) != 0 else { throw Failure.malformed }
        index = 8 + length
        for _ in 0..<tracks {
            end = data.count
            guard try field(4) == 0x4D54726B else { throw Failure.malformed }
            let size = try field(4)
            guard size > 0, size <= end - index else { throw Failure.malformed }
            end = index + size
            var status = 0
            var ended = false
            while index < end {
                events += 1
                guard events <= 500_000 else { throw Failure.malformed }
                _ = try variable()
                let first = try byte()
                if first >= 128 { status = first }
                else { index -= 1 }
                switch status {
                case 0x80...0xEF:
                    let count = (0xC0..<0xE0).contains(status) ? 1 : 2
                    for _ in 0..<count where try byte() >= 128 { throw Failure.malformed }
                case 0xFF, 0xF0, 0xF7:
                    let type = status == 0xFF ? try byte() : -1
                    let count = try variable()
                    guard count <= end - index else { throw Failure.malformed }
                    if type == 3, title == nil, (1...512).contains(count) {
                        let name = String(decoding: data[index..<index + count], as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { title = name }
                    }
                    if type == 0x2F {
                        guard count == 0, index == end else { throw Failure.malformed }
                        ended = true
                    }
                    if type == 0x51 {
                        guard count == 3, data[index..<index + 3].contains(where: { $0 != 0 }) else {
                            throw Failure.malformed
                        }
                    }
                    index += count
                    status = 0
                default: throw Failure.malformed
                }
            }
            guard ended else { throw Failure.malformed }
        }
        guard index == data.count else { throw Failure.malformed }
        return title
    }
}

/// A single offline synth at a time. Never attach a sequencer to the system's
/// MIDI endpoints. The user file stays the track's identity throughout.
public actor MIDICache {
    public static let shared = MIDICache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TuneMender/MIDI", isDirectory: true))
    static let rate = 44_100.0
    private let directory: URL
    private let limit: Int
    init(directory: URL, limit: Int = 768 << 20) {
        self.directory = directory
        self.limit = limit
    }

    public func render(_ url: URL) throws -> URL {
        try Task.checkCancellation()
        let song = try MIDISong(file: url)
        let name = SHA256.hash(data: song.bytes).map { String(format: "%02x", $0) }.joined()
        let file = directory.appendingPathComponent("gm1-" + name + ".caf")
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let frames = AVAudioFramePosition((song.duration * Self.rate).rounded())
        if let audio = try? AVAudioFile(forReading: file), audio.length == frames,
           audio.processingFormat.sampleRate == Self.rate, audio.processingFormat.channelCount == 2 {
            try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return file
        }
        let reserve = Int(frames) * 4 + 65_536
        guard reserve <= limit else { throw MIDISong.Failure.tooLong }
        try makeRoom(reserve)
        let temp = directory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? manager.removeItem(at: temp) }
        try synthesize(song.bytes, frames: frames, file: temp)
        try Task.checkCancellation()
        guard try AVAudioFile(forReading: temp).length == frames else { throw MIDISong.Failure.render }
        if manager.fileExists(atPath: file.path) { _ = try manager.replaceItemAt(file, withItemAt: temp) }
        else { try manager.moveItem(at: temp, to: file) }
        return file
    }

    private func makeRoom(_ requested: Int) throws {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        var total = requested, items: [(URL, Date, Int)] = []
        for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) {
            guard url.pathExtension == "caf", let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: stem) != nil || (stem.hasPrefix("gm1-") && stem.count == 68) else { continue }
            total += size
            items.append((url, values.contentModificationDate ?? .distantPast, size))
        }
        for item in items.sorted(by: { $0.1 < $1.1 }) where total > limit {
            try manager.removeItem(at: item.0)
            total -= item.2
        }
        if let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free < requested + (256 << 20) { throw CocoaError(.fileWriteOutOfSpace) }
    }

    private func synthesize(_ sequence: Data, frames: AVAudioFramePosition, file: URL) throws {
        var descriptor = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice,
            componentSubType: kAudioUnitSubType_DLSSynth, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &descriptor) != nil else { throw MIDISong.Failure.render }
        let engine = AVAudioEngine()
        let instrument = AVAudioUnitMIDIInstrument(audioComponentDescription: descriptor)
        engine.attach(instrument)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2),
              let storage = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 2, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw MIDISong.Failure.render }
        engine.connect(instrument, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: buffer.frameCapacity)
        let sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: sequence, options: [])
        for channel in sequencer.tracks { channel.destinationAudioUnit = instrument }
        let output = try AVAudioFile(forWriting: file, settings: storage.settings)
        try engine.start()
        defer { sequencer.stop(); engine.stop() }
        sequencer.prepareToPlay()
        try sequencer.start()
        var attempts = 0
        while engine.manualRenderingSampleTime < frames {
            try Task.checkCancellation()
            let left = frames - engine.manualRenderingSampleTime
            let count = min(buffer.frameCapacity, AVAudioFrameCount(left))
            switch try engine.renderOffline(count, to: buffer) {
            case .success:
                guard buffer.frameLength == count else { throw MIDISong.Failure.render }
                try output.write(from: buffer)
                attempts = 0
            case .cannotDoInCurrentContext where attempts < 8: attempts += 1
            default: throw MIDISong.Failure.render
            }
        }
    }
}
