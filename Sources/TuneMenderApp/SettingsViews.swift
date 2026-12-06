import SwiftUI
import TuneMenderCore

/// The sections of the settings window.
enum SettingsPane: String, CaseIterable, Identifiable {
    case car, send, online, collection, general

    var id: String { rawValue }

    /// The key under which the section shown is remembered; set it before opening the window to land on one.
    static let key = "settingsPane"

    var title: String {
        switch self {
        case .car: return "Voiture"
        case .send: return "Envoi sur la carte"
        case .online: return "Recherche en ligne"
        case .collection: return "Collection"
        case .general: return "Général"
        }
    }

    var subtitle: String {
        switch self {
        case .car: return "Ce que votre autoradio accepte : la taille des pochettes et les formats à convertir."
        case .send: return "Comment les albums de votre collection arrivent sur la carte."
        case .online: return "Ce que TuneMender cherche sur Internet, et ce qu'il y envoie."
        case .collection: return "Comment votre musique est réunie."
        case .general: return "Le comportement de l'application."
        }
    }

    var icon: String {
        switch self {
        case .car: return "car.fill"
        case .send: return "sdcard.fill"
        case .online: return "globe"
        case .collection: return "music.note.house.fill"
        case .general: return "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .car: return .brand
        case .send: return .brandWarm
        case .online: return .blue
        case .collection: return .purple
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
            .background(Color.primary.opacity(0.035))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: pane.icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(pane.tint.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pane.title).font(.title2.weight(.semibold))
                        Text(pane.subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 4)
                Group {
                    switch pane {
                    case .car: CarSettings()
                    case .send: SendSettings()
                    case .online: OnlineSettings()
                    case .collection: CollectionSettings(library: model.library)
                    case .general: GeneralSettings()
                    }
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 820, height: 620)
        .tint(Color.brand)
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
            .background(Color.primary.opacity(selected ? 0.12 : hovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// The explanation under a group of settings.
private func note(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

/// The profile in use and its settings. Choosing a profile here is choosing the one used everywhere.
struct CarSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmRemoval = false

    private var index: Int { model.profiles.firstIndex { $0.id == model.activeProfileID } ?? 0 }

    /// The usual values, plus the current one when it is not among them.
    private func choices(_ usual: [Int], with current: Int) -> [Int] { Array(Set(usual + [current])).sorted() }

    var body: some View {
        let profile = $model.profiles[index]
        Form {
            Section {
                Picker("Profil utilisé", selection: $model.activeProfileID) {
                    ForEach(model.profiles) { Text($0.name).tag($0.id) }
                }
                TextField("Nom", text: profile.name)
                HStack {
                    Button { model.addProfile(); model.activeProfileID = model.profiles.last!.id } label: { Label("Nouveau", systemImage: "plus") }
                    Button { model.addProfile(copying: model.profiles[index]); model.activeProfileID = model.profiles.last!.id } label: {
                        Label("Dupliquer", systemImage: "plus.square.on.square")
                    }
                    Spacer()
                    Button(role: .destructive) { confirmRemoval = true } label: { Label("Supprimer", systemImage: "trash") }
                        .disabled(model.profiles.count < 2)
                }
            } header: { Text("Profil") } footer: {
                note("Un profil réunit les réglages d'une voiture. Un seul suffit ; ajoutez-en si vous préparez des cartes pour plusieurs voitures. Le profil choisi ici est celui que toute l'application applique.")
            }
            Section {
                Picker("Taille maximale", selection: profile.coverMaxSide) {
                    ForEach(choices([500, 600, 800, 1000, 1200, 1500], with: profile.wrappedValue.coverMaxSide), id: \.self) {
                        Text("\($0) × \($0) px").tag($0)
                    }
                }
                Picker("Poids maximal", selection: profile.coverMaxKilobytes) {
                    ForEach(choices([0, 100, 200, 300, 500, 1000], with: profile.wrappedValue.coverMaxKilobytes), id: \.self) {
                        Text($0 == 0 ? "Sans limite" : "\($0) Ko").tag($0)
                    }
                }
                Toggle("Normaliser aussi les pochettes qui s'affichent déjà", isOn: profile.normalizeAllCovers)
            } header: { Text("Pochettes") } footer: {
                note("« Corriger » réduit les pochettes plus grandes ou plus lourdes. Avec la normalisation, « Tout corriger » réécrit en plus celles qui s'affichent déjà, au format le plus sûr.")
            }
            Section {
                Picker("Qualité des MP3 produits", selection: profile.audioQuality) {
                    Text("Haute · environ 190 kbit/s").tag(Compressor.Quality.high)
                    Text("Standard · environ 165 kbit/s").tag(Compressor.Quality.standard)
                    Text("Compacte · environ 130 kbit/s").tag(Compressor.Quality.compact)
                }
                Toggle("Convertir les FLAC", isOn: profile.convertLossless)
                Toggle("Convertir les M4A (AAC, Apple Lossless)", isOn: profile.convertM4A)
                Toggle("Réencoder les gros MP3", isOn: profile.shrinkMP3)
                if profile.wrappedValue.shrinkMP3 {
                    Picker("À partir de", selection: profile.mp3ThresholdKbps) {
                        ForEach(choices([192, 224, 250, 256, 320], with: profile.wrappedValue.mp3ThresholdKbps), id: \.self) {
                            Text("\($0) kbit/s").tag($0)
                        }
                    }
                }
            } header: { Text("Conversion en MP3") } footer: {
                note("S'applique à la musique ajoutée à la carte, et « Gagner de la place » le propose pour celle qui y est déjà. Les OGG sont toujours convertis. Si vous ne savez pas ce que lit votre voiture, laissez FLAC et M4A activés : le MP3 est lu partout.")
            }
        }
        .confirmationDialog("Supprimer le profil « \(model.profiles[index].name) » ?", isPresented: $confirmRemoval) {
            Button("Supprimer", role: .destructive) { model.removeProfile(model.activeProfileID) }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Un autre profil devient celui utilisé.") }
    }
}

struct SendSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Format", selection: model.$sendNameSeparator) {
                    ForEach(LibrarySender.separators, id: \.value) { choice in Text(choice.example).tag(choice.value) }
                }
            } header: { Text("Noms des fichiers") } footer: {
                note("Les fichiers envoyés depuis la collection sont renommés ainsi sur la carte, numéro en tête pour que la voiture garde l'ordre de l'album.")
            }
            Section {
                Toggle("Compléter en ligne ce qui manque", isOn: model.$completeOnline)
            } header: { Text("Albums incomplets") } footer: {
                note("Un album envoyé auquel il manque des titres, l'année ou la pochette est cherché sur MusicBrainz. Ce qui est trouvé va dans la copie sur la carte ; votre collection n'est pas modifiée.")
            }
        }
    }
}

struct OnlineSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Service", value: "MusicBrainz")
                LabeledContent("Ce qui est envoyé", value: "Titre et artiste de l'album")
            } header: { Text("Pochettes et informations") } footer: {
                note("Rien d'autre ne quitte votre Mac. Le service est gratuit et limité à une demande par seconde : une recherche sur beaucoup d'albums prend du temps, et un envoi sur la carte passe devant.")
            }
            Section {
                TextField("Contact", text: model.$contact, prompt: Text("adresse ou site, facultatif"))
            } header: { Text("Identification") } footer: {
                note("MusicBrainz demande aux applications de s'identifier. Ce contact est joint aux recherches ; laissé vide, seul le nom de l'application est envoyé.")
            }
        }
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Durée d'affichage", selection: model.$toastSeconds) {
                    ForEach([3.0, 5.0, 8.0, 15.0, 30.0, 60.0] + ([3, 5, 8, 15, 30, 60].contains(model.toastSeconds) ? [] : [model.toastSeconds]), id: \.self) {
                        Text("\(Int($0)) secondes").tag($0)
                    }
                }
            } header: { Text("Notifications") } footer: {
                note("Les notifications apparaissent en bas à droite de la fenêtre, par exemple après la suppression d'un album, puis disparaissent toutes seules. Un clic les ferme tout de suite.")
            }
        }
    }
}
