import SwiftUI

/// Rounded, filled buttons used across the app instead of the stock bezels.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind = Kind.secondary

    func makeBody(configuration: Configuration) -> some View {
        PillBody(kind: kind, configuration: configuration)
    }

    private struct PillBody: View {
        let kind: Kind
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @State private var hovered = false

        private var fill: Color {
            switch kind {
            case .primary: return Color.brand
            case .secondary: return .primary.opacity(hovered ? 0.16 : 0.09)
            case .destructive: return .red.opacity(hovered ? 0.24 : 0.15)
            }
        }

        var body: some View {
            let large = controlSize == .large
            configuration.label
                .font((large ? Font.body : .callout).weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, large ? 18 : 13).padding(.vertical, large ? 8 : 5)
                .foregroundStyle(kind == .primary ? Color.white : kind == .destructive ? .red : .primary)
                .background(fill, in: Capsule())
                .brightness(kind == .primary && hovered ? 0.08 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
                .contentShape(Capsule())
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(_ kind: PillButtonStyle.Kind) -> PillButtonStyle { PillButtonStyle(kind: kind) }
}

extension View {
    /// Dresses a `Menu` like a secondary pill button.
    func pillMenu(large: Bool = true) -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .font((large ? Font.body : .callout).weight(.medium))
            .padding(.horizontal, large ? 16 : 11).padding(.vertical, large ? 8 : 5)
            .background(Color.primary.opacity(0.09), in: Capsule())
    }
}

/// A filter pill: filled when selected, with a count.
struct Chip: View {
    let title: String
    var count: Int?
    var tint = Color.brand
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if let count {
                    Text("\(count)").monospacedDigit()
                        .foregroundStyle(selected ? Color.white.opacity(0.8) : .secondary)
                }
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 11).padding(.vertical, 5)
            .foregroundStyle(selected ? Color.white : .primary)
            .background(selected ? tint : Color.primary.opacity(0.09), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// One line of a `PopMenu`.
struct PopItem: Identifiable {
    let id = UUID()
    var title: String
    var icon: String
    var destructive = false
    var checked = false
    var dividerBefore = false
    let action: () -> Void
}

/// A button of the head of a list that opens a menu or holds a filter; tinted while it filters.
struct MenuChip: View {
    let title: String
    let icon: String
    var active = false
    /// Shows a cross in place of the chevron: clicking removes the filter.
    var closes = false
    /// The symbol alone: a plain button of the same shape.
    var bare = false
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.callout.weight(.semibold))
            if !bare {
                Text(title).lineLimit(1)
                Image(systemName: closes ? "xmark" : "chevron.down").font(.caption.weight(.bold)).opacity(0.6)
            }
        }
        .font(.body.weight(.medium))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .foregroundStyle(active ? Color.brand : .primary)
        .background(active ? Color.brand.opacity(0.18) : Color.primary.opacity(hovered ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.brand.opacity(active ? 0.6 : 0), lineWidth: 1) }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovered = $0 }
    }
}

/// One tab of a row of states: its name, its count, and a line under the one shown.
struct FilterTab: View {
    let title: String
    let count: Int
    var tint = Color.brand
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(.title3.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected || hovered ? Color.primary : .secondary)
                    Text("\(count)").font(.callout.weight(.medium)).monospacedDigit()
                        .foregroundStyle(selected ? tint : Color.secondary.opacity(0.7))
                }
                Capsule().fill(selected ? tint : .clear).frame(height: 3)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// A pill button opening a panel of large rows with icons, in place of the stock pull-down menu.
struct PopMenu<Content: View>: View {
    let items: [PopItem]
    @ViewBuilder var label: () -> Content
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: { label() }
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                let rows = VStack(alignment: .leading, spacing: 2) {
                    // By position: the items are built again at each redraw of the page behind (several
                    // times a second while music plays), and rows that changed identity lost clicks.
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        if item.dividerBefore { Divider().padding(.vertical, 4).padding(.horizontal, 8) }
                        PopRow(item: item) { shown = false; item.action() }
                    }
                }
                .padding(7)
                .frame(minWidth: 250)
                // A long list scrolls instead of leaving the screen.
                if items.count > 14 { ScrollView { rows }.frame(height: 440) } else { rows }
            }
    }
}

private struct PopRow: View {
    let item: PopItem
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: item.icon).font(.body.weight(.medium)).frame(width: 22)
                    .foregroundStyle(hovered ? Color.white : item.destructive ? .red : Color.brand)
                Text(item.title).foregroundStyle(hovered ? Color.white : item.destructive ? .red : .primary)
                Spacer(minLength: 16)
                if item.checked {
                    Image(systemName: "checkmark").font(.callout.weight(.semibold)).foregroundStyle(hovered ? Color.white : Color.brand)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(hovered ? (item.destructive ? Color.red : Color.brand) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// A rounded bar filled up to `value` (0…1).
struct Bar: View {
    let value: Double
    var tint = Color.brand
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(tint.gradient).frame(width: max(height, geometry.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

/// A round button laid over a cover: see-through until the pointer is on it, then opaque.
struct CoverButton: View {
    let symbol: String
    var tint: Color = .black
    var side: CGFloat = 34
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: side * 0.42, weight: .semibold))
                .foregroundStyle(.white.opacity(over ? 1 : 0.85))
                .frame(width: side, height: side)
                .background(tint.opacity(over ? 1 : 0.5), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(over ? 0.5 : 0.2), lineWidth: 1))
                .shadow(color: .black.opacity(over ? 0.5 : 0.25), radius: 4, y: 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
    }
}

extension Color {
    /// The teal of the logo, deep enough to carry white text.
    static let brand = Color(red: 0.03, green: 0.60, blue: 0.66)
    /// The orange of the logo's gauge.
    static let brandWarm = Color(red: 0.98, green: 0.55, blue: 0.12)
}
