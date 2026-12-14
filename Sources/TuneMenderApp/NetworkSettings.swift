import CoreImage.CIFilterBuiltins
import SwiftUI
import TuneMenderCore

struct NetworkSettings: View {
    @ObservedObject private var remote = WebRemote.shared
    @State private var address = ""

    var body: some View {
        Form {
            Section { ServerSettings() } header: { Text(L("Music servers")) }
            Section {
                Label(L("HTTP is unencrypted. Anyone who can intercept traffic could read searches, track titles and codes or control playback."), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Text(L("Use a trusted local network. Allow local network access so paired devices can search your library and control playback."))
                    .font(.callout)
                Picker(L("Local network"), selection: $address) {
                    Text("—").tag("")
                    ForEach(remote.lans, id: \.address) { lan in
                        Text(lan.name + " · " + lan.address).tag(lan.address)
                    }
                }
                .disabled(remote.running)
                .onChange(of: remote.lans, initial: true) {
                    if !remote.lans.contains(where: { $0.address == address }) { address = remote.lans.first?.address ?? "" }
                }
                Toggle(L("Web remote"), isOn: Binding(get: { remote.running }, set: { on in
                    if !on { remote.stop() }
                    else if let lan = remote.lans.first(where: { $0.address == address }) { remote.start(lan) }
                })).disabled(address.isEmpty && !remote.running)
                if let message = remote.message { Text(message).foregroundStyle(.orange) }
                if !remote.url.isEmpty {
                    Text(remote.url).textSelection(.enabled).monospaced()
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if let request = remote.pairing.pending, context.date < request.expires {
                            HStack {
                                Text(request.address + " · " + request.check).monospacedDigit()
                                Text(request.expires, style: .timer).foregroundStyle(.secondary)
                                Spacer()
                                Button(L("Approve")) { remote.pairing.approve(request.id, now: Date()) }
                                Button(L("Cancel")) { remote.pairing.revoke(request.id) }
                            }
                        } else if context.date < remote.pairing.deadline {
                            HStack(spacing: 18) {
                                PairingImage(value: remote.url + "#" + remote.pairing.invitation)
                                VStack(alignment: .leading) {
                                    Text(L("Scan or enter this code. Approve only matching numbers."))
                                    Text(remote.pairing.code).font(.title2.monospacedDigit())
                                    Text(remote.pairing.deadline, style: .timer).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button(L("New pairing code")) { remote.pairing.invite(now: Date()) }
                }
            } header: { Text(L("Web remote")) }
            if !remote.pairing.devices.isEmpty {
                Section {
                    ForEach(remote.pairing.devices) { device in
                        HStack {
                            Text(device.address + " · " + device.check)
                            Spacer()
                            Button(L("Revoke")) { remote.pairing.revoke(device.id) }
                        }
                    }
                } header: { Text(L("Paired devices")) }
            }
        }
        .onAppear { remote.watch() }
    }
}

private struct PairingImage: View {
    let value: String
    var body: some View {
        let filter = CIFilter.qrCodeGenerator()
        let _ = filter.message = Data(value.utf8)
        if let qr = filter.outputImage, let image = CIContext().createCGImage(qr, from: qr.extent) {
            Image(decorative: image, scale: 1).interpolation(.none).resizable()
                .frame(width: qr.extent.width * 4, height: qr.extent.height * 4)
                .padding(16).background(.white)
        }
    }
}

extension WebRemote {
    static func localizedPage(_ html: String) -> Data {
        let labels = [
            "pair": L("Pair"), "code": L("Pairing code"), "approve": L("Confirm this number on the Mac"),
            "queue": L("Queue"), "library": L("Library"), "search": L("Search"), "more": L("More"),
            "now": L("Play now"), "add": L("Add to the queue"), "mic": L("Dictate search"),
            "toggle": L("Play or pause"), "play": L("Play"), "pause": L("Pause"), "stop": L("Stop"),
            "previous": L("Previous"), "next": L("Next"), "seek": L("Position"), "volume": L("Volume"),
            "balance": L("Balance"), "shuffle": L("Shuffle"), "repeat": L("Repeat"), "eq": L("Equaliser"),
            "preamp": L("Preamp"), "up": L("Move up"), "down": L("Move down"), "preset": L("Preset"),
            "busy": L("Unavailable"), "none": L("No results"), "track": L("Track"),
            "lost": L("Local network unavailable."), "stale": L("The queue changed."), "missing": L("File not found.")
        ]
        let data = (try? JSONEncoder().encode(labels))?.base64EncodedString() ?? ""
        return Data(html.replacingOccurrences(of: "__LABELS__", with: data).utf8)
    }
}
