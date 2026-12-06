import SwiftUI
import OSLog
import AppKit
import UniformTypeIdentifiers
import TuneMenderCore

@main
struct TuneMenderApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Before the model reads anything: what was kept under the former name becomes ours.
        Legacy.adopt()
        // Lets the window come to the front when the binary is run outside its bundle.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("TuneMender", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.player)
                .environmentObject(model.library)
                .frame(minWidth: 1000, minHeight: 640)
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("À propos de TuneMender") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "TuneMender",
                        .credits: NSAttributedString(string: "Fix your music. Enjoy the ride.",
                                                     attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]),
                    ])
                }
            }
        }
        Settings { SettingsView().environmentObject(model) }
    }
}

/// Dims what it covers and shows the running job.
struct BusyOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea(edges: [.top, .horizontal])
            ProgressCard()
        }
    }
}

/// Notices stacked in the bottom right corner, the newest at the bottom.
struct ToastStack: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(model.toasts) { toast in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: toast.kind == .warning ? "exclamationmark.triangle.fill" : toast.kind == .info ? "info.circle.fill" : "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(toast.kind == .warning ? Color.orange : toast.kind == .info ? Color.accentColor : Color.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.title).font(.callout.weight(.semibold)).lineLimit(2)
                        if !toast.message.isEmpty { Text(toast.message).font(.callout).foregroundStyle(.secondary).lineLimit(3) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .frame(width: 320, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08)))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
                .contentShape(Rectangle())
                .onTapGesture { model.dismiss(toast) }
                .help("Cliquer pour fermer")
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            // Running tasks stay at the bottom; notices pile up above them.
            CoverSearchCard()
        }
        .padding(.trailing, 18)
        // Above the player bar when it is shown.
        .padding(.bottom, player.current == nil ? 18 : 74)
        .animation(.spring(duration: 0.3), value: model.toasts)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            ProfilesSettings().tabItem { Label("Profils", systemImage: "slider.horizontal.3") }
            Form {
                TextField("Contact MusicBrainz", text: model.$contact, prompt: Text("adresse ou site, facultatif"))
                Text("MusicBrainz demande aux applications de s'identifier. Ce contact est joint aux recherches ; laissé vide, seul le nom de l'application est envoyé.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("Noms des fichiers envoyés", selection: model.$sendNameSeparator) {
                    ForEach(LibrarySender.separators, id: \.value) { choice in Text(choice.example).tag(choice.value) }
                }
                Text("Les fichiers envoyés depuis la collection sont renommés ainsi sur la carte, numéro en tête pour garder l'ordre de l'album.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Compléter en ligne à l'envoi sur la carte", isOn: model.$completeOnline)
                Text("Un album envoyé auquel il manque des titres, l'année ou la pochette est cherché sur MusicBrainz : seuls son titre et son artiste sont envoyés. Ce qui est trouvé va dans la copie sur la carte ; la collection n'est pas modifiée.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .tabItem { Label("Envoi et recherche", systemImage: "globe") }
            Form {
                Stepper(value: model.$toastSeconds, in: 1...60, step: 1) {
                    Text("Durée des notifications : \(Int(model.toastSeconds)) s")
                }
                Text("Les notifications apparaissent en bas à droite de la fenêtre, par exemple après la suppression d'un album, puis disparaissent toutes seules. Un clic les ferme tout de suite.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .tabItem { Label("Notifications", systemImage: "bell") }
            CollectionSettings(library: model.library)
                .tabItem { Label("Collection", systemImage: "music.note.house") }
        }
        .frame(width: 640, height: 600)
    }
}

/// The list of profiles and the editor of the selected one. The profile in use is chosen in the main window.
struct ProfilesSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: UUID?

    private var index: Int? { model.profiles.firstIndex { $0.id == (selected ?? model.activeProfileID) } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(model.profiles, selection: Binding(get: { selected ?? model.activeProfileID }, set: { selected = $0 })) { profile in
                    HStack {
                        Text(profile.name)
                        Spacer()
                        if profile.id == model.activeProfileID {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Profil utilisé")
                        }
                    }
                    .tag(profile.id)
                }
                Divider()
                HStack(spacing: 4) {
                    Button { model.addProfile(); selected = model.profiles.last?.id } label: { Image(systemName: "plus") }
                        .help("Nouveau profil")
                    Button { if let index { model.removeProfile(model.profiles[index].id); selected = nil } } label: { Image(systemName: "minus") }
                        .disabled(model.profiles.count < 2).help("Supprimer ce profil")
                    Button { if let index { model.addProfile(copying: model.profiles[index]); selected = model.profiles.last?.id } } label: { Image(systemName: "plus.square.on.square") }
                        .help("Dupliquer ce profil")
                    Spacer()
                }
                .buttonStyle(.borderless).padding(8)
            }
            .frame(width: 190)
            Divider()
            if let index {
                ProfileEditor(profile: $model.profiles[index], isActive: model.profiles[index].id == model.activeProfileID) {
                    model.activeProfileID = model.profiles[index].id
                }
            }
        }
    }
}

struct ProfileEditor: View {
    @Binding var profile: Profile
    let isActive: Bool
    let activate: () -> Void

    var body: some View {
        Form {
            Section {
                TextField("Nom", text: $profile.name)
                if isActive {
                    Label("Profil utilisé", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Utiliser ce profil", action: activate)
                }
            }
            Section("Pochettes") {
                TextField("Côté maximal (pixels)", value: $profile.coverMaxSide, format: .number.grouping(.never))
                TextField("Poids maximal (Ko, 0 = sans limite)", value: $profile.coverMaxKilobytes, format: .number.grouping(.never))
                Text("Les pochettes au-delà sont signalées, puis réduites par « Corriger ».")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Encodage") {
                Picker("Qualité des MP3 produits", selection: $profile.audioQuality) {
                    Text("Haute · environ 190 kbit/s").tag(Compressor.Quality.high)
                    Text("Standard · environ 165 kbit/s").tag(Compressor.Quality.standard)
                    Text("Compacte · environ 130 kbit/s").tag(Compressor.Quality.compact)
                }
                Toggle("Convertir les FLAC en MP3", isOn: $profile.convertLossless)
                Toggle("Convertir les M4A (AAC, Apple Lossless) en MP3", isOn: $profile.convertM4A)
                Toggle("Réencoder les gros MP3", isOn: $profile.shrinkMP3)
                TextField("Seuil des gros MP3 (kbit/s)", value: $profile.mp3ThresholdKbps, format: .number.grouping(.never))
                    .disabled(!profile.shrinkMP3)
                Text("Ces choix s'appliquent aux musiques ajoutées à la carte et sont proposés par « Gagner de la place ». Les OGG sont toujours convertis.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

enum Drops {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff", "bmp"]

    /// Resolves the file URLs of a drop, then calls back on the main thread.
    static func urls(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let direct = item as? URL { url = direct }
                if let url { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let sorted = urls.sorted { $0.path < $1.path }
            Task { @MainActor in completion(sorted) }
        }
    }

    static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// What a drop zone accepts: files from the Finder, and images, links or page fragments dragged from a browser.
    static let types: [UTType] = [.fileURL, .image, .url, .text, .html]

    /// True when the drop carries no file, only an image or a link (a drag from a web page).
    static func isWebImage(_ providers: [NSItemProvider]) -> Bool {
        // A browser drag can claim a file URL that is in fact a web address: the pasteboard tells.
        let dragged = snapshot()
        if dragged.files.isEmpty, !dragged.links.isEmpty || dragged.image != nil { return true }
        return !providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    }

    static func isDecodable(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }

    private static func data(_ provider: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in continuation.resume(returning: data) }
        }
    }

    private static func item(_ provider: NSItemProvider, _ type: String) async -> NSSecureCoding? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in continuation.resume(returning: item) }
        }
    }

    private static func url(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL { return url }
        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        if let text = item as? String { return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    /// Web addresses a page fragment points to: the pictures first, then a bare address.
    static func links(inText text: String) -> [URL] {
        var found: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"<img[^>]*?\ssrc\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]) {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                if let group = Range(match.range(at: 1), in: text) {
                    found.append(String(text[group]).replacingOccurrences(of: "&amp;", with: "&"))
                }
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace) { found.append(trimmed) }
        return found.compactMap { URL(string: $0) }.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }

    private static func download(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("TuneMender/0.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Image bytes of a drop, trying in turn: an image file, the web address of the picture
    /// (full size, where the dragged image data is often a preview), then the image data itself.
    /// What the system drag pasteboard holds, read while the drop is still in progress.
    /// Browsers put the picture's address there even when the item provider only exposes a file promise.
    struct Snapshot {
        var links: [URL] = []
        var files: [URL] = []
        var image: Data?
        var types: [String] = []
    }

    static func snapshot() -> Snapshot {
        let board = NSPasteboard(name: .drag)
        var result = Snapshot()
        for item in board.pasteboardItems ?? [] {
            result.types += item.types.map(\.rawValue)
            for type in [NSPasteboard.PasteboardType.fileURL, .URL] {
                guard let text = item.string(forType: type), let url = URL(string: text) else { continue }
                if url.isFileURL { result.files.append(url) } else { result.links += links(inText: url.absoluteString) }
            }
            for type in [NSPasteboard.PasteboardType.html, .string] {
                if let text = item.string(forType: type) { result.links += links(inText: text) }
            }
            if result.image == nil {
                for type in [NSPasteboard.PasteboardType("public.jpeg"), .png, .tiff] {
                    if let data = item.data(forType: type), isDecodable(data) { result.image = data; break }
                }
            }
        }
        return result
    }

    private static let logger = Logger(subsystem: "TuneMender", category: "drop")

    static func imageData(from providers: [NSItemProvider], snapshot: Snapshot) async -> Data? {
        let offered = providers.map { $0.registeredTypeIdentifiers.joined(separator: ",") }.joined(separator: " | ")
        logger.log("drop providers: \(offered, privacy: .public) ; pasteboard: \(snapshot.types.joined(separator: ","), privacy: .public) ; links: \(snapshot.links.count) files: \(snapshot.files.count) image: \(snapshot.image != nil)")
        for file in snapshot.files {
            if let data = try? Data(contentsOf: file), isDecodable(data) { return data }
        }
        var links: [URL] = snapshot.links
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = url(from: await item(provider, UTType.fileURL.identifier)), url.isFileURL,
               let data = try? Data(contentsOf: url), isDecodable(data) {
                return data
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               let url = url(from: await item(provider, UTType.url.identifier)), !url.isFileURL {
                links += Drops.links(inText: url.absoluteString)
            }
            for type in [UTType.html, UTType.utf8PlainText, UTType.plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                if let data = await data(provider, type.identifier),
                   let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
                    links += Drops.links(inText: text)
                }
            }
        }
        var seen: Set<URL> = []
        for link in links where seen.insert(link).inserted {
            if let data = await download(link), isDecodable(data) { return data }
        }
        for provider in providers {
            for type in provider.registeredTypeIdentifiers where UTType(type)?.conforms(to: .image) == true {
                if let data = await data(provider, type), isDecodable(data) { return data }
            }
        }
        if let image = snapshot.image { return image }
        logger.log("drop: no image found among \(links.count) link(s)")
        return nil
    }

    /// Must be called from the drop handler itself, while the drag pasteboard still holds the drop.
    static func imageData(from providers: [NSItemProvider], completion: @escaping @MainActor (Data?) -> Void) {
        let snapshot = snapshot()
        Task {
            let data = await imageData(from: providers, snapshot: snapshot)
            await MainActor.run { completion(data) }
        }
    }
}

extension Severity {
    var color: Color {
        switch self {
        case .blocking: return .red
        case .warning: return .orange
        case .info: return .gray
        case .ok: return .green
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: LibraryStore
    @State private var dropTargeted = false

    var body: some View {
        Group {
            if model.source == nil, library.connected.isEmpty { WelcomeView() } else {
                VStack(spacing: 0) {
                    // A job that only reads leaves the player bar free: pause, next, previous still work.
                    // What lies under the panel is frozen; the panel itself and the player bar are not.
                    splitView.toolbar { toolbarItems }
                        .disabled(model.isBusy)
                        .overlay { if model.progress?.keepsPlaying == true { BusyOverlay() } }
                    PlayerBar()
                        .disabled(model.progress?.keepsPlaying == false)
                }
            }
        }
            .buttonStyle(.pill)
            .overlay { dropHighlight }
            .onDrop(of: Drops.types, isTargeted: $dropTargeted, perform: handleDrop)
            .modifier(SheetsModifier())
    }

    private var splitView: some View {
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            if let active = library.active {
                if let album = library.albums.first(where: { $0.id == library.openAlbum }) {
                    LibraryAlbumPage(album: album).id(album.id)
                } else if let artist = library.artists.first(where: { $0.id == library.openArtist }) {
                    LibraryArtistPage(artist: artist).id(artist.id)
                } else {
                    LibraryBrowser(library: active)
                }
            } else if model.source == nil {
                WelcomeView()
            } else if let album = model.selectedAlbum {
                AlbumDetailView(album: album).id(album.id)
            } else {
                LibraryView()
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        if library.active != nil {
            ToolbarItem {
                if let job = library.coverJob {
                    Button { library.stopCoverSearch() } label: {
                        Label("Pochettes \(job.done) sur \(job.total) · Arrêter", systemImage: "stop.circle").labelStyle(.titleAndIcon).monospacedDigit()
                    }
                    .help("\(job.found) trouvées jusqu'ici. Arrêter garde celles déjà trouvées.")
                } else {
                    let missing = library.albumsWithoutCover(retry: true).count
                    Button { library.fetchMissingCovers() } label: {
                        Label(missing > 0 ? "Pochettes manquantes (\(missing))" : "Pochettes", systemImage: "photo.on.rectangle.angled").labelStyle(.titleAndIcon)
                    }
                    .disabled(missing == 0)
                    .help("Chercher en ligne une pochette pour les albums qui n'en ont pas ; elles sont gardées sur ce Mac")
                }
            }
            ToolbarItem {
                Button { library.refresh() } label: { Label("Actualiser", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon) }
                    .help("Chercher les albums ajoutés ou modifiés ; seuls les fichiers nouveaux sont relus")
            }
        } else if model.source != nil {
            ToolbarItem {
                Button { model.chooseImport() } label: { Label("Ajouter", systemImage: "plus").labelStyle(.titleAndIcon) }
                    .help("Ajouter des dossiers ou des fichiers de musique à la carte (ou glissez-les dans la fenêtre)")
            }
            ToolbarItem {
                Button { model.fixAll() } label: { Label("Tout corriger", systemImage: "wand.and.stars").labelStyle(.titleAndIcon) }
            }
            ToolbarItem {
                Button { model.showCompress = true } label: { Label("Gagner de la place", systemImage: "arrow.down.right.and.arrow.up.left").labelStyle(.titleAndIcon) }
                    .disabled(model.albums.isEmpty)
                    .help("Convertir les FLAC et les gros MP3 en MP3 plus légers")
            }
            ToolbarItem {
                Button { model.clean() } label: { Label("Nettoyer", systemImage: "sparkles").labelStyle(.titleAndIcon) }
                    .help("Supprimer ce qui n'est pas de la musique : .nfo, listes de lecture, fichiers cachés de macOS…")
            }
            ToolbarItem {
                Button { model.eject() } label: { Label("Éjecter", systemImage: "eject").labelStyle(.titleAndIcon) }
                    .disabled(!model.sourceIsVolume)
            }
        }
    }

    @ViewBuilder
    private var dropHighlight: some View {
        if dropTargeted {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 4)
                .background(Color.accentColor.opacity(0.08)).padding(6).allowsHitTesting(false)
        }
    }

    /// Images go to the selected album as its cover; anything else is an import.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        // Library albums are dropped on the card of the left column, nowhere else.
        if !library.dragging.isEmpty { library.dragging = []; return false }
        // While a library is shown, what is dropped belongs to no album of the card.
        if library.active != nil {
            Drops.urls(from: providers) { urls in
                var isDirectory: ObjCBool = false
                let folders = urls.filter { FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory) && isDirectory.boolValue }
                if folders.isEmpty { model.message = "Pour ajouter de la musique à la carte, affichez d'abord la carte." }
                else { library.add(folders) }
            }
            return true
        }
        if Drops.isWebImage(providers) {
            Drops.imageData(from: providers) { data in
                guard let data else { model.message = "Impossible de récupérer cette image."; return }
                if let album = model.selectedAlbum { model.setChosenCover(data, for: album) }
                else { model.message = "Ouvrez un album pour lui donner cette image." }
            }
            return true
        }
        Drops.urls(from: providers) { urls in
            guard !urls.isEmpty else { return }
            if model.source == nil {
                // Nothing open yet: a dropped folder is the music to work on.
                var isDirectory: ObjCBool = false
                if urls.count == 1, FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDirectory), isDirectory.boolValue {
                    model.open(urls[0])
                } else {
                    model.message = "Déposez un dossier de musique, ou ouvrez d'abord une carte."
                }
                return
            }
            if urls.allSatisfy(Drops.isImage) {
                if let album = model.selectedAlbum, let data = try? Data(contentsOf: urls[0]) {
                    model.setChosenCover(data, for: album)
                } else {
                    model.message = "Ouvrez un album pour lui donner cette image."
                }
            } else {
                model.importFiles(urls)
            }
        }
        return true
    }
}

/// What the single sheet of the window shows.
enum ActiveSheet: Identifiable {
    case confirmation(Confirmation)
    case report(ReportSheet)
    case search(Album)
    case tagSearch(Album)
    case compress

    var id: String {
        switch self {
        case .confirmation(let confirmation): return "confirmation-\(confirmation.id)"
        case .report(let report): return "report-\(report.id)"
        case .search(let album): return "search-\(album.folder.path)"
        case .tagSearch(let album): return "tags-\(album.folder.path)"
        case .compress: return "compress"
        }
    }
}

/// One sheet at a time (a confirmation, then a report), and progress as an overlay:
/// chaining several sheets on one view loses the later ones.
struct SheetsModifier: ViewModifier {
    @EnvironmentObject var model: AppModel

    private var active: ActiveSheet? {
        if model.progress != nil { return nil }
        if let confirmation = model.confirmation { return .confirmation(confirmation) }
        if let report = model.report { return .report(report) }
        if let album = model.searchAlbum { return .search(album) }
        if let album = model.tagSearchAlbum { return .tagSearch(album) }
        if model.showCompress { return .compress }
        return nil
    }

    private func dismiss() {
        guard model.progress == nil else { return }
        if model.confirmation != nil { model.confirmation = nil }
        else if model.report != nil { model.report = nil }
        else if model.searchAlbum != nil { model.searchAlbum = nil }
        else if model.tagSearchAlbum != nil { model.tagSearchAlbum = nil }
        else { model.showCompress = false }
    }

    func body(content: Content) -> some View {
        let sheet = Binding<ActiveSheet?>(get: { active }, set: { if $0 == nil { dismiss() } })
        let alert = Binding<Bool>(get: { model.message != nil }, set: { if !$0 { model.message = nil } })
        return content
            .overlay(alignment: .bottomTrailing) { ToastStack() }
            // A job that writes or deletes covers the whole window, player included.
            .overlay { if model.progress?.keepsPlaying == false { BusyOverlay() } }
            .sheet(item: sheet) { item in
                Group {
                    switch item {
                    case .confirmation(let confirmation): ConfirmationView(confirmation: confirmation)
                    case .report(let report): ReportView(report: report)
                    case .search(let album): CoverSearchView(album: album)
                    case .tagSearch(let album): TagSearchView(album: album)
                    case .compress: CompressView()
                    }
                }
                .buttonStyle(.pill)
            }
            .alert("TuneMender", isPresented: alert) {
                Button("OK") { model.message = nil }
            } message: {
                Text(model.message ?? "")
            }
            .onReceive(model.player.$error) { error in
                if let error { model.message = error; model.player.error = nil }
            }
    }
}

/// How full a volume is: a bar and a sentence.
struct SpaceGauge: View {
    let url: URL
    var compact = false

    var body: some View {
        if let space = AppModel.space(at: url) {
            let used = Double(space.total - space.free) / Double(space.total)
            VStack(alignment: .leading, spacing: 4) {
                Bar(value: used, tint: used > 0.9 ? .red : used > 0.75 ? .orange : .accentColor, height: compact ? 5 : 6)
                Text("\(AppModel.size(space.free)) libres sur \(AppModel.size(space.total))")
                    .font(compact ? .caption2 : .caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Shown while nothing is open: pick a card, a folder, or drop one.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 22) {
            // The application's own icon; the bare binary run while developing has none.
            if let logo = Bundle.main.image(forResource: "icon-512") {
                Image(nsImage: logo).resizable().interpolation(.high).frame(width: 148, height: 148)
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
            } else {
                Image(systemName: "sdcard.fill")
                    .font(.system(size: 44, weight: .semibold)).foregroundStyle(Color.accentColor)
                    .frame(width: 96, height: 96).background(Color.accentColor.opacity(0.14), in: Circle())
            }
            VStack(spacing: 6) {
                Text("TuneMender").font(.largeTitle).bold()
                Text("Fix your music. Enjoy the ride.").font(.title3.weight(.medium)).foregroundStyle(Color.accentColor)
                Text("Prépare la musique de la carte SD pour la voiture : pochettes, tags, conversions.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                if model.volumes.isEmpty {
                    Label("Insérez une carte SD : elle s'ouvrira toute seule.", systemImage: "arrow.down.to.line")
                        .foregroundStyle(.secondary).padding(.vertical, 14)
                }
                ForEach(model.volumes) { volume in
                    Button { model.open(volume.url) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "sdcard").font(.title).foregroundStyle(Color.accentColor).frame(width: 36)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(volume.name).font(.headline)
                                SpaceGauge(url: volume.url)
                            }
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 420)
            VStack(spacing: 8) {
                Button { model.chooseFolder() } label: { Label("Ouvrir un dossier…", systemImage: "folder").frame(width: 200) }
                    .controlSize(.large)
                Text("ou glissez un dossier de musique dans cette fenêtre").font(.callout).foregroundStyle(.tertiary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: LibraryStore
    @Environment(\.openSettings) private var openSettings
    @State private var renaming: LibraryInfo?
    @State private var newName = ""
    @State private var cardTargeted = false

    private func isOpen(_ url: URL) -> Bool { model.source?.standardizedFileURL.path == url.standardizedFileURL.path }

    /// Library albums dropped on the card are sent to it.
    private func receive() -> Bool {
        let ids = library.dragging
        library.dragging = []
        guard !ids.isEmpty else { return false }
        library.send(ids)
        return true
    }

    private func libraryCard(_ item: LibraryInfo) -> some View {
        let active = library.activeID == item.id
        let connected = library.isConnected(item)
        return Button { library.activeID = item.id; library.openAlbum = nil } label: {
            HStack(spacing: 10) {
                Image(systemName: connected ? "music.note.house.fill" : "wifi.slash").font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background((active ? Color.purple : Color.gray).gradient, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.headline).lineLimit(1)
                    Text(cardCaption(item, connected: connected))
                        .font(.caption).foregroundStyle(connected ? Color.secondary : .orange).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.primary.opacity(active ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.purple.opacity(active ? 0.6 : 0), lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .help(library.sources(of: item).map { $0.label + (library.root($0) == nil ? " — non connecté" : "") }.joined(separator: "\n"))
        .contextMenu {
            Button("Actualiser") { library.activeID = item.id; library.refresh() }
            Button("Ajouter un emplacement…") { library.addFolders(to: item.id) }
            Button("Renommer…") { newName = item.name; renaming = item }
            Divider()
            ForEach(library.sources(of: item)) { place in placeMenu(place) }
            Divider()
            Button("Retirer « \(item.name) » de TuneMender", role: .destructive) { library.remove(item.id) }
        }
    }

    private func cardCaption(_ item: LibraryInfo, connected: Bool) -> String {
        if !connected { return "non connectée" }
        let places = library.sources(of: item).count
        let count = library.albumCount(item).map { counted($0, "album", "albums") }
        let where_ = places > 1 ? counted(places, "emplacement", "emplacements") : nil
        return [count, where_].compactMap { $0 }.joined(separator: " · ").isEmpty ? counted(places, "emplacement", "emplacements")
            : [count, where_].compactMap { $0 }.joined(separator: " · ")
    }

    /// What can be done with one place: shown in the menu of its collection and in the list of absent ones.
    private func placeMenu(_ place: MusicSource) -> some View {
        let root = library.root(place)
        return Menu(place.label + (root == nil ? " — non connecté" : "")) {
            if let root {
                Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
            } else if place.remount != nil {
                Button("Connecter") { library.connect(place) }
            }
            Button("Retirer cet emplacement", role: .destructive) { library.removeSource(place.id) }
        }
    }

    /// Places whose medium is away: not shown as music, only named here so that they can be brought back or removed.
    @ViewBuilder private var absentLine: some View {
        let absent = library.absentSources
        let waiting = library.waitingFolders
        if !absent.isEmpty || !waiting.isEmpty {
            Menu {
                ForEach(absent) { place in placeMenu(place) }
                ForEach(waiting, id: \.self) { folder in
                    Text("\((folder as NSString).lastPathComponent) — en attente de son volume")
                }
            } label: {
                Label(counted(absent.count + waiting.count, "emplacement non connecté", "emplacements non connectés"), systemImage: "wifi.slash")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
            .help("Leur média n'est pas là. Ce qui en est connu est gardé : leurs albums reviennent dès qu'il est monté.")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).kerning(0.6).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4)
    }

    /// A card or the open folder: icon in a coloured square, name, and how full it is.
    private func sourceCard(name: String, detail: String, icon: String, url: URL, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background((active ? Color.accentColor : Color.gray).gradient, in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.headline).lineLimit(1)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                SpaceGauge(url: url, compact: true)
            }
            .padding(12)
            .background(Color.primary.opacity(active ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(active ? 0.55 : 0), lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func stat(_ value: String, _ label: String, _ icon: String, tint: Color = .accentColor) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.callout.weight(.semibold)).foregroundStyle(tint)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                title("Carte")
                if model.volumes.isEmpty {
                    Label("Aucune carte insérée", systemImage: "sdcard").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
                }
                ForEach(model.volumes) { volume in
                    sourceCard(name: volume.name, detail: cardTargeted && isOpen(volume.url) ? "Déposez pour envoyer"
                                   : (volume.format.isEmpty ? "Carte SD" : "Carte SD · \(volume.format)") + (volume.isUsualForCars ? "" : " ⚠︎"),
                               icon: "sdcard.fill",
                               url: volume.url, active: isOpen(volume.url) && library.activeID == nil) {
                        let shown = isOpen(volume.url) && library.activeID == nil
                        library.activeID = nil
                        if shown { model.selection = nil } else if !isOpen(volume.url) { model.open(volume.url) }
                    }
                    .help(volume.technical)
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.green, lineWidth: cardTargeted && isOpen(volume.url) ? 3 : 0) }
                    .onDrop(of: [.text], isTargeted: isOpen(volume.url) ? $cardTargeted : .constant(false)) { _ in isOpen(volume.url) ? receive() : false }
                }
                if let source = model.source, !model.sourceIsVolume {
                    sourceCard(name: source.lastPathComponent, detail: cardTargeted ? "Déposez pour envoyer" : "Dossier", icon: "folder.fill",
                               url: source, active: library.activeID == nil) {
                        if library.activeID == nil { model.selection = nil }
                        library.activeID = nil
                    }
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.green, lineWidth: cardTargeted ? 3 : 0) }
                        .onDrop(of: [.text], isTargeted: $cardTargeted) { _ in receive() }
                        .help(source.path)
                }
                Button { model.chooseFolder() } label: {
                    Label("Ouvrir un dossier…", systemImage: "folder.badge.plus").font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)

                title(library.unified ? "Collection" : "Collections").padding(.top, 8)
                ForEach(library.connected) { item in libraryCard(item) }
                absentLine
                PopMenu(items: library.mountedVolumes.map { volume in
                    PopItem(title: volume.lastPathComponent, icon: model.volumes.contains { $0.url == volume } ? "sdcard" : "externaldrive.connected.to.line.below") {
                        library.add([volume])
                    }
                } + [PopItem(title: "Choisir un ou plusieurs dossiers…", icon: "folder", dividerBefore: !library.mountedVolumes.isEmpty) { library.chooseNew() }]) {
                    Label(library.unified && !library.libraries.isEmpty ? "Ajouter un emplacement…" : "Ajouter de la musique…", systemImage: "plus.circle").font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Votre collection de musique, sur le Mac ou sur un volume réseau. Elle est seulement lue.")

                if !model.albums.isEmpty, library.activeID == nil {
                    title("Musique").padding(.top, 8)
                    HStack(spacing: 8) {
                        stat("\(model.albums.count)", model.albums.count > 1 ? "albums" : "album", "square.stack.fill")
                        stat("\(model.trackCount)", model.trackCount > 1 ? "pistes" : "piste", "music.note")
                    }
                    HStack(spacing: 8) {
                        stat(AppModel.size(model.musicBytes), "de musique", "internaldrive.fill")
                        Button {
                            model.selection = nil
                            model.showAll = model.toFixCount == 0
                        } label: {
                            if model.toFixCount > 0 {
                                stat("\(model.toFixCount)", "à corriger", "exclamationmark.triangle.fill", tint: .orange)
                            } else {
                                stat("OK", "tout est prêt", "checkmark.circle.fill", tint: .green)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Afficher les albums à corriger")
                    }
                }
            }
            .padding(12)
        }
        .alert("Renommer la collection", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nom", text: $newName)
            Button("Renommer") { if let renaming { library.rename(renaming.id, to: newName) }; renaming = nil }
            Button("Annuler", role: .cancel) { renaming = nil }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                title("Profil")
                PopMenu(items: model.profiles.map { profile in
                    PopItem(title: profile.name, icon: "slider.horizontal.3", checked: profile.id == model.activeProfileID) { model.activeProfileID = profile.id }
                } + [PopItem(title: "Modifier les profils…", icon: "gearshape", dividerBefore: true) { openSettings() }]) {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(model.activeProfile.name).fontWeight(.medium).lineLimit(1)
                            Text("pochettes \(model.activeProfile.coverMaxSide) px").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                Toggle(isOn: $model.normalizeAll) { Text("Normaliser toutes les pochettes").font(.caption) }
                    .toggleStyle(.switch).controlSize(.mini).padding(.leading, 4)
                    .help("« Tout corriger » réécrit aussi les pochettes qui s'affichent déjà, au format le plus sûr")
            }
            .padding(12)
        }
    }
}

struct CoverThumbnail: View {
    let image: CGImage?
    let side: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note").font(.system(size: side * 0.4)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side > 100 ? 8 : 4))
    }
}

/// The whole card: every album as a cover, or as a row.
struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player

    private var header: some View {
        HStack(spacing: 8) {
            Chip(title: "Tous", count: model.albums.count, selected: model.showAll) { model.showAll = true }
            Chip(title: "À corriger", count: model.toFixCount, tint: .orange, selected: !model.showAll) { model.showAll = false }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filtrer par album, artiste ou dossier", text: $model.searchText).textFieldStyle(.plain)
                if !model.searchText.isEmpty {
                    Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.primary.opacity(0.07), in: Capsule())
            .frame(maxWidth: 320)
            PopMenu(items: AlbumSort.allCases.map { sort in
                PopItem(title: sort.label, icon: sort.icon, checked: model.sort == sort) { model.sort = sort }
            }) { Label("Trier", systemImage: "arrow.up.arrow.down") }
            .controlSize(.regular)
            .help("Trier : \(model.sort.label)")
            Button { model.gridView.toggle() } label: {
                Image(systemName: model.gridView ? "list.bullet" : "square.grid.2x2").frame(height: 16)
            }
            .controlSize(.regular)
            .help(model.gridView ? "Afficher en liste" : "Afficher en grille")
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }

    @ViewBuilder
    private func menu(for album: Album) -> some View {
        Button("Ouvrir") { model.selection = album.id }
        Button("Lire") { player.play(in: album) }
        Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([album.folder]) }
        Divider()
        Button("Supprimer de la carte…", role: .destructive) { model.delete(album) }
    }

    /// Says where music is added, and does it on click.
    private var addTile: some View {
        Button { model.chooseImport() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 30, weight: .medium))
                            Text("Glissez un dossier\nou cliquez").font(.caption).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6])))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ajouter un album").font(.callout.weight(.medium))
                    Text(" ").font(.caption)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var grid: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 20)], spacing: 22) {
                ForEach(model.visibleAlbums) { album in
                    AlbumTile(album: album)
                        .overlay(alignment: .top) {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: model.pointedAlbum == album.id ? 3 : 0) }
                                .allowsHitTesting(false)
                        }
                        .onTapGesture { model.selection = album.id }
                        .contextMenu { menu(for: album) }
                }
                if model.searchText.isEmpty, model.showAll { addTile }
            }
            .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            .scrollTargetLayout()
        }
        // Back from a library or from an album: the grid is where it was left.
        .scrollPosition(id: Binding(get: { model.gridScroll }, set: { model.gridScroll = $0 }), anchor: .top)
        .onChange(of: model.pointedAlbum) { _, id in
            if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .onAppear {
            if let id = model.pointedAlbum { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
        }
        }
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.visibleAlbums) { album in
                    AlbumRow(album: album)
                        .onTapGesture { model.selection = album.id }
                        .contextMenu { menu(for: album) }
                }
                if model.searchText.isEmpty, model.showAll {
                    Button { model.chooseImport() } label: {
                        Label("Ajouter un album — glissez un dossier dans la fenêtre, ou cliquez", systemImage: "plus.circle.fill")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 20)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group { if model.gridView { grid } else { rows } }
                .overlay {
                    // With no filter, an empty card shows only the "add" tile.
                    if model.visibleAlbums.isEmpty, !model.isBusy, !(model.showAll && model.searchText.isEmpty) {
                        VStack(spacing: 10) {
                            let good = !model.albums.isEmpty && model.searchText.isEmpty
                            Image(systemName: good ? "checkmark.circle.fill" : "magnifyingglass")
                                .font(.system(size: 40)).foregroundStyle(good ? Color.green : .secondary)
                            Text(model.albums.isEmpty ? "Aucun album trouvé."
                                 : !model.searchText.isEmpty ? "Aucun album ne correspond." : "Rien à corriger.").font(.title3).foregroundStyle(.secondary)
                            if !model.albums.isEmpty, !model.showAll, model.searchText.isEmpty {
                                Button("Voir tous les albums") { model.showAll = true }
                            }
                        }
                    }
                }
        }
    }
}

/// One album of the grid: its cover, then its name and artist.
struct AlbumTile: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let album: Album
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = model.thumbnails[album.folder] {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Rectangle().fill(.quaternary)
                            Image(systemName: "music.note").font(.system(size: 40)).foregroundStyle(.secondary)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if album.severity >= .warning {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption)
                            .foregroundStyle(.white).padding(5)
                            .background(album.severity.color, in: Circle()).padding(7)
                            .help(album.diagnostics.map(\.message).joined(separator: "\n"))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if hovered {
                        CoverButton(symbol: "trash.fill") { model.delete(album) }
                        .padding(8)
                        .help("Supprimer de la carte… (une confirmation est demandée)")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    let playing = player.albumFolder == album.folder
                    if hovered || playing {
                        CoverButton(symbol: playing && player.isPlaying ? "pause.fill" : "play.fill", tint: .accentColor, side: 38) {
                            if playing { player.toggle() } else { player.play(in: album) }
                        }
                        .padding(8)
                    }
                }
                .shadow(color: .black.opacity(hovered ? 0.5 : 0.3), radius: hovered ? 12 : 5, y: hovered ? 6 : 2)
                .scaleEffect(hovered ? 1.025 : 1)
                .animation(.easeOut(duration: 0.15), value: hovered)
            VStack(alignment: .leading, spacing: 1) {
                Text(album.displayName).font(.callout.weight(.medium)).lineLimit(1)
                Text([album.displayArtist, album.year].filter { !$0.isEmpty }.joined(separator: " · ").isEmpty ? " "
                     : [album.displayArtist, album.year].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(model.relativePath(album))
    }
}

/// One album of the list view.
struct AlbumRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let album: Album
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnail(image: model.thumbnails[album.folder], side: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.displayName).fontWeight(.medium).lineLimit(1)
                Text(album.displayArtist.isEmpty ? "Artiste inconnu" : album.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if player.albumFolder == album.folder {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(Color.accentColor)
            }
            Group {
                Text(album.year).frame(width: 50, alignment: .trailing)
                Text(counted(album.tracks.count, "piste", "pistes")).frame(width: 80, alignment: .trailing)
                Text(AppModel.size(AppModel.bytes(album))).frame(width: 80, alignment: .trailing)
            }
            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            Group {
                if album.severity >= .warning {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(album.severity.color)
                        .help(album.diagnostics.map(\.message).joined(separator: "\n"))
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green.opacity(0.7))
                }
            }
            .frame(width: 24)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(hovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

/// Editable copy of an album's text tags.
struct TagDraft {
    struct Row: Identifiable {
        var id: URL { url }
        let url: URL
        let editable: Bool
        var number: String
        var title: String
        var artist: String
    }
    var album: String
    var albumArtist: String
    var year: String
    var rows: [Row]

    /// With `suggest`, tracks without a title or artist get a proposal: the title from the file name,
    /// the artist when all the other tracks share one. Nothing is written until the user saves.
    init(_ album: Album, suggest: Bool = false) {
        self.init(stored: album)
        guard suggest else { return }
        let artists = Set(album.tracks.map(\.artist).filter { !$0.isEmpty })
        let common = artists.count == 1 ? artists.first! : ""
        for index in rows.indices where rows[index].editable {
            if rows[index].artist.isEmpty { rows[index].artist = common }
            if rows[index].title.isEmpty {
                rows[index].title = TitleGuess.title(fileName: rows[index].url.lastPathComponent, artist: rows[index].artist)
            }
        }
    }

    private init(stored album: Album) {
        self.album = album.displayName == album.folder.lastPathComponent && album.tracks.allSatisfy({ $0.album.isEmpty }) ? "" : album.displayName
        albumArtist = album.tracks.map(\.albumArtist).first { !$0.isEmpty } ?? ""
        year = album.year
        rows = album.tracks.map { Row(url: $0.url, editable: $0.kind.isWritable, number: $0.trackNumber, title: $0.title, artist: $0.artist) }
    }

    /// Copies an official release into the table; nothing is written until the user saves.
    mutating func apply(_ details: ReleaseDetails, to source: Album) {
        if !details.title.isEmpty { album = details.title }
        if !details.artist.isEmpty { albumArtist = details.artist }
        if !details.year.isEmpty { year = details.year }
        let matches = details.match(source.tracks)
        for index in rows.indices where rows[index].editable {
            guard let track = matches[rows[index].url] else { continue }
            if !track.title.isEmpty { rows[index].title = track.title }
            if !track.artist.isEmpty { rows[index].artist = track.artist }
            rows[index].number = String(track.position)
        }
    }

    /// The artist all the tracks share, if there is one.
    var commonArtist: String? {
        let artists = Set(rows.map(\.artist).filter { !$0.isEmpty })
        return artists.count == 1 ? artists.first : nil
    }

    /// Only the fields the user changed become part of the edit.
    func edit(from original: TagDraft) -> AlbumEdit {
        var edit = AlbumEdit()
        if album != original.album { edit.album = album }
        if albumArtist != original.albumArtist { edit.albumArtist = albumArtist }
        if year != original.year { edit.year = year }
        for (row, old) in zip(rows, original.rows) {
            var change = AlbumEdit.TrackEdit()
            if row.number != old.number { change.trackNumber = row.number }
            if row.title != old.title { change.title = row.title }
            if row.artist != old.artist { change.artist = row.artist }
            if change.trackNumber != nil || change.title != nil || change.artist != nil { edit.tracks[row.url] = change }
        }
        return edit
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let album: Album
    @State private var draft: TagDraft
    @State private var coverTargeted = false

    init(album: Album) {
        self.album = album
        _draft = State(initialValue: TagDraft(album, suggest: true))
    }

    /// True when the table differs from what is on the card (typed by the user or proposed).
    private var hasUnsavedTags: Bool {
        let edit = draft.edit(from: TagDraft(album))
        return edit.album != nil || edit.albumArtist != nil || edit.year != nil || !edit.tracks.isEmpty
    }

    private var chosen: Data? { model.chosenCovers[album.folder] }

    /// "14 pistes · 52 min · FLAC · 312 Mo"
    private var facts: String {
        let minutes = album.tracks.reduce(0) { $0 + $1.lengthMilliseconds } / 60_000
        let duration = minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))" : "\(minutes) min"
        let formats = Set(album.tracks.map { $0.url.pathExtension.uppercased() }).sorted().joined(separator: " + ")
        let bytes = album.tracks.reduce(Int64(0)) { $0 + $1.fileSize }
        return [counted(album.tracks.count, "piste", "pistes"), duration, formats, AppModel.size(bytes)].joined(separator: " · ")
    }

    private var coverCaption: String {
        if let chosen {
            let info = ImageInspector.inspect(chosen)
            return "Nouvelle image \(info.width)×\(info.height), pas encore enregistrée"
        }
        guard let picture = album.mainPicture else { return "Pas de pochette" }
        let size = ByteCountFormatter.string(fromByteCount: Int64(picture.byteCount), countStyle: .file)
        return "\(picture.info.width)×\(picture.info.height) · \(picture.info.formatLabel) · \(size)"
    }

    private var fixable: Bool {
        [DiagnosticCode.coverTooLarge, .coverTooHeavy, .coverPartial, .needsConversion, .coverDamaged, .coverInconsistent]
            .contains(where: album.has)
    }

    private var cover: some View {
        VStack(spacing: 6) {
            CoverThumbnail(image: chosen.flatMap { Thumbnails.make($0, maxSide: 600) } ?? model.thumbnails[album.folder], side: 230)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                .overlay {
                    if coverTargeted || album.mainPicture == nil && chosen == nil {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(coverTargeted ? Color.accentColor : Color.secondary.opacity(0.4),
                                          style: StrokeStyle(lineWidth: coverTargeted ? 3 : 1, dash: coverTargeted ? [] : [5]))
                    }
                }
                .onDrop(of: Drops.types, isTargeted: $coverTargeted) { providers in
                    Drops.imageData(from: providers) { data in
                        if let data {
                            model.setChosenCover(data, for: album)
                        } else {
                            model.message = "Impossible de récupérer cette image. Déposez un fichier image ou une image depuis une page web."
                        }
                    }
                    return true
                }
                .help("Déposez une image ici pour changer la pochette")
        }
    }

    /// With every label when there is room, icons only otherwise.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            actions(compact: false)
            actions(compact: true)
        }
    }

    @ViewBuilder
    private func actions(compact: Bool) -> some View {
        if compact { actionRow(compact: true).labelStyle(.iconOnly) } else { actionRow(compact: false) }
    }

    private func actionRow(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                if player.albumFolder == album.folder { player.toggle() } else { player.play(in: album) }
            } label: {
                if player.albumFolder == album.folder {
                    Label(player.isPlaying ? "Pause" : "Reprendre", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                } else {
                    Label("Lire", systemImage: "play.fill")
                }
            }
                .buttonStyle(.pill(chosen == nil && !fixable ? .primary : .secondary))
                .disabled(!album.tracks.contains(where: Player.canPlay))
            if chosen != nil {
                Button("Enregistrer cette pochette") { model.fix(album) }.buttonStyle(.pill(.primary))
                Button("Annuler") { model.chosenCovers[album.folder] = nil }
            } else if fixable {
                Button { model.fix(album) } label: { Label("Corriger", systemImage: "wand.and.stars") }
                    .buttonStyle(.pill(.primary))
            } else if album.severity != .ok {
                Button { model.fix(album) } label: { Label("Corriger", systemImage: "wand.and.stars") }
            }
            PopMenu(items: [
                PopItem(title: "Chercher une pochette en ligne…", icon: "magnifyingglass") { model.searchAlbum = album },
                PopItem(title: "Choisir une image sur le Mac…", icon: "photo.on.rectangle") { model.chooseCover(for: album) },
            ]) { Label("Pochette", systemImage: "photo") }
            .help("Changer la pochette")
            PopMenu(items: [
                PopItem(title: "Compléter les tags depuis MusicBrainz…", icon: "text.badge.checkmark") { model.tagSearchAlbum = album },
                PopItem(title: "Afficher dans le Finder", icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([album.folder]) },
                PopItem(title: "Supprimer de la carte…", icon: "trash", destructive: true, dividerBefore: true) { model.delete(album) },
            ]) { Label("Plus", systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 18) }
            .help("Autres actions")
        }
        .controlSize(.large)
        .fixedSize()
    }

    /// Blurred cover behind the top of the page, fading into the window.
    private var backdrop: some View {
        ZStack {
            if let image = chosen.flatMap({ Thumbnails.make($0, maxSide: 200) }) ?? model.thumbnails[album.folder] {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity).frame(height: 420).blur(radius: 70).opacity(0.55).clipped()
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(height: 420)
        .allowsHitTesting(false)
    }

    private var navigation: some View {
        let list = model.visibleAlbums
        let index = list.firstIndex { $0.id == album.id }
        return HStack(spacing: 8) {
            Button { model.selection = nil } label: { Label("Tous les albums", systemImage: "square.grid.2x2") }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if let index {
                Text("Album \(index + 1) sur \(list.count)").font(.callout).foregroundStyle(.secondary).padding(.trailing, 4)
                Button { model.step(-1) } label: { Label("Précédent", systemImage: "chevron.left") }
                    .disabled(index == 0)
                    .help(index > 0 ? "Album précédent : \(list[index - 1].displayName)" : "Premier album")
                Button { model.step(1) } label: {
                    HStack(spacing: 5) { Text("Suivant"); Image(systemName: "chevron.right") }
                }
                .disabled(index + 1 >= list.count)
                .help(index + 1 < list.count ? "Album suivant : \(list[index + 1].displayName)" : "Dernier album")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 28) {
            cover
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    if album.diagnostics.isEmpty {
                        Label("Prêt pour la voiture", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    ForEach(album.diagnostics) { diagnostic in
                        Label { Text(diagnostic.message) } icon: {
                            Image(systemName: diagnostic.severity == .info ? "info.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(diagnostic.severity.color)
                        }
                    }
                    ForEach(album.unreadable, id: \.self) { url in
                        Label("Fichier illisible, laissé intact : \(url.lastPathComponent)", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                    if album.has(.needsConversion), model.converter == nil {
                        Text(Converter.installHint).foregroundStyle(.secondary)
                    }
                    if album.has(.missingTags) {
                        Text("Les titres et artistes manquants sont proposés ci-dessous, d'après les noms de fichiers. Vérifiez-les, puis « Enregistrer ».")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if chosen != nil {
                        Text("La nouvelle image sera réduite à \(Cover.maxSide) px et écrite dans chaque piste, après confirmation.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout.weight(.medium))
                Text(album.displayName).font(.system(size: 38, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                if !album.displayArtist.isEmpty {
                    Text(album.displayArtist).font(.title2).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(facts + " · pochette " + coverCaption.prefix(1).lowercased() + coverCaption.dropFirst())
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Text(model.relativePath(album)).font(.caption).foregroundStyle(.tertiary).textSelection(.enabled).lineLimit(1)
                actions.padding(.top, 12)
            }
            Spacer(minLength: 0)
        }
    }

    private func field(_ label: String, _ prompt: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private var albumFields: some View {
        HStack(alignment: .bottom, spacing: 12) {
            field("Album", "Album", $draft.album)
            field("Artiste de l'album", "Vide sur la carte", $draft.albumArtist)
            if draft.albumArtist.isEmpty, let artist = draft.commonArtist {
                Button("Mettre « \(artist) »") { draft.albumArtist = artist }.fixedSize()
            }
            field("Année", "Année", $draft.year).frame(width: 80)
        }
    }

    private var trackList: some View {
        let tracks = Dictionary(uniqueKeysWithValues: album.tracks.map { ($0.url, $0) })
        return VStack(spacing: 2) {
            HStack(spacing: 10) {
                Text("").frame(width: 30)
                Text("N°").frame(width: 36, alignment: .leading)
                Text("Titre").frame(maxWidth: .infinity, alignment: .leading)
                Text("Artiste").frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "clock").frame(width: 50, alignment: .trailing)
            }
            .font(.caption.weight(.semibold)).textCase(.uppercase).kerning(0.5).foregroundStyle(.tertiary)
            .padding(.horizontal, 12).padding(.bottom, 6)
            Divider().padding(.bottom, 4)
            ForEach($draft.rows) { $row in
                if let track = tracks[row.url] { TrackRow(row: $row, track: track, album: album) }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                navigation
                header
                albumFields
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Pistes").font(.title3.weight(.semibold))
                        Text("cliquez sur un numéro, un titre ou un artiste pour le modifier").font(.caption).foregroundStyle(.tertiary)
                        Spacer()
                        Button("Compléter depuis MusicBrainz…") { model.tagSearchAlbum = album }.controlSize(.regular)
                    }
                    trackList
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) { backdrop }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasUnsavedTags {
                HStack(spacing: 10) {
                    Image(systemName: "pencil.circle.fill").foregroundStyle(Color.accentColor)
                    Text("Modifications non enregistrées").font(.callout.weight(.medium))
                    Spacer()
                    Button("Rétablir") { draft = TagDraft(album) }
                    Button("Enregistrer") { model.saveTags(draft.edit(from: TagDraft(album)), for: album) }
                        .keyboardShortcut("s")
                        .buttonStyle(.pill(.primary))
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .onChange(of: album.tracks.map { [$0.title, $0.artist, $0.album, $0.albumArtist, $0.trackNumber, $0.year] }) {
            draft = TagDraft(album, suggest: true)     // The album was re-read after a write.
        }
        .onChange(of: model.tagProposals[album.folder]) { _, details in
            guard let details else { return }
            draft.apply(details, to: album)
            model.tagProposals[album.folder] = nil
        }
    }
}

/// One track of the album page: play on the left, then its editable number, title and artist.
struct TrackRow: View {
    @EnvironmentObject var player: Player
    @Binding var row: TagDraft.Row
    let track: Track
    let album: Album
    @State private var hovered = false

    var body: some View {
        let current = player.isCurrent(track)
        let playable = Player.canPlay(track)
        HStack(spacing: 10) {
            Button {
                if current { player.toggle() } else { player.play(track, in: album) }
            } label: {
                Group {
                    if current && player.isPlaying && !hovered {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: true).foregroundStyle(Color.accentColor)
                    } else {
                        Image(systemName: current && player.isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(current ? Color.accentColor : hovered ? Color.primary : Color.primary.opacity(0.25))
                    }
                }
                .frame(width: 30, height: 30)
                .background(hovered && playable ? Color.primary.opacity(0.1) : .clear, in: Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!playable)
            .help(playable ? "Écouter \(row.url.lastPathComponent)" : "macOS ne lit pas l'OGG : convertissez l'album en MP3 pour l'écouter")
            Group {
                TextField("N°", text: $row.number).frame(width: 36).foregroundStyle(.secondary).monospacedDigit()
                TextField(row.url.lastPathComponent, text: $row.title).font(.body.weight(.medium))
                    .foregroundStyle(current ? Color.accentColor : .primary)
                TextField("Artiste", text: $row.artist).foregroundStyle(.secondary)
            }
            .textFieldStyle(.plain)
            .disabled(!row.editable)
            Text(Player.clock(Double(track.lengthMilliseconds) / 1000))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(current ? Color.accentColor.opacity(0.13) : hovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .onHover { hovered = $0 }
        .help(row.url.lastPathComponent)
    }
}
