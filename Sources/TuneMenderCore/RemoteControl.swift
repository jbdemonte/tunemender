import Foundation

/// Only this projection of a library or queue entry crosses the network.
public struct RemoteSong: Encodable, Sendable {
    public let id: UUID
    public let title, artist, album: String
    public init(id: UUID, title: String, artist: String, album: String) {
        self.id = id
        func display(_ value: String) -> String {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.hasPrefix("/"), !text.hasPrefix("~/"), !text.contains("://") else { return "" }
            return String(text.prefix(256))
        }
        self.title = display(title)
        self.artist = display(artist)
        self.album = display(album)
    }

    fileprivate var searchable: String { Self.fold(title + "\n" + artist + "\n" + album) }
    fileprivate static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }
}

public struct RemoteIndex: Sendable {
    public struct Page: Encodable, Sendable {
        public let rows: [RemoteSong]
        public let more: Bool
    }
    private var entries = [(song: RemoteSong, text: String)]()
    private var sources = [UUID: LibraryTrack]()
    public init() {}
    public init(_ tracks: [LibraryTrack]) {
        for track in tracks {
            if Task.isCancelled { return }
            let song = RemoteSong(id: UUID(), title: track.title, artist: track.artist, album: track.album)
            entries.append((song, song.searchable))
            sources[song.id] = track
        }
    }

    public init(queue: [RemoteSong]) {
        entries = queue.map { ($0, $0.searchable) }
    }

    public func search(_ query: String, offset: Int) -> Page {
        let terms = RemoteSong.fold(String(query.prefix(120))).split(whereSeparator: \.isWhitespace).prefix(12)
        var skip = max(0, offset)
        var rows = [RemoteSong]()
        for (song, text) in entries where terms.allSatisfy({ text.contains($0) }) {
            if skip > 0 { skip -= 1; continue }
            if rows.count == 30 { return Page(rows: rows, more: true) }
            rows.append(song)
        }
        return Page(rows: rows, more: false)
    }

    /// Off the main thread. A returning disk may hold another file with the same name.
    public func resolve(_ id: UUID) -> LibraryTrack? {
        guard let item = sources[id], item.path.hasPrefix("/"),
              let info = try? item.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey, .contentModificationDateKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              item.modified == 0 || abs((info.contentModificationDate?.timeIntervalSince1970 ?? 0) - item.modified) < 1,
              item.size == 0 || info.fileSize.map(Int64.init) == item.size else { return nil }
        return item
    }
}

public struct RemotePairing: Sendable {
    public struct Device: Identifiable, Sendable {
        public let id = UUID()
        public let address: String
        public let check: String
        fileprivate let token: String
        public let expires: Date
    }

    public private(set) var code = ""
    public private(set) var invitation = ""
    public private(set) var deadline = Date.distantPast
    public private(set) var pending: Device?
    public private(set) var devices = [Device]()
    private var attempts = 0

    public init() {}
    public mutating func invite(now: Date) {
        pending = nil
        attempts = 0
        code = String(Int.random(in: 10_000_000...99_999_999))
        invitation = UUID().uuidString + UUID().uuidString
        deadline = now.addingTimeInterval(120)
    }

    public mutating func request(_ value: String, token: String, from address: String, now: Date) -> String? {
        guard deadline > now, attempts < 5, devices.count < 8,
              token.utf8.count == 64, token.allSatisfy(\.isHexDigit), !allows(token) else { return nil }
        attempts += 1
        guard value == invitation || value == code else {
            if attempts == 5 {
                deadline = .distantPast
                code = ""
                invitation = ""
            }
            return nil
        }
        deadline = .distantPast
        code = ""
        invitation = ""
        let device = Device(address: address, check: String(Int.random(in: 100_000...999_999)),
                            token: token, expires: now.addingTimeInterval(90))
        pending = device
        return device.check
    }

    public mutating func approve(_ id: UUID, now: Date) {
        guard let device = pending, device.id == id else { return }
        pending = nil
        if now < device.expires { devices.append(device) }
    }

    public func waiting(_ token: String, now: Date) -> Bool {
        guard let pending else { return false }
        return pending.token == token && pending.expires > now
    }

    public func allows(_ token: String) -> Bool { devices.contains { $0.token == token } }
    public mutating func revoke(_ id: UUID) {
        if pending?.id == id { pending = nil }
        devices.removeAll { $0.id == id }
    }

    public static func privateIP(_ text: String) -> Bool {
        let octets = text.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard octets.count == 4, octets.map(String.init).joined(separator: ".") == text else { return false }
        return octets[0] == 10 || octets[0] == 172 && (16...31).contains(octets[1])
            || octets[0] == 192 && octets[1] == 168
    }
}

/// One source of truth for the displayed URL, QR link and allowed HTTP origin.
/// The listener binds to the interface address separately from the browser URL.
public struct RemoteEndpoint: Sendable {
    public let authority: String
    public var origin: String { "http://" + authority }
    public var page: String { origin + "/" }

    public init?(address: String, port: UInt16) {
        guard RemotePairing.privateIP(address), port > 0 else { return nil }
        authority = "\(address):\(port)"
    }
}

/// A single bounded HTTP/1.1 request per connection. No file or URL routing.
public struct RemoteRequest: Sendable {
    public enum Route: Sendable { case page, api }
    public let route: Route
    public let body: Data
    public enum Parse { case incomplete, reject, ready(RemoteRequest) }

    public static func parse(_ bytes: Data, endpoint: RemoteEndpoint) -> Parse {
        guard bytes.count <= 16_384 else { return .reject }
        guard let boundary = bytes.range(of: Data("\r\n\r\n".utf8)) else { return .incomplete }
        guard let head = String(data: bytes[..<boundary.lowerBound], encoding: .ascii) else { return .reject }
        var lines = head.components(separatedBy: "\r\n")
        let method = lines.removeFirst()
        var headers = [String: String]()
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .reject }
            let key = line[..<colon].lowercased()
            guard headers[key] == nil else { return .reject }
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["host"] == endpoint.authority, headers["transfer-encoding"] == nil else { return .reject }
        let body = bytes[boundary.upperBound...]
        if method == "GET / HTTP/1.1", body.isEmpty {
            return .ready(Self(route: .page, body: Data()))
        }
        guard method == "POST /api HTTP/1.1", headers["origin"] == endpoint.origin,
              headers["content-type"] == "application/json",
              let size = headers["content-length"].flatMap(Int.init), (1...4096).contains(size),
              body.count <= size else { return .reject }
        guard body.count == size else { return .incomplete }
        return .ready(Self(route: .api, body: Data(body)))
    }
}
