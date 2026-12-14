import XCTest
@testable import TuneMenderCore

final class RemoteControlTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 100)
    let token = String(repeating: "ab", count: 32)

    func testTwoDevicesApprovalExpiryAndRevocation() throws {
        var access = RemotePairing()
        let other = String(repeating: "12", count: 32)
        access.invite(now: now)
        let qr = access.invitation
        XCTAssertNil(access.request(qr, token: token, from: "10.0.0.2", now: now.addingTimeInterval(121)))
        XCTAssertNotNil(access.request(qr, token: token, from: "10.0.0.2", now: now))
        XCTAssertFalse(access.allows(token))
        XCTAssertTrue(access.waiting(token, now: now))
        XCTAssertNil(access.request(qr, token: other, from: "10.0.0.3", now: now))
        let first = try XCTUnwrap(access.pending?.id)
        access.approve(first, now: now)
        XCTAssertTrue(access.allows(token))
        access.invite(now: now)
        XCTAssertNotNil(access.request(access.code, token: other, from: "10.0.0.3", now: now))
        access.approve(try XCTUnwrap(access.pending?.id), now: now)
        XCTAssertTrue(access.allows(other))
        access.revoke(first)
        XCTAssertFalse(access.allows(token))
        XCTAssertTrue(access.allows(other))
        access = RemotePairing()
        XCTAssertFalse(access.allows(other))
    }

    func testRejectStaleApprovalAndRepeatedGuesses() throws {
        var access = RemotePairing()
        access.invite(now: now)
        for _ in 0..<5 { XCTAssertNil(access.request("0", token: token, from: "", now: now)) }
        XCTAssertNil(access.request(access.code, token: token, from: "", now: now))
        access.invite(now: now)
        XCTAssertNotNil(access.request(access.code, token: token, from: "", now: now))
        access.approve(try XCTUnwrap(access.pending?.id), now: now.addingTimeInterval(95))
        XCTAssertFalse(access.allows(token))
    }

    func testTextPagingOpaqueReferencesAndMissingFiles() throws {
        let scratch = Scratch()
        let url = scratch.add("v23.mp3", to: scratch.folder("private"))
        let tracks = (0..<63).map { i in
            LibraryTrack(path: i == 0 ? url.path : "/unavailable/\(i).mp3",
                         title: "L’été", artist: "Björk", album: i == 5 ? "AUTRE" : "Rêves")
        }
        let index = RemoteIndex(tracks)
        let page = index.search("ete bjork reves", offset: 0)
        XCTAssertEqual(page.rows.count, 30)
        XCTAssertTrue(page.more)
        XCTAssertEqual(Set(page.rows.map(\.id)).count, 30)
        let last = index.search("Björk", offset: 60)
        XCTAssertFalse(last.more)
        XCTAssertEqual(last.rows.count, 3)
        XCTAssertEqual(index.search("autre", offset: 0).rows.count, 1)
        let json = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
        XCTAssertFalse(json.contains("private"))
        XCTAssertFalse(json.contains("unavailable"))
        XCTAssertEqual(index.resolve(page.rows[0].id)?.path, url.path)
        XCTAssertNil(index.resolve(page.rows[1].id))
        XCTAssertNil(RemoteIndex(tracks).resolve(page.rows[0].id))
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(index.resolve(page.rows[0].id))
    }

    func testLocalOnlyAndBoundedHTTP() throws {
        for ip in ["10.0.0.4", "172.20.8.9", "192.168.3.2"] { XCTAssertTrue(RemotePairing.privateIP(ip)) }
        for ip in ["0.0.0.0", "127.0.0.1", "172.32.0.0", "192.168.1", "::", "8.8.8.8"] { XCTAssertFalse(RemotePairing.privateIP(ip)) }
        let host = "10.0.0.4:54321"
        let header = "POST /api HTTP/1.1\r\nHost: \(host)\r\nOrigin: https://\(host)\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n"
        func parse(_ s: String) -> RemoteRequest.Parse { RemoteRequest.parse(Data(s.utf8), host: host) }
        guard case .incomplete = parse(header + "{"), case .ready(let ok) = parse(header + "{}") else { return XCTFail() }
        XCTAssertEqual(ok.body, Data("{}".utf8))
        for bad in [header.replacingOccurrences(of: "https:", with: "http:") + "{}", header + "{}x",
                    header.replacingOccurrences(of: "/api", with: "/files") + "{}", String(repeating: " ", count: 17_000)] {
            if case .reject = parse(bad) {} else { XCTFail() }
        }
    }
}
