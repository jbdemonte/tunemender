import XCTest
@testable import TuneMenderCore

final class LocalizationTests: XCTestCase {
    /// Without translations (as here, outside the application) texts are their English keys.
    func testTextsFallBackToEnglish() {
        XCTAssertEqual(L("No cover"), "No cover")
        XCTAssertEqual(L("%1$@ of %2$@", "3", "12"), "3 of 12")
        XCTAssertEqual(L("Capacity: %@", "64 GB"), "Capacity: 64 GB")
        XCTAssertEqual(counted(0, "track", "tracks"), "0 tracks")
        XCTAssertEqual(counted(1, "track", "tracks"), "1 track")
        XCTAssertEqual(counted(2, "track", "tracks"), "2 tracks")
    }

    /// A family chosen by hand is saved by its English name; French names saved by earlier versions are still read.
    func testGenreFamiliesAreSavedInEnglish() {
        XCTAssertEqual(Genres.saved(Genres.other), "Other")
        XCTAssertEqual(Genres.shown("Électro"), L("Electronic"))
        XCTAssertEqual(Genres.shown("Electronic"), L("Electronic"))
        XCTAssertEqual(Genres.shown("Chanson française"), L("French chanson"))
        XCTAssertEqual(Genres.shown("Something else"), "Something else")
        XCTAssertTrue(Genres.families.allSatisfy { Genres.shown(Genres.saved($0)) == $0 })
    }

    /// Every language has every text the sources look up, with the same placeholders and its plural forms.
    func testCataloguesAreComplete() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/l10n/build.py")
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "python3 is needed to check the catalogues")
        let process = Process()
        process.executableURL = python
        process.arguments = [script.path, "--check"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, output)
    }

    /// No French left in the sources: accented letters in a string literal are a text that escaped translation.
    func testSourcesHoldNoFrenchText() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        // What legitimately holds accents: names languages give themselves, the French genre names of earlier versions, spellings recognized in tags.
        let allowed = ["Français", "Español", "Português", "Čeština", "Română", "Türkçe", "Norsk bokmål", "Électro", "Chanson française"]
        var found: [String] = []
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        for file in files {
            for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//")[0]
                guard code.contains("\""), code.range(of: "[àâçéèêëîïôùûüÀÂÇÉÈÊ]", options: .regularExpression) != nil else { continue }
                if allowed.contains(where: code.contains) { continue }
                found.append("\(file.lastPathComponent):\(number + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(90))")
            }
        }
        XCTAssertEqual(found, [])
    }
}
