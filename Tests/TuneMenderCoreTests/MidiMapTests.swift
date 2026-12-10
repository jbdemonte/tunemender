import XCTest
@testable import TuneMenderCore

final class MidiMapTests: XCTestCase {
    // MARK: Reading bytes

    func testChannelMessagesAndChannelsAreNumberedFromOne() {
        let messages = MidiParser.parse(bytes: [
            0x90, 60, 100,
            0x80, 60, 0,
            0xB2, 7, 127,
            0xE1, 0x00, 0x40
        ])
        XCTAssertEqual(messages, [
            .note(channel: 1, number: 60, velocity: 100, on: true),
            .note(channel: 1, number: 60, velocity: 0, on: false),
            .control(channel: 3, number: 7, value: 127),
            .pitchBend(channel: 2, value14: 8192)
        ])
    }

    func testRunningStatusCarriesTheLastChannelMessage() {
        let messages = MidiParser.parse(bytes: [0x90, 60, 100, 62, 101, 64, 0])
        XCTAssertEqual(messages, [
            .note(channel: 1, number: 60, velocity: 100, on: true),
            .note(channel: 1, number: 62, velocity: 101, on: true),
            .note(channel: 1, number: 64, velocity: 0, on: false)
        ])
    }

    func testNoteOnAtVelocityZeroIsANoteOff() {
        let messages = MidiParser.parse(bytes: [0x93, 42, 0])
        XCTAssertEqual(messages, [.note(channel: 4, number: 42, velocity: 0, on: false)])
    }

    func testSystemMessagesAreIgnoredAndDoNotBreakRunningStatus() {
        let messages = MidiParser.parse(bytes: [
            0xF0, 1, 2, 3, 0xF7,          // a system exclusive message
            0x90, 60, 100,
            0xF8, 0xFE,                   // real-time bytes, even in the middle of a message
            62, 101,
            0xF2, 0x00, 0x01,             // a system common message ends the running status
            0x90, 64, 0
        ])
        XCTAssertEqual(messages, [
            .note(channel: 1, number: 60, velocity: 100, on: true),
            .note(channel: 1, number: 62, velocity: 101, on: true),
            .note(channel: 1, number: 64, velocity: 0, on: false)
        ])
    }

    func testIncompleteMessagesAndOtherChannelMessagesAreDropped() {
        XCTAssertTrue(MidiParser.parse(bytes: [0x90, 60]).isEmpty)
        XCTAssertTrue(MidiParser.parse(bytes: [0xC0, 5, 6, 0xD0, 7]).isEmpty)
        XCTAssertEqual(MidiParser.parse(bytes: [0xC0, 5, 0xB0, 1, 2]),
                       [.control(channel: 1, number: 1, value: 2)])
    }

    func testSourceIsTheKindChannelAndNumber() {
        XCTAssertEqual(MidiSource(.note(channel: 2, number: 12, velocity: 100, on: true)),
                       MidiSource(kind: .note, channel: 2, number: 12))
        XCTAssertEqual(MidiSource(.note(channel: 2, number: 12, velocity: 0, on: false)),
                       MidiSource(kind: .note, channel: 2, number: 12))
        XCTAssertEqual(MidiSource(.control(channel: 3, number: 7, value: 1)),
                       MidiSource(kind: .control, channel: 3, number: 7))
        XCTAssertEqual(MidiSource(.pitchBend(channel: 1, value14: 100)),
                       MidiSource(kind: .pitchBend, channel: 1, number: 0))
    }

    // MARK: Modes

    private func first(_ map: MidiMap, _ message: MidiMessage) -> (target: MidiTarget, value: Float)? {
        let updates = map.resolve(message)
        guard updates.count == 1 else { return nil }
        return updates[0]
    }

    func testAbsoluteControlAndPitchBend() {
        let control = MidiSource(kind: .control, channel: 2, number: 7)
        let bend = MidiSource(kind: .pitchBend, channel: 1, number: 0)
        var map = MidiMap()
        map.assign(control, to: .volume(deck: 0), mode: .absolute)
        map.assign(bend, to: .tempo(deck: 1), mode: .absolute)

        let half = first(map, .control(channel: 2, number: 7, value: 64))
        XCTAssertEqual(half?.target, .volume(deck: 0))
        XCTAssertEqual(half?.value ?? -1, 64.0 / 127.0, accuracy: 0.0001)

        let top = first(map, .pitchBend(channel: 1, value14: 16383))
        XCTAssertEqual(top?.target, .tempo(deck: 1))
        XCTAssertEqual(top?.value ?? -1, 1, accuracy: 0.0001)

        let middle = first(map, .pitchBend(channel: 1, value14: 8192))
        XCTAssertEqual(middle?.value ?? -1, 8192.0 / 16383.0, accuracy: 0.0001)
    }

    func testRelativeTwosComplement() {
        let source = MidiSource(kind: .control, channel: 1, number: 3)
        var map = MidiMap()
        map.assign(source, to: .gain(deck: 0), mode: .relativeTwosComplement)

        func value(_ raw: Int) -> Float? { first(map, .control(channel: 1, number: 3, value: raw))?.value }
        XCTAssertEqual(value(0) ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(value(1) ?? -1, 1.0 / 64.0, accuracy: 0.0001)
        XCTAssertEqual(value(63) ?? -1, 63.0 / 64.0, accuracy: 0.0001)
        XCTAssertEqual(value(64) ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(value(65) ?? -1, -63.0 / 64.0, accuracy: 0.0001)
        XCTAssertEqual(value(127) ?? -1, -1.0 / 64.0, accuracy: 0.0001)
    }

    func testRelativeOffset64() {
        let source = MidiSource(kind: .control, channel: 1, number: 4)
        var map = MidiMap()
        map.assign(source, to: .filter(deck: 1), mode: .relativeOffset64)

        func value(_ raw: Int) -> Float? { first(map, .control(channel: 1, number: 4, value: raw))?.value }
        XCTAssertEqual(value(64) ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(value(65) ?? -1, 1.0 / 64.0, accuracy: 0.0001)
        XCTAssertEqual(value(127) ?? -1, 63.0 / 64.0, accuracy: 0.0001)
        XCTAssertEqual(value(63) ?? -1, -1.0 / 64.0, accuracy: 0.0001)
        XCTAssertEqual(value(1) ?? -1, -63.0 / 64.0, accuracy: 0.0001)
    }

    func testButtonAndToggle() {
        let note = MidiSource(kind: .note, channel: 1, number: 12)
        var map = MidiMap()
        map.assign(note, to: .action(.playA), mode: .button)
        XCTAssertEqual(first(map, .note(channel: 1, number: 12, velocity: 100, on: true))?.value ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(first(map, .note(channel: 1, number: 12, velocity: 0, on: false))?.value ?? -1, 0, accuracy: 0.0001)

        map.assign(note, to: .action(.playA), mode: .toggle)
        XCTAssertEqual(first(map, .note(channel: 1, number: 12, velocity: 100, on: true))?.value ?? -1, 1, accuracy: 0.0001)
        XCTAssertNil(first(map, .note(channel: 1, number: 12, velocity: 0, on: false)))
    }

    func testButtonModeOnAControlUsesItsUpperHalf() {
        let source = MidiSource(kind: .control, channel: 2, number: 20)
        var map = MidiMap()
        map.assign(source, to: .action(.pad1), mode: .button)
        XCTAssertEqual(first(map, .control(channel: 2, number: 20, value: 127))?.value ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(first(map, .control(channel: 2, number: 20, value: 64))?.value ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(first(map, .control(channel: 2, number: 20, value: 63))?.value ?? -1, 0, accuracy: 0.0001)
    }

    func testModeIsGuessedFromWhatTheControlSentWhileLearning() {
        let note = MidiSource(kind: .note, channel: 1, number: 1)
        let control = MidiSource(kind: .control, channel: 1, number: 2)
        let bend = MidiSource(kind: .pitchBend, channel: 1, number: 0)

        XCTAssertEqual(MidiBinding.guessMode(source: note, values: []), .button)
        XCTAssertEqual(MidiBinding.guessMode(source: bend, values: []), .absolute)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [1, 127]), .relativeTwosComplement)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [3, 125]), .relativeTwosComplement)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [0, 1, 127]), .absolute)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [63, 65]), .relativeOffset64)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [64, 65]), .relativeOffset64)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [61, 67]), .relativeOffset64)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [0, 64, 127]), .absolute)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [64]), .absolute)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: [10, 20]), .absolute)
        XCTAssertEqual(MidiBinding.guessMode(source: control, values: []), .absolute)
    }

    // MARK: Soft takeover

    func testSoftTakeoverWaitsForTheValueOnScreen() {
        XCTAssertNil(MidiSoftTakeover.accept(incoming: 0.2, current: 0.5, waiting: true))
        XCTAssertEqual(MidiSoftTakeover.accept(incoming: 0.48, current: 0.5, waiting: true) ?? -1, 0.48, accuracy: 0.0001)
        XCTAssertEqual(MidiSoftTakeover.accept(incoming: 0.53, current: 0.5, waiting: true) ?? -1, 0.53, accuracy: 0.0001)
        XCTAssertNil(MidiSoftTakeover.accept(incoming: 0.54, current: 0.5, waiting: true))
        XCTAssertEqual(MidiSoftTakeover.accept(incoming: 0.1, current: 0.5, waiting: false) ?? -1, 0.1, accuracy: 0.0001)
    }

    // MARK: Links

    func testASourceLeavesItsOldCommandAndACommandKeepsSeveralSources() {
        let note = MidiSource(kind: .note, channel: 1, number: 12)
        let other = MidiSource(kind: .control, channel: 1, number: 7)
        var map = MidiMap()
        map.assign(note, to: .action(.playA), mode: .button)
        map.assign(note, to: .action(.cueA), mode: .button)
        XCTAssertEqual(map.sources(for: .action(.playA)), [])
        XCTAssertEqual(map.binding(for: note)?.target, .action(.cueA))

        map.assign(other, to: .action(.cueA), mode: .button)
        XCTAssertEqual(Set(map.sources(for: .action(.cueA))), [note, other])

        map.detach(note)
        XCTAssertEqual(map.sources(for: .action(.cueA)), [other])
        XCTAssertNil(map.binding(for: note))
        map.detach(target: .action(.cueA))
        XCTAssertTrue(map.bindings.isEmpty)
    }

    func testSetModeMovesNoLink() {
        let note = MidiSource(kind: .note, channel: 1, number: 5)
        var map = MidiMap()
        map.assign(note, to: .keyLock(deck: 0), mode: .button)
        map.setMode(.toggle, for: note)
        XCTAssertEqual(map.binding(for: note)?.mode, .toggle)
        XCTAssertEqual(map.binding(for: note)?.target, .keyLock(deck: 0))
    }

    func testJSONRoundTripKeepsEveryKindOfTarget() {
        let note = MidiSource(kind: .note, channel: 1, number: 12)
        let control = MidiSource(kind: .control, channel: 2, number: 7)
        let bend = MidiSource(kind: .pitchBend, channel: 3, number: 0)
        let map = MidiMap(bindings: [
            MidiBinding(source: note, target: .action(.playA), mode: .button),
            MidiBinding(source: control, target: .mark(deck: 1, slot: 7), mode: .button),
            MidiBinding(source: control, target: .volume(deck: 0), mode: .relativeOffset64),
            MidiBinding(source: bend, target: .crossfader, mode: .absolute),
            MidiBinding(source: note, target: .loadChosen(deck: 1), mode: .toggle),
            MidiBinding(source: control, target: .scratch(deck: 1), mode: .relativeTwosComplement),
            MidiBinding(source: control, target: .browse, mode: .relativeOffset64),
            MidiBinding(source: note, target: .record, mode: .button),
            MidiBinding(source: note, target: .headphoneVolume, mode: .absolute)
        ])
        let data = try! JSONEncoder().encode(map)
        let decoded = try! JSONDecoder().decode(MidiMap.self, from: data)
        XCTAssertEqual(decoded, map)

        let maps = ["A controller": map, "Another": MidiMap()]
        let all = try! JSONEncoder().encode(maps)
        XCTAssertEqual(try! JSONDecoder().decode([String: MidiMap].self, from: all), maps)
    }

    func testMapIsStoredAsJSONUnderBoothMidiMap() {
        let suite = "MidiMapTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let note = MidiSource(kind: .note, channel: 4, number: 2)
        let map = MidiMap(bindings: [MidiBinding(source: note, target: .action(.pad3), mode: .button)])
        MidiMap.save(["A controller": map], to: defaults)
        XCTAssertNotNil(defaults.data(forKey: "boothMidiMap"))
        XCTAssertEqual(MidiMap.load(from: defaults), ["A controller": map])

        defaults.set(Data("not json".utf8), forKey: "boothMidiMap")
        XCTAssertTrue(MidiMap.load(from: defaults).isEmpty)
    }
}
