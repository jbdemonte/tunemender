import AppKit
import TuneMenderCore

struct OpenRequest {
    enum Intent { case play, add }
    enum Origin { case openDocuments, service }

    let urls: [URL]
    let intent: Intent
    let origin: Origin
    var music: [URL] = []
    var classic: [URL] = []
    var scenes: [URL] = []
    var skins: [URL] = []
    var prepared: OpenedBatch?

    init(_ urls: [URL], intent: Intent = .play, origin: Origin = .openDocuments) {
        self.urls = urls
        self.intent = intent
        self.origin = origin
        // Services never import. In particular there is no file I/O in their callbacks.
        guard origin == .openDocuments else { music = urls; return }
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard ["wsz", "msz", SceneFile.fileExtension, SkinFile.fileExtension].contains(ext),
                  !FolderWalk.isFolder(url) else { music.append(url); continue }
            switch ext {
            case "wsz", "msz": classic.append(url)
            case SceneFile.fileExtension: scenes.append(url)
            default: skins.append(url)
            }
        }
    }

    var decidesLaunch: Bool { origin == .openDocuments && !music.isEmpty }
}

@MainActor
final class MusicServices: NSObject {
    private let send: (OpenRequest) -> Void
    init(send: @escaping (OpenRequest) -> Void) { self.send = send }

    @objc func playWithTuneMender(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        read(pboard, .play, error)
    }

    @objc func addToTuneMenderQueue(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        read(pboard, .add, error)
    }

    private func read(_ board: NSPasteboard, _ intent: OpenRequest.Intent, _ error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty { error.pointee = L("Nothing TuneMender can open was selected.") as NSString }
        send(OpenRequest(urls, intent: intent, origin: .service))
    }

    #if DEBUG
    func inject(at moment: String) {
        guard let value = OpenJournal.setting("InjectService", "INJECT_SERVICE"),
              value.hasSuffix("@" + moment), let colon = value.firstIndex(of: ":") else { return }
        let path = String(value[value.index(after: colon)...].dropLast(moment.count + 1))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        if !path.isEmpty { board.writeObjects([URL(fileURLWithPath: path) as NSURL]) }
        var error: NSString?
        if value[..<colon] == "add" { addToTuneMenderQueue(board, userData: nil, error: &error) }
        else { playWithTuneMender(board, userData: nil, error: &error) }
        if let error { OpenJournal.log("error \(error)") }
    }
    #endif
}

@MainActor
enum OpenJournal {
    #if DEBUG
    static func setting(_ key: String, _ env: String) -> String? {
        ProcessInfo.processInfo.environment["TUNEMENDER_" + env]
            ?? Bundle.main.object(forInfoDictionaryKey: "TuneMender" + key).map { String(describing: $0) }
    }

    private static let handle: FileHandle? = {
        let folder = LibraryIndex.supportDirectory
        let url = folder.appendingPathComponent("open-journal.log")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let file = try? FileHandle(forWritingTo: url)
        _ = try? file?.seekToEnd()
        let header = Data("OPEN pid=\(ProcessInfo.processInfo.processIdentifier) data=\(folder.path)\n".utf8)
        FileHandle.standardError.write(header)
        try? file?.write(contentsOf: header)
        return file
    }()
    #endif

    static func log(_ text: @autoclosure () -> String) {
        #if DEBUG
        let file = handle
        let data = Data("OPEN \(text())\n".utf8)
        FileHandle.standardError.write(data)
        try? file?.write(contentsOf: data)
        #endif
    }

    static func state(_ player: Player) {
        #if DEBUG
        func snapshot(_ phase: String) {
            log("\(phase) count=\(player.queue.count) index=\(player.index) title=\(player.current?.title ?? "-") isPlaying=\(player.isPlaying) isLoading=\(player.isLoading) time=\(player.currentTime)")
        }
        snapshot("queue")
        Task {
            while player.isLoading { try? await Task.sleep(for: .milliseconds(50)) }
            snapshot("ready")
        }
        #endif
    }
}
