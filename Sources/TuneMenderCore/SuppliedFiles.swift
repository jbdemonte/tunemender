import CryptoKit
import Foundation

/// The files the application supplies, installed into the one folder the application reads.
///
/// A ledger beside the folder remembers, for each supplied file name, the SHA-256 of the content
/// the application installed there. That is what tells an untouched supplied file — which may be
/// replaced when the application brings a newer one — from a file the user changed or deleted,
/// which is never touched outside the confirmed restore.
public enum SuppliedFiles {
    public struct Failure: Error, Equatable, Sendable {
        public let url: URL
        public let message: String
        public init(url: URL, message: String) {
            self.url = url
            self.message = message
        }
    }

    /// What an install or a restore did, by file name (with its extension).
    public struct Outcome: Equatable, Sendable {
        /// Written where no file was.
        public var copied: [String] = []
        /// Written over a file that was there.
        public var replaced: [String] = []
        /// Left alone: a file the user changed, or one that was there before the application.
        public var kept: [String] = []
        /// Gone from the folder: the user deleted it, and it is not brought back.
        public var missing: [String] = []
        /// What could not be read or written. Logged, never shown as a blocking error.
        public var failures: [Failure] = []

        public init() {}
    }

    // MARK: Reading the ledger

    /// The hashes the ledger records, by file name. An absent or unreadable ledger records nothing.
    public static func recorded(in ledger: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: ledger),
              let hashes = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return hashes
    }

    /// The SHA-256 of some content, as lower-case hexadecimal.
    public static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Installing

    /// Installs every supplied file of `source` into `folder`, following the ledger in `ledger`.
    ///
    /// - a name that is not in the ledger is never installed here yet: it is copied when no file of
    ///   that name is in the folder, and the user's file is left alone otherwise; either way the
    ///   name is recorded with the supplied content's hash;
    /// - a name in the ledger whose file still holds the recorded content is replaced when the
    ///   supplied content changed;
    /// - a name in the ledger whose file differs from the recorded content was changed by the user:
    ///   it is left alone, and the ledger is not touched;
    /// - a name in the ledger with no file in the folder was deleted by the user: it is not brought
    ///   back.
    @discardableResult
    public static func install(from source: URL, into folder: URL, ledger: URL,
                               fileExtension: String) -> Outcome {
        var outcome = Outcome()
        var hashes = recorded(in: ledger)
        var ledgerChanged = false
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for url in files(in: source, fileExtension: fileExtension) {
            guard let data = try? Data(contentsOf: url) else {
                outcome.failures.append(Failure(url: url, message: L("The supplied file “%@” cannot be read.", url.lastPathComponent)))
                continue
            }
            let name = url.lastPathComponent
            let suppliedHash = hash(of: data)
            let destination = folder.appendingPathComponent(name)
            let present = FileManager.default.fileExists(atPath: destination.path)

            if let installedHash = hashes[name] {
                guard present else {
                    // The user deleted it: it does not come back on its own.
                    outcome.missing.append(name)
                    continue
                }
                guard let currentHash = contentHash(of: destination) else {
                    // Unreadable: what is there is not ours to replace.
                    outcome.kept.append(name)
                    continue
                }
                guard currentHash == installedHash else {
                    // The user changed it: leave it, and keep the ledger as it is.
                    outcome.kept.append(name)
                    continue
                }
                guard suppliedHash != installedHash else {
                    // Untouched, and the supplied content did not change.
                    continue
                }
                do {
                    try write(data, to: destination)
                    hashes[name] = suppliedHash
                    ledgerChanged = true
                    outcome.replaced.append(name)
                } catch {
                    outcome.failures.append(Failure(url: destination, message: L("The supplied file “%@” cannot be installed: %@", name, error.localizedDescription)))
                }
            } else if present {
                // Never installed, and a file is already there: it belongs to the user. The name is
                // recorded anyway, so that a later supplied change cannot take it either.
                hashes[name] = suppliedHash
                ledgerChanged = true
                outcome.kept.append(name)
            } else {
                do {
                    try write(data, to: destination)
                    hashes[name] = suppliedHash
                    ledgerChanged = true
                    outcome.copied.append(name)
                } catch {
                    outcome.failures.append(Failure(url: destination, message: L("The supplied file “%@” cannot be installed: %@", name, error.localizedDescription)))
                }
            }
        }

        if ledgerChanged, let failure = writeLedger(hashes, to: ledger) {
            outcome.failures.append(failure)
        }
        return outcome
    }

    // MARK: Restoring

    /// The supplied files whose copy in the folder differs from the supplied content: what the
    /// restore confirmation counts. A file the user deleted is not listed: it is not changed. An
    /// unreadable file is listed too, since it cannot be shown to be the supplied one and the
    /// restore would write over it.
    public static func changed(from source: URL, in folder: URL, fileExtension: String) -> [String] {
        files(in: source, fileExtension: fileExtension).compactMap { url in
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            guard FileManager.default.fileExists(atPath: destination.path),
                  let supplied = try? Data(contentsOf: url) else { return nil }
            guard let present = contentHash(of: destination) else { return url.lastPathComponent }
            return present == hash(of: supplied) ? nil : url.lastPathComponent
        }
    }

    /// Puts the supplied files back into the folder.
    ///
    /// With `replacingChanged`, every supplied file is written over whatever is in the folder.
    /// Without it, only the missing ones are restored: a file the user changed is kept, which is
    /// what "Keep mine" means. The ledger is updated for every file that once again holds the
    /// supplied content.
    @discardableResult
    public static func restore(from source: URL, into folder: URL, ledger: URL,
                               fileExtension: String, replacingChanged: Bool) -> Outcome {
        var outcome = Outcome()
        var hashes = recorded(in: ledger)
        var ledgerChanged = false
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for url in files(in: source, fileExtension: fileExtension) {
            guard let data = try? Data(contentsOf: url) else {
                outcome.failures.append(Failure(url: url, message: L("The supplied file “%@” cannot be read.", url.lastPathComponent)))
                continue
            }
            let name = url.lastPathComponent
            let suppliedHash = hash(of: data)
            let destination = folder.appendingPathComponent(name)
            let present = FileManager.default.fileExists(atPath: destination.path)

            if present, let currentHash = contentHash(of: destination) {
                if currentHash == suppliedHash {
                    // Already the supplied content: only the ledger may need catching up.
                    if hashes[name] != suppliedHash {
                        hashes[name] = suppliedHash
                        ledgerChanged = true
                    }
                    continue
                }
                guard replacingChanged else {
                    outcome.kept.append(name)
                    continue
                }
            } else if present, !replacingChanged {
                // An unreadable file is the user's too: Keep mine leaves it.
                outcome.kept.append(name)
                continue
            }

            do {
                try write(data, to: destination)
                hashes[name] = suppliedHash
                ledgerChanged = true
                if present { outcome.replaced.append(name) } else { outcome.copied.append(name) }
            } catch {
                outcome.failures.append(Failure(url: destination, message: L("The supplied file “%@” cannot be installed: %@", name, error.localizedDescription)))
            }
        }

        if ledgerChanged, let failure = writeLedger(hashes, to: ledger) {
            outcome.failures.append(failure)
        }
        return outcome
    }

    // MARK: Files

    /// The supplied files of a folder, in the order of their names.
    private static func files(in folder: URL, fileExtension: String) -> [URL] {
        let ending = fileExtension.lowercased()
        return ((try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? [])
            .filter { url in
                guard url.pathExtension.lowercased() == ending,
                      !url.lastPathComponent.hasPrefix(".") else { return false }
                return (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func contentHash(of url: URL) -> String? {
        (try? Data(contentsOf: url)).map { hash(of: $0) }
    }

    /// Writes beside the destination, then moves it into place: a reader never sees half a file.
    private static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private static func writeLedger(_ hashes: [String: String], to url: URL) -> Failure? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try write(try encoder.encode(hashes), to: url)
            return nil
        } catch {
            return Failure(url: url, message: L("The list of supplied files cannot be written: %@", error.localizedDescription))
        }
    }
}
