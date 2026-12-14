import Foundation
import CoreGraphics
import Darwin
import TuneMenderCore

/// One lifetime per helper. Only the serial queue touches pipes, PCM filter and
/// waitpid. The watchdog can signal this particular child while that queue blocks.
final class VisualWorker: @unchecked Sendable {
    enum Reply {
        case image(CGImage)
        case unavailable, rejected, noGL, pressure, failed, timedOut
    }

    static var executable: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TuneMenderVisual")
    }

    private static let queue = DispatchQueue(label: "tunemender.visual.render", qos: .userInitiated)
    private let lock = NSLock()
    private var child: pid_t = 0
    private var cancelled = false
    private var alarm: UUID?
    private var expired = false
    private var delivering = false
    private var input: Int32 = -1
    private var output: Int32 = -1
    private var directory: URL?
    private var filter = VisualPCM.Filter()
    private var loaded: String?
    private lazy var cube = GoomCube()
    private var exitSource: DispatchSourceProcess?
    private let onExit: @MainActor (VisualWorker) -> Void
    let engine: VisualEngine

    init(engine: VisualEngine, onExit: @escaping @MainActor (VisualWorker) -> Void) {
        self.engine = engine
        self.onExit = onExit
    }

    private enum Failure: Error { case pipe }

    private func start() throws {
        let cwd = FileManager.default.temporaryDirectory.appendingPathComponent("tm-render-" + UUID().uuidString)
        guard mkdir(cwd.path, 0o700) == 0 else { throw Failure.pipe }
        directory = cwd
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw Failure.pipe }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw Failure.pipe }
        defer { posix_spawnattr_destroy(&attributes) }

        // Put both source descriptors above 4 before any dup2 action can replace
        // one of them. Mark all pipe ends close-on-exec for concurrent decoders.
        var temporary = [Int32]()
        defer { for fd in temporary { close(fd) } }
        func channel() throws -> [Int32] {
            var pair: [Int32] = [-1, -1]
            guard pipe(&pair) == 0 else { throw Failure.pipe }
            temporary += pair
            for fd in pair {
                guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw Failure.pipe }
            }
            return pair
        }
        let commands = try channel(), replies = try channel()
        func map(_ fd: Int32, to target: Int32) throws {
            let copy = fcntl(fd, F_DUPFD_CLOEXEC, 5)
            guard copy >= 0 else { throw Failure.pipe }
            temporary.append(copy)
            guard posix_spawn_file_actions_adddup2(&actions, copy, target) == 0 else { throw Failure.pipe }
        }
        guard fcntl(commands[1], F_SETNOSIGPIPE, 1) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_addchdir_np(&actions, cwd.path) == 0 else { throw Failure.pipe }
        for fd in Int32(0)...2 {
            guard posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0) == 0 else { throw Failure.pipe }
        }
        try map(commands[0], to: 3)
        try map(replies[1], to: 4)
        let path = Self.executable.path
        var args = [strdup(path), strdup(String(getpid())), nil]
        var env = [strdup("HOME=" + cwd.path), strdup("TMPDIR=" + cwd.path), nil]
        defer { (args + env).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, path, &actions, &attributes, &args, &env) == 0 else { throw Failure.pipe }
        // Once the child has inherited its empty working directory it need
        // not remain addressable. This also covers abrupt parent termination.
        if rmdir(cwd.path) == 0 { directory = nil }
        input = commands[1]
        output = replies[0]
        temporary.removeAll { $0 == input || $0 == output }
        lock.withLock {
            child = pid
            if cancelled || expired { kill(pid, SIGKILL) }
        }
        let events = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        events.setEventHandler { [weak self] in
            guard let self, self.lock.withLock({ !self.cancelled && !self.expired && !self.delivering && self.alarm == nil }) else { return }
            MainActor.assumeIsolated { self.onExit(self) }
        }
        exitSource = events
        events.resume()
    }

    private func send(_ packet: Data) throws {
        try packet.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let n = Darwin.write(input, bytes.baseAddress! + done, bytes.count - done)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.pipe }
                done += n
            }
        }
    }

    private func receive(_ count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            var done = 0
            while done < count {
                let n = Darwin.read(output, bytes.baseAddress! + done, count - done)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.pipe }
                done += n
            }
        }
        return data
    }

    private func draw(size: VisualSize, preset: VisualPreset?, reload: Bool, trigger: Int,
                      elapsed: Int, goom: GoomControls, sound: VisualPCM) throws -> Reply {
        var bytes = Data()
        if let preset, reload || loaded != preset.id { bytes = try preset.bytes() }
        guard let packet = VisualFrame.request(engine: engine, size: size, preset: bytes,
                                               trigger: trigger, milliseconds: elapsed,
                                               samples: filter.interleave(sound),
                                               cinema: engine == .goom && goom.cinema,
                                               textures: bytes.isEmpty ? [] : preset?.textures(for: bytes) ?? []) else { return .failed }
        if input == -1 { try start() }
        try send(packet)
        let header = try receive(VisualFrame.headerBytes)
        switch VisualFrame.reply(header, size: size) {
        case .rejected: return .rejected
        case .noGL: return .noGL
        case .pressure: return .pressure
        case .ok: break
        default: return .failed
        }
        var pixels = try receive(size.bytes)
        if engine == .goom, goom.cube,
           let rendered = cube?.draw(pixels, width: size.width, height: size.height, elapsed: elapsed, distance: goom.camera) {
            pixels = rendered
        }
        let bitmap = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let source = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: size.width, height: size.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: size.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: bitmap, provider: source, decode: nil,
                                  shouldInterpolate: engine != .avs, intent: .defaultIntent) else { return .failed }
        loaded = preset?.id
        return .image(image)
    }

    func render(size: VisualSize, preset: VisualPreset?, reload: Bool, trigger: Int, elapsed: Int,
                goom: GoomControls, sound: VisualPCM, completion: @escaping @MainActor (Reply) -> Void) {
        Self.queue.async { [self] in
            let ticket = UUID()
            let active = lock.withLock {
                if cancelled { return false }
                alarm = ticket
                return true
            }
            guard active else { return }
            let timeout = input == -1 || reload || preset?.id != loaded ? 10.0 : 3.0
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    guard self.alarm == ticket, !self.cancelled else { return }
                    self.expired = true
                    if self.child > 0 { kill(self.child, SIGKILL) }
                }
            }
            let result: Reply
            do {
                result = try draw(size: size, preset: preset, reload: reload, trigger: trigger, elapsed: elapsed, goom: goom, sound: sound)
            } catch VisualPreset.Failure.unavailable { result = .unavailable }
            catch VisualPreset.Failure.rejected { result = .rejected }
            catch { result = .failed }
            // Deliver the reply before interpreting an exit (notably NoGL)
            // as an unexpected crash. Retire this deadline on the I/O queue.
            let timedOut = lock.withLock { alarm = nil; delivering = true; return expired }
            DispatchQueue.main.async { [self] in
                lock.withLock { delivering = false }
                completion(timedOut ? .timedOut : result)
            }
        }
    }

    func stop() {
        let stopping = lock.withLock {
            if cancelled { return false }
            cancelled = true
            if child > 0 && alarm != nil { kill(child, SIGKILL) }
            return true
        }
        guard stopping else { return }
        Self.queue.async { [self] in
            exitSource?.cancel()
            exitSource = nil
            if input >= 0 { close(input) }
            if output >= 0 { close(output) }
            // Disarm all signal paths before the PID can be reused. Give the
            // renderer a short opportunity to free GL resources on normal EOF.
            let pid = lock.withLock { let current = child; child = 0; return current }
            if pid > 0 {
                for attempt in 0...30 {
                    let result = waitpid(pid, nil, WNOHANG)
                    if result == pid || (result < 0 && errno != EINTR) { break }
                    if attempt == 30 {
                        kill(pid, SIGKILL)
                        while waitpid(pid, nil, 0) < 0 && errno == EINTR {}
                    } else { usleep(10_000) }
                }
            }
            if let directory { try? FileManager.default.removeItem(at: directory) }
        }
    }
}
