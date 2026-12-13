import SwiftUI
import TuneMenderCore

/// The profile in a few words: what it does to covers and to formats.
func profileSummary(_ profile: Profile) -> String {
    let read = AudioKind.driveFormats.filter { profile.reads($0) }
    let formats = read.count == 1 ? L("everything to MP3") : read.count == AudioKind.driveFormats.count ? L("formats kept") : read.map { $0.rawValue.uppercased() }.joined(separator: " + ")
    return "\(profile.coverMaxSide) px · \(formats)"
}

/// What is chosen for a drive: a plain copy, one of the profiles, or a new one.
/// Shown by the gear of a drive and, the first time a drive is opened, as a sheet.
struct DriveProfileChooser: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    let url: URL
    let title: String
    var subtitle: String?
    /// The question asked on the first opening has a way out that keeps the drive a plain copy.
    var decideLater = false
    var width: CGFloat = 320
    /// The drive the first opening asked about: a choice made after another one took its place is refused.
    var drive: DriveStamp?
    let close: () -> Void
    @State private var choosingPreset = false

    private var chosen: Profile { model.profile(for: url) }

    private func choose(_ profile: Profile) {
        guard model.chooseProfile(profile, for: url, drive: drive) else { close(); return }
        close()
    }

    /// Opens the settings on a profile, to change what it does.
    private func edit(_ profile: Profile) {
        guard !profile.isPlainCopy else { return }
        UserDefaults.standard.set(profile.id.uuidString, forKey: SettingsPane.profileKey)
        UserDefaults.standard.set(SettingsPane.car.rawValue, forKey: SettingsPane.key)
        openSettings()
        close()
    }

    /// A new profile from a model, which becomes the one of the drive, then its settings.
    private func create(_ preset: Profile.Preset) {
        guard !model.transfer.engages(url) else { model.message = model.driveLockedMessage; return }
        model.addProfile(preset: preset)
        guard let profile = model.profiles.last, model.chooseProfile(profile, for: url, drive: drive) else { return }
        edit(profile)
    }

    private func action(_ text: String, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(text, systemImage: symbol)
                .font(.callout.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.brand)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if choosingPreset {
                presetChoices
            } else {
                choices
            }
        }
        .padding(14)
        .frame(width: width, alignment: .leading)
        .focusEffectDisabled()
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 2) {
            ProfileChoiceRow(title: L("Plain copy"), subtitle: L("Nothing is converted, renamed or cleaned."),
                             symbol: "doc.on.doc", selected: chosen.isPlainCopy) {
                choose(.plainCopy)
            }
            ForEach(model.profiles) { profile in
                ProfileChoiceRow(title: profile.name, subtitle: profileSummary(profile),
                                 symbol: "hifispeaker.fill", selected: chosen.id == profile.id) {
                    choose(profile)
                }
            }
            Divider().padding(.vertical, 4)
            action(L("New profile…"), symbol: "plus") { choosingPreset = true }
            if !chosen.isPlainCopy {
                action(L("Edit this profile…"), symbol: "slider.horizontal.3") { edit(chosen) }
            }
            if decideLater {
                Button(L("Decide later")) { choose(.plainCopy) }
                    .buttonStyle(.pill)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .help(L("The drive is copied as it is. You can choose a profile later with the gear on its tile."))
            }
        }
    }

    /// The models a profile can be made from: the same as in the settings.
    private var presetChoices: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Profile.Preset.allCases) { preset in
                ProfileChoiceRow(title: preset.title, subtitle: preset.summary,
                                 symbol: "hifispeaker.fill", selected: false) {
                    create(preset)
                }
            }
            Divider().padding(.vertical, 4)
            action(L("Back"), symbol: "chevron.left") { choosingPreset = false }
        }
    }
}

/// A large line of the chooser: what it is, and what it does.
private struct ProfileChoiceRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 22)
                    .foregroundStyle(selected ? Color.brand : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.medium))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.brand : Color.secondary.opacity(0.4))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(hovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// The question asked the first time a drive is opened: plain copy is shown first and preselected.
struct ProfileQuestionView: View {
    let question: ProfileQuestion
    let close: () -> Void

    var body: some View {
        DriveProfileChooser(url: question.folder, title: L("What will play this drive?"),
                            subtitle: L("Choose what will play it, or copy the music as it is."),
                            decideLater: true, width: 380, drive: question.drive, close: close)
            .focusEffectDisabled()
    }
}
