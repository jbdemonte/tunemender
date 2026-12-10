import SwiftUI
import TuneMenderCore

/// The sections of the settings window.
enum SettingsPane: String, CaseIterable, Identifiable {
    case car, send, online, collection, visual, sound, general

    var id: String { rawValue }

    /// The key under which the section shown is remembered; set it before opening the window to land on one.
    static let key = "settingsPane"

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
        case .visual: return L("What the music looks like while it plays, and how to add scenes of your own.")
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
    @EnvironmentObject var model: AppModel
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
        .frame(width: 820, height: 620)
        .tint(Color.brand)
        .buttonStyle(.pill)
        .focusEffectDisabled()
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

/// The profile in use and its settings. Choosing a profile here is choosing the one used everywhere.
struct CarSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmRemoval = false

    private var index: Int { model.profiles.firstIndex { $0.id == model.activeProfileID } ?? 0 }

    /// The usual values, plus the current one when it is not among them.
    private func choices(_ usual: [Int], with current: Int) -> [Int] { Array(Set(usual + [current])).sorted() }

    /// Whether the player reads a format: off, it is converted to MP3.
    private func reads(_ kind: AudioKind) -> Binding<Bool> {
        Binding(get: { model.profiles[index].reads(kind) },
                set: { on in if on { model.profiles[index].reads.insert(kind) } else { model.profiles[index].reads.remove(kind) } })
    }

    var body: some View {
        let profile = $model.profiles[index]
        Form {
            Section {
                Picker(L("Profile in use"), selection: $model.activeProfileID) {
                    ForEach(model.profiles) { Text($0.name).tag($0.id) }
                }
                TextField(L("Name"), text: profile.name)
                HStack {
                    PopMenu(items: Profile.Preset.allCases.map { preset in
                        PopItem(title: L("%1$@ — %2$@", preset.title, preset.summary), icon: "hifispeaker.fill") {
                            model.addProfile(preset: preset)
                            model.activeProfileID = model.profiles.last!.id
                        }
                    } + [PopItem(title: L("Custom"), icon: "slider.horizontal.3", dividerBefore: true) { model.addProfile(); model.activeProfileID = model.profiles.last!.id }]) {
                        Label(L("New"), systemImage: "plus")
                    }
                    .fixedSize()
                    Button { model.addProfile(copying: model.profiles[index]); model.activeProfileID = model.profiles.last!.id } label: {
                        Label(L("Duplicate"), systemImage: "plus.square.on.square")
                    }
                    Spacer()
                    Button(role: .destructive) { confirmRemoval = true } label: { Label(L("Delete"), systemImage: "trash") }
                        .buttonStyle(.pill(.destructive))
                        .disabled(model.profiles.count < 2)
                }
            } header: { Text(L("Profile")) } footer: {
                note(L("A profile describes one player: a car stereo, a portable player. The one chosen here applies to the whole application, and each drive gets back the profile it was last prepared with."))
            }
            Section {
                Toggle("MP3", isOn: .constant(true)).disabled(true)
                ForEach([AudioKind.flac, .m4a, .ogg], id: \.self) { kind in Toggle(kind.label, isOn: reads(kind)) }
            } header: { Text(L("Formats the player reads")) } footer: {
                note(L("What the player does not read is converted to MP3 on its way to the drive, and pointed out when it is already there. If you do not know, keep MP3 alone: it plays everywhere."))
            }
            Section {
                Picker(L("Maximum size"), selection: profile.coverMaxSide) {
                    ForEach(choices([500, 600, 800, 1000, 1200, 1500], with: profile.wrappedValue.coverMaxSide), id: \.self) {
                        Text(L("%1$@ × %2$@ px", "\($0)", "\($0)")).tag($0)
                    }
                }
                Toggle(L("Also normalize covers that are already displayed"), isOn: profile.normalizeAllCovers)
            } header: { Text(L("Covers")) } footer: {
                note(L("“Fix” shrinks covers that are larger or heavier. With normalization, “Fix all” also rewrites those already displayed, in the safest format."))
            }
            Section {
                Toggle(L("Tell apart the albums of the same title"), isOn: profile.distinctTitles)
            } header: { Text(L("Albums")) } footer: {
                note(L("Some cars play two albums of the same title as one, tracks mixed. With this on, such albums are pointed out on the drive and “Fix” gives each a name of its own, such as “Greatest Hits (Queen)”. Your collection is not changed."))
            }
            Section {
                Picker(L("Quality of the MP3s produced"), selection: profile.audioQuality) {
                    ForEach(Compressor.Quality.allCases, id: \.self) { Text($0.label + " · " + L("%@ kbit/s", "\($0.kbps)")).tag($0) }
                }
                Toggle(L("Write the tags of MP3s in ID3v2.3"), isOn: profile.id3v23)
            } header: { Text(L("Conversion to MP3")) } footer: {
                note(L("ID3v2.3 is the version of tags the most players read: turn it on if titles or covers do not show on yours."))
            }
            // A section like the others: folded away under a disclosure triangle, its rows were cramped.
            Section {
                Picker(L("Maximum weight of a cover"), selection: profile.coverMaxKilobytes) {
                    ForEach(choices([0, 100, 200, 300, 500, 1000], with: profile.wrappedValue.coverMaxKilobytes), id: \.self) {
                        Text($0 == 0 ? L("No limit") : L("%@ KB", "\($0)")).tag($0)
                    }
                }
                // Only from a bitrate above the one produced: at or below it, encoding again gains nothing.
                let above = [128, 192, 256, 320].filter { $0 > profile.wrappedValue.audioQuality.kbps }
                Toggle(L("Re-encode large MP3s"), isOn: profile.shrinkMP3).disabled(above.isEmpty)
                if profile.wrappedValue.shrinkMP3, !above.isEmpty {
                    Picker(L("From"), selection: profile.mp3ThresholdKbps) {
                        ForEach(choices(above, with: profile.wrappedValue.mp3ThresholdKbps), id: \.self) {
                            Text(L("%@ kbit/s", "\($0)")).tag($0)
                        }
                    }
                }
            } header: { Text(L("Advanced options")) } footer: {
                note(L("Off by default. It makes MP3s above the bitrate chosen about 40 % lighter by compressing them a second time, which can cost a little sound quality. Worth it on a small drive only."))
            }
        }
        .confirmationDialog(L("Delete the profile “%@”?", "\(model.profiles[index].name)"), isPresented: $confirmRemoval) {
            Button(L("Delete"), role: .destructive) { model.removeProfile(model.activeProfileID) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text(L("Another profile becomes the one in use.")) }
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
                LabeledContent(L("Service"), value: "MusicBrainz")
                LabeledContent(L("What is sent"), value: L("Album title and artist"))
            } header: { Text(L("Covers and information")) } footer: {
                note(L("Nothing else leaves your Mac. The service is free and limited to one request per second: a search over many albums takes time, and sending to the drive goes first."))
            }
            Section {
                TextField(L("Contact"), text: model.$contact, prompt: Text(L("address or website, optional")))
            } header: { Text(L("Identification")) } footer: {
                note(L("MusicBrainz asks applications to identify themselves. This contact is attached to searches; left empty, only the application's name is sent."))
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
    @AppStorage("keepsHistory") private var keepsHistory = true
    @AppStorage(ScenePreviewSetting.key) private var animatesPreview = true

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
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        }
                    } else {
                        Text(L("not found")).foregroundStyle(.orange)
                    }
                }
                HStack {
                    TextField(L("Another ffmpeg"), text: model.$ffmpegPath, prompt: Text(L("optional") + " — /opt/homebrew/bin/ffmpeg"))
                        .onSubmit { model.detectConverter() }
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
                        Text(L("FFmpeg, LAME and TagLib are free software supplied with TuneMender."))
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
                Toggle(L("Keep a history of what I listen to"), isOn: $keepsHistory)
                    .help(L("The tracks you listen to are listed in History, most recent first. Off, nothing more is added; what is there stays until you clear it."))
                Toggle(L("Keep the detached player above other windows"), isOn: $visual.flyingOnTop)
                Toggle(L("Animate the scene preview in the player"), isOn: $animatesPreview)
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

/// Settings → Sound: where the player sends its sound, how one track follows another, and the equaliser.
struct SoundSettings: View {
    @ObservedObject var player: Player
    @AppStorage("playerFade") private var fade = 0.0
    @AppStorage("playerFadeInAlbum") private var fadesInAlbum = false
    @AppStorage("playerEvenVolume") private var evensVolume = false
    @AppStorage("playerSystemVoice") private var usesSystem = false

    init(player: Player) {
        _player = ObservedObject(wrappedValue: player)
    }

    /// The preset chosen, or nil for a curve of one's own.
    private var preset: Binding<Equaliser.Preset?> {
        Binding(get: { player.equaliser.preset },
                set: { chosen in
                    guard let chosen else { return }
                    var changed = player.equaliser
                    changed.gains = chosen.gains
                    player.setEqualiser(changed)
                })
    }

    private var isOn: Binding<Bool> {
        Binding(get: { player.equaliser.enabled },
                set: { on in
                    var changed = player.equaliser
                    changed.enabled = on
                    player.setEqualiser(changed)
                })
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Toggle(L("Equaliser"), isOn: isOn)
                        .fixedSize()
                    Spacer(minLength: 16)
                    Picker("", selection: preset) {
                        ForEach(Equaliser.Preset.allCases, id: \.rawValue) { item in
                            Text(item.title).tag(Optional(item))
                        }
                        // A curve that is no preset: the menu says so, and it is the one checked.
                        if player.equaliser.preset == nil {
                            Text(L("Custom")).tag(Optional<Equaliser.Preset>.none)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityLabel(L("Equaliser"))
                }
                EqualiserBands(gains: player.equaliser.gains, enabled: player.equaliser.enabled) { index, gain in
                    var changed = player.equaliser
                    changed.set(gain, band: index)
                    player.setEqualiser(changed)
                }
                HStack {
                    Spacer()
                    Button(L("Reset")) {
                        var changed = player.equaliser
                        changed.gains = Array(repeating: 0, count: Equaliser.frequencies.count)
                        player.setEqualiser(changed)
                    }
                    .disabled(player.equaliser.isFlat)
                }
                note(L("Raising a band lowers the whole volume by as much, so that nothing distorts. The equaliser plays the music through TuneMender's own sound engine."))
            } header: { Text(L("Equaliser")) }
            Section {
                PlayerOutputPicker(player: player)
                note(L("The rest of the Mac keeps its own output. If this one is unplugged, the music goes on through the system's."))
            } header: { Text(L("Output")) }
            Section {
                Picker(L("Fade between tracks"), selection: $fade) {
                    Text(L("Off")).tag(0.0)
                    ForEach([1.0, 2, 3, 4, 6, 8, 10, 12], id: \.self) { Text(L("%@ seconds", "\(Int($0))")).tag($0) }
                }
                Toggle(L("Not inside an album"), isOn: Binding(get: { !fadesInAlbum }, set: { fadesInAlbum = !$0 })).disabled(fade == 0)
                Toggle(L("Even out the volume between tracks"), isOn: $evensVolume)
                    .onChange(of: evensVolume) { _, _ in player.evenVolumeChanged() }
                note(L("Uses the correction stored in the files (ReplayGain, Sound Check). Loud tracks are turned down; tracks without it play as they are."))
            } header: { Text(L("Between tracks")) } footer: {
                note(L("With a fade, the end of a track and the start of the next play together for a few seconds. Without one, a track follows the other with no blank, as on the record."))
            }
            Section {
                // The way back to the player of macOS, for a sound that goes wrong. The equaliser is
                // played by TuneMender's engine alone: shown off and left alone while it is on.
                Toggle(L("Use the player of macOS instead"),
                       isOn: Binding(get: { usesSystem && !player.equaliser.enabled }, set: { usesSystem = $0 }))
                    .disabled(player.equaliser.enabled)
                    .onChange(of: usesSystem) { _, _ in player.engineChanged() }
                note(L("TuneMender plays the music through its own sound engine. Turn this on only if something sounds wrong; the equaliser and the formats ffmpeg decodes keep TuneMender's engine."))
            }
        }
    }
}

/// The ten bands of the equaliser, side by side, with the scale of their gains at the left.
private struct EqualiserBands: View {
    let gains: [Double]
    let enabled: Bool
    let change: (_ band: Int, _ gain: Double) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                Text("+12")
                Spacer(minLength: 0)
                Text("0")
                Spacer(minLength: 0)
                Text("-12")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 140, alignment: .trailing)
            // The value shown above each band while it is dragged keeps the same room.
            .padding(.top, 15)
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 4) {
                ForEach(Equaliser.frequencies.indices, id: \.self) { index in
                    EqualiserBand(frequency: Equaliser.frequencies[index],
                                  gain: index < gains.count ? gains[index] : 0,
                                  enabled: enabled) { gain in change(index, gain) }
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// One band of the equaliser: a vertical track, a round handle to drag, and its frequency below.
private struct EqualiserBand: View {
    let frequency: Double
    let gain: Double
    let enabled: Bool
    let change: (Double) -> Void

    @State private var dragging = false

    private static let trackHeight: CGFloat = 140
    private static let knobSide: CGFloat = 16

    init(frequency: Double, gain: Double, enabled: Bool, change: @escaping (Double) -> Void) {
        self.frequency = frequency
        self.gain = gain
        self.enabled = enabled
        self.change = change
    }

    private var label: String {
        switch Int(frequency) {
        case 1000: return "1k"
        case 2000: return "2k"
        case 4000: return "4k"
        case 8000: return "8k"
        case 16000: return "16k"
        default: return "\(Int(frequency))"
        }
    }

    /// Where the middle of the handle sits, in the track.
    private func knobY(in height: CGFloat) -> CGFloat {
        let part = (gain + Equaliser.range) / (2 * Equaliser.range)
        return Self.knobSide / 2 + CGFloat(1 - part) * (height - Self.knobSide)
    }

    /// The gain at a place of the track: the top is the highest, the bottom the lowest, near the
    /// middle is silence. The handle stays inside the track, so its travel is inset by half of it.
    private func value(at y: CGFloat, in height: CGFloat) -> Double {
        let travel = max(height - Self.knobSide, 1)
        let part = (y - Self.knobSide / 2) / travel
        let raw = Equaliser.range - Double(part) * (2 * Equaliser.range)
        let bounded = min(max(raw, -Equaliser.range), Equaliser.range)
        if abs(bounded) < 0.5 { return 0 }
        return (bounded * 10).rounded() / 10
    }

    var body: some View {
        VStack(spacing: 3) {
            // Shown while the band is dragged, and nothing otherwise.
            Text(String(format: "%+.1f dB", gain))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .opacity(dragging ? 1 : 0)
                .frame(height: 12)
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let middle = height / 2
                let y = knobY(in: height)
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                    Rectangle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(height: 1)
                    if abs(middle - y) > 0.5 {
                        Capsule()
                            .fill(Color.brand)
                            .frame(width: 4, height: abs(middle - y))
                            .position(x: width / 2, y: (middle + y) / 2)
                    }
                    Circle()
                        .fill(Color.brand)
                        .frame(width: Self.knobSide, height: Self.knobSide)
                        .position(x: width / 2, y: y)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            dragging = true
                            change(value(at: drag.location.y, in: height))
                        }
                        .onEnded { _ in dragging = false }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change(0) })
            }
            .frame(height: Self.trackHeight)
            Text(label)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(minWidth: 28)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%+.1f dB", gain))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(min(gain + 1, Equaliser.range))
            case .decrement: change(max(gain - 1, -Equaliser.range))
            @unknown default: break
            }
        }
    }
}
