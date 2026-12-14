import SwiftUI
import TuneMenderCore

private final class LyricRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One request at a time, with an explicit cooldown after throttling. Nothing is sent on a cache hit.
private actor LyricService {
    enum Failure: Error { case busy, offline }
    private let cache = LyricCache(folder: LibraryIndex.supportDirectory.appendingPathComponent("Lyrics"))
    private let session = URLSession(configuration: .ephemeral, delegate: LyricRedirects(), delegateQueue: nil)
    private var next = Date.distantPast
    private var fetching = false

    func cached(_ query: LyricQuery) -> LyricRecord? { cache.read(query) }
    func save(_ item: LyricRecord, for query: LyricQuery) { try? cache.save(item, for: query) }
    func clear() throws { try cache.clear() }

    func lookup(_ query: LyricQuery) async throws -> [LyricRecord] {
        guard !fetching, next.timeIntervalSinceNow < 1 else { throw Failure.busy }
        fetching = true
        defer {
            fetching = false
            next = max(next, Date().addingTimeInterval(0.7))
        }
        if next > Date() { try await Task.sleep(for: .seconds(next.timeIntervalSinceNow)) }
        try Task.checkCancellation()
        var request = URLRequest(url: query.url, timeoutInterval: 12)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
        request.setValue("TuneMender/\(version) (https://github.com/jbdemonte/tunemender)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw Failure.offline }
        if [429, 503].contains(http.statusCode) {
            let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            next = Date().addingTimeInterval(retry.isFinite ? max(1, retry) : 60)
            throw Failure.busy
        }
        if http.statusCode == 404 { return [] }
        let limit = 4_000_000
        guard http.statusCode == 200, http.mimeType == "application/json",
              http.expectedContentLength <= limit else { throw Failure.offline }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw Failure.offline }
            if data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            data.append(byte)
        }
        return try query.results(data)
    }
}

@MainActor
final class OnlineLyrics: ObservableObject {
    static let automaticKey = "automaticLRCLIB"
    private let service = LyricService()
    private var lookup: Task<Void, Never>?
    private var read: Task<Void, Never>?
    private var identity: URL?
    private var query: LyricQuery?
    private var update: ((Lyrics?) -> Void)?
    private var local = false
    private var played = false
    private var gate = LyricLookupGate()
    private var cacheGeneration = UUID()
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var candidates: [LyricRecord] = []
    @Published private(set) var result: LyricRecord?
    @Published private(set) var eligible = false

    func start(_ track: Track?, playing: Bool, update: @escaping (Lyrics?) -> Void) {
        guard identity != track?.id else { return }
        read?.cancel()
        lookup?.cancel()
        self.update = update
        identity = track?.id
        played = playing
        local = false
        gate = LyricLookupGate()
        result = nil
        message = nil
        query = nil
        candidates = []
        eligible = false
        busy = false
        update(nil)
        guard let track else { return }
        let metadata = LyricQuery(artist: track.artist, title: track.title, album: track.album,
                                  seconds: Double(track.playbackMilliseconds) / 1000)
        busy = true
        read = Task { [weak self, service, cacheGeneration] in
            let lyrics = track.url.isFileURL ? await Task.detached(priority: .utility) { Lyrics.read(for: track.url) }.value : nil
            guard !Task.isCancelled else { return }
            var cached: LyricRecord?
            if lyrics == nil, let metadata { cached = await service.cached(metadata) }
            guard let self, !Task.isCancelled, self.identity == track.id else { return }
            self.busy = false
            self.query = metadata
            self.local = lyrics != nil
            self.eligible = !self.local && metadata != nil
            if let lyrics { update(lyrics) }
            else if self.cacheGeneration == cacheGeneration {
                if let cached { self.choose(cached, cache: false) }
                else { self.automatic() }
            }
        }
    }

    func beganPlaying() {
        played = true
        automatic()
    }

    func automatic() {
        search(manual: false)
    }

    func cancel() {
        gate.cancel()
        lookup?.cancel()
        if eligible { busy = false }
    }

    func clear() {
        cacheGeneration = UUID()
        cancel()
        result = nil
        candidates = []
        message = nil
        if !local { update?(nil) }
        Task {
            do { try await service.clear() }
            catch { message = L("Try again later") }
        }
    }

    func search(manual: Bool = true) {
        guard let query, !busy,
              let request = gate.begin(manual: manual, optedIn: UserDefaults.standard.bool(forKey: Self.automaticKey),
                                       played: played, missing: eligible && result == nil) else { return }
        busy = true
        message = nil
        candidates = []
        lookup = Task { [weak self, service] in
            do {
                let found = try await service.lookup(query)
                guard let self, !Task.isCancelled, self.gate.accepts(request) else { return }
                self.busy = false
                if found.count == 1, let first = found.first { self.choose(first) }
                else if found.isEmpty { self.message = L("No matching lyrics") }
                else { self.candidates = found }
            } catch {
                guard let self, !Task.isCancelled, self.gate.accepts(request) else { return }
                self.busy = false
                self.message = error as? LyricService.Failure == .busy ? L("Try again later") : L("Online search interrupted")
            }
        }
    }

    func choose(_ item: LyricRecord, cache: Bool = true) {
        guard let query, query.matches(item), !local else { return }
        result = item
        candidates = []
        message = item.instrumental ? L("Instrumental") : nil
        update?(item.text.flatMap(Lyrics.init))
        if cache { Task { await service.save(item, for: query) } }
    }
}

struct LyricSettings: View {
    @ObservedObject var online: OnlineLyrics
    @AppStorage(OnlineLyrics.automaticKey) private var automatic = false
    var body: some View {
        Section {
            Text(L("LRCLIB receives the artist, title, album and duration. File paths stay on this Mac."))
                .font(.callout).foregroundStyle(.secondary)
            Toggle(L("Look up missing lyrics automatically"), isOn: $automatic)
                .onChange(of: automatic) { _, on in if on { online.automatic() } else { online.cancel() } }
            Button(L("Clear saved lyrics")) { online.clear() }
        } header: { Text(L("Lyrics") + " · LRCLIB") }
    }
}
