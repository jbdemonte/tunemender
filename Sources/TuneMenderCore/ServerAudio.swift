import Foundation

/// One reader (the engine's feeding queue), cancellation from any queue.
/// Servers honoring byte ranges are read through a two-page cache. A 200
/// response without range support is buffered once under a hard byte limit.
final class ServerBytes: @unchecked Sendable {
    static let pageSize = 512 << 10
    static let fullLimit = 64 << 20
    private let file: URL
    private let host: String
    private let lock = NSLock()
    private var running: ServerRequest?
    private var cancelled = false
    private var pages = [(start: Int, data: Data)]()
    private(set) var size = 0
    private(set) var seekable = false
    private let transport: (ServerRequest, URLRequest, String) throws -> ServerRequest.Reply

    init(file: URL, host: String, transport: @escaping (ServerRequest, URLRequest, String) throws -> ServerRequest.Reply
         = { try $0.read($1, host: $2) }) {
        self.file = file
        self.host = host
        self.transport = transport
    }

    func close() {
        lock.withLock {
            cancelled = true
            running?.cancel()
        }
    }

    func open() throws { try fetch(0) }

    private func fetch(_ start: Int) throws {
        guard ServerLocation.accepts(file, host: host) else { throw URLError(.badURL) }
        let first = size == 0
        let capacity = first ? Self.fullLimit : Self.pageSize
        let operation = ServerRequest(limit: capacity)
        try lock.withLock {
            if cancelled { throw CancellationError() }
            running = operation
        }
        defer { lock.withLock { running = nil } }
        let last = min(first ? Int.max : size - 1, start + Self.pageSize - 1)
        var request = URLRequest(url: file)
        request.setValue("bytes=\(start)-\(last)", forHTTPHeaderField: "Range")
        let result = try transport(operation, request, host)
        guard (1...capacity).contains(result.data.count) else { throw URLError(.dataLengthExceedsMaximum) }
        if result.status == 200, first {
            size = result.data.count
        } else {
            guard result.status == 206, let range = result.range?.lowercased(), range.hasPrefix("bytes "),
                  let total = Int(range.split(separator: "/").last ?? ""), (1...8_589_934_592).contains(total),
                  first || total == size, start + result.data.count <= total, result.data.count <= Self.pageSize,
                  range == "bytes \(start)-\(start + result.data.count - 1)/\(total)",
                  result.data.count >= min(1024, total - start)
            else { throw URLError(.badServerResponse) }
            size = total
            seekable = true
        }
        pages.insert((start, result.data), at: 0)
        if pages.count > 2 { pages.removeLast() }
    }

    func read(from start: Int, count: Int, into output: UnsafeMutableRawPointer) throws -> Int {
        guard start >= 0, start < size, count > 0 else { return 0 }
        var written = 0
        let wanted = min(count, size - start)
        while written < wanted {
            if lock.withLock({ cancelled }) { throw CancellationError() }
            let cursor = start + written
            guard let page = pages.first(where: { $0.start <= cursor && cursor < $0.start + $0.data.count }) else {
                try fetch(cursor)
                continue
            }
            let offset = cursor - page.start
            let amount = min(wanted - written, page.data.count - offset)
            page.data.withUnsafeBytes { bytes in
                output.advanced(by: written).copyMemory(from: bytes.baseAddress!.advanced(by: offset), byteCount: amount)
            }
            written += amount
        }
        return written
    }
}

/// A single native decoder supplies the player engine and a short stereo
/// history, indexed by source frame for both the classic and external scenes.
public final class ServerAudio: SampleSource, @unchecked Sendable {
    private let bytes: ServerBytes
    private let decoded: AudioSource
    private let lock = NSLock()
    private var failedRead = false
    private var buffers = [(start: Int, left: [Float], right: [Float])]()
    private var cursor = 0
    public var sampleRate: Double { decoded.sampleRate }
    public var frames: Int64 { decoded.frames }
    public var duration: Double { decoded.duration }
    public var failed: Bool { lock.withLock { failedRead } }

    public static func open(_ item: ServerObject, server: MusicServer) async throws -> ServerAudio {
        guard let file = item.resource, let host = server.location.url.host, item.id.udn == server.id
        else { throw URLError(.badURL) }
        let bytes = ServerBytes(file: file, host: host)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try bytes.open()
                        let hint = ["audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/x-flac": "flac",
                                    "audio/flac": "flac", "audio/wav": "wav"][item.mediaType] ?? file.pathExtension
                        let opened = try ServerAudio(bytes: bytes, hint: hint)
                        continuation.resume(returning: opened)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { bytes.close() }
    }

    init(bytes: ServerBytes, hint: String) throws {
        self.bytes = bytes
        decoded = try AudioSource(network: bytes, hint: AudioSource.hint(forExtension: hint))
        guard decoded.frames > 0, VisualPCM.valid(decoded.sampleRate), decoded.duration <= 172800
        else { throw URLError(.cannotDecodeContentData) }
    }

    public func close() {
        bytes.close()
        decoded.close()
    }

    public func seek(to frame: Int64) throws {
        do {
            try decoded.seek(to: frame)
            lock.withLock { buffers.removeAll(); cursor = Int(frame) }
        } catch { lock.withLock { failedRead = true }; throw error }
    }

    public func read(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int {
        do {
            let got = try decoded.read(count, left: left, right: right)
            if got > 0 {
                let l = Array(UnsafeBufferPointer(start: left, count: got))
                let r = Array(UnsafeBufferPointer(start: right, count: got))
                lock.withLock {
                    buffers.append((cursor, l, r))
                    cursor += got
                    let keep = Int(sampleRate * 4)
                    while let first = buffers.first, first.start + first.left.count < cursor - keep { buffers.removeFirst() }
                }
            }
            return got
        } catch { lock.withLock { failedRead = true }; throw error }
    }

    public func window(at position: VisualPosition, count: Int, external: Bool) -> VisualPCM? {
        let n = external ? max(count, VisualPCM.needed(rate: sampleRate)) : count
        guard let range = position.range(rate: sampleRate, count: n) else { return nil }
        return lock.withLock {
            var left = [Float](), right = [Float]()
            for chunk in buffers {
                let begin = max(range.lowerBound - chunk.start, 0)
                let end = min(range.upperBound - chunk.start, chunk.left.count)
                if end > begin {
                    left += chunk.left[begin..<end]
                    right += chunk.right[begin..<end]
                }
            }
            return left.isEmpty ? nil : VisualPCM(left: left, right: right, rate: sampleRate)
        }
    }
}
