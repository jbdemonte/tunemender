import XCTest
@testable import TuneMenderCore

final class ServerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1234)
    let host = "192.168.0.40"

    private func announcement(_ address: String, sender: String? = nil, path: String? = nil) -> ServerLocation? {
        let url = path ?? "http://\(address):8200/root.xml"
        let lines = ["HTTP/1.1 200 OK", "CACHE-CONTROL: max-age = 120", "LoCaTiOn: " + url,
                     "ST: urn:schemas-upnp-org:device:MediaServer:1",
                     "USN: uuid:NAS-1::urn:schemas-upnp-org:device:MediaServer:1", "", ""]
        return ServerLocation.parse(lines.joined(separator: "\r\n"), sender: sender ?? address, at: now)
    }

    private func device(_ address: String? = nil, control: String = "/ctl", udn: String = "uuid:NAS-1") throws -> MusicServer {
        let xml = """
        <root xmlns="urn:schemas-upnp-org:device-1-0"><device>
        <deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType><friendlyName>My NAS</friendlyName>
        <UDN>\(udn)</UDN><serviceList><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
        <controlURL>\(control)</controlURL></service></serviceList></device></root>
        """
        return try MusicServer.parse(Data(xml.utf8), from: XCTUnwrap(announcement(address ?? host)))
    }

    private func page(_ body: String, returned: Int, total: Int) -> Data {
        let didl = """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/"
          xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
          \(body)
        </DIDL-Lite>
        """
        return Data("""
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
        <u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
        <Result>\(MusicServer.escape(didl))</Result><NumberReturned>\(returned)</NumberReturned>
        <TotalMatches>\(total)</TotalMatches></u:BrowseResponse></s:Body></s:Envelope>
        """.utf8)
    }

    private var music: String {
        """
        <item id="a&amp;b"><dc:title>Déjà vu</dc:title><upnp:artist>Me</upnp:artist><upnp:album>First</upnp:album>
        <upnp:albumArtURI>/art.jpg</upnp:albumArtURI>
        <res protocolInfo="http-get:*:audio/mpeg:*" duration="00:04:05.250">http://\(host):8080/song?token=transient</res>
        </item>
        """
    }

    func testDiscoveryExpiryAndReconnect() throws {
        let old = try device()
        let new = try device("192.168.0.42")
        XCTAssertEqual(old.id, new.id)
        XCTAssertEqual(new.name, "My NAS")
        XCTAssertEqual(new.control.absoluteString, "http://192.168.0.42:8200/ctl")
        var state = ServerDirectory()
        state.receive(old)
        state.receive(new)
        XCTAssertEqual(state.devices.count, 1)
        XCTAssertEqual(state.devices[old.id]?.location, new.location)
        state.expire(at: now.addingTimeInterval(119))
        XCTAssertEqual(state.devices.count, 1)
        state.expire(at: now.addingTimeInterval(120))
        XCTAssertTrue(state.devices.isEmpty)
    }

    func testLocalOnlyAndInvalidXML() throws {
        XCTAssertNil(announcement(host, sender: "192.168.0.41"))
        for bad in ["127.0.0.1", "8.8.8.8", "localhost", "nas.local", "10.0.0.999", "10.2.0.255"] {
            XCTAssertNil(announcement(bad))
        }
        for link in ["file:///tmp/x", "http://user@\(host)/private", "http://example.org/", "http://192.168.0.41/"] {
            XCTAssertNil(announcement(host, path: link))
            XCTAssertThrowsError(try device(control: link))
        }
        XCTAssertThrowsError(try device(udn: "uuid:different"))
        let server = try device()
        for xml in ["<x>", "<!DOCTYPE x><x/>", String(repeating: "<x>", count: 40)] {
            XCTAssertThrowsError(try server.parsePage(Data(xml.utf8), offset: 0, search: false))
        }
        let invalid = music.replacingOccurrences(of: host, with: "192.168.1.1")
        XCTAssertTrue(try server.parsePage(page(invalid, returned: 1, total: 1), offset: 0, search: false).objects.isEmpty)
    }

    func testPagingSearchAndPersistentIdentity() throws {
        let server = try device()
        let data = page("<container id=\"1\"><dc:title>Albums</dc:title></container>" + music + music,
                        returned: 3, total: 90)
        let result = try server.parsePage(data, offset: 50, search: false)
        XCTAssertEqual(result.next, 53)
        XCTAssertEqual(result.objects.count, 2)
        XCTAssertTrue(result.objects[0].container)
        let one = result.objects[1]
        XCTAssertEqual(one.id.objectID, "a&b")
        XCTAssertEqual(one.duration, 245.25)
        XCTAssertEqual(one.artwork?.host, host)
        XCTAssertEqual(one.artist, "Me")
        XCTAssertEqual(one.album, "First")
        let search = try server.request("a&b", offset: 50, search: "a\" < b")
        let xml = String(decoding: try XCTUnwrap(search.httpBody), as: UTF8.self)
        XCTAssertTrue(xml.contains("<StartingIndex>50</StartingIndex>"))
        XCTAssertTrue(xml.contains("<ContainerID>a&amp;b</ContainerID>"))
        XCTAssertTrue(xml.contains("a\\&quot; &lt; b"))
        XCTAssertThrowsError(try server.parsePage(page(music, returned: 2, total: 9), offset: 0, search: false))
        let song = try XCTUnwrap(one.track)
        let local = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/tmp/song.mp3")))
        let session = Session(tracks: [local, song], index: 1, position: 3, albumName: "",
                              albumFolder: nil, libraryAlbumID: nil, mixed: true, finder: [local.url, song.url])
        let encoded = try JSONEncoder().encode(session)
        let plain = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(plain.contains(host))
        XCTAssertFalse(plain.contains("transient"))
        let decoded = try JSONDecoder().decode(Session.self, from: encoded)
        XCTAssertEqual(decoded.tracks[0].trackKey, local.trackKey)
        XCTAssertNil(decoded.tracks[0].serverItem)
        XCTAssertEqual(decoded.tracks[1].trackKey, song.trackKey)
        XCTAssertEqual(decoded.finderPaths, [local.url.path])
        XCTAssertEqual(decoded.keeping { _ in false }?.tracks.first?.serverItem, one.id)
        XCTAssertFalse(PlayQueue.canPlay(song))
        PlayQueue.serversChanged([server.id])
        defer { PlayQueue.serversChanged([]) }
        XCTAssertTrue(PlayQueue.canPlay(song))
    }

    private final class SimulatedNAS: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            if url.path == "/stall" { return }
            let response = HTTPURLResponse(url: url, statusCode: url.path == "/missing" ? 404 : 200,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("content".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func testHTTPResponseCapsStatusAndCancellation() async throws {
        func load(_ path: String, limit: Int) async throws -> Data {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [SimulatedNAS.self]
            let operation = ServerRequest(limit: limit, configuration: configuration)
            return try await operation.load(URLRequest(url: URL(string: "http://\(host)/" + path)!), host: host)
        }
        let data = try await load("art", limit: 32)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "content")
        for path in ["oversize", "missing"] {
            do {
                _ = try await load(path, limit: path == "missing" ? 32 : 4)
                XCTFail("Accepted invalid response")
            } catch {}
        }
        let task = Task { try await load("stall", limit: 1024) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Ignored cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testRandomAccessAndCancellation() throws {
        let file = URL(string: "http://\(host)/song.flac")!
        let page = ServerBytes.pageSize
        let total = 3 * page + 40
        var requests = [Int]()
        let reader = ServerBytes(file: file, host: host) { _, request, _ in
            let header = try XCTUnwrap(request.value(forHTTPHeaderField: "Range"))
            let start = try XCTUnwrap(Int(header.dropFirst(6).prefix(while: \.isNumber)))
            requests.append(start)
            let end = min(start + page, total)
            return ServerRequest.Reply(status: 206, range: "bytes \(start)-\(end - 1)/\(total)",
                                       data: Data(repeating: UInt8(start / page), count: end - start))
        }
        try reader.open()
        XCTAssertTrue(reader.seekable)
        var sample = [UInt8](repeating: 0, count: 4)
        XCTAssertEqual(try reader.read(from: page - 2, count: 4, into: &sample), 4)
        XCTAssertEqual(sample, [0,0,1,1])
        XCTAssertEqual(try reader.read(from: total - 2, count: 4, into: &sample), 2)
        XCTAssertEqual(requests, [0, page, total - 2])
        reader.close()
        XCTAssertThrowsError(try reader.read(from: 0, count: 1, into: &sample))
        let wrong = ServerBytes(file: file, host: host) { _,_,_ in
            .init(status: 206, range: "bytes 5-9/10", data: Data(count: 5))
        }
        XCTAssertThrowsError(try wrong.open())
    }

    func testNonRangeBufferSingleDecoderAndStereoAnalysis() throws {
        let file = URL(string: "http://\(host)/song.flac")!
        let fixture = try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/cd.flac", withExtension: nil)))
        var requests = 0
        let reader = ServerBytes(file: file, host: host) { _,_,_ in
            requests += 1
            return .init(status: 200, range: nil, data: fixture)
        }
        try reader.open()
        XCTAssertFalse(reader.seekable)
        let audio = try ServerAudio(bytes: reader, hint: "flac")
        XCTAssertGreaterThan(audio.duration, 0)
        var left = [Float](repeating: 0, count: 4096), right = left
        XCTAssertEqual(try audio.read(4096, left: &left, right: &right), 4096)
        let pcm = try XCTUnwrap(audio.window(at: VisualPosition(time: 0, cueStart: 0, cueEnd: nil), count: 2048, external: true))
        XCTAssertEqual(Array(pcm.left.prefix(2048)), Array(left.prefix(2048)))
        XCTAssertEqual(Array(pcm.right.prefix(2048)), Array(right.prefix(2048)))
        try audio.seek(to: 2048)
        XCTAssertEqual(requests, 1)
        audio.close()
    }
}
