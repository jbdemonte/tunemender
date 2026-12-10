import XCTest
import AudioToolbox
@testable import TuneMenderCore

final class AudioSourceTests: XCTestCase {
    private let scratch = Scratch()
    private let rate = 44_100
    private let frames = 44_100

    /// The left sample of frame `frame`: a ramp small enough for a 16-bit file.
    private func ramp(_ frame: Int) -> Int16 { Int16(frame / 4) }

    private func expected(_ frame: Int) -> Float { Float(ramp(frame)) / 32_768.0 }

    /// A RIFF/WAVE file of 16-bit PCM, written by hand: left on the ramp, right its opposite.
    private func wav(channels: Int, frames: Int) -> Data {
        let dataSize = frames * channels * 2
        var data = Data()
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + dataSize), to: &data)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16), to: &data)
        append(UInt16(1), to: &data)
        append(UInt16(channels), to: &data)
        append(UInt32(rate), to: &data)
        append(UInt32(rate * channels * 2), to: &data)
        append(UInt16(channels * 2), to: &data)
        append(UInt16(16), to: &data)
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(dataSize), to: &data)
        for frame in 0..<frames {
            let left = ramp(frame)
            append(UInt16(bitPattern: left), to: &data)
            if channels == 2 { append(UInt16(bitPattern: -left), to: &data) }
        }
        return data
    }

    private func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private func write(_ data: Data, named name: String) throws -> URL {
        let url = scratch.url.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Reads `count` frames as two lists.
    private func read(_ source: AudioSource, _ count: Int) throws -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        let got = try left.withUnsafeMutableBufferPointer { leftBuffer in
            try right.withUnsafeMutableBufferPointer { rightBuffer in
                try source.read(count, left: leftBuffer.baseAddress!, right: rightBuffer.baseAddress!)
            }
        }
        return (Array(left.prefix(got)), Array(right.prefix(got)))
    }

    func testAFileReadsTheSameFromDiskAndFromMemory() throws {
        let file = try write(wav(channels: 2, frames: frames), named: "stereo.wav")
        let byURL = try AudioSource(url: file)
        let byData = try AudioSource(data: try Data(contentsOf: file), hint: AudioSource.hint(forExtension: "wav"))
        for source in [byURL, byData] {
            XCTAssertEqual(source.sampleRate, Double(rate))
            XCTAssertEqual(source.channels, 2)
            XCTAssertEqual(source.frames, Int64(frames))
            XCTAssertEqual(source.duration, 1, accuracy: 0.000_001)
        }
        let fromURL = try read(byURL, 4_096)
        let fromData = try read(byData, 4_096)
        XCTAssertEqual(fromURL.left.count, 4_096)
        XCTAssertEqual(fromURL.right, fromData.right)
        XCTAssertEqual(fromURL.left, fromData.left)
        for index in 0..<4_096 {
            XCTAssertEqual(fromURL.left[index], expected(index), accuracy: 0.000_001)
            XCTAssertEqual(fromURL.right[index], -expected(index), accuracy: 0.000_001)
        }
    }

    func testSeekThenReadStartsAtTheWantedFrame() throws {
        let file = try write(wav(channels: 2, frames: frames), named: "seek.wav")
        let source = try AudioSource(url: file)
        try source.seek(to: 1_000)
        let got = try read(source, 1_000)
        XCTAssertEqual(got.left.count, 1_000)
        for index in 0..<1_000 {
            XCTAssertEqual(got.left[index], expected(1_000 + index), accuracy: 0.000_001)
            XCTAssertEqual(got.right[index], -expected(1_000 + index), accuracy: 0.000_001)
        }
        // Past the end is clamped to the end.
        try source.seek(to: 1_000_000)
        let past = try read(source, 100)
        XCTAssertEqual(past.left.count, 0)
    }

    func testTheEndOfTheFileReadsNothing() throws {
        let file = try write(wav(channels: 2, frames: frames), named: "end.wav")
        let source = try AudioSource(url: file)
        let all = try read(source, frames)
        XCTAssertEqual(all.left.count, frames)
        let after = try read(source, 100)
        XCTAssertEqual(after.left.count, 0)
        try source.seek(to: source.frames)
        let atEnd = try read(source, 100)
        XCTAssertEqual(atEnd.left.count, 0)
    }

    func testMonoFillsBothSides() throws {
        let file = try write(wav(channels: 1, frames: frames), named: "mono.wav")
        let source = try AudioSource(url: file)
        XCTAssertEqual(source.channels, 1)
        XCTAssertEqual(source.frames, Int64(frames))
        let got = try read(source, 2_048)
        XCTAssertEqual(got.left.count, 2_048)
        XCTAssertEqual(got.right, got.left)
        for index in 0..<2_048 {
            XCTAssertEqual(got.left[index], expected(index), accuracy: 0.000_001)
        }
    }

    func testSomethingThatIsNotSoundThrows() throws {
        var garbage = Data("this is not a sound file".utf8)
        garbage.append(Data(repeating: 0, count: 64))
        XCTAssertThrowsError(try AudioSource(url: try write(garbage, named: "garbage.wav")))
        XCTAssertThrowsError(try AudioSource(data: garbage, hint: AudioSource.hint(forExtension: "wav")))
    }

    func testFileTypeHints() {
        XCTAssertEqual(AudioSource.hint(forExtension: "MP3"), AudioFileTypeID(kAudioFileMP3Type))
        XCTAssertEqual(AudioSource.hint(forExtension: "wav"), AudioFileTypeID(kAudioFileWAVEType))
        XCTAssertEqual(AudioSource.hint(forExtension: "flac"), AudioFileTypeID(kAudioFileFLACType))
        XCTAssertEqual(AudioSource.hint(forExtension: "nothing"), 0)
    }
}
