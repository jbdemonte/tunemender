import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TuneMenderCore

/// The sections of the settings window.
enum SettingsPane: String, CaseIterable, Identifiable {
    case car, send, online, collection, visual, sound, general

    var id: String { rawValue }

    /// The key under which the section shown is remembered; set it before opening the window to land on one.
    static let key = "settingsPane"
    /// The profile the Player pane edits; set it before opening the window to land on one.
    static let profileKey = "settingsProfile"

    var title: String {
        switch self {
        case .car: return L("Player")
        case .send: return L("Sending to the drive")
        case .online: return L("Online search")
        case .collection: return L("Collection")
        case .visual: return L("Visualizations")
        case .sound: return L("Sound")
        case .general: return L("General")
        }
    }

    var subtitle: String {
        switch self {
        case .car: return L("What will read the drive: the formats it plays and the size of covers it shows.")
        case .send: return L("How the albums of your collection reach the drive.")
        case .online: return L("What TuneMender looks up on the Internet, and what it sends there.")
        case .collection: return L("How your music is gathered.")
        case .visual: return L("What the music looks like while it plays, and how to add visualizations of your own.")
        case .sound: return L("Where the player sends its sound, and how it sounds.")
        case .general: return L("The language and how the application behaves.")
        }
    }

    var icon: String {
        switch self {
        case .car: return "hifispeaker.fill"
        case .send: return "sdcard.fill"
        case .online: return "globe"
        case .collection: return "music.note.house.fill"
        case .visual: return "waveform"
        case .sound: return "slider.horizontal.3"
        case .general: return "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .car: return .brand
        case .send: return .brandWarm
        case .online: return .blue
        case .collection: return .collection
        case .visual: return .pink
        case .sound: return .purple
        case .general: return .gray
        }
    }
}

/// The settings window: sections on the left, the chosen one on the right.
struct SettingsView: View {
    /// The window the settings are shown in, once they have been.
    @MainActor static weak var window: NSWindow?

    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var visual: Visual
    @AppStorage(SettingsPane.key) private var pane = SettingsPane.car

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPane.allCases) { item in
                    PaneRow(item: item, selected: pane == item) { pane = item }
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 220)
            .background(Color.primary.opacity(0.05))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: pane.icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(pane.tint.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pane.title).font(.system(size: 28, weight: .bold))
                        Text(pane.subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 4)
                Group {
                    switch pane {
                    case .car:
                        // The profile sets how the albums of the queue are converted: it waits for the end.
                        if model.transfer.isActive { Notice(symbol: "lock.fill", text: model.driveLockedMessage).padding(.horizontal, 24).padding(.top, 12) }
                        CarSettings().disabled(model.transfer.isActive)
                    case .send: SendSettings()
                    case .online: OnlineSettings()
                    case .collection: CollectionSettings(library: model.library)
                    case .visual: VisualSettings()
                    case .sound: SoundSettings(player: model.player)
                    case .general: GeneralSettings()
                    }
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // As wide as the grouped form grows (it centres itself past that), and as tall as wished:
        // long texts wrap whole, nothing is cut.
        .frame(width: 960).frame(minHeight: 620, idealHeight: 620, maxHeight: .infinity)
        .tint(Color.brand)
        .buttonStyle(.pill)
        .focusEffectDisabled()
        .background(SettingsWindowMark())
        // A Classic window or an import asked for the skins: their page, even when this window was
        // already open on another one, or came up before the stored page was read again.
        .onAppear { if visual.classicSettingsAsked > visual.classicSettingsShown { pane = .visual } }
        .onChange(of: visual.classicSettingsAsked) { _, _ in pane = .visual }
    }
}

/// Notes the settings window, so that it can leave with the main window when the application quits.
private struct SettingsWindowMark: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            SettingsView.window = window
            // SwiftUI leaves the settings window at one size: it can be made taller by hand.
            window.styleMask.insert(.resizable)
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

/// One skin of the list: a click anywhere on its mark or its name chooses it; its report beside it;
/// the trash shows under the pointer (and "Remove" is in the row's menu, for the keyboard).
private struct ClassicSkinRow: View {
    let title: String
    let chosen: Bool
    let choose: () -> Void
    var report: (() -> Void)?
    var remove: (() -> Void)?
    @State private var hovered = false

    #if DEBUG
    /// TUNEMENDER_HOVER_SKIN=<name> shows that row as under the pointer, for screen captures.
    init(title: String, chosen: Bool, choose: @escaping () -> Void, report: (() -> Void)? = nil, remove: (() -> Void)? = nil) {
        self.title = title; self.chosen = chosen; self.choose = choose; self.report = report; self.remove = remove
        _hovered = State(initialValue: ProcessInfo.processInfo.environment["TUNEMENDER_HOVER_SKIN"] == title)
    }
    #endif

    var body: some View {
        HStack(spacing: 10) {
            Button(action: choose) {
                HStack(spacing: 10) {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen ? Color.brand : Color.secondary)
                        .accessibilityHidden(true)
                    Text(title).fontWeight(chosen ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            if let report { Button(L("Report…"), action: report) }
            if let remove {
                RoundIconButton(icon: "trash", help: L("Remove"), side: 28, action: remove)
                    .opacity(hovered ? 1 : 0)
                    .allowsHitTesting(hovered)
                    .accessibilityHidden(!hovered)
            } else if report != nil {
                // The reports in one column, with or without a trash beside them.
                Color.clear.frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(hovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, -6)
        .onHover { hovered = $0 }
        .contextMenu {
            Button(L("Use"), action: choose).disabled(chosen)
            if let report { Button(L("Report…"), action: report) }
            if let remove { Divider(); Button(L("Remove"), role: .destructive, action: remove) }
        }
    }
}

private struct PaneRow: View {
    let item: SettingsPane
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: item.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(item.tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(item.title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color.primary.opacity(selected ? 0.12 : hovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// The explanation under a group of settings.
extension Compressor.Quality {
    /// The word that goes with the bitrate.
    var label: String {
        switch self {
        case .k128: return L("Compact")
        case .k192: return L("High")
        case .k256: return L("Very high")
        case .k320: return L("Excellent")
        }
    }
}

func note(_ text: String) -> some View {
    // From the left, over the whole width: a footer is set to the right by the form, which broke lines oddly.
    Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
}

/// The profiles and what they do. Choosing one here edits it: each drive has its own, chosen from its tile.
struct CarSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmRemoval = false
    @AppStorage(SettingsPane.profileKey) private var settingsProfile = ""

    /// The profile this pane changes: the one asked for, else the open media's, else the first.
    private var selectedID: UUID {
        if let id = UUID(uuidString: settingsProfile), model.profiles.contains(where: { $0.id == id }) { return id }
        if model.profiles.contains(where: { $0.id == model.activeProfileID }) { return model.activeProfileID }
        return model.profiles.first?.id ?? Profile.plainCopy.id
    }
    private var index: Int { model.profiles.firstIndex { $0.id == selectedID } ?? 0 }
    private var selection: Binding<UUID> {
        Binding(get: { selectedID }, set: { settingsProfile = $0.uuidString })
    }

    /// The usual values, plus the current one when it is not among them.
    private func choices(_ usual: [Int], with current: Int) -> [Int] { Array(Set(usual + [current])).sorted() }

    /// Whether the player reads a format: off, it is converted to MP3.
    private func reads(_ kind: AudioKind) -> Binding<Bool> {
        Binding(get: { model.profiles[index].reads(kind) },
                set: { on in if on { model.profiles[index].reads.insert(kind) } else { model.profiles[index].reads.remove(kind) } })
    }

    /// A switch and the line that says what it does.
    private func explained(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        let profile = $model.profiles[index]
        Form {
            Section {
                Picker(L("Profile to edit"), selection: selection) {
                    ForEach(model.profiles) { Text($0.name).tag($0.id) }
                }
                TextField(L("Name"), text: profile.name)
                HStack {
                    PopMenu(items: Profile.Preset.allCases.map { preset in
                        PopItem(title: L("%1$@ — %2$@", preset.title, preset.summary), icon: "hifispeaker.fill") {
                            model.addProfile(preset: preset)
                            settingsProfile = model.profiles.last!.id.uuidString
                        }
                    } + [PopItem(title: L("Custom"), icon: "slider.horizontal.3", dividerBefore: true) {
                        model.addProfile()
                        settingsProfile = model.profiles.last!.id.uuidString
                    }]) {
                        Label(L("New"), systemImage: "plus")
                    }
                    .fixedSize()
                    Button {
                        model.addProfile(copying: model.profiles[index])
                        settingsProfile = model.profiles.last!.id.uuidString
                    } label: {
                        Label(L("Duplicate"), systemImage: "plus.square.on.square")
                    }
                    Spacer()
                    Button(role: .destructive) { confirmRemoval = true } label: { Label(L("Delete"), systemImage: "trash") }
                        .buttonStyle(.pill(.destructive))
                        .disabled(model.profiles.count < 2)
                }
            } header: { Text(L("Profile")) } footer: {
                note(L("Choose the profile to change here. Each drive keeps its own, chosen with the gear on its tile."))
            }
            Section {
                Toggle(isOn: profile.convertsFormats) {
                    explained(L("Convert the formats the player does not read"),
                              L("Unread formats become MP3 on the way to the drive, and are pointed out there."))
                }
                Group {
                    Toggle("MP3", isOn: .constant(true)).disabled(true)
                    ForEach([AudioKind.flac, .m4a, .ogg], id: \.self) { kind in Toggle(kind.label, isOn: reads(kind)) }
                    Picker(L("Quality of the MP3s produced"), selection: profile.audioQuality) {
                        ForEach(Compressor.Quality.allCases, id: \.self) { Text($0.label + " · " + L("%@ kbit/s", "\($0.kbps)")).tag($0) }
                    }
                }
                .disabled(!profile.wrappedValue.convertsFormats)
                // Only from a bitrate above the one produced: at or below it, encoding again gains nothing.
                let above = [128, 192, 256, 320].filter { $0 > profile.wrappedValue.audioQuality.kbps }
                Toggle(isOn: profile.shrinkMP3) {
                    explained(L("Re-encode large MP3s"),
                              L("MP3s above the bitrate chosen are made lighter, which can cost a little sound quality."))
                }
                .disabled(above.isEmpty)
                if !above.isEmpty {
                    Picker(L("From"), selection: profile.mp3ThresholdKbps) {
                        ForEach(choices(above, with: profile.wrappedValue.mp3ThresholdKbps), id: \.self) {
                            Text(L("%@ kbit/s", "\($0)")).tag($0)
                        }
                    }
                    .disabled(!profile.wrappedValue.shrinkMP3)
                }
            } header: { Text(L("Formats")) } footer: {
                note(L("The formats ticked here are the ones the player reads; the others become MP3. If you do not know, keep MP3 alone: it plays everywhere."))
            }
            Section {
                Toggle(isOn: profile.resizesCovers) {
                    explained(L("Limit the size and weight of covers"),
                              L("Covers above the limits are pointed out, then made smaller when fixed or sent."))
                }
                Toggle(isOn: profile.embedsCovers) {
                    explained(L("Put the cover inside every file"),
                              L("The album's cover goes into each track; a missing or differing cover is pointed out."))
                }
                Group {
                    Picker(L("Maximum size"), selection: profile.coverMaxSide) {
                        ForEach(choices([500, 600, 800, 1000, 1200, 1500], with: profile.wrappedValue.coverMaxSide), id: \.self) {
                            Text(L("%1$@ × %2$@ px", "\($0)", "\($0)")).tag($0)
                        }
                    }
                    Picker(L("Maximum weight of a cover"), selection: profile.coverMaxKilobytes) {
                        ForEach(choices([0, 100, 200, 300, 500, 1000], with: profile.wrappedValue.coverMaxKilobytes), id: \.self) {
                            Text($0 == 0 ? L("No limit") : L("%@ KB", "\($0)")).tag($0)
                        }
                    }
                    Toggle(L("Also normalize covers that are already displayed"), isOn: profile.normalizeAllCovers)
                }
                .disabled(!profile.wrappedValue.resizesCovers)
            } header: { Text(L("Covers")) } footer: {
                note(L("“Fix” shrinks covers that are larger or heavier. With normalization, “Fix all” also rewrites those already displayed, in the safest format."))
            }
            Section {
                Toggle(isOn: profile.completesTags) {
                    explained(L("Complete and standardize the tags"),
                              L("Missing titles and artists are filled in, album names made consistent, and tags written when sent."))
                }
                Toggle(isOn: profile.renamesFiles) {
                    explained(L("Rename folders and files"),
                              L("Albums are sent in folders named after them, their files numbered “01 - Title.mp3”."))
                }
                Toggle(isOn: profile.removesJunk) {
                    explained(L("Remove unwanted files"),
                              L("Hidden macOS files and files that are not music are pointed out, and can be deleted from the drive."))
                }
                Group {
                    Toggle(L("Write the tags of MP3s in ID3v2.3"), isOn: profile.id3v23)
                    Toggle(L("Tell apart the albums of the same title"), isOn: profile.distinctTitles)
                }
                .disabled(!profile.wrappedValue.completesTags)
            } header: { Text(L("Tags and files")) } footer: {
                note(L("ID3v2.3 is the version of tags the most players read: turn it on if titles or covers do not show on yours."))
                note(L("Some cars play two albums of the same title as one, tracks mixed. With “Tell apart” on, such albums are pointed out on the drive and “Fix” gives each a name of its own, such as “Greatest Hits (Queen)”. Your collection is not changed."))
            }
        }
        .confirmationDialog(L("Delete the profile “%@”?", "\(model.profiles[index].name)"), isPresented: $confirmRemoval) {
            Button(L("Delete"), role: .destructive) {
                let removed = selectedID
                model.removeProfile(removed)
                settingsProfile = (model.profiles.first?.id ?? Profile.plainCopy.id).uuidString
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text(L("The profile leaves the list. A drive that used it is copied as it is, until another is chosen.")) }
    }
}

struct SendSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker(L("Format"), selection: model.$sendNameSeparator) {
                    ForEach(LibrarySender.separators, id: \.value) { choice in Text(choice.example).tag(choice.value) }
                }
            } header: { Text(L("File names")) } footer: {
                note(L("Files sent from the collection are renamed this way on the drive, number first so that the car keeps the album's order."))
            }
            Section {
                Toggle(L("Complete online what is missing"), isOn: model.$completeOnline)
            } header: { Text(L("Incomplete albums")) } footer: {
                note(L("An album sent without some titles, its year or its cover is looked up on MusicBrainz. What is found goes into the copy on the drive; your collection is not modified."))
            }
        }
    }
}

struct OnlineSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Services"), value: "MusicBrainz, Cover Art Archive")
                LabeledContent(L("What is sent"), value: L("Album title and artist, then the identifier of the album found"))
            } header: { Text(L("Covers and information")) } footer: {
                note(L("No file and no listening history is sent. A search you start goes out at once; the completion of albums before they are sent to a drive waits until you agreed once. The services are free, and MusicBrainz takes one request per second: a search over many albums takes time, and sending to the drive goes first."))
            }
            Section {
                TextField(L("Contact"), text: model.$contact, prompt: Text(L("address or website, optional")))
            } header: { Text(L("Identification")) } footer: {
                note(L("MusicBrainz asks applications to identify themselves. This contact goes with every request to MusicBrainz and the Cover Art Archive; left empty, only the application's name and version are sent."))
            }
        }
    }
}

/// The languages the interface is translated into, under the name each one gives itself.
enum AppLanguage {
    /// Setting that holds the language chosen; absent or empty, the application follows the system.
    static let key = "appLanguage"

    static let all: [(code: String, flag: String, name: String)] = [
        ("en", "🇬🇧", "English"), ("fr", "🇫🇷", "Français"), ("es", "🇪🇸", "Español"), ("pt-PT", "🇵🇹", "Português"),
        ("pt-BR", "🇧🇷", "Português (Brasil)"), ("de", "🇩🇪", "Deutsch"), ("it", "🇮🇹", "Italiano"), ("pl", "🇵🇱", "Polski"),
        ("nl", "🇳🇱", "Nederlands"), ("tr", "🇹🇷", "Türkçe"), ("id", "🇮🇩", "Bahasa Indonesia"), ("cs", "🇨🇿", "Čeština"),
        ("ro", "🇷🇴", "Română"), ("hu", "🇭🇺", "Magyar"), ("sv", "🇸🇪", "Svenska"), ("da", "🇩🇰", "Dansk"), ("nb", "🇳🇴", "Norsk bokmål"),
        ("fi", "🇫🇮", "Suomi"), ("ja", "🇯🇵", "日本語"), ("ko", "🇰🇷", "한국어"), ("zh-Hans", "🇨🇳", "简体中文"), ("zh-Hant", "🇹🇼", "繁體中文"),
        ("ru", "🇷🇺", "Русский"), ("th", "🇹🇭", "ไทย"), ("uk", "🇺🇦", "Українська"), ("el", "🇬🇷", "Ελληνικά"), ("vi", "🇻🇳", "Tiếng Việt"),
    ]

    /// The language the running application was started in: the choice only applies at the next launch.
    static let atLaunch = UserDefaults.standard.string(forKey: key) ?? ""

    /// Records the choice the way macOS expects it: the application's own list of preferred languages.
    static func choose(_ code: String) {
        if code.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set(code, forKey: key)
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        }
    }

    /// Starts a new copy of the application, then quits this one.
    @MainActor static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var visual: Visual
    @AppStorage(AppLanguage.key) private var language = ""
    @AppStorage("playerResume") private var resume = true
    @AppStorage("playerResumeLong") private var resumeLong = true
    @AppStorage("keepsHistory") private var keepsHistory = true
    @AppStorage(ScenePreviewSetting.key) private var animatesPreview = true
    @AppStorage("menuBarPlayer") private var menuBarPlayer = false
    @AppStorage("dockCover") private var dockCover = false
    @AppStorage("trackNotifications") private var trackNotifications = false
    /// The system refused the notifications: the setting went back off, and this says why.
    @State private var notificationsDenied = false

    /// Turning the notifications on asks the system first; refused, the switch goes back off.
    @MainActor private var notifications: Binding<Bool> {
        Binding(get: { trackNotifications }, set: { on in
            trackNotifications = on
            guard on else { return }
            notificationsDenied = false
            TrackAnnouncer.requestAuthorization { granted in
                guard !granted else { return }
                trackNotifications = false
                notificationsDenied = true
            }
        })
    }

    /// Where the ffmpeg in use comes from, in words.
    private static func origin(_ converter: Converter) -> String {
        switch converter.origin {
        case .chosen: return L("the one you chose")
        case .bundled: return L("supplied with TuneMender")
        case .system: return L("the one on this Mac")
        }
    }

    /// The licenses of what a release ships, when it ships something.
    private static var licenses: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/licenses")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var body: some View {
        Form {
            Section {
                Picker(L("Language"), selection: Binding(get: { language }, set: { AppLanguage.choose($0); language = $0 })) {
                    Text(L("System language")).tag("")
                    Divider()
                    ForEach(AppLanguage.all, id: \.code) { item in Text(item.flag + "  " + item.name).tag(item.code) }
                }
                if language != AppLanguage.atLaunch {
                    HStack {
                        Label(L("The language changes when TuneMender starts again."), systemImage: "arrow.clockwise")
                        Spacer()
                        Button(L("Relaunch now")) { AppLanguage.relaunch() }.disabled(model.isBusy)
                    }
                }
            } header: { Text(L("Language")) } footer: {
                note(L("The translations were not all checked by native speakers: corrections are welcome on the project's page."))
            }
            Section {
                LabeledContent("ffmpeg") {
                    if let converter = model.converter {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Self.origin(converter) + (converter.version.isEmpty ? "" : " · " + L("version %@", converter.version)))
                            Text(converter.ffmpeg.path).font(.caption).foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    } else {
                        Text(L("not found")).foregroundStyle(.orange)
                    }
                }
                // The path alone on its row, the whole width to be read; the buttons under it.
                TextField(L("Another ffmpeg"), text: model.$ffmpegPath, prompt: Text(L("optional") + " — /opt/homebrew/bin/ffmpeg"))
                    .onSubmit { model.detectConverter() }
                HStack {
                    Spacer()
                    Button(L("Choose…")) {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = false
                        panel.showsHiddenFiles = true
                        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
                        if panel.runModal() == .OK, let url = panel.url { model.ffmpegPath = url.path; model.detectConverter() }
                    }
                    Button(L("Look again")) { model.detectConverter() }
                }
                if let licenses = Self.licenses {
                    HStack {
                        Text(L("FFmpeg, LAME, Game Music Emu, libopenmpt and TagLib are free software supplied with TuneMender."))
                        Spacer()
                        Button(L("Licenses…")) { NSWorkspace.shared.open(licenses) }
                    }
                }
            } header: { Text(L("Conversion")) } footer: {
                note(Converter.bundled != nil
                     ? L("TuneMender converts to MP3 with ffmpeg, a separate program supplied with it: nothing to install. To use another ffmpeg, give its path.")
                     : L("TuneMender converts to MP3 with ffmpeg, which it does not include. It is looked for in the folders of Homebrew and MacPorts. To install it: brew install ffmpeg."))
            }
            Section {
                Toggle(L("Resume where I left off"), isOn: $resume)
                    .onChange(of: resume) { _, on in if !on { SessionKeeper.shared.forget() } }
                Toggle(L("Resume long tracks where they were left"), isOn: $resumeLong)
                Toggle(L("Keep a history of what I listen to"), isOn: $keepsHistory)
                    .help(L("The tracks you listen to are listed in History, most recent first. Off, nothing more is added; what is there stays until you clear it."))
                Toggle(L("Keep the detached player above other windows"), isOn: $visual.flyingOnTop)
                Toggle(L("Animate the visualization preview in the player"), isOn: $animatesPreview)
                Toggle(L("Show the player in the menu bar"), isOn: $menuBarPlayer)
                Toggle(L("Show the cover of the album on the Dock icon"), isOn: $dockCover)
                    .onChange(of: dockCover) { _, _ in model.refreshDockCover() }
                Toggle(L("Announce each new track with a notification"), isOn: notifications)
                if notificationsDenied {
                    note(L("Notifications are turned off for TuneMender in System Settings."))
                }
            } header: { Text(L("Player")) } footer: {
                note(L("At launch the player finds its queue and its place again, paused."))
            }
            Section {
                Picker(L("Display time"), selection: model.$toastSeconds) {
                    ForEach([3.0, 5.0, 8.0, 15.0, 30.0, 60.0] + ([3, 5, 8, 15, 30, 60].contains(model.toastSeconds) ? [] : [model.toastSeconds]), id: \.self) {
                        Text(L("%@ seconds", "\(Int($0))")).tag($0)
                    }
                }
            } header: { Text(L("Notifications")) } footer: {
                note(L("Notifications appear at the bottom right of the window, for instance after an album is deleted, then go away by themselves. A click closes them right away."))
            }
        }
    }
}

/// Where the player sends its sound: a card of its own, or the output of the Mac.
private struct PlayerOutputPicker: View {
    @ObservedObject var player: Player
    @AppStorage("playerOutput") private var output = ""
    /// The name of the card chosen, kept to show it in the list once it is gone.
    @AppStorage("playerOutputName") private var name = ""

    var body: some View {
        let devices = player.outputs.filter { $0.outputs > 0 }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // The kept name, or the one of a card that is there without outputs to give.
        let missingName = player.outputs.first { $0.uid == output }?.name ?? (name.isEmpty ? output : name)
        Picker(L("Sound output of the player"), selection: $output) {
            Text(L("Output of the system")).tag("")
            ForEach(devices) { device in
                Text(device.name).tag(device.uid)
            }
            // The chosen card is gone: it stays in the list, so that it is seen and can be chosen again.
            if player.outputMissing {
                Text(L("%@ (unplugged)", missingName)).tag(output)
            }
        }
        .onChange(of: output) { _, uid in
            name = player.outputs.first { $0.uid == uid }?.name ?? ""
            player.outputChanged()
        }
    }
}

/// The names the presets of the equaliser are shown with.
extension Equaliser.Preset {
    var title: String {
        switch self {
        case .flat: return L("Flat")
        case .bass: return L("More bass")
        case .treble: return L("More treble")
        case .loudness: return L("Loudness")
        case .vocal: return L("Voice")
        case .rock: return L("Rock")
        case .pop: return L("Pop")
        case .jazz: return L("Jazz")
        case .classical: return L("Classical")
        case .electronic: return L("Electronic")
        case .acoustic: return L("Acoustic")
        case .podcast: return L("Spoken word")
        }
    }
}

/// Settings → Sound: where the player sends its sound and how one track follows another.
struct SoundSettings: View {
    @ObservedObject var player: Player
    @AppStorage("retroLength") private var retroLength = 3
    @AppStorage("retroFade") private var retroFade = 8
    @AppStorage("playerFade") private var fade = 0.0
    @AppStorage("playerFadeInAlbum") private var fadesInAlbum = false
    @AppStorage("playerEvenVolume") private var evensVolume = false
    @AppStorage("playerSystemVoice") private var usesSystem = false
    @AppStorage("playerPauseOnUnplug") private var pauseOnUnplug = true

    init(player: Player) {
        _player = ObservedObject(wrappedValue: player)
    }

    var body: some View {
        Form {
            Section {
                PlayerOutputPicker(player: player)
                note(L("The rest of the Mac keeps its own output. If this one is unplugged, the music goes on through the system's."))
                Toggle(L("Pause when the headphones or the chosen output are unplugged"), isOn: $pauseOnUnplug)
                note(L("Otherwise the music goes on through the speakers of the Mac."))
            } header: { Text(L("Output")) }
            Section {
                Picker(L("Fade between tracks"), selection: $fade) {
                    Text(L("Off")).tag(0.0)
                    ForEach([1.0, 2, 3, 4, 6, 8, 10, 12], id: \.self) { Text(L("%@ seconds", "\(Int($0))")).tag($0) }
                }
                Toggle(L("Not inside an album"), isOn: Binding(get: { !fadesInAlbum }, set: { fadesInAlbum = !$0 })).disabled(fade == 0)
                Toggle(L("Even out the volume between tracks"), isOn: $evensVolume)
                    .onChange(of: evensVolume) { _, _ in player.evenVolumeChanged() }
                note(L("Tracks without a volume tag are measured the first time they play. Nothing is written in the files."))
            } header: { Text(L("Between tracks")) } footer: {
                note(L("With a fade, the end of a track and the start of the next play together for a few seconds. Without one, a track follows the other with no blank, as on the record."))
            }
            Section {
                Picker(L("Play a track that never ends for"), selection: $retroLength) {
                    ForEach(1...10, id: \.self) { Text(Duration.seconds($0 * 60).formatted(.units(allowed: [.minutes]))).tag($0) }
                }
                Picker(L("Then fade it out over"), selection: $retroFade) {
                    ForEach(0...20, id: \.self) { Text(Duration.seconds($0).formatted(.units(allowed: [.seconds]))).tag($0) }
                }
            } header: { Text(L("Console music")) }
            .onChange(of: retroLength) { _, _ in player.decoderSettingsChanged() }
            .onChange(of: retroFade) { _, _ in player.decoderSettingsChanged() }
            Section {
                // With no track the player's bar is hidden. Both sides of its panel are still needed here.
                if player.current == nil {
                    EqualiserButton(showsLabel: true)
                        .environmentObject(player)
                }
                // Set once: it has its place here, not among what is tried while listening.
                Toggle(L("Protect from distortion"),
                       isOn: Binding(get: { player.shaping.limiter },
                                     set: { on in
                                         var shaped = player.shaping
                                         shaped.limiter = on
                                         player.setShaping(shaped)
                                     }))
                note(L("Holds back the peaks that the equaliser or the preamp would push too far."))
                // The way back to the player of macOS, for a sound that goes wrong. The equaliser
                // and the sound shaping are played by TuneMender's engine alone: shown off and
                // left alone while one of them is at work.
                Toggle(L("Use the player of macOS instead"),
                       isOn: Binding(get: { usesSystem && !player.heardEqualiser.enabled && player.shaping.isNeutral }, set: { usesSystem = $0 }))
                    .disabled(player.heardEqualiser.enabled || !player.shaping.isNeutral)
                    .onChange(of: usesSystem) { _, _ in player.engineChanged() }
                note(L("TuneMender plays the music through its own sound engine. Turn this on only if something sounds wrong; the equaliser and the formats ffmpeg decodes keep TuneMender's engine."))
            }
        }
    }
}

// MARK: - Classic skins

/// A skin imported and read: what the report sheet shows. `skinID` is the identifier the JSON
/// report carries — nil for the built-in skin, which the store knows nothing about; `offered`
/// says the sheet also offers the skin, as it does after an import: "Use this skin" chooses it,
/// "Not now" only closes.
private struct ClassicSkinReported: Identifiable {
    let id = UUID()
    let name: String
    let report: ClassicSkinReport
    var skinID: String?
    var offered: Bool = false
}

/// A line said in an alert.
private struct ClassicSkinMessage: Identifiable {
    let id = UUID()
    let text: String
}

/// What the import of a skin gave, in a form that may cross to the main actor.
private struct ClassicSkinImported: Sendable {
    let item: ClassicSkinStore.Item
    let report: ClassicSkinReport
}

private enum ClassicSkinImport: Sendable {
    case imported(ClassicSkinImported)
    case refused(String)
}

/// Settings → Visualizations, under the scenes: which player the detached window shows, and the
/// Classic skins imported. A skin that cannot be read is explained here, and never blocks the player.
/// One section, placed inside the form of that pane: the sheets and alerts hang on it.
struct ClassicSkinSettings: View {
    @EnvironmentObject private var visual: Visual
    /// The screen's pixels per point: the preview never goes under one screen pixel per skin pixel,
    /// as the player's windows do not.
    @Environment(\.displayScale) private var displayScale
    @State private var items: [ClassicSkinStore.Item] = []
    @State private var importing = false
    @State private var message: ClassicSkinMessage?
    @State private var reported: ClassicSkinReported?
    @State private var removing: ClassicSkinStore.Item?

    var body: some View {
        Section {
            nativeRow
            builtInRow
            ForEach(items, id: \.id) { item in
                row(item)
            }
            if let problem = visual.classicProblem {
                Text(problem)
                    .font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack {
                Button { chooseAndImport() } label: {
                    Label(L("Import a Classic skin…"), systemImage: "square.and.arrow.down")
                }
                .disabled(importing)
                Spacer()
            }
            if let findSkins = URL(string: "https://skins.webamp.org/") {
                Link(destination: findSkins) {
                    Label(L("Find Classic skins on skins.webamp.org"),
                          systemImage: "arrow.up.right.square")
                }
            }
            Button { saveAuthorKit() } label: {
                Label(L("Save the author kit…"), systemImage: "paintbrush")
            }
            note(L("Templates of every picture of a Classic skin with their coordinates, and the built-in skin as a .wsz to start from."))
            // The size gauge: the value, the slider and the buttons, then the eight values to
            // click, then the idle window at that size when a skin is read.
            HStack {
                Text(L("Size of the Classic player"))
                    .id("classic-size")
                Spacer()
                Text(ClassicScale.title(visual.classicScale))
                    .font(.title3.monospacedDigit())
            }
            HStack(alignment: .top, spacing: 10) {
                Button {
                    stepScale(-0.5)
                } label: {
                    Image(systemName: "minus")
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .disabled(visual.classicScale <= 0.5)
                VStack(spacing: 2) {
                    // No label column: a form gives one to a labelled slider, and the track would
                    // shrink into the right half of the row.
                    Slider(value: $visual.classicScale, in: 0.5...4, step: 0.5) {
                        Text(L("Size of the Classic player"))
                    }
                    .labelsHidden()
                    scaleMarks
                }
                .padding(.top, 6)
                Button {
                    stepScale(0.5)
                } label: {
                    Image(systemName: "plus")
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .disabled(visual.classicScale >= 4)
            }
            if let skin = visual.loadedClassic {
                classicScalePreview(skin)
            }
            note(L("At 0.5×, one pixel of the skin is one pixel of a Retina screen: the size the players of the time had. Every half step is sharp on a Retina screen; on a screen whose resolution is scaled, the pictures are a little blurred whatever the size."))
            Toggle(isOn: $visual.classicHD) {
                explained(L("HD pictures"),
                          L("Some skins carry sharper pictures for large sizes and Retina screens. TuneMender uses them when the size and the screen ask for more detail than the original pictures hold."))
            }
            if let hdNote = classicHDNote {
                note(hdNote)
            }
            Toggle(isOn: $visual.classicFocusRing) {
                explained(L("Show keyboard focus in Classic windows"),
                          L("Tab moves between the buttons and sliders of a Classic window that has the keyboard; Space presses, the arrows move a slider."))
            }
            Toggle(isOn: $visual.classicSystemFont) {
                explained(L("Titles in the system font"),
                          L("The title of the main window is written with the font of the Mac instead of the skin's. Titles the skin's font cannot write always are."))
            }
        } header: {
            Text(L("Classic player skins"))
        } footer: {
            note(L("Skins made for the classic players of the late 1990s (.wsz files) dress the detached player. TuneMender reads their pictures only: nothing in a skin is ever run."))
        }
        .onAppear { reload() }
        // A skin dropped on the section goes through the same import as the button, one at a
        // time; the report of the last one is offered.
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            Drops.urls(from: providers) { urls in importDropped(urls) }
            return true
        }
        .sheet(item: $reported) { shownReport in
            ClassicSkinReportSheet(name: shownReport.name, report: shownReport.report, skinID: shownReport.skinID,
                                   // The "In use now" section, for the skin in use and only for
                                   // it: an import offer shows what was read, not what is drawn.
                                   inUse: shownReport.offered ? nil
                                       : ClassicSkinReportSheet.inUse(visual, skinID: shownReport.skinID),
                                   onUse: shownReport.offered ? ({
                                       // "Use this skin": the imported skin becomes the one in use.
                                       if let skinID = shownReport.skinID { visual.classicSkin = skinID }
                                       reported = nil
                                   }) : nil) {
                                       // "Not now" or "Close": the report only goes away.
                                       reported = nil
                                   }
        }
        // The skin the Finder handed over: the same choice, and the offer goes away with it.
        .sheet(item: $visual.classicImported) { offer in
            ClassicSkinReportSheet(name: offer.name, report: offer.report, skinID: offer.id,
                                   onUse: {
                                       visual.classicSkin = offer.id
                                       visual.classicImported = nil
                                   }) {
                                       // "Not now": the offer goes away, the skin in use stays.
                                       visual.classicImported = nil
                                   }
        }
        .confirmationDialog(removing.map { L("Remove the skin “%@”?", $0.name) } ?? "",
                            isPresented: isSet($removing), titleVisibility: .visible) {
            Button(L("Remove"), role: .destructive) { confirmRemoval() }
            Button(L("Cancel"), role: .cancel) { removing = nil }
        }
        .alert(L("Classic player skins"), isPresented: isSet($message)) {
            Button(L("OK")) { message = nil }
        } message: {
            Text(message?.text ?? "")
        }
    }

    /// The eight values under the slider, each centred under its notch, a click setting it; the
    /// current one in the accent colour.
    private var scaleMarks: some View {
        GeometryReader { geometry in
            let values = ClassicScale.values
            // The notches run from one end of the track to the other, about 3 points in from the
            // slider's frame (measured on macOS 26).
            let inset: CGFloat = 3
            let span = max(0, geometry.size.width - 2 * inset)
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                Button {
                    visual.classicScale = value
                } label: {
                    Text(ClassicScale.title(value))
                        .font(.caption.monospacedDigit())
                        .fontWeight(visual.classicScale == value ? .semibold : .regular)
                        .foregroundStyle(visual.classicScale == value ? Color.accentColor : Color.secondary)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .position(x: inset + span * CGFloat(index) / CGFloat(values.count - 1),
                          y: geometry.size.height / 2)
            }
        }
        .frame(height: 16)
    }

    /// The gauge's buttons: half a step up or down, kept inside the eight values.
    private func stepScale(_ delta: Double) {
        visual.classicScale = min(4, max(0.5, visual.classicScale + delta))
    }

    /// The idle window of the loaded skin at the chosen size: its real size on this screen in
    /// points, never wider than 550 points — then it says so under it. Drawn as the windows draw
    /// it now: with the skin's HD pictures once they are prepared (task 084), else its original
    /// pictures, kept sharp with no interpolation.
    private func classicScalePreview(_ skin: ClassicSkin) -> some View {
        let real = CGFloat(ClassicMainWindow.size.width) * max(visual.classicScale, 1 / max(1, displayScale))
        let width = min(real, 550)
        let height = width * CGFloat(ClassicMainWindow.size.height) / CGFloat(ClassicMainWindow.size.width)
        let shown = visual.classicShownSkin ?? skin
        return Group {
            if let image = Self.classicIdlePicture(shown, generation: visual.classicHDState.generation) {
                VStack(spacing: 6) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        // As the windows: enlarged without smoothing, reduced with it.
                        .interpolation(CGFloat(image.width) > width * max(1, displayScale) ? .high : .none)
                        .frame(width: width, height: height)
                        .padding(10)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    if width < real {
                        note(L("Shown smaller to fit here."))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        // Up to about 8 MB at 8×: not kept once the page is closed.
        .onDisappear { Self.idlePictureKept = nil }
    }

    /// The idle main window of `skin`: composed at 1×, or replayed at the skin's density when it
    /// carries prepared HD pictures, as the window's own renderer does. It is kept for its
    /// generation and density while the preview is up: at 8× it takes several buffers of about
    /// 8 MB to make, the REGION's mask is computed for it, and the page is drawn again at every
    /// change of `Visual`.
    private static func classicIdlePicture(_ skin: ClassicSkin, generation: Int) -> CGImage? {
        if let kept = idlePictureKept, kept.generation == generation, kept.density == skin.density {
            return kept.image
        }
        // REGION.TXT shapes the preview as it shapes the window.
        let mask = ClassicShape.mask(skin, .normal)
        guard skin.density > 1 else {
            var bitmap = ClassicMainWindow.compose(skin, ClassicMainState())
            if let mask { bitmap = transparentBlack(ClassicShape.apply(mask, to: bitmap)) }
            let image = ClassicMainView.image(from: bitmap)
            idlePictureKept = image.map { (generation, skin.density, $0) }
            return image
        }
        let drawing = ClassicMainWindow.drawing(skin, ClassicMainState())
        let renderer = ClassicHDRenderer()
        _ = renderer.render(drawing, skin: skin, identity: 0)
        let whole = ClassicRect(x: 0, y: 0, width: drawing.width, height: drawing.height)
        let rows = renderer.rows(whole)
        var pixels = rows.pixels
        if let mask {
            pixels.withUnsafeMutableBytes { bytes in
                ClassicShape.apply(mask, maskWidth: drawing.width, maskHeight: drawing.height,
                                   to: bytes, width: rows.width, height: rows.height, density: skin.density)
            }
        }
        // Straight alpha: a pixel the mask hides is transparent whatever its colour.
        let image = ClassicHDSurface.picture(Data(pixels), width: rows.width, height: rows.height)
        idlePictureKept = image.map { (generation, skin.density, $0) }
        return image
    }

    /// The pixels the mask made transparent, made transparent black: the 1× picture is declared
    /// premultiplied, where a colour under alpha 0 would show.
    private static func transparentBlack(_ bitmap: ClassicBitmap) -> ClassicBitmap {
        var pixels = bitmap.pixels
        for index in stride(from: 0, to: pixels.count - 3, by: 4) where pixels[index + 3] == 0 {
            pixels[index] = 0
            pixels[index + 1] = 0
            pixels[index + 2] = 0
        }
        return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
    }

    /// The last idle picture made, with the generation and the density it was made for; let go
    /// when the preview goes.
    @MainActor private static var idlePictureKept: (generation: Int, density: Int, image: CGImage)?

    /// A switch and the line that says what it does, as the profile toggles of `CarSettings`.
    private func explained(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The note under the HD toggle (B3): what the skin in use holds, and what the windows show of
    /// it now. Nil when the skin in use is the built-in one, the native player, or a skin that is
    /// not the one loaded — the note is only ever about the skin the windows draw with.
    private var classicHDNote: String? {
        guard !visual.classicSkin.isEmpty,
              visual.classicSkin != Visual.builtInClassicID,
              visual.loadedClassicID == visual.classicSkin,
              let skin = visual.loadedClassic
        else { return nil }
        var sentences: [String]
        if let hd = skin.hd, !hd.candidates.isEmpty {
            sentences = [L("This skin has HD pictures for %1$@ of its pictures, up to %2$@×.",
                           "\(hd.candidates.count)", "\(hd.largestDensity)")]
        } else {
            sentences = [L("This skin has no HD pictures.")]
        }
        guard visual.classicHD else {
            return sentences.joined(separator: " ")
        }

        let state = visual.classicHDState
        // ⌈t⌉: the ask rounded up, with a hair's breadth taken off first so that an ask of exactly
        // 2.0 — a Retina screen at size 1 — reads as 2, not 3.
        let ceilT = Int((state.wanted.asked - 0.000001).rounded(.up))
        let shown = state.shown
        let choices = state.choices

        // The state group: the first matching row, in the table's order.
        if state.preparing {
            sentences.append(L("Preparing them…"))
        } else if ceilT <= 1 {
            sentences.append(L("At this size on this screen, its original pictures are enough."))
        } else if shown == 1 && choices.contains(where: { !$0.failures.isEmpty }) {
            sentences.append(L("Its HD pictures could not be read: the original pictures are drawn."))
        } else if shown > 1 {
            sentences.append(L("Drawn now at %@×.", "\(shown)"))
        }

        // The enlarged group: some sheet got a picture smaller than the ask.
        if shown > 1, choices.contains(where: { choice in
            guard let used = choice.used else { return false }
            return used.density < ceilT
        }) {
            sentences.append(L("Some of its HD pictures are enlarged: the size and the screen ask for more than they hold."))
        }

        // The budget group.
        if state.wanted.budgetLimited {
            sentences.append(L("Drawn at a lower density to save memory."))
        }

        // The failures group: the first matching row, in the table's order.
        if shown > 1 {
            if choices.contains(where: { $0.used == nil && !$0.failures.isEmpty }) {
                sentences.append(L("Some HD pictures could not be read: the original pictures are drawn for them."))
            } else if choices.contains(where: { $0.used != nil && !$0.failures.isEmpty }) {
                sentences.append(L("Some HD pictures could not be read: another size of them is used."))
            }
        }
        // Whenever a variant failed, whichever row spoke (or none, at a size the original
        // pictures suit): the report names them.
        if choices.contains(where: { !$0.failures.isEmpty }) {
            sentences.append(L("The skin's report says which."))
        }
        return sentences.joined(separator: " ")
    }

    // MARK: Rows

    private var nativeRow: some View {
        ClassicSkinRow(title: L("TuneMender player"), chosen: visual.classicSkin.isEmpty) { visual.classicSkin = "" }
    }

    /// The skin the app draws itself: chosen like an imported one, its report shown like theirs,
    /// and never removed — there is no file to take away.
    private var builtInRow: some View {
        ClassicSkinRow(title: L("TuneMender Classic (built in)"), chosen: visual.classicSkin == Visual.builtInClassicID,
                       choose: { visual.classicSkin = Visual.builtInClassicID }, report: { showBuiltInReport() })
    }

    private func row(_ item: ClassicSkinStore.Item) -> some View {
        ClassicSkinRow(title: item.name, chosen: visual.classicSkin == item.id,
                       choose: { visual.classicSkin = item.id }, report: { showReport(item) }, remove: { removing = item })
    }

    /// Whether an optional state is set, as a binding the dialog and the alert take.
    private func isSet<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil },
                set: { if !$0 { value.wrappedValue = nil } })
    }

    private func reload() {
        items = visual.classicStore.items()
    }

    // MARK: Importing

    private func chooseAndImport() {
        let panel = NSOpenPanel()
        var types: [UTType] = [.zip]
        if let wsz = UTType(filenameExtension: "wsz") { types.append(wsz) }
        panel.allowedContentTypes = types
        panel.canChooseFiles = true
        // A folder unpacked like a skin is taken too: the store packs it into the .wsz it is.
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importOne(url)
    }

    /// Imports one `.wsz` or folder away from the main actor, then offers its report: the skin is
    /// not chosen at once — "Use this skin" in the sheet chooses it, "Not now" keeps the skin in
    /// use. A refused import shows its message, and the skin in use never changes.
    private func importOne(_ url: URL) {
        let store = visual.classicStore
        importing = true
        Task {
            let outcome = await Self.importOutcome(store, url)
            importing = false
            switch outcome {
            case .imported(let imported):
                reload()
                reported = ClassicSkinReported(name: imported.item.name, report: imported.report,
                                               skinID: imported.item.id, offered: true)
            case .refused(let text):
                message = ClassicSkinMessage(text: text)
            }
        }
    }

    /// The skins dropped on the section: each `.wsz`, `.zip` or folder goes through the same
    /// import path, one at a time, and the report of the last one is the one offered.
    private func importDropped(_ urls: [URL]) {
        let candidates = urls.filter { url in
            let kind = url.pathExtension.lowercased()
            let folder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return kind == "wsz" || kind == "zip" || folder
        }
        guard !candidates.isEmpty else { return }
        let store = visual.classicStore
        importing = true
        Task {
            var last: ClassicSkinReported?
            for url in candidates {
                switch await Self.importOutcome(store, url) {
                case .imported(let imported):
                    reload()
                    last = ClassicSkinReported(name: imported.item.name, report: imported.report,
                                               skinID: imported.item.id, offered: true)
                case .refused(let text):
                    message = ClassicSkinMessage(text: text)
                }
            }
            importing = false
            if let last { reported = last }
        }
    }

    /// One import, away from the main actor: the store checks the file or the folder fully before
    /// it keeps anything, so a refusal comes back with nothing half-kept.
    private static func importOutcome(_ store: ClassicSkinStore, _ url: URL) async -> ClassicSkinImport {
        await Task.detached(priority: .userInitiated) { () -> ClassicSkinImport in
            do {
                let imported = try store.importSkin(from: url)
                return .imported(ClassicSkinImported(item: imported.item, report: imported.report))
            } catch {
                return .refused(classicSkinImportMessage(error))
            }
        }.value
    }

    /// The report of the built-in skin, read from the code: every picture is there, so the sheet
    /// says the skin is compatible.
    private func showBuiltInReport() {
        reported = ClassicSkinReported(name: L("TuneMender Classic (built in)"), report: ClassicSkin.builtIn.report)
    }

    /// The report of a skin of the list, read again through the same checks as an import.
    private func showReport(_ item: ClassicSkinStore.Item) {
        let store = visual.classicStore
        let id = item.id
        Task {
            let skin = await Task.detached(priority: .userInitiated) { try? store.load(id) }.value
            guard let skin else {
                message = ClassicSkinMessage(text: L("This file could not be read as a Classic skin."))
                return
            }
            // The report only closes: the skin is already in the list and already chosen or not.
            reported = ClassicSkinReported(name: item.name, report: skin.report, skinID: item.id)
        }
    }

    // MARK: Removing

    private func confirmRemoval() {
        guard let item = removing else { return }
        removing = nil
        do {
            try visual.classicStore.remove(item.id)
            if visual.classicSkin == item.id { visual.classicSkin = "" }
            reload()
        } catch {
            message = ClassicSkinMessage(text: L("The skin could not be removed."))
        }
    }

    // MARK: The author kit

    /// Writes every file of the kit under "TuneMender Classic kit" in a folder the user chooses,
    /// away from the main actor, then shows the folder in the Finder. A file already there is
    /// replaced; nothing is written outside the folder chosen.
    private func saveAuthorKit() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Save")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let base = folder.appendingPathComponent("TuneMender Classic kit", isDirectory: true)
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Error? in
                do {
                    // The kit is drawn here, away from the main actor: its pictures take a moment.
                    let kit = ClassicAuthorKit.files()
                    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
                    for file in kit {
                        let place = base.appendingPathComponent(file.path)
                        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try file.data.write(to: place, options: .atomic)
                    }
                    return nil
                } catch {
                    return error
                }
            }.value
            if let error = outcome {
                message = ClassicSkinMessage(text: L("The author kit could not be written: %@", error.localizedDescription))
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([base])
        }
    }
}

/// Why a skin was not imported, in words that say what to do about it. Used by the section below
/// and by `Visual.importClassicSkin(from:)`, for the skins the Finder hands over.
func classicSkinImportMessage(_ error: Error) -> String {
    if let skin = error as? ClassicSkinError {
        switch skin {
        case .modern: return L("This is a Modern skin: TuneMender reads only Classic skins.")
        case .notASkin: return L("This file holds no Classic skin.")
        case .tooLarge: return L("This file is too large to be a Classic skin.")
        }
    }
    if let archive = error as? ClassicArchiveError {
        switch archive {
        case .tooLarge, .entryTooLarge, .totalTooLarge, .tooManyEntries:
            return L("This file is too large to be a Classic skin.")
        default:
            return L("This file could not be read as a Classic skin.")
        }
    }
    if let store = error as? ClassicSkinStoreError, store == .tooLarge {
        return L("This file is too large to be a Classic skin.")
    }
    return L("This file could not be read as a Classic skin.")
}

