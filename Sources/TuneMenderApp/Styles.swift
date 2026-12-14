import SwiftUI
import TuneMenderCore

/// Filled buttons with rounded corners, used across the app instead of the stock bezels.
/// (Named after their first shape, a capsule, which read as a tag.)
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
            let shape = RoundedRectangle(cornerRadius: large ? 12 : 10, style: .continuous)
            configuration.label
                .font(.body.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, large ? 20 : 14).padding(.vertical, large ? 10 : 7)
                .foregroundStyle(kind == .primary ? Color.white : kind == .destructive ? .red : .primary)
                .background(fill, in: shape)
                .brightness(kind == .primary && hovered ? 0.08 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
                .contentShape(shape)
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(_ kind: PillButtonStyle.Kind) -> PillButtonStyle { PillButtonStyle(kind: kind) }
}

/// One row of a `PopMenu`.
struct PopItem: Identifiable {
    let id = UUID()
    var title: String
    var icon: String
    var destructive = false
    var checked = false
    var dividerBefore = false
    let action: () -> Void
}

/// The search of a page, in its head: a magnifier, the text, a cross to empty it.
/// Until it is clicked there is no text field at all: a field would take the keyboard as the page opens.
/// The first of several versions of a row that fits the width, as `ViewThatFits` picks it, at a
/// fraction of the cost: each version is measured when it changes size, not at each pass of layout.
/// The versions go from the widest to the narrowest; the last one is shown when none fits.
struct FirstFit: View {
    let versions: [AnyView]
    @State private var sizes: [Int: CGSize] = [:]
    @State private var room: CGFloat = 0

    init(_ versions: [AnyView]) { self.versions = versions }

    private var chosen: Int {
        versions.indices.first { index in sizes[index].map { $0.width <= room + 0.5 } ?? false } ?? versions.count - 1
    }

    var body: some View {
        let chosen = chosen
        // The row takes the width it is given and the height of the version shown: what it shows
        // lies over it, and so has no say in that width. A version too wide would otherwise widen
        // the row, which would then never learn that there is less room.
        Color.clear.frame(maxWidth: .infinity).frame(height: sizes[chosen]?.height ?? 0)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .overlay(alignment: .leading) { versions[chosen] }
            // Each version at the size it asks for: out of sight and out of reach.
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(versions.indices, id: \.self) { index in
                        versions[index].fixedSize()
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { sizes[index] = $0 }
                    }
                }
                .hidden().allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    /// Where the field is what one came for: it takes the keyboard as soon as it shows.
    var focusOnAppear = false
    var submit: ((String) -> Void)?
    @State private var active = false
    @FocusState private var focused: Bool
    /// What is typed, shown at once; `text` follows when the typing pauses, so that what it
    /// filters is not drawn again at each letter.
    @State private var draft = ""
    /// The last value sent to `text`: any other one comes from elsewhere, and the field takes it.
    @State private var sent = ""
    @State private var pending: Task<Void, Never>?

    private func send(_ value: String) {
        pending?.cancel()
        pending = nil
        sent = value
        if text != value { text = value }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            // A picker takes the keyboard on opening. Keep its field in the tab
            // order even when empty, so Shift-Tab can reach it again.
            if active || focusOnAppear || !draft.isEmpty {
                TextField("", text: $draft, prompt: Text(prompt)).textFieldStyle(.plain).focused($focused)
                    .accessibilityLabel(prompt)
                    .onExitCommand { draft = ""; send(""); focused = false; active = false }
                    .onSubmit { send(draft); submit?(draft) }
                if !draft.isEmpty {
                    Button { draft = ""; send("") } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Clear the search"))
                }
            } else {
                Text(prompt).foregroundStyle(.tertiary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .font(.body)
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Color.primary.opacity(focused ? 0.13 : 0.09), in: shape)
        .overlay(shape.strokeBorder(Color.brand.opacity(focused ? 0.7 : 0), lineWidth: 1.5))
        .contentShape(shape)
        .onTapGesture {
            active = true
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: focused) { _, now in if !now, draft.isEmpty { active = false } }
        .onChange(of: draft) { _, now in
            guard now != sent else { return }
            // Emptied: at once. Typed: once the typing pauses.
            guard !now.isEmpty else { send(""); return }
            pending?.cancel()
            pending = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                if !Task.isCancelled { send(now) }
            }
        }
        .onChange(of: text) { _, now in
            guard now != sent else { return }
            pending?.cancel()
            pending = nil
            sent = now
            draft = now
        }
        .onAppear {
            draft = text
            sent = text
            guard focusOnAppear else { return }
            active = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true }
        }
    }
}

/// The look of the search, for any field typed in: no stock bezel.
struct FieldStyle: TextFieldStyle {
    @FocusState private var focused: Bool

    func _body(configuration: TextField<Self._Label>) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.primary.opacity(focused ? 0.13 : 0.09), in: shape)
            .overlay(shape.strokeBorder(Color.brand.opacity(focused ? 0.7 : 0), lineWidth: 1.5))
    }
}

extension TextFieldStyle where Self == FieldStyle {
    static var field: FieldStyle { FieldStyle() }
}

/// What stands in for a missing cover, everywhere: a grey square and a symbol.
struct CoverPlaceholder: View {
    var symbol = "music.note"

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Rectangle().fill(.quaternary)
                Image(systemName: symbol).font(.system(size: min(geometry.size.width, geometry.size.height) * 0.4)).foregroundStyle(.secondary)
            }
        }
    }
}

/// An empty page: what is missing, why, and what to do about it.
struct EmptyState: View {
    var symbol = "music.note"
    let title: String
    var message = ""
    var actionTitle = ""
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            if let action, !actionTitle.isEmpty { Button(actionTitle, action: action).buttonStyle(.pill).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// A line that says something about the page: one look for all of them.
struct Notice: View {
    var symbol = "info.circle.fill"
    var tint = Color.brand
    let text: String
    var actionTitle = ""
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action, !actionTitle.isEmpty { Button(actionTitle, action: action).buttonStyle(.pill) }
        }
        .padding(12)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The look of what floats over the window: toasts, the cards of the background jobs.
struct FloatingCard: ViewModifier {
    var width: CGFloat = 360
    var highlighted = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .padding(12)
            .frame(width: width, alignment: .leading)
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(highlighted ? Color.green : .white.opacity(0.08), lineWidth: highlighted ? 3 : 1))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
    }
}

/// The way back at the top of a page: a round arrow and where it leads, large enough to be found at once.
struct BackLink: View {
    let title: String
    /// The title of the page itself: as large as the other page titles.
    var large = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                    .frame(width: 38, height: 38)
                    .background(Color.primary.opacity(hovered ? 0.22 : 0.12), in: Circle())
                Text(title).font(large ? .system(size: 28, weight: .bold) : .title3.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(hovered ? Color.primary : Color.primary.opacity(0.85))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// From one item to the next: where one is, then two arrows in one shape.
struct StepControl: View {
    let position: String
    let previous: (() -> Void)?
    let next: (() -> Void)?
    var previousHelp = ""
    var nextHelp = ""

    private func arrow(_ symbol: String, _ action: (() -> Void)?, _ help: String) -> some View {
        StepArrow(symbol: symbol, action: action).help(help)
    }

    var body: some View {
        HStack(spacing: 14) {
            Text(position).font(.body.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
            HStack(spacing: 0) {
                arrow("chevron.left", previous, previousHelp)
                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 18)
                arrow("chevron.right", next, nextHelp)
            }
            .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct StepArrow: View {
    let symbol: String
    let action: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        Button { action?() } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold))
                .frame(width: 46, height: 38)
                .foregroundStyle(action == nil ? Color.primary.opacity(0.25) : .primary)
                .background(Color.primary.opacity(hovered && action != nil ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .onHover { hovered = $0 }
    }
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


/// A switch between the views of a page: one block, the view shown raised in it.
struct SegmentSwitch: View {
    let items: [(title: String, icon: String)]
    let selected: Int?
    /// The symbols alone, each named by its help.
    var iconOnly = false
    let action: (Int) -> Void
    @State private var hovered: Int?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                Button { action(index) } label: {
                    Group {
                        if iconOnly { Image(systemName: item.icon).help(item.title) } else { Label(item.title, systemImage: item.icon) }
                    }
                        .font(.body.weight(selected == index ? .semibold : .medium)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(selected == index ? Color.primary : (hovered == index ? Color.primary : .secondary))
                        .background(selected == index ? Color.primary.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                // Said, not only shown: which one it is, and that it is the one chosen.
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected == index ? .isSelected : [])
                .onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// One tab of a row of states: its name, its count, and a line under the one shown.
struct FilterTab: View {
    let title: String
    var count: Int?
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
                    if let count {
                        Text("\(count)").font(.callout.weight(.medium)).monospacedDigit()
                            .foregroundStyle(selected ? tint : Color.secondary.opacity(0.7))
                    }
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
            .popover(isPresented: $shown, arrowEdge: .bottom) { Group {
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
            }.focusEffectDisabled() }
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
            .background(hovered ? (item.destructive ? Color.red : Color.brand) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10))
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
    /// The colour of the collection, wherever it is told apart from the drive.
    static let collection = Color(red: 0.75, green: 0.30, blue: 0.86)
    /// The orange of the logo's gauge.
    static let brandWarm = Color(red: 0.98, green: 0.55, blue: 0.12)
}
