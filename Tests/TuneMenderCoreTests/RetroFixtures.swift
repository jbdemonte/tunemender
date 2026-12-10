import Foundation

/// Original test sounds. All offsets are part of the corresponding on-disk format.
enum RetroFixtures {
    private static func field(_ value: String, _ width: Int) -> [UInt8] {
        Array((Array(value.utf8) + Array(repeating: 0, count: width)).prefix(width))
    }

    /// The init routine sets up pulse channel 1. The song number changes its frequency.
    static var gbs: Data {
        var header = Array("GBS".utf8) + [1, 2, 1, 0, 0x40, 0, 0x40, 0, 0x40, 0xfe, 0xff, 0, 0]
        header += field("Pulse Garden", 32) + field("Test Composer", 32) + field("", 32)
        var code: [UInt8] = [0x47] // LD B,A (song number)
        for (reg, value): (UInt8, UInt8) in [(0x26, 0x80), (0x24, 0x77), (0x25, 0x11), (0x11, 0x80), (0x12, 0xf0)] {
            code += [0x3e, value, 0xe0, reg] // LD A,value / LDH (reg),A
        }
        code += [0x78, 0x0f, 0xe0, 0x13, 0x3e, 0x86, 0xe0, 0x14, 0xc9]
        header[10] = UInt8(code.count - 1) // Play routine is just RET.
        return Data(header + code)
    }

    private static func little(_ n: Int) -> [UInt8] {
        [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: n >> $0) }
    }

    /// The two NES songs share a pulse routine. Only Dawn has a tagged duration.
    static var nsfe: Data {
        func chunk(_ name: String, _ bytes: [UInt8]) -> [UInt8] { little(bytes.count) + Array(name.utf8) + bytes }
        let code: [UInt8] = [0xa9,1,0x8d,0x15,0x40, 0xa9,0xbf,0x8d,0,0x40,
                             0xa9,0xff,0x8d,2,0x40, 0xa9,8,0x8d,3,0x40, 0x60]
        var bytes = Array("NSFE".utf8)
        bytes += chunk("INFO", [0,0x80,0,0x80,20,0x80,0,0,2,0])
        bytes += chunk("DATA", code)
        bytes += chunk("time", little(2000) + little(-1))
        bytes += chunk("tlbl", Array("Dawn\0Dusk\0".utf8))
        bytes += chunk("auth", Array("Small game\0Test author\0\0\0".utf8))
        return Data(bytes + chunk("NEND", []))
    }

    /// A PSG tone, one second of waiting and an end command, followed by a GD3 tag.
    static var vgm: Data {
        var header = [UInt8](repeating: 0, count: 64)
        let commands: [UInt8] = [0x50,0x84,0x50,0x12,0x50,0x90,0x61,0x44,0xac,0x66]
        let words = "Violet\0\0Small game\0\0Master System\0\0Test author\0\0\0\0\0"
        let text = words.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }
        let gd3 = Array("Gd3 ".utf8) + little(0x100) + little(text.count) + text
        header[0..<4] = ArraySlice("Vgm ".utf8)
        for (offset, value) in [(4, 60 + commands.count + gd3.count), (8, 0x150), (12, 3_579_545),
                                (20, 44 + commands.count), (24, 44_100), (52, 12)] {
            header[offset..<offset+4] = ArraySlice(little(value))
        }
        return Data(header + commands + gd3)
    }

    /// One ProTracker pattern and a looping, 32-sample square wave.
    static var mod: Data {
        var bytes = field("Square Garden", 20)
        bytes += field("square", 22) + [0, 16, 0, 64, 0, 0, 0, 16]
        bytes += Array(repeating: 0, count: 30 * 30)
        bytes += [1, 0] + Array(repeating: 0, count: 128) + Array("M.K.".utf8)
        bytes += [0x01, 0xac, 0x10, 0] // Sample 1 at period 428.
        bytes += Array(repeating: 0, count: 1020)
        return Data(bytes + Array(repeating: 96, count: 16) + Array(repeating: 160, count: 16))
    }

    /// Four XM channels, one pattern and one instrument. Samples use delta encoding.
    static var xm: Data {
        var bytes = Array("Extended Module: ".utf8) + field("Pulse Steps", 20) + [0x1a]
        bytes += field("TuneMender test", 20) + [4, 1, 20, 1, 0, 0]
        bytes += [1, 0, 0, 0, 4, 0, 1, 0, 1, 0, 1, 0, 6, 0, 125, 0]
        bytes += Array(repeating: 0, count: 256)
        var pattern: [UInt8] = [49, 1, 0, 0, 0]
        pattern += Array(repeating: 0x80, count: 64 * 4 - 1)
        bytes += [9, 0, 0, 0, 0, 64, 0, UInt8(pattern.count % 256), UInt8(pattern.count / 256)]
        bytes += pattern
        var instrument: [UInt8] = [7, 1, 0, 0] + field("square", 22) + [0, 1, 0, 40, 0, 0, 0]
        instrument += Array(repeating: 0, count: 263 - instrument.count)
        bytes += instrument
        bytes += [32, 0, 0, 0, 0, 0, 0, 0, 32, 0, 0, 0, 64, 0, 1, 128, 0, 0] + field("square", 22)
        bytes += [96] + Array(repeating: 0, count: 15) + [64] + Array(repeating: 0, count: 15)
        return Data(bytes)
    }
}
