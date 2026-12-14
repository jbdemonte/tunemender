import SwiftUI
import TuneMenderCore

struct FlyingEnhancer: View {
    @EnvironmentObject private var player: Player
    private func setting<T>(_ key: WritableKeyPath<Enhancement, T>) -> Binding<T> {
        Binding(get: { player.shaping.enhancer[keyPath: key] }, set: {
            var value = player.shaping
            value.enhancer[keyPath: key] = $0
            player.setShaping(value)
        })
    }

    private func row(_ title: String, _ key: WritableKeyPath<Enhancement, Int>) -> some View {
        let value = setting(key)
        return HStack {
            Text(title).frame(minWidth: 84, alignment: .leading)
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                   in: 0...100, step: 1).accessibilityLabel(title)
            Text("\(value.wrappedValue)%").monospacedDigit().frame(width: 46)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Toggle(L("Enhancer"), isOn: setting(\.enabled))
                Spacer()
                Picker("", selection: setting(\.headphones)) {
                    Text(L("Speakers")).tag(false)
                    Text(L("Headphones")).tag(true)
                }.labelsHidden().accessibilityLabel(L("Output"))
            }
            Group {
                row(L("Fidelity"), \.fidelity)
                row(L("Ambience"), \.ambience)
                row(L("Stereo width"), \.width)
                row(L("Dynamic boost"), \.boost)
                row(L("Bass"), \.bass)
            }.disabled(!player.shaping.enhancer.enabled)
        }.padding(8)
    }
}
