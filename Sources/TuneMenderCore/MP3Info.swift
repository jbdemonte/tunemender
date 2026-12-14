import Foundation
import CryptoKit
import TagBridge

/// A field shown by File Info, with the same meaning in ID3v1 and ID3v2.
public enum MP3InfoField: String, CaseIterable, Hashable, Identifiable, Sendable {
    case title, artist, album, albumArtist, year, trackNumber, genre, comment

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .title: return L("Title")
        case .artist: return L("Artist")
        case .album: return L("Album")
        case .albumArtist: return L("Album Artist")
        case .year: return L("Year")
        case .trackNumber: return L("Track")
        case .genre: return L("Genre")
        case .comment: return L("Comment")
        }
    }

    /// The key the bridge uses for both versions.
    var bridgeKey: String {
        switch self {
        case .title: return "TITLE"
        case .artist: return "ARTIST"
        case .album: return "ALBUM"
        case .albumArtist: return "ALBUMARTIST"
        case .year: return "YEAR"
        case .trackNumber: return "TRACKNUMBER"
        case .genre: return "GENRE"
        case .comment: return "COMMENT"
        }
    }

    /// ID3v1 has no album artist.
    public var supportedByID3v1: Bool { self != .albumArtist }

    /// The ID3v2 frames that carry the field.
    var id3v2FrameIDs: [String] {
        switch self {
        case .title: return ["TIT2"]
        case .artist: return ["TPE1"]
        case .album: return ["TALB"]
        case .albumArtist: return ["TPE2"]
        case .year: return ["TYER", "TDRC"]
        case .trackNumber: return ["TRCK"]
        case .genre: return ["TCON"]
        case .comment: return ["COMM"]
        }
    }

    /// The fixed width of the ID3v1 text, when it has one.
    var id3v1Limit: Int? {
        switch self {
        case .title, .artist, .album: return 30
        case .year: return 4
        default: return nil
        }
    }
}

public enum MP3InfoVersion: String, CaseIterable, Sendable {
    case id3v1, id3v2

    public var label: String { self == .id3v1 ? "ID3v1" : "ID3v2" }
    public var fields: [MP3InfoField] {
        MP3InfoField.allCases.filter { self != .id3v1 || $0.supportedByID3v1 }
    }
}

/// One frame of an ID3v2 tag, including frames File Info does not interpret.
public struct MP3InfoFrame: Identifiable, Equatable, Sendable {
    public let index: Int
    public let frameID: String
    public let text: String
    let digest: String
    public var id: Int { index }
}

public struct MP3InfoPicture: Equatable, Sendable {
    public let hash: String
    public let mime: String
    public let type: String
    public let byteCount: Int
    public let width: Int
    public let height: Int
    public let data: Data

    public var isFrontCover: Bool { type.isEmpty || type == "Front Cover" }
}

/// What identifies the bytes File Info read, checked again before anything is written.
public struct MP3InfoIdentity: Equatable, Sendable {
    public let size: Int64
    public let modified: Date?
    public let device: Int64
    public let inode: UInt64
    public let sampleDigest: String

    public static func capture(of url: URL) throws -> MP3InfoIdentity {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw MP3InfoError.unreadable }
        let size = Int64(info.st_size)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return MP3InfoIdentity(size: size, modified: modified, device: Int64(info.st_dev), inode: UInt64(info.st_ino),
                               sampleDigest: try sampleDigest(of: url, size: UInt64(max(0, size))))
    }

    /// A tag edit and its undo must detect changes in the middle of the file too.
    static func sampleDigest(of url: URL, size: UInt64) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let count = withUnsafeBytes(of: size.bigEndian) { Data($0) }
        hasher.update(data: count)
        var read: UInt64 = 0
        while read < size {
            guard let bytes = try handle.read(upToCount: 1 << 20), !bytes.isEmpty else { throw MP3InfoError.unreadable }
            read += UInt64(bytes.count)
            hasher.update(data: bytes)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public struct MP3InfoSnapshot: Sendable {
    public let track: Track
    public let isMP3: Bool
    public let isLocal: Bool
    public let isLink: Bool
    public let fileSize: Int64
    public let modified: Date?
    public let lengthMilliseconds: Int
    public let sampleRate: Int
    public let bitrate: Int
    public let id3v2Version: Int
    public let id3v1Present: Bool
    public let id3v2Present: Bool
    public let id3v1: [MP3InfoField: String]
    public let id3v2: [MP3InfoField: String]
    public let frames: [MP3InfoFrame]
    public let pictures: [MP3InfoPicture]
    public let identity: MP3InfoIdentity
    public let audioDigest: String

    public var url: URL { track.url }

    public func value(_ field: MP3InfoField, in version: MP3InfoVersion) -> String {
        (version == .id3v1 ? id3v1[field] : id3v2[field]) ?? ""
    }

    /// Why the original may not be edited now, or nil.
    public func editBlock(isPlaying: Bool) -> MP3InfoError? {
        if !isMP3 { return .notMP3 }
        if track.cue != nil { return .cueSegment }
        if track.playOnly { return .notMP3 }
        if !isLocal { return .remote }
        if isLink { return .link }
        if isPlaying { return .playing }
        if !FileManager.default.isWritableFile(atPath: url.path)
            || !FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path) {
            return .notWritable
        }
        return nil
    }

    /// The merged values the existing backup journal records.
    var journalTags: [String: String] {
        var tags = id3v1
        for (field, value) in id3v2 { tags[field] = value }
        var result: [String: String] = [:]
        for (field, value) in tags where !value.isEmpty { result[field.bridgeKey] = value }
        return result
    }
}

public struct MP3InfoDifference: Equatable, Sendable, Identifiable {
    public let version: MP3InfoVersion
    public let field: MP3InfoField
    public let old: String
    public let new: String
    public var id: String { version.rawValue + "." + field.rawValue }

    public var line: String {
        L("%1$@ %2$@: %3$@ → %4$@", version.label, field.label,
          old.isEmpty ? L("empty") : old, new.isEmpty ? L("empty") : new)
    }
}

public struct MP3InfoEdit: Equatable, Sendable {
    public var id3v1: [MP3InfoField: String]
    public var id3v2: [MP3InfoField: String]

    public init(id3v1: [MP3InfoField: String] = [:], id3v2: [MP3InfoField: String] = [:]) {
        self.id3v1 = id3v1.filter { $0.key.supportedByID3v1 }
        self.id3v2 = id3v2
    }

    public var isEmpty: Bool { id3v1.isEmpty && id3v2.isEmpty }
}

public struct MP3InfoWriteOptions: @unchecked Sendable {
    public var isPlaying: Bool
    public var backupRoot: URL
    public var forceV23: Bool
    public var shouldContinue: () -> Bool

    public init(isPlaying: Bool = false, backupRoot: URL = BackupSession.defaultRoot,
                forceV23: Bool = false, shouldContinue: @escaping () -> Bool = { true }) {
        self.isPlaying = isPlaying
        self.backupRoot = backupRoot
        self.forceV23 = forceV23
        self.shouldContinue = shouldContinue
    }
}

public struct MP3InfoReceipt: Sendable {
    public let before: MP3InfoSnapshot
    public let after: MP3InfoSnapshot
    /// The full copy kept before an original was written; nil for a copy.
    public let backup: URL?
    public let differences: [MP3InfoDifference]
    public let warnings: [String]

    public var url: URL { after.url }
    public var isCopy: Bool { backup == nil }
}

public enum MP3InfoError: String, Error, LocalizedError, Equatable, Sendable {
    case unreadable, notMP3, changed, notWritable, playing, cueSegment, remote, link
    case noChanges, cancelled, backupFailed, writeFailed, verifyFailed, destination, copyFailed

    public var errorDescription: String? {
        switch self {
        case .unreadable: return L("The file cannot be read.")
        case .notMP3: return L("File Info changes tags only in local MP3 files.")
        case .changed: return L("The file changed since it was read. Nothing was written.")
        case .notWritable: return L("The file or its folder cannot be written.")
        case .playing: return L("The player is using this file. Stop it before editing the original.")
        case .cueSegment: return L("This track is a segment of a CUE sheet: its file is never written.")
        case .remote: return L("This file is on a remote source: it is never written.")
        case .link: return L("This file is reached through a link: it is never written.")
        case .noChanges: return L("Nothing was changed.")
        case .cancelled: return L("Cancelled: nothing was written.")
        case .backupFailed: return L("The backup could not be made: nothing was written.")
        case .writeFailed: return L("The file could not be written: nothing was changed.")
        case .verifyFailed: return L("The written file did not match: the original was left as it was.")
        case .destination: return L("Choose another place for the copy.")
        case .copyFailed: return L("The copy could not be written.")
        }
    }
}

/// The bridge handle used by File Info. Kept apart from `TagFile` so that reading and writing
/// ID3v1 and ID3v2 independently cannot change what the rest of the app does.
final class MP3InfoTagFile {
    private var handle: OpaquePointer?

    init?(url: URL, readOnly: Bool) {
        if !readOnly {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        }
        guard let opened = sd_open(url.path, readOnly ? 1 : 0) else { return nil }
        handle = opened
    }

    deinit { close() }

    func close() {
        if let handle { sd_close(handle) }
        handle = nil
    }

    private func text(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        defer { sd_free(pointer) }
        return String(cString: pointer)
    }

    var lengthMilliseconds: Int { Int(sd_length_ms(handle)) }
    var sampleRate: Int { Int(sd_sample_rate(handle)) }
    var bitrate: Int { Int(sd_bitrate(handle)) }
    var id3v2Version: Int { Int(sd_id3v2_version(handle)) }

    var id3v1Present: Bool { Int(sd_id3v1_present(handle)) != 0 }
    var id3v2Present: Bool { Int(sd_id3v2_present(handle)) != 0 }

    func id3v1Field(_ field: MP3InfoField) -> String {
        guard field.supportedByID3v1 else { return "" }
        return text(sd_id3v1_field_get(handle, field.bridgeKey))
    }

    func setID3v1Field(_ field: MP3InfoField, _ value: String) {
        guard field.supportedByID3v1 else { return }
        sd_id3v1_field_set(handle, field.bridgeKey, value)
    }

    func id3v2Field(_ field: MP3InfoField) -> String {
        text(sd_id3v2_field_get(handle, field.bridgeKey))
    }

    func setID3v2Field(_ field: MP3InfoField, _ value: String) {
        sd_id3v2_field_set(handle, field.bridgeKey, value)
    }

    func frames() -> [MP3InfoFrame] {
        let count = Int(sd_id3v2_frame_count(handle))
        var result: [MP3InfoFrame] = []
        for index in 0..<count {
            let frameID = text(sd_id3v2_frame_id(handle, Int32(index)))
            let body = text(sd_id3v2_frame_text(handle, Int32(index)))
            var size: Int32 = 0
            guard let bytes = sd_id3v2_frame_bytes(handle, Int32(index), &size) else { continue }
            let digest = ImageInspector.sha256(Data(bytes: bytes, count: Int(size)))
            sd_free(bytes)
            result.append(MP3InfoFrame(index: index, frameID: frameID, text: body, digest: digest))
        }
        return result
    }

    func pictures() -> [MP3InfoPicture] {
        let count = Int(sd_picture_count(handle))
        var result: [MP3InfoPicture] = []
        for index in 0..<count {
            var data: UnsafeMutablePointer<UInt8>?
            var size: Int32 = 0
            var mime: UnsafeMutablePointer<CChar>?
            var type: UnsafeMutablePointer<CChar>?
            guard sd_picture_get(handle, Int32(index), &data, &size, &mime, &type) != 0,
                  let data, let mime, let type else { continue }
            let bytes = Data(bytes: data, count: Int(size))
            let mimeText = String(cString: mime)
            let typeText = String(cString: type)
            sd_free(data); sd_free(mime); sd_free(type)
            let info = ImageInspector.inspect(bytes)
            result.append(MP3InfoPicture(hash: ImageInspector.sha256(bytes), mime: mimeText,
                                         type: typeText, byteCount: bytes.count,
                                         width: info.width, height: info.height, data: bytes))
        }
        return result
    }

    func saveID3v1() -> Bool { Int(sd_save_id3v1(handle)) != 0 }
    func saveID3v2(forceV23: Bool) -> Bool { Int(sd_save_id3v2(handle, forceV23 ? 1 : 0)) != 0 }
}

extension MP3Info {
    /// Reads one file without writing. Both ID3 versions are read on their own: an ID3v1
    /// field never shows the ID3v2 value of the same name, and the other way round.
    public static func read(_ track: Track) throws -> MP3InfoSnapshot {
        let url = track.url
        guard url.isFileURL else { throw MP3InfoError.remote }
        var linkInfo = stat()
        let exists = lstat(url.path, &linkInfo) == 0
        var target = stat()
        let readable = exists && (stat(url.path, &target) == 0) && (target.st_mode & S_IFMT) == S_IFREG
        guard readable else { throw MP3InfoError.unreadable }
        let isLink = linkInfo.st_mode & S_IFMT == S_IFLNK || !MP3Info.directParent(url)
        guard let file = MP3InfoTagFile(url: url, readOnly: true) else { throw MP3InfoError.unreadable }
        defer { file.close() }
        let before = try MP3InfoIdentity.capture(of: url)
        let isMP3 = track.kind == .mp3 && url.pathExtension.lowercased() == "mp3"
        var v1: [MP3InfoField: String] = [:]
        var v2: [MP3InfoField: String] = [:]
        for field in MP3InfoField.allCases {
            v1[field] = file.id3v1Field(field)
            v2[field] = file.id3v2Field(field)
        }
        let pictures = file.pictures()
        let frames = isMP3 ? file.frames() : []
        let v1Present = isMP3 && file.id3v1Present
        let v2Present = isMP3 && file.id3v2Present
        let digest = try audioDigest(of: url)
        let after = try MP3InfoIdentity.capture(of: url)
        guard before == after else { throw MP3InfoError.changed }
        return MP3InfoSnapshot(track: track, isMP3: isMP3,
                               isLocal: (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal ?? false,
                               isLink: isLink, fileSize: Int64(target.st_size),
                               modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                               lengthMilliseconds: file.lengthMilliseconds, sampleRate: file.sampleRate,
                               bitrate: file.bitrate, id3v2Version: isMP3 ? file.id3v2Version : 0,
                               id3v1Present: v1Present, id3v2Present: v2Present,
                               id3v1: v1, id3v2: v2, frames: frames, pictures: pictures,
                               identity: after, audioDigest: digest)
    }
}

private extension FileHandle {
    func read(fromOffset offset: UInt64, upToCount count: Int) throws -> Data? {
        try seek(toOffset: offset)
        return try read(upToCount: count)
    }
}

public enum MP3Info {
    // MARK: Preview

    /// The fields an edit would change, in the order the window shows them.
    public static func differences(of edit: MP3InfoEdit, in snapshot: MP3InfoSnapshot) -> [MP3InfoDifference] {
        var result: [MP3InfoDifference] = []
        for version in MP3InfoVersion.allCases {
            let changes = version == .id3v1 ? edit.id3v1 : edit.id3v2
            for field in version.fields {
                guard let value = changes[field], value != snapshot.value(field, in: version) else { continue }
                result.append(MP3InfoDifference(version: version, field: field,
                                                old: snapshot.value(field, in: version), new: value))
            }
        }
        return result
    }

    /// What the fixed ID3v1 widths and its Latin-1 encoding would lose.
    public static func warnings(for edit: MP3InfoEdit, in snapshot: MP3InfoSnapshot) -> [String] {
        let effectiveTrack = edit.id3v1[.trackNumber] ?? snapshot.id3v1[.trackNumber] ?? ""
        let trackNonEmpty = ID3v1Fit.number(effectiveTrack).map { (1...255).contains($0) } ?? false
        var result: [String] = []
        func add(_ text: String) { if !result.contains(text) { result.append(text) } }

        for field in MP3InfoField.allCases where field.supportedByID3v1 {
            guard let value = edit.id3v1[field], value != snapshot.id3v1[field] else { continue }
            if field == .genre {
                if !value.isEmpty, Int(sd_id3v1_genre_index(value)) >= 255 {
                    add(L("ID3v1 has a fixed list of genres: “%@” has no number and will not be kept.", value))
                }
                continue
            }
            if field == .trackNumber {
                if !value.isEmpty, !(ID3v1Fit.number(value).map { (1...255).contains($0) } ?? false) {
                    add(L("ID3v1 keeps a track number from 1 to 255: “%@” will not be kept.", value))
                }
                continue
            }
            if field == .year {
                if !value.isEmpty, !(ID3v1Fit.number(value).map { (1...9999).contains($0) } ?? false) {
                    add(L("ID3v1 keeps a year of four digits: “%@” will not be kept.", value))
                }
                continue
            }
            if !ID3v1Fit.isLatin1(value) {
                add(L("ID3v1 stores text in Latin-1: characters outside it will be replaced."))
            }
            if let limit = ID3v1Fit.limit(field, trackNonEmpty: trackNonEmpty),
               ID3v1Fit.latin1(value).count > limit {
                add(L("ID3v1 keeps at most %1$@ characters in %2$@: the rest will be cut.",
                      "\(limit)", field.label))
            }
        }
        return result
    }

    private static func directParent(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        return folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().standardizedFileURL.path
    }

    // MARK: Writing

    /// Writes the changes to the original through a backup and a staged copy on the same volume.
    public static func writeOriginal(_ edit: MP3InfoEdit, snapshot: MP3InfoSnapshot,
                                     options: MP3InfoWriteOptions = MP3InfoWriteOptions()) throws -> MP3InfoReceipt {
        if let blocked = snapshot.editBlock(isPlaying: options.isPlaying) { throw blocked }
        guard !edit.isEmpty else { throw MP3InfoError.noChanges }
        guard snapshot.identity == (try MP3InfoIdentity.capture(of: snapshot.url)) else { throw MP3InfoError.changed }
        guard options.shouldContinue() else { throw MP3InfoError.cancelled }

        let session: BackupSession
        do { session = try BackupSession(root: options.backupRoot) } catch { throw MP3InfoError.backupFailed }
        let backup = session.directory.appendingPathComponent("original-" + FATName.sanitize(snapshot.url.lastPathComponent))
        do {
            try FileManager.default.copyItem(at: snapshot.url, to: backup)
            guard try MP3InfoIdentity.capture(of: backup).sampleDigest == snapshot.identity.sampleDigest else {
                throw MP3InfoError.backupFailed
            }
            try session.record(file: snapshot.url, action: "file-info", oldTags: snapshot.journalTags,
                               oldPictureHashes: snapshot.pictures.map(\.hash))
        } catch { throw MP3InfoError.backupFailed }
        guard options.shouldContinue() else { throw MP3InfoError.cancelled }

        let folder = snapshot.url.deletingLastPathComponent()
        let staged = folder.appendingPathComponent(Cleaner.stagingPrefix + "\(UUID().uuidString.prefix(8)).\(snapshot.url.pathExtension)")
        var copy = Cleaner.HiddenCopy(staged)
        do {
            try FileManager.default.copyItem(at: snapshot.url, to: staged)
            copy.made()
            guard copy.isStill else { throw MP3InfoError.writeFailed }
            try apply(edit, to: staged, options: options)
            try verify(staged, edit: edit, snapshot: snapshot, options: options)
            guard snapshot.identity == (try MP3InfoIdentity.capture(of: snapshot.url)) else { throw MP3InfoError.changed }
            guard options.shouldContinue() else { throw MP3InfoError.cancelled }
            guard copy.isStill else { throw MP3InfoError.writeFailed }
            var info = stat()
            guard directParent(snapshot.url), lstat(snapshot.url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw MP3InfoError.link }
            do { _ = try FileManager.default.replaceItemAt(snapshot.url, withItemAt: staged) }
            catch { throw MP3InfoError.writeFailed }
        } catch {
            copy.takeAway(true)
            throw error
        }
        guard let after = try? read(snapshot.track) else { throw MP3InfoError.verifyFailed }
        return MP3InfoReceipt(before: snapshot, after: after, backup: backup,
                              differences: differences(of: edit, in: snapshot),
                              warnings: warnings(for: edit, in: snapshot))
    }

    /// Writes the changes to another file. The original is only read.
    public static func saveCopy(_ edit: MP3InfoEdit, snapshot: MP3InfoSnapshot, to destination: URL,
                                options: MP3InfoWriteOptions = MP3InfoWriteOptions()) throws -> MP3InfoReceipt {
        guard !edit.isEmpty else { throw MP3InfoError.noChanges }
        guard snapshot.isMP3 else { throw MP3InfoError.notMP3 }
        let source = snapshot.url
        guard destination.resolvingSymlinksInPath().path.lowercased() != source.resolvingSymlinksInPath().path.lowercased() else {
            throw MP3InfoError.destination
        }
        guard snapshot.identity == (try MP3InfoIdentity.capture(of: source)) else { throw MP3InfoError.changed }
        let folder = destination.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isWritableFile(atPath: folder.path) else { throw MP3InfoError.notWritable }
        guard destination.isFileURL, destination.pathExtension.lowercased() == "mp3",
              directParent(destination), (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true,
              !FileManager.default.fileExists(atPath: destination.path) else { throw MP3InfoError.destination }
        guard options.shouldContinue() else { throw MP3InfoError.cancelled }

        let staged = folder.appendingPathComponent(Cleaner.stagingPrefix + "\(UUID().uuidString.prefix(8)).\(destination.pathExtension)")
        var copy = Cleaner.HiddenCopy(staged)
        do {
            try FileManager.default.copyItem(at: source, to: staged)
            copy.made()
            guard copy.isStill else { throw MP3InfoError.copyFailed }
            try apply(edit, to: staged, options: options)
            try verify(staged, edit: edit, snapshot: snapshot, options: options)
            guard options.shouldContinue() else { throw MP3InfoError.cancelled }
            guard copy.isStill else { throw MP3InfoError.copyFailed }
            do {
                guard directParent(destination) else { throw MP3InfoError.link }
                try FileManager.default.moveItem(at: staged, to: destination)
            } catch { throw MP3InfoError.copyFailed }
        } catch {
            copy.takeAway(true)
            throw error
        }
        let copied = track(at: destination, like: snapshot.track,
                           size: Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0))
        guard let after = try? read(copied) else { throw MP3InfoError.verifyFailed }
        return MP3InfoReceipt(before: snapshot, after: after, backup: nil,
                              differences: differences(of: edit, in: snapshot),
                              warnings: warnings(for: edit, in: snapshot))
    }

    /// Puts the bytes kept before a write back, once the file is still the one that write left.
    public static func undo(_ receipt: MP3InfoReceipt, isPlaying: Bool = false,
                            shouldContinue: () -> Bool = { true }) throws -> MP3InfoSnapshot {
        guard let backup = receipt.backup else { throw MP3InfoError.noChanges }
        if let blocked = receipt.before.editBlock(isPlaying: isPlaying) { throw blocked }
        guard (try? MP3InfoIdentity.capture(of: receipt.url)) == receipt.after.identity else {
            throw MP3InfoError.changed
        }
        guard (try? MP3InfoIdentity.capture(of: backup))?.sampleDigest == receipt.before.identity.sampleDigest else {
            throw MP3InfoError.backupFailed
        }
        guard let kept = MP3InfoTagFile(url: backup, readOnly: true) else { throw MP3InfoError.backupFailed }
        let keptPictures = kept.pictures().map(\.hash)
        kept.close()
        guard (try? audioDigest(of: backup)) == receipt.before.audioDigest,
              keptPictures == receipt.before.pictures.map(\.hash) else { throw MP3InfoError.backupFailed }
        guard shouldContinue() else { throw MP3InfoError.cancelled }

        let folder = receipt.url.deletingLastPathComponent()
        let staged = folder.appendingPathComponent(Cleaner.stagingPrefix + "\(UUID().uuidString.prefix(8)).\(receipt.url.pathExtension)")
        var copy = Cleaner.HiddenCopy(staged)
        do {
            try FileManager.default.copyItem(at: backup, to: staged)
            copy.made()
            guard copy.isStill else { throw MP3InfoError.writeFailed }
            try verify(staged, edit: MP3InfoEdit(), snapshot: receipt.before, options: MP3InfoWriteOptions())
            guard (try? MP3InfoIdentity.capture(of: receipt.url)) == receipt.after.identity else {
                throw MP3InfoError.changed
            }
            guard shouldContinue() else { throw MP3InfoError.cancelled }
            guard copy.isStill else { throw MP3InfoError.writeFailed }
            var info = stat()
            guard directParent(receipt.url), lstat(receipt.url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw MP3InfoError.link }
            do { _ = try FileManager.default.replaceItemAt(receipt.url, withItemAt: staged) }
            catch { throw MP3InfoError.writeFailed }
        } catch {
            copy.takeAway(true)
            throw error
        }
        guard let restored = try? read(receipt.before.track) else { throw MP3InfoError.verifyFailed }
        return restored
    }

    // MARK: Audio

    /// A digest of the audio stream alone: the ID3v2 tag at the head and the ID3v1 tag at the
    /// tail are left out, so a tag write must leave it exactly as it was.
    public static func audioDigest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var start: UInt64 = 0
        if let head = try handle.read(fromOffset: 0, upToCount: 10), head.count == 10,
           Array(head.prefix(3)) == [0x49, 0x44, 0x33] {
            let bytes = [UInt8](head)
            var tagSize: UInt64 = 0
            for index in 6...9 { tagSize = tagSize << 7 | UInt64(bytes[index] & 0x7F) }
            let footer: UInt64 = bytes[5] & 0x10 == 0 ? 0 : 10
            let end = 10 + tagSize + footer
            if end <= size { start = end }
        }
        var end = size
        if size >= 128, let tail = try handle.read(fromOffset: size - 128, upToCount: 128),
           Array(tail.prefix(3)) == [0x54, 0x41, 0x47] { end -= 128 }
        var hasher = SHA256()
        var offset = start
        while offset < end {
            let count = Int(min(UInt64(1 << 20), end - offset))
            guard let chunk = try handle.read(fromOffset: offset, upToCount: count), !chunk.isEmpty else { throw MP3InfoError.unreadable }
            hasher.update(data: chunk)
            offset += UInt64(chunk.count)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: internals

    private static func apply(_ edit: MP3InfoEdit, to url: URL, options: MP3InfoWriteOptions) throws {
        guard let file = MP3InfoTagFile(url: url, readOnly: false) else { throw MP3InfoError.writeFailed }
        defer { file.close() }
        if !edit.id3v1.isEmpty {
            for field in MP3InfoField.allCases where field.supportedByID3v1 {
                if let value = edit.id3v1[field] { file.setID3v1Field(field, value) }
            }
            guard file.saveID3v1() else { throw MP3InfoError.writeFailed }
        }
        if !edit.id3v2.isEmpty {
            for field in MP3InfoField.allCases {
                if let value = edit.id3v2[field] { file.setID3v2Field(field, value) }
            }
            guard file.saveID3v2(forceV23: options.forceV23) else { throw MP3InfoError.writeFailed }
        }
    }

    private static func verify(_ url: URL, edit: MP3InfoEdit, snapshot: MP3InfoSnapshot,
                               options: MP3InfoWriteOptions) throws {
        guard let file = MP3InfoTagFile(url: url, readOnly: true) else { throw MP3InfoError.verifyFailed }
        defer { file.close() }
        let expectV1 = snapshot.id3v1Present || !edit.id3v1.isEmpty
        let expectV2 = snapshot.id3v2Present || !edit.id3v2.isEmpty
        guard file.id3v1Present == expectV1, file.id3v2Present == expectV2 else { throw MP3InfoError.verifyFailed }
        if expectV2 {
            let expected: Int
            if edit.id3v2.isEmpty { expected = snapshot.id3v2Version }
            else { expected = (snapshot.id3v2Version == 4 && !options.forceV23) ? 4 : 3 }
            guard file.id3v2Version == expected else { throw MP3InfoError.verifyFailed }
        }

        let effectiveTrack = edit.id3v1[.trackNumber] ?? snapshot.id3v1[.trackNumber] ?? ""
        let trackNonEmpty = ID3v1Fit.number(effectiveTrack).map { (1...255).contains($0) } ?? false
        for field in MP3InfoField.allCases where field.supportedByID3v1 {
            let actual = file.id3v1Field(field)
            if let edited = edit.id3v1[field] {
                guard ID3v1Fit.matches(actual, edited, field: field, trackNonEmpty: trackNonEmpty) else {
                    throw MP3InfoError.verifyFailed
                }
            } else if actual != snapshot.id3v1[field] {
                throw MP3InfoError.verifyFailed
            }
        }
        for field in MP3InfoField.allCases {
            let actual = file.id3v2Field(field)
            if let edited = edit.id3v2[field] {
                guard actual == edited else { throw MP3InfoError.verifyFailed }
            } else {
                guard actual == snapshot.id3v2[field] else { throw MP3InfoError.verifyFailed }
            }
        }
        if snapshot.id3v2Present {
            let editedIDs = Set(edit.id3v2.keys.flatMap(\.id3v2FrameIDs))
            let frames = { (list: [MP3InfoFrame]) in
                list.filter { !editedIDs.contains($0.frameID) }.map(\.digest).sorted()
            }
            guard frames(snapshot.frames) == frames(file.frames()) else { throw MP3InfoError.verifyFailed }
        }
        guard file.pictures().map(\.hash) == snapshot.pictures.map(\.hash) else { throw MP3InfoError.verifyFailed }
        guard file.sampleRate == snapshot.sampleRate, file.lengthMilliseconds == snapshot.lengthMilliseconds else {
            throw MP3InfoError.verifyFailed
        }
        guard (try? audioDigest(of: url)) == snapshot.audioDigest else { throw MP3InfoError.verifyFailed }
    }

    private static func track(at url: URL, like original: Track, size: Int64) -> Track {
        var track = Track(url: url, kind: original.kind, title: original.title, artist: original.artist,
                          album: original.album, albumArtist: original.albumArtist,
                          trackNumber: original.trackNumber, year: original.year,
                          sampleRate: original.sampleRate, lengthMilliseconds: original.lengthMilliseconds,
                          fileSize: size, flacHasID3v2: original.flacHasID3v2, pictures: original.pictures)
        track.bitrate = original.bitrate
        track.discNumber = original.discNumber
        track.playOnly = original.playOnly
        return track
    }
}

enum ID3v1Fit {
    static func latin1(_ value: String) -> String {
        String(value.map { character -> Character in
            let scalars = character.unicodeScalars
            if scalars.count == 1, let scalar = scalars.first, scalar.value <= 0xFF { return character }
            return "?"
        })
    }

    static func isLatin1(_ value: String) -> Bool {
        value.unicodeScalars.allSatisfy { $0.value <= 0xFF }
    }

    static func limit(_ field: MP3InfoField, trackNonEmpty: Bool) -> Int? {
        if field == .comment { return trackNonEmpty ? 28 : 30 }
        return field.id3v1Limit
    }

    static func value(_ raw: String, field: MP3InfoField, trackNonEmpty: Bool) -> String {
        let latin = latin1(raw)
        guard let limit = limit(field, trackNonEmpty: trackNonEmpty) else { return latin }
        return String(latin.prefix(limit))
    }

    /// The leading number of "3", "3/12" or " 3 ".
    static func number(_ raw: String) -> Int? {
        guard let first = raw.split(separator: "/", maxSplits: 1).first else { return nil }
        return Int(String(first).trimmingCharacters(in: .whitespaces))
    }

    static func matches(_ actual: String, _ edited: String, field: MP3InfoField, trackNonEmpty: Bool) -> Bool {
        switch field {
        case .year:
            guard let wanted = number(edited), (1...9999).contains(wanted) else { return true }
            return actual == String(wanted)
        case .trackNumber:
            guard let wanted = number(edited), (1...255).contains(wanted) else { return true }
            return actual == String(wanted)
        case .genre:
            if edited.isEmpty { return actual.isEmpty }
            if Int(sd_id3v1_genre_index(edited)) >= 255 { return true }
            return Int(sd_id3v1_genre_index(actual)) == Int(sd_id3v1_genre_index(edited))
        case .albumArtist:
            return true
        default:
            // The bridge may replace what Latin-1 cannot hold: the warning said so, and the
            // original value is not a promise the file can keep.
            guard isLatin1(edited) else { return true }
            return actual == value(edited, field: field, trackNonEmpty: trackNonEmpty)
        }
    }
}
