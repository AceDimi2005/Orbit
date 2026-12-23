import SwiftUI
import UIKit

/// Game detail (§5.2): a 16:9 art header with a glass close button, the title, "Steam · Played 2 hr. ago · 64 GB",
/// [Stream], (Launch on PC) and, while it runs, a destructive "Quit on PC" behind a confirmation.
struct GameDetailSheet: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: UIImage?
    var pcName: String
    var availability: PlayStreamAvailability
    /// The game is a Sunshine app of its own (streams that app instead of the desktop).
    var streamsSunshineApp: Bool
    /// Launch on PC is possible (the PC can start it, or it is a Sunshine app).
    var canLaunchOnPC: Bool
    var isOnline: Bool
    var onStream: () -> Void
    var onLaunch: () -> Void
    var onQuit: () -> Void
    @State private var confirmsQuit = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var streamTitle: String {
        availability == .needsPairing ? String(localized: "Pair to stream") : String(localized: "Stream")
    }

    private var explanation: String {
        if streamsSunshineApp {
            return String(localized: "Streams the Sunshine app “\(game.sunshineApp ?? game.title)” from \(pcName).")
        }
        if game.canLaunch {
            return String(localized: "Stream starts your desktop and opens the game through \(game.source.title).")
        }
        return String(localized: "Orbit can't start this game directly. Stream the desktop and open it from \(game.source.title) on the PC.")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 6) {
                    Text(game.title)
                        .font(.orbitTitle)
                        .foregroundStyle(palette.text1)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(OrbitGameFormat.meta(game))
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    if game.isRunning {
                        OrbitStatusPill(.online, text: String(localized: "Running on \(pcName)"))
                            .padding(.top, 2)
                    }
                }
                .padding(.top, 20)

                VStack(spacing: 12) {
                    Button(action: onStream) {
                        Label(streamTitle, systemImage: availability == .needsPairing ? "link" : "play.fill")
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    .padPreferred()
                    .disabled(availability == .offline || availability == .sunshineUnavailable)

                    Button(action: onLaunch) {
                        Label("Launch on PC", systemImage: "desktopcomputer")
                    }
                    .buttonStyle(OrbitSecondaryButtonStyle(fullWidth: true))
                    .disabled(!canLaunchOnPC || !isOnline || game.isRunning)

                    if game.isRunning {
                        Button(role: .destructive) {
                            OrbitHaptics.warning()
                            confirmsQuit = true
                        } label: {
                            Text("Quit on PC")
                                .font(.orbitSubheadStrong)
                                .foregroundStyle(palette.danger)
                                .frame(maxWidth: .infinity, minHeight: OrbitSpacing.minTapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(OrbitPlainPressStyle())
                        .disabled(!isOnline)
                    }
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 8) {
                    Text(explanation)
                    if let reason = availability.reason { Text(reason) }
                    if !canLaunchOnPC, !streamsSunshineApp {
                        Text("Launch on PC isn't available for this game.")
                    }
                }
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(palette.bg0.ignoresSafeArea())
        .orbitConfirmation(Text("Quit \(game.title) on \(pcName)?"), isPresented: $confirmsQuit, titleVisibility: .visible) {
            Button("Quit game", role: .destructive, action: onQuit)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress in the game is lost.")
        }
    }

    private var header: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay { GameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt, shape: .landscape) }
            .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.text1)
                        .frame(width: 36, height: 36)
                        .orbitGlass(in: Circle(), interactive: true)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(OrbitPlainPressStyle())
                .padding(6)
                .accessibilityLabel("Close")
            }
            .padding(.top, 20)
    }
}

/// iPad (iOS 18+): Game detail is a large page-sized sheet over the library, not the small form sheet; iPhone
/// is unchanged (a full-height sheet either way).
struct GameDetailSheetSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.presentationSizing(.page)
        } else {
            content
        }
    }
}
