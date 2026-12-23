import SwiftUI
import UIKit

/// A game's art, filling whatever frame it is given: the cover (from the PC, else the public URL), else Sunshine's
/// box art, else the exe icon on a plain tile, else a monogram. Never a gamepad symbol pretending to be art.
struct GameArtwork: View {
    enum Shape { case portrait, landscape }

    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: UIImage?
    var shape: Shape = .portrait
    /// Initials and the launcher's symbol on art made here. A backdrop wants the colours alone.
    var showsMarks = true
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        ZStack {
            if let image = covers.image(for: game) ?? sunshineArt {
                Rectangle().fill(palette.surface2)
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    }
                    .clipped()
                    .transition(.opacity)
            } else if let icon = icons.image(for: game.iconID) {
                monogramTile(showsInitials: false)
                    .overlay {
                        Image(uiImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: shape == .portrait ? 56 : 64, height: shape == .portrait ? 56 : 64)
                    }
            } else if covers.showsGeneratedArt {
                DemoCoverArt(game: game, shape: shape, showsMarks: showsMarks)
            } else {
                monogramTile(showsInitials: showsMarks)
            }
        }
        .animation(.easeOut(duration: 0.2), value: covers.image(for: game) != nil)
        .task(id: "\(game.id)|\(game.coverID ?? "")|\(icons.scopeVersion)") {
            icons.request(game.iconID)
            await covers.load(game)
        }
        .accessibilityHidden(true)
    }

    private func monogramTile(showsInitials: Bool) -> some View {
        Rectangle()
            .fill(palette.surface2)
            .overlay {
                if showsInitials {
                    Text(verbatim: game.monogram)
                        .font(.system(size: shape == .portrait ? 28 : 34, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(8)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showsMarks {
                    Image(systemName: game.source.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.glyph)
                        .padding(10)
                }
            }
    }
}

/// The library's portrait cover: 2:3 art, then a title that always has room for two lines, then the launcher
/// (or "● Running"). Rows line up because every title reserves two lines.
struct GameCoverCard: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: UIImage?
    var action: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay { GameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt, shape: .portrait) }
                    .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.cover, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: OrbitRadius.cover, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
                    .modifier(GameFocusLook(radius: OrbitRadius.cover))
                VStack(alignment: .leading, spacing: 2) {
                    ZStack(alignment: .topLeading) {
                        // Two invisible lines keep every title the same height.
                        Text(verbatim: "A\nA").hidden().accessibilityHidden(true)
                        Text(game.title)
                            .foregroundStyle(palette.text1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.orbitFootnote.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    GameStatusLine(game: game)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.title)
        .accessibilityValue(game.isRunning ? String(localized: "Running, \(game.source.title)") : game.source.title)
        .accessibilityAddTraits(.isButton)
    }
}

/// "● Running" with the `positive` dot, else the launcher's name.
struct GameStatusLine: View {
    let game: OrbitLibraryGame
    var onArt = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 5) {
            if game.isRunning {
                Circle().fill(palette.positive).frame(width: 7, height: 7)
                Text("Running")
            } else {
                Text(game.source.title)
            }
        }
        .font(.orbitCaption)
        .foregroundStyle(onArt ? Color.white.opacity(0.85) : palette.text2)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

/// The Continue shelf's landscape card: 16:9 art, the title in white on a bottom scrim. The card grows with the
/// title instead of clipping it.
struct GameContinueCard: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: UIImage?
    var width: CGFloat = 280
    var action: () -> Void
    @Environment(\.orbitPalette) private var palette

    private var subtitle: String {
        game.isRunning ? String(localized: "Running") : (OrbitGameFormat.played(game.lastPlayed) ?? game.source.title)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                Text(game.title)
                    .font(.orbitHeadline)
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    if game.isRunning { Circle().fill(palette.positive).frame(width: 7, height: 7) }
                    Text(subtitle)
                }
                .font(.orbitFootnote)
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .padding(14)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: width * 9 / 16, alignment: .bottomLeading)
            .background {
                GameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt, shape: .landscape)
                    .overlay {
                        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.35), .init(color: .black.opacity(0.6), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.title)
        .accessibilityValue(subtitle)
        .accessibilityAddTraits(.isButton)
    }
}
