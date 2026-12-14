import Combine
import Network
import SwiftUI
import TuneMenderCore

@MainActor
final class WebRemote: ObservableObject {
    static let shared = WebRemote()
    @Published private(set) var lans = [RemoteLAN]()
    @Published private(set) var running = false
    @Published private(set) var url = ""
    @Published var pairing = RemotePairing()
    @Published var message: String?
    private var monitor: NWPathMonitor?
    private var server: RemoteListener?
    private var observing: AnyCancellable?
    private var generation = UUID()
    private var indexing: Task<RemoteIndex, Never>?
    private var catalogue: RemoteIndex?
    private var revision = UUID()
    private var queueIDs = [UUID]()
    private var queued = RemoteIndex()
    private var cover: CGImage?
    private var artwork = ""
    private var page = Data()
    private let empty = Data("{}".utf8)

    func watch() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let choices = RemoteLAN.choices(path)
            Task { @MainActor in
                guard let self else { return }
                self.lans = choices
                if let lan = self.server?.lan, !choices.contains(lan) {
                    self.stop()
                    self.message = L("Local network unavailable.")
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "remote.interfaces"))
    }

    func start(_ lan: RemoteLAN) {
        stop()
        guard lans.contains(lan), let model = AppModel.current,
              let file = Bundle.main.url(forResource: "remote", withExtension: "html"),
              let html = try? String(contentsOf: file, encoding: .utf8) else {
            message = L("Local network unavailable.")
            return
        }
        guard let identity = lan.serverIdentity() else {
            message = L("Add a trusted HTTPS identity for %@ to Keychain Access.", lan.address)
            return
        }
        page = Self.localizedPage(html)
        running = true
        let server = RemoteListener(lan, identity: identity) { [weak self] address in
            guard let self else { return }
            if let address {
                self.url = address
                self.pairing.invite(now: Date())
            } else {
                self.stop()
                self.message = L("Local network unavailable.")
            }
        } handle: { [weak self] request, peer in
            guard let self else { return (403, Data()) }
            return await self.respond(request, from: peer)
        }
        guard let server else { stop(); message = L("Local network unavailable."); return }
        self.server = server
        observing = model.library.$albums.sink { [weak self] albums in
            guard let self else { return }
            self.indexing?.cancel()
            self.generation = UUID()
            self.catalogue = nil
            let work = Task.detached(priority: .utility) { RemoteIndex(albums.flatMap(\.tracks)) }
            self.indexing = work
            Task { [weak self] in
                let value = await work.value
                if !work.isCancelled { self?.catalogue = value; self?.indexing = nil }
            }
        }
    }

    func stop() {
        server?.stop()
        server = nil
        observing = nil
        indexing?.cancel()
        indexing = nil
        generation = UUID()
        catalogue = nil
        queued = RemoteIndex()
        queueIDs = []
        cover = nil
        artwork = ""
        pairing = RemotePairing()
        running = false
        url = ""
        message = nil
    }

    private struct Command: Decodable {
        let op, token: String
        let code, query: String?
        let id, revision: UUID?
        let offset, band: Int?
        let value: Double?
    }

    private func song(_ track: Track, _ id: UUID) -> RemoteSong {
        RemoteSong(id: id, title: track.title, artist: track.artist, album: track.album)
    }

    private func respond(_ request: RemoteRequest, from peer: String) async -> (Int, Data) {
        guard running, let model = AppModel.current else { return (403, empty) }
        if request.route == .page { return (200, page) }
        guard let command = try? JSONDecoder().decode(Command.self, from: request.body) else { return (400, empty) }
        let token = command.token
        if command.op == "pair" {
            guard let code = command.code,
                  let check = pairing.request(code, token: token, from: peer, now: Date()) else { return (403, empty) }
            return (200, Data("{\"check\":\"\(check)\"}".utf8))
        }
        if pairing.waiting(token, now: Date()) { return (202, empty) }
        guard pairing.allows(token) else { return (403, empty) }
        let player = model.player
        if queueIDs != player.lineup.ids {
            queueIDs = player.lineup.ids
            revision = UUID()
            queued = RemoteIndex(queue: zip(player.queue, queueIDs).map { song($0, $1) })
        }
        let conflict = (409, empty)
        let busy = (423, empty)
        let invalid = (400, empty)
        switch command.op {
        case "state": return (200, snapshot(player, enabled: model.acceptsTransport))
        case "library", "queue":
            guard let index = command.op == "library" ? catalogue : queued else { return (503, empty) }
            let expected = generation, sequence = revision
            let result = await Task.detached(priority: .userInitiated) {
                try? JSONEncoder().encode(index.search(command.query ?? "", offset: command.offset ?? 0))
            }.value
            guard pairing.allows(token) else { return (403, empty) }
            guard expected == generation, sequence == revision, let result else { return conflict }
            return (200, result)
        case "add", "now":
            guard let id = command.id, let catalogue else { return conflict }
            let expected = generation
            let item = await Task.detached(priority: .userInitiated) { catalogue.resolve(id) }.value
            guard pairing.allows(token) else { return (403, empty) }
            guard model.acceptsTransport else { return busy }
            guard expected == generation, let item, let track = item.asTrack, Player.canPlay(track) else { return (404, empty) }
            if command.op == "now" { player.playNow([item]) } else { player.enqueue([item]) }
            return (200, empty)
        default: break
        }
        guard model.acceptsTransport else { return busy }
        if let action = TransportAction(rawValue: command.op) {
            model.transport(action)
            return (200, empty)
        }
        switch command.op {
        case "jump", "up", "down":
            guard command.revision == revision, let id = command.id, let i = queueIDs.firstIndex(of: id) else { return conflict }
            if command.op == "jump" { player.jump(to: i) }
            else if command.op == "up", i > 0 { player.move(from: i, to: i - 1, byHand: true) }
            else if command.op == "down", i + 1 < queueIDs.count { player.move(from: i, to: i + 2, byHand: true) }
            else { return conflict }
        case "shuffle": player.shuffles.toggle()
        case "repeat": player.again = player.again == .off ? .all : player.again == .all ? .one : .off
        case "eq":
            var eq = player.heardEqualiser
            eq.enabled.toggle()
            player.setHeardEqualiser(eq)
        default:
            guard let value = command.value, value.isFinite else { return invalid }
            var eq = player.heardEqualiser
            switch command.op {
            case "volume" where (0...1).contains(value): player.volume = Float(value)
            case "balance" where (-1...1).contains(value):
                var sound = player.shaping
                sound.balance = value
                player.setShaping(sound)
            case "seek" where value >= 0 && value <= player.duration:
                guard command.id == player.lineup.currentID else { return conflict }
                player.seek(to: value)
            case "preamp" where (-12...12).contains(value):
                eq.setPreamp(value)
                player.setHeardEqualiser(eq)
            case "band" where (-12...12).contains(value):
                guard let band = command.band, eq.gains.indices.contains(band) else { return invalid }
                eq.set(value, band: band)
                player.setHeardEqualiser(eq)
            case "preset":
                guard let i = Int(exactly: value), Equaliser.Preset.allCases.indices.contains(i) else { return invalid }
                eq.gains = Equaliser.Preset.allCases[i].gains
                eq.enabled = true
                player.setHeardEqualiser(eq)
            default: return invalid
            }
        }
        return (200, empty)
    }

    private func snapshot(_ player: Player, enabled: Bool) -> Data {
        if player.cover !== cover {
            cover = player.cover
            artwork = ""
            if let image = cover, let context = CGContext(data: nil, width: 160, height: 160, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                context.draw(image, in: CGRect(x: 0, y: 0, width: 160, height: 160))
                if let scaled = context.makeImage() {
                    artwork = NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.base64EncodedString() ?? ""
                }
            }
        }
        let now = player.current.map { song($0, player.lineup.currentID ?? UUID()) }
        let eq = player.heardEqualiser
        let state: [String: Any] = [
            "title": now?.title ?? "", "artist": now?.artist ?? "", "album": now?.album ?? "", "id": now?.id.uuidString ?? "",
            "enabled": enabled, "playing": player.isPlaying, "position": player.currentTime, "duration": player.duration,
            "volume": player.volume, "balance": player.shaping.balance, "repeat": player.again.rawValue, "shuffle": player.shuffles,
            "eq": eq.enabled, "bands": eq.gains, "preamp": eq.preamp, "presets": Equaliser.Preset.allCases.map(\.title),
            "revision": revision.uuidString, "library": generation.uuidString, "artwork": artwork
        ]
        return (try? JSONSerialization.data(withJSONObject: state)) ?? empty
    }
}
