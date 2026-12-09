import SwiftUI
import TuneMenderCore

/// The lyrics button: greyed when the track has none, it opens the lyrics panel.
struct LyricsButton: View {
    @EnvironmentObject private var player: Player
    var side: CGFloat = 36
    @State private var shown = false

    private var available: Bool { player.lyrics != nil }

    var body: some View {
        PlayerButton(icon: "quote.bubble", side: side,
                     tint: shown ? .brand : .primary,
                     help: available ? L("Lyrics") : L("No lyrics in this file")) {
            shown = true
        }
        .disabled(!available)
        // The panel reads the playhead itself, in a small view of its own: the button does not
        // watch it, and its ticks redraw nothing here.
        .popover(isPresented: $shown, arrowEdge: .top) { Group {
            LyricsPanel()
                .environmentObject(player)
                .environmentObject(player.playhead)
        }.focusEffectDisabled() }
        // Another track: the words of the last one have nothing to do here.
        .onChange(of: player.current?.url) { _, _ in if shown { shown = false } }
        #if DEBUG
        // For screen captures while developing: TUNEMENDER_SHOW=lyrics opens the panel once words are read.
        .onChange(of: available) { _, there in
            if there, ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"] == "lyrics" { shown = true }
        }
        #endif
    }
}

/// The lyrics of the track being played, to scroll through; the sung line follows the music.
struct LyricsPanel: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        Group {
            if let lyrics = player.lyrics {
                VStack(spacing: 0) {
                    header(lyrics)
                    Divider()
                    if lyrics.synced {
                        SyncedLyrics(lyrics: lyrics)
                    } else {
                        PlainLyrics(lyrics: lyrics)
                    }
                }
            } else {
                Color.clear
            }
        }
        .frame(width: 380, height: 460)
    }

    private func header(_ lyrics: Lyrics) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline.weight(.bold)).lineLimit(1)
            if let artist = player.current?.artist, !artist.isEmpty {
                Text(artist).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            if lyrics.synced {
                // Said once for the whole panel: a line of its own, not a help per line.
                Text(L("Click a line to jump there."))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
    }

    private var title: String {
        guard let track = player.current else { return "" }
        return track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
    }
}

/// A text that is not timed: nothing follows the music, and the words can be selected.
private struct PlainLyrics: View {
    let lyrics: Lyrics

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(lyrics.lines) { line in
                    if line.text.isEmpty {
                        // An empty line is a silence: a fixed gap, not a line of text.
                        Color.clear.frame(height: 10)
                    } else {
                        Text(line.text)
                            .font(.title3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .textSelection(.enabled)
    }
}

/// Timed lyrics: the sung line is lit and kept in the middle; a click on a line moves the music.
private struct SyncedLyrics: View {
    @EnvironmentObject private var player: Player
    let lyrics: Lyrics
    /// The rank of the line being sung, brought up by `LyricsFollower` only when it changes.
    @State private var current: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(lyrics.lines) { line in
                        row(line)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
            }
            // The ticks of the player redraw this small view alone, never the whole panel.
            .background(LyricsFollower(lyrics: lyrics, line: $current))
            .onChange(of: current) { _, line in
                guard let line else { return }
                // Only when the line changes; a scroll by hand is left alone until the next one.
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(line, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder private func row(_ line: Lyrics.Line) -> some View {
        if line.text.isEmpty {
            Color.clear.frame(height: 10).id(line.id)
        } else {
            let sung = line.id == current
            Text(line.text)
                .font(.title3)
                .fontWeight(sung ? .bold : .regular)
                .foregroundStyle(sung ? Color.brand : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .onTapGesture { if let time = line.time { player.seek(to: time) } }
                .id(line.id)
        }
    }
}

/// Watches the playhead and hands the rank of the sung line up, only when it changes.
private struct LyricsFollower: View {
    @EnvironmentObject private var playhead: Playhead
    let lyrics: Lyrics
    @Binding var line: Int?

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .onChange(of: playhead.position, initial: true) { _, position in
                let sung = lyrics.line(at: position)
                if sung != line { line = sung }
            }
    }
}
