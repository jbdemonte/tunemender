import Foundation
import CryptoKit

/// The stable part of a ContentDirectory object. Never persist an endpoint,
/// access token, resource URL or server-issued query string in a queue.
public struct ServerItem: Codable, Hashable, Sendable {
    public let udn: String
    public let objectID: String

    public init(udn: String, objectID: String) {
        self.udn = udn.lowercased()
        self.objectID = objectID
    }

    public var identity: URL {
        let hash = SHA256.hash(data: Data((udn + "\0" + objectID).utf8))
        return URL(string: "tunemender-server://item/" + hash.map { String(format: "%02x", $0) }.joined())!
    }
}

public struct ServerObject: Identifiable, Sendable {
    public let id: ServerItem
    public let container: Bool
    public let title, artist, album: String
    public let duration: Double
    public let artwork: URL?
    public let resource: URL?
    public let mediaType: String

    public var track: Track? {
        guard !container, resource != nil else { return nil }
        return Track(url: id.identity, kind: .other, title: title, artist: artist, album: album,
                     albumArtist: "", trackNumber: "", year: "", sampleRate: 0,
                     lengthMilliseconds: Int(duration * 1000), bitrate: 0, fileSize: 0,
                     flacHasID3v2: false, pictures: [], playOnly: true, serverItem: id)
    }
}

/// A description URL must belong to the private IPv4 sender. Absolute
/// control, resource and art URLs must stay on that exact numeric host.
public struct ServerLocation: Hashable, Sendable {
    public let url: URL
    public let udn: String
    public let expires: Date

    static func local(_ host: String) -> Bool {
        let fields = host.components(separatedBy: ".")
        let bytes = fields.compactMap(UInt8.init)
        guard bytes.count == 4, bytes.map(String.init) == fields, bytes[3] != 255 else { return false }
        return bytes[0] == 10 || bytes[0] == 172 && (16...31).contains(bytes[1])
            || bytes[0] == 192 && bytes[1] == 168 || bytes[0] == 169 && bytes[1] == 254
    }

    static func accepts(_ url: URL, host: String) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return ["http", "https"].contains(parts.scheme?.lowercased()) && parts.host == host && local(host)
            && parts.user == nil && parts.password == nil && parts.fragment == nil
            && (1...65535).contains(parts.port ?? 80) && url.absoluteString.utf8.count <= 4096
    }

    func resolve(_ path: String, base: URL? = nil) -> URL? {
        guard !path.isEmpty, let target = URL(string: path, relativeTo: base ?? url)?.absoluteURL,
              let host = url.host, Self.accepts(target, host: host) else { return nil }
        return target
    }

    static func parse(_ response: String, sender: String, at now: Date) -> ServerLocation? {
        guard response.utf8.count <= 8192, local(sender) else { return nil }
        let lines = response.components(separatedBy: "\r\n")
        guard lines.first?.hasPrefix("HTTP/1.1 200 ") == true else { return nil }
        var headers = [String: String]()
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let key = parts[0].lowercased()
            guard headers[key] == nil else { return nil }
            headers[key] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        guard headers["st"]?.lowercased().hasPrefix("urn:schemas-upnp-org:device:mediaserver:") == true,
              let name = headers["usn"]?.components(separatedBy: "::").first?.lowercased(),
              name.hasPrefix("uuid:"), (6...256).contains(name.count),
              let path = headers["location"], let url = URL(string: path), accepts(url, host: sender)
        else { return nil }
        let cache = headers["cache-control"]?.lowercased().filter { !$0.isWhitespace } ?? ""
        let age = cache.components(separatedBy: "max-age=").dropFirst().first.flatMap { Int($0.prefix(while: \.isNumber)) }
        return ServerLocation(url: url, udn: name, expires: now.addingTimeInterval(Double(min(max(age ?? 180, 1), 1800))))
    }
}

/// Parse UPnP's SOAP envelope and nested DIDL separately. Both parsers have
/// fixed byte, depth and element budgets and reject DTDs and external entities.
private final class ServerXML: NSObject, XMLParserDelegate {
    final class Element {
        let name: String
        let attrs: [String: String]
        var children = [Element]()
        var text = ""
        var value: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        init(_ name: String, _ attrs: [String: String] = [:]) { self.name = name; self.attrs = attrs }
        subscript(_ name: String) -> Element? { children.first { $0.name == name } }
    }

    private var stack = [Element("")]
    private var count = 0

    static func read(_ data: Data) throws -> Element {
        guard data.count <= 2 << 20, !data.contains(0), let text = String(data: data, encoding: .utf8),
              !text.localizedCaseInsensitiveContains("<!DOCTYPE"), !text.localizedCaseInsensitiveContains("<!ENTITY")
        else { throw URLError(.cannotParseResponse) }
        let parser = XMLParser(data: data)
        let delegate = ServerXML()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), parser.parserError == nil, delegate.stack.count == 1,
              let root = delegate.stack[0].children.first else { throw URLError(.cannotParseResponse) }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        count += 1
        guard stack.count <= 32, count <= 20_000, attributes.count <= 64 else { parser.abortParsing(); return }
        let child = Element(name, attributes)
        stack.last?.children.append(child)
        stack.append(child)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text.append(string) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { stack.last?.text.append(String(decoding: data, as: UTF8.self)) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard stack.count > 1 else { parser.abortParsing(); return }
        stack.removeLast()
    }
}

public struct MusicServer: Identifiable, Sendable {
    public var id: String { location.udn }
    public let name: String
    public let location: ServerLocation
    let control: URL
    let service: String

    static func parse(_ data: Data, from location: ServerLocation) throws -> MusicServer {
        let root = try ServerXML.read(data)
        guard root.name == "root", let device = root["device"],
              device["deviceType"]?.value.hasPrefix("urn:schemas-upnp-org:device:MediaServer:") == true,
              device["UDN"]?.value.lowercased() == location.udn,
              let service = device["serviceList"]?.children.first(where: {
                  $0["serviceType"]?.value.hasPrefix("urn:schemas-upnp-org:service:ContentDirectory:") == true
              }), let type = service["serviceType"]?.value, type.count <= 64,
              Int(type.dropFirst("urn:schemas-upnp-org:service:ContentDirectory:".count)) != nil,
              let path = service["controlURL"]?.value,
              let control = location.resolve(path, base: root["URLBase"].flatMap { location.resolve($0.value) })
        else { throw URLError(.cannotParseResponse) }
        let name = device["friendlyName"]?.value ?? location.udn
        return MusicServer(name: String(name.prefix(256)), location: location, control: control, service: type)
    }

    public struct Page: Sendable {
        public let objects: [ServerObject]
        public let next: Int?
    }

    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    func request(_ id: String, offset: Int, search: String?, metadata: Bool = false) throws -> URLRequest {
        guard (0...1_000_000).contains(offset), id.utf8.count <= 2048 else { throw URLError(.badURL) }
        let action = search == nil ? "Browse" : "Search"
        let selection: String
        if let search {
            let quoted = String(search.prefix(256)).replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            selection = "<ContainerID>\(Self.escape(id))</ContainerID><SearchCriteria>dc:title contains &quot;\(Self.escape(quoted))&quot;</SearchCriteria>"
        } else {
            let flag = metadata ? "BrowseMetadata" : "BrowseDirectChildren"
            selection = "<ObjectID>\(Self.escape(id))</ObjectID><BrowseFlag>\(flag)</BrowseFlag>"
        }
        var request = URLRequest(url: control)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPAction")
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body><u:\(action) xmlns:u="\(service)">\(selection)<Filter>*</Filter><StartingIndex>\(offset)</StartingIndex>
        <RequestedCount>\(metadata ? 1 : 50)</RequestedCount><SortCriteria></SortCriteria></u:\(action)></s:Body></s:Envelope>
        """.utf8)
        return request
    }

    func parsePage(_ data: Data, offset: Int, search: Bool) throws -> Page {
        let root = try ServerXML.read(data)
        guard let body = root["Body"]?[search ? "SearchResponse" : "BrowseResponse"],
              let result = body["Result"]?.value, let returned = Int(body["NumberReturned"]?.value ?? ""),
              (0...50).contains(returned), let total = Int(body["TotalMatches"]?.value ?? ""), total >= 0
        else { throw URLError(.cannotParseResponse) }
        if returned == 0 { return Page(objects: [], next: nil) }
        let didl = try ServerXML.read(Data(result.utf8))
        guard didl.name == "DIDL-Lite", didl.children.count == returned else { throw URLError(.cannotParseResponse) }
        var seen = Set<String>(), items = [ServerObject]()
        for node in didl.children {
            guard let object = node.attrs["id"], (1...2048).contains(object.utf8.count),
                  let title = node["title"]?.value, ["container", "item"].contains(node.name),
                  seen.insert(object).inserted else { continue }
            let container = node.name == "container"
            let resources = node.children.filter { $0.name == "res" }
            let pair = resources.lazy.compactMap { resource -> (ServerXML.Element, URL, String)? in
                guard let tokens = resource.attrs["protocolInfo"]?.lowercased().components(separatedBy: ":"),
                      tokens.count >= 4, tokens[0] == "http-get", tokens[2].hasPrefix("audio/"),
                      let link = location.resolve(resource.value) else { return nil }
                return (resource, link, tokens[2])
            }.first
            guard container || pair != nil else { continue }
            let duration = pair?.0.attrs["duration"].flatMap(MovieCaptions.time) ?? 0
            items.append(ServerObject(id: ServerItem(udn: id, objectID: object), container: container,
                title: String(title.prefix(512)), artist: String((node["artist"]?.value ?? node["creator"]?.value ?? "").prefix(512)),
                album: String((node["album"]?.value ?? "").prefix(512)), duration: min(duration, 172800),
                artwork: node["albumArtURI"].flatMap { location.resolve($0.value) }, resource: pair?.1,
                mediaType: pair?.2 ?? ""))
        }
        let next = offset + returned
        return Page(objects: items, next: next < total && next <= 1_000_000 ? next : nil)
    }
}

public struct ServerDirectory: Sendable {
    public private(set) var devices = [String: MusicServer]()
    public init() {}
    public mutating func receive(_ server: MusicServer) { devices[server.id] = server }
    public mutating func expire(at date: Date) { devices = devices.filter { $0.value.location.expires > date } }
}
