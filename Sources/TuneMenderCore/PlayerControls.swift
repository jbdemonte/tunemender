import Foundation

public enum TransportAction: String, Codable, CaseIterable, Sendable {
    case play, toggle, stop, previous, next, louder, quieter, mute
}

public struct GlobalKey: Codable, Hashable, Sendable {
    public let code: UInt32
    public let shifted: Bool
    public init(_ code: UInt32, shifted: Bool = false) { self.code = code; self.shifted = shifted }

    // Only physical letters, numbers, space and arrows. Control and Option
    // are always required. Command shortcuts remain local to the front app.
    public static let allowed: [UInt32] = Array(UInt32(0)...9) + Array(UInt32(11)...29) + [31,32,34,35,37,38,40,45,46,49,123,124,125,126]
    public static let defaults: [(TransportAction, GlobalKey)] = [
        (.play, .init(7)), (.toggle, .init(8)), (.toggle, .init(49)), (.stop, .init(9)),
        (.previous, .init(6)), (.previous, .init(123)), (.next, .init(11)), (.next, .init(124)),
        (.louder, .init(126)), (.quieter, .init(125)), (.mute, .init(46))
    ]
    public static func accepts(_ value: GlobalKey?, at slot: Int, in keys: [GlobalKey?]) -> Bool {
        guard keys.indices.contains(slot) else { return false }
        guard let value else { return true }
        return allowed.contains(value.code) && !keys.indices.contains { $0 != slot && keys[$0] == value }
    }
}

public struct MusicBookmark: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public private(set) var item: Session.Entry?
    public private(set) var link: URL?

    public init(_ track: Track) {
        item = Session.Entry(track)
        name = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
    }

    public init?(link text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              Self.accepts(url) else { return nil }
        name = url.absoluteString
        link = url
    }

    public static func accepts(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") &&
            !(url.host ?? "").isEmpty && url.user == nil && url.password == nil
    }

    public var key: String { item?.track.trackKey ?? link?.absoluteString ?? "" }

    public mutating func relink(to file: URL) -> Bool {
        guard let item, file.isFileURL,
              item.url.pathExtension.lowercased() == file.pathExtension.lowercased() else { return false }
        self.item?.path = file.path
        return true
    }

    public static func save(_ items: [Self], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file, options: .atomic)
    }

    public static func load(from file: URL) throws -> [Self] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([Self].self, from: Data(contentsOf: file)).filter {
            if let link = $0.link { return $0.item == nil && accepts(link) }
            return $0.item != nil
        }
    }
}
