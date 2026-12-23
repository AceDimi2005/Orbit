import SwiftUI
import UIKit

// Play with a controller in the hands, in the manner of Apple's Games app but with the PC's games: the chosen game's
// art fills the screen behind everything, its name stands large on top, and covers wait in a shelf below. Without a
// controller Play keeps its touch layout; `PlayView` puts these pieces in.

/// The chosen game's art behind the page, soft and dark enough to read on. It follows the choice a moment later, so
/// running along a shelf doesn't flicker.
struct GameBackdrop: View {
    let game: OrbitLibraryGame?
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: (OrbitLibraryGame) -> UIImage?
    @State private var shown: OrbitLibraryGame?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            palette.bg0
            if let shown, !reduceTransparency {
                GameArtwork(game: shown, covers: covers, icons: icons, sunshineArt: sunshineArt(shown), shape: .landscape, showsMarks: false)
                    .blur(radius: 36, opaque: true)
                    .overlay {
                        LinearGradient(stops: [.init(color: palette.bg0.opacity(0.35), location: 0), .init(color: palette.bg0.opacity(0.7), location: 0.45),
                                               .init(color: palette.bg0, location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                    .id(shown.id)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: game?.id) {
            if shown != nil { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.35)) { shown = game }
        }
    }
}

/// The chosen game's name and what is known about it, always the same height so the shelf below stays put.
struct GameSpotlight: View {
    let game: OrbitLibraryGame?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(game?.title ?? " ")
                .font(.system(verticalSize == .compact ? .title : .largeTitle, weight: .bold))
                .foregroundStyle(palette.text1)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            HStack(spacing: 6) {
                if game?.isRunning == true {
                    Circle().fill(palette.positive).frame(width: 8, height: 8)
                    Text("Running")
                } else {
                    Text(game.map { OrbitGameFormat.meta($0) } ?? " ")
                }
            }
            .font(.orbitSubhead)
            .foregroundStyle(palette.text2)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: verticalSize == .compact ? 60 : 108, alignment: .bottomLeading)
        .contentTransition(.opacity)
        .animation(.easeOut(duration: 0.2), value: game?.id)
        .accessibilityElement(children: .combine)
    }
}

/// A large cover of the shelf. The chosen one stands out: larger, with the ring around its art.
struct GameShelfCard: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: UIImage?
    var width: CGFloat
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            GameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt, shape: .portrait)
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if game.isRunning { GameRunningDot().padding(10) }
                }
                .modifier(GameFocusLook(radius: OrbitRadius.coverWide))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.title)
        .accessibilityValue(game.isRunning ? String(localized: "Running") : (OrbitGameFormat.played(game.lastPlayed) ?? game.source.title))
        .accessibilityAddTraits(.isButton)
    }
}

private struct GameRunningDot: View {
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Circle().fill(palette.positive).frame(width: 10, height: 10)
            .padding(5)
            .background(.black.opacity(0.55), in: Circle())
    }
}

/// How art shows that a controller chose it. Used inside a button's label.
struct GameFocusLook: ViewModifier {
    var radius: CGFloat
    @Environment(\.isPadFocused) private var isFocused
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius + 5, style: .continuous)
                    .inset(by: -5)
                    .strokeBorder(palette.text1, lineWidth: 3)
                    .opacity(isFocused ? 1 : 0)
            }
            .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 18, y: 10)
            .scaleEffect(isFocused && !reduceMotion ? 1.06 : 1)
            .animation(OrbitMotion.resolved(.spring(duration: 0.28, bounce: 0.12), reduceMotion: reduceMotion), value: isFocused)
            .orbitFocusShape(nil)
    }
}

/// What the buttons do, in a small bar at the bottom while the controller is used.
struct PadHintBar: View {
    struct Hint: Identifiable {
        let symbols: [String]
        let text: LocalizedStringKey
        var id: String { symbols.joined() }
    }

    let hints: [Hint]
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(hints)
            row(Array(hints.prefix(3)))
            row(Array(hints.prefix(2)))
        }
        .accessibilityHidden(true)
    }

    private func row(_ hints: [Hint]) -> some View {
        HStack(spacing: 16) {
            ForEach(hints) { hint in
                HStack(spacing: 5) {
                    ForEach(hint.symbols, id: \.self) { Image(systemName: $0).font(.system(size: 17)) }
                    Text(hint.text).font(.orbitFootnote)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(palette.text1)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .orbitGlass(in: Capsule())
    }
}
