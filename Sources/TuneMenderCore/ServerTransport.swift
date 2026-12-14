import Foundation
import Darwin

/// A one-request session with a hard response cap. Never follow a redirect,
/// inherit cookies, save credentials or send an endpoint through a proxy.
final class ServerRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Reply: Sendable { let status: Int; let range: String?; let data: Data }
    private let limit: Int
    private let configuration: URLSessionConfiguration
    private let lock = NSLock()
    private var cancelled = false
    private var running: URLSessionDataTask?
    private var payload = Data()
    private var overLimit = false
    private let completed = DispatchSemaphore(value: 0)
    private var reply: Reply?

    init(limit: Int, configuration: URLSessionConfiguration = .ephemeral) {
        self.limit = limit
        self.configuration = configuration
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            running?.cancel()
        }
        completed.signal()
    }

    /// Synchronous for Core Audio's random-access callbacks. Called on a
    /// worker queue only. The session delegate never waits on the reader.
    func read(_ request: URLRequest, host: String) throws -> Reply {
        guard let url = request.url, ServerLocation.accepts(url, host: host) else { throw URLError(.badURL) }
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = request
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.dataTask(with: request)
        try lock.withLock {
            if cancelled { throw CancellationError() }
            running = task
            task.resume()
        }
        guard completed.wait(timeout: .now() + 26) == .success else { throw URLError(.timedOut) }
        return try lock.withLock {
            if cancelled { throw CancellationError() }
            guard let reply else { throw URLError(.badServerResponse) }
            return reply
        }
    }

    func load(_ request: URLRequest, host: String) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        let result = try self.read(request, host: host)
                        guard result.status == 200 else { throw URLError(.badServerResponse) }
                        continuation.resume(returning: result.data)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, [200,206].contains(http.statusCode),
              response.expectedContentLength <= limit else { completionHandler(.cancel); return }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard payload.count + data.count <= limit else { overLimit = true; dataTask.cancel(); return }
        payload.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error == nil, !overLimit, let response = task.response as? HTTPURLResponse, !payload.isEmpty,
           response.expectedContentLength < 0 || response.expectedContentLength == payload.count {
            lock.withLock {
                reply = Reply(status: response.statusCode, range: response.value(forHTTPHeaderField: "Content-Range"),
                              data: payload)
            }
        }
        completed.signal()
    }
}

public extension MusicServer {
    static func discover() async -> [MusicServer] {
        let locations = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: scan()) }
        }
        guard !Task.isCancelled else { return [] }
        var servers: [MusicServer] = []
        // Resolve at most four descriptions in parallel.
        for start in stride(from: 0, to: locations.count, by: 4) {
            guard !Task.isCancelled else { break }
            await withTaskGroup(of: MusicServer?.self) { group in
                for location in locations[start..<min(start + 4, locations.count)] {
                    group.addTask {
                        guard let host = location.url.host,
                              let data = try? await ServerRequest(limit: 512 << 10).load(URLRequest(url: location.url), host: host)
                        else { return nil }
                        return try? parse(data, from: location)
                    }
                }
                for await result in group { if let result { servers.append(result) } }
            }
        }
        return servers
    }

    /// A single SSDP M-SEARCH, scoped to MediaServer on the local link.
    private static func scan() -> [ServerLocation] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = UInt16(1900).bigEndian
        destination.sin_addr.s_addr = inet_addr("239.255.255.250")
        var ttl: UInt8 = 1
        guard setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, 1) == 0 else { return [] }
        let bytes = Array(("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\n"
            + "MX: 2\r\nST: urn:schemas-upnp-org:device:MediaServer:1\r\n\r\n").utf8)
        let sent = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == bytes.count else { return [] }
        var found = [String: ServerLocation]()
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let deadline = ProcessInfo.processInfo.systemUptime + 2.5
        var buffer = [UInt8](repeating: 0, count: 8193)
        while ProcessInfo.processInfo.systemUptime < deadline, found.count < 24 {
            if poll(&descriptor, 1, 200) <= 0 { continue }
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, 8193, 0, $0, &length)
                }
            }
            guard (1...8192).contains(count) else { continue }
            let sender = withUnsafeBytes(of: address.sin_addr) { $0.map(String.init).joined(separator: ".") }
            let response = String(decoding: buffer.prefix(count), as: UTF8.self)
            if let result = ServerLocation.parse(response, sender: sender, at: Date()) { found[result.udn] = result }
        }
        return Array(found.values)
    }

    func browse(_ id: String, offset: Int, search: String? = nil, metadata: Bool = false) async throws -> Page {
        let request = try request(id, offset: offset, search: search, metadata: metadata)
        let data = try await ServerRequest(limit: 2 << 20).load(request, host: location.url.host ?? "")
        return try parsePage(data, offset: offset, search: search != nil)
    }

    func resolve(_ item: ServerItem) async throws -> ServerObject {
        guard item.udn == id else { throw URLError(.badURL) }
        let page = try await browse(item.objectID, offset: 0, metadata: true)
        guard let object = page.objects.first(where: { $0.id == item && $0.resource != nil })
        else { throw URLError(.fileDoesNotExist) }
        return object
    }

    func artwork(_ url: URL) async throws -> Data {
        try await ServerRequest(limit: 2 << 20).load(URLRequest(url: url), host: location.url.host ?? "")
    }
}
