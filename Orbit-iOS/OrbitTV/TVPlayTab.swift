import MoonlightCore
import SwiftUI
import UIKit

/// Play (§6.3): the focused or running game full-bleed behind its title, Stream and Launch on PC; then shelves:
/// Continue (16:9), one shelf per launcher (2:3 posters, titles on focus), and Desktop & Sunshine apps (with
/// Second Screen). Selecting a card makes it the hero and moves focus to Stream; holding Select opens its menu.
/// With an older PC Companion (no `library`) the shelves list Sunshine's apps.
struct TVPlayTab: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var sunshine: MoonlightHostCoordinator
    @EnvironmentObject var library: OrbitGameLibraryController
    @EnvironmentObject var covers: OrbitGameCoverStore
    @EnvironmentObject var router: TVRouter
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @Environment(\.orbitPalette) private var palette
    @FocusState private var focus: PlayFocus?
    /// The game (or "desktop") the hero shows: the last card that had the focus.
    @State private var heroKey: String?
    @State private var confirmQuit: OrbitLibraryGame?

    enum PlayFocus: Hashable {
        case primary, secondary
        case card(shelf: String, id: String)
    }

    private static let desktopKey = "desktop"
    private static let secondScreenKey = "secondScreen"

    private enum Hero: Equatable {
        case desktop
        case game(OrbitLibraryGame)

        var game: OrbitLibraryGame? {
            if case let .game(game) = self { return game }
            return nil
        }
    }

    private var hasPC: Bool { vm.currentPC != nil || vm.isDemoMode }
    private var availability: TVStreamAvailability { router.availability(vm: vm, sunshine: sunshine) }

    var body: some View {
        let games = TVLibrary.games(vm: vm, library: library, sunshine: sunshine)
        let hero = heroItem(games)
        ZStack(alignment: .topLeading) {
            TVPlayBackdrop(game: hero.game, covers: covers, sunshineArt: hero.game.flatMap(art))
                .ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: TVLayout.sectionSpacing - TVLayout.liftRoom) {
                    if hasPC {
                        heroView(hero)
                        shelves(games)
                    } else {
                        noPCHero
                    }
                }
                .padding(.bottom, 80)
            }
        }
        .defaultFocus($focus, .primary)
        .onChange(of: focus) { _, newValue in
            guard case let .card(_, id)? = newValue, id != Self.secondScreenKey, id != heroKey else { return }
            withAnimation(.easeInOut(duration: 0.4)) { heroKey = id }
        }
        .confirmationDialog("Quit \(confirmQuit?.title ?? "the game") on \(vm.metrics.hostname)?",
                            isPresented: Binding(get: { confirmQuit != nil }, set: { if !$0 { confirmQuit = nil } }),
                            titleVisibility: .visible) {
            if let game = confirmQuit {
                Button("Quit game", role: .destructive) {
                    router.quit(game.title, sunshineApp: game.sunshineApp, vm: vm, sunshine: sunshine, library: library)
                    confirmQuit = nil
                }
            }
            Button("Cancel", role: .cancel) { confirmQuit = nil }
        } message: {
            Text("Unsaved progress in the game may be lost.")
        }
    }

    // MARK: Hero

    private func heroItem(_ games: [OrbitLibraryGame]) -> Hero {
        if heroKey == Self.desktopKey { return .desktop }
        if let heroKey, let game = games.first(where: { $0.id == heroKey }) { return .game(game) }
        if let running = TVLibrary.runningGame(in: games, vm: vm) { return .game(running) }
        if let recent = TVPlayShelves.continueGames(games).first { return .game(recent) }
        return .desktop
    }

    private func heroView(_ hero: Hero) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer(minLength: 0)
            Text(hero.game?.title ?? "Desktop")
                .font(.title.bold())
                .foregroundStyle(palette.text1)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                if hero.game?.isRunning == true {
                    Circle().fill(palette.positive).frame(width: 14, height: 14)
                }
                Text(meta(hero))
                    .lineLimit(1)
            }
            .font(.callout)
            .foregroundStyle(palette.text2)
            HStack(spacing: 32) {
                primaryButton(hero)
                secondaryButton(hero)
                if vm.metrics.sessionLocked == true, availability == .ready {
                    Button { router.showsUnlock = true } label: { Label("Unlock and stream…", systemImage: "lock.open") }
                        .buttonStyle(.bordered)
                    Button { router.showsUnlockOnly = true } label: { Label("Unlock only…", systemImage: "lock.open.fill") }
                        .buttonStyle(.bordered)
                }
            }
            .focusSection()
            .padding(.top, 8)
            if let reason = availability.reason, availability != .needsPairing {
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 1150, alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: 600, alignment: .bottomLeading)
    }

    /// "Steam · Running on PC · 138 fps", "Epic · Played 2 hr. ago · 87 GB", "Gaming PC's screen and sound".
    private func meta(_ hero: Hero) -> String {
        guard let game = hero.game else {
            return vm.metrics.sessionLocked == true ? "\(vm.metrics.hostname) is locked" : "\(vm.metrics.hostname)'s screen and sound, with the Siri Remote as a trackpad"
        }
        if game.isRunning {
            var parts = [game.source.title, "Running on PC"]
            if let fps = vm.metrics.fps, fps > 0, TVLibrary.runningGame(in: [game], vm: vm) != nil { parts.append("\(TVFormat.whole(fps)) fps") }
            return parts.joined(separator: " · ")
        }
        return OrbitGameFormat.meta(game)
    }

    @ViewBuilder
    private func primaryButton(_ hero: Hero) -> some View {
        if availability == .offline {
            Button { Task { await vm.wakePC(); router.show(vm.statusBanner) } } label: {
                Label(vm.isWaking ? "Waking…" : "Wake PC", systemImage: "power")
            }
            .tvPrimaryButton()
            .focused($focus, equals: .primary)
        } else {
            Button {
                if let game = hero.game {
                    router.streamGame(game, vm: vm, sunshine: sunshine, library: library, streamSettings: streamSettings)
                } else {
                    router.streamDesktop(vm: vm, sunshine: sunshine, streamSettings: streamSettings)
                }
            } label: {
                Label(hero.game == nil ? "Stream desktop" : "Stream", systemImage: "play.fill")
            }
            .tvPrimaryButton()
            .focused($focus, equals: .primary)
        }
    }

    @ViewBuilder
    private func secondaryButton(_ hero: Hero) -> some View {
        if let game = hero.game, availability != .offline {
            if game.isRunning {
                Button { confirmQuit = game } label: { Label("Quit on PC", systemImage: "xmark") }
                    .buttonStyle(.bordered)
                    .focused($focus, equals: .secondary)
            } else if game.canLaunch {
                Button { router.launchOnPC(game, vm: vm, library: library) } label: { Label("Launch on PC", systemImage: "desktopcomputer") }
                    .buttonStyle(.bordered)
                    .focused($focus, equals: .secondary)
            }
        }
    }

    /// No PC yet: say what to do, and offer the demo.
    private var noPCHero: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer(minLength: 0)
            Text("Play your PC games here")
                .font(.title.bold())
                .foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            Text("Add your Windows PC in Settings: import it from Orbit on your iPhone, or pair it with the code the PC shows.")
                .font(.callout)
                .foregroundStyle(palette.text2)
                .frame(maxWidth: 1100, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 32) {
                Button("Add a PC") { vm.selectedTab = TVTab.settings.rawValue }
                    .tvPrimaryButton()
                    .focused($focus, equals: .primary)
                Button("Try the demo") { vm.setDemoMode(true) }
                    .buttonStyle(.bordered)
            }
            .focusSection()
        }
        .frame(maxWidth: .infinity, minHeight: 600, alignment: .bottomLeading)
    }

    // MARK: Shelves

    @ViewBuilder
    private func shelves(_ games: [OrbitLibraryGame]) -> some View {
        let continueGames = TVPlayShelves.continueGames(games)
        if !continueGames.isEmpty {
            TVShelf("Continue") {
                ForEach(continueGames) { game in
                    wideCard(game, shelf: "continue")
                }
            }
        }
        libraryStatus(games)
        ForEach(TVPlayShelves.launchers(games), id: \.source) { shelf in
            TVShelf(shelf.source.title) {
                ForEach(shelf.games) { game in
                    posterCard(game, shelf: shelf.source.rawValue)
                }
            }
        }
        TVShelf("Desktop & Sunshine apps") {
            desktopCard
            ForEach(games.filter { $0.source == .sunshine }) { game in
                wideCard(game, shelf: "sunshine")
            }
            TVSecondScreenCard(host: sunshine) { router.showsSecondScreen = true }
                .focused($focus, equals: .card(shelf: Self.secondScreenKey, id: Self.secondScreenKey))
        }
    }

    /// Loading, an error, or a library with nothing in it.
    @ViewBuilder
    private func libraryStatus(_ games: [OrbitLibraryGame]) -> some View {
        if games.isEmpty, !vm.isDemoMode {
            if library.isLoading {
                HStack(spacing: 24) {
                    ProgressView()
                    Text("Loading the games on \(vm.metrics.hostname)…")
                        .font(.callout)
                        .foregroundStyle(palette.text2)
                }
                .padding(.vertical, 20)
            } else if let error = library.error {
                TVEmptyState(symbol: "exclamationmark.triangle", title: "Couldn't load your games", message: error) {
                    Button("Try again") { Task { await library.refresh { try vm.client() } } }
                        .buttonStyle(.bordered)
                }
            } else if vm.metrics.isOnline, library.support == .supported {
                TVEmptyState(symbol: "square.stack", title: "No games found",
                             message: "Orbit looks for Steam, Epic, GOG, Xbox, EA, Ubisoft and Battle.net games on \(vm.metrics.hostname).") {
                    Button("Scan again") { Task { await library.refresh({ try vm.client() }, rescan: true) } }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func art(_ game: OrbitLibraryGame) -> UIImage? {
        TVLibrary.sunshineArt(for: game, sunshine: sunshine, pcID: vm.selectedPCID)
    }

    private func pick(_ key: String) {
        withAnimation(.easeInOut(duration: 0.4)) { heroKey = key }
        focus = .primary
    }

    private func wideCard(_ game: OrbitLibraryGame, shelf: String) -> some View {
        let subtitle = game.isRunning ? "Running" : (OrbitGameFormat.played(game.lastPlayed) ?? game.source.title)
        return Button { pick(game.id) } label: {
            ZStack(alignment: .bottomLeading) {
                TVGameArt(game: game, covers: covers, icons: vm.appIcons, sunshineArt: art(game), shape: .landscape)
                LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.3), .init(color: .black.opacity(0.75), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.title)
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    HStack(spacing: 10) {
                        if game.isRunning { Circle().fill(palette.positive).frame(width: 12, height: 12) }
                        Text(subtitle)
                    }
                    .font(.callout)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
                }
                .padding(24)
            }
            .frame(width: TVLayout.wide.width, height: TVLayout.wide.height)
        }
        .buttonStyle(.card)
        .focused($focus, equals: .card(shelf: shelf, id: game.id))
        .contextMenu { menu(game) }
        .onAppear { TVLibrary.loadSunshineArt(for: game, sunshine: sunshine) }
        .accessibilityLabel(game.title)
        .accessibilityValue(subtitle)
    }

    private func posterCard(_ game: OrbitLibraryGame, shelf: String) -> some View {
        let focused = focus == .card(shelf: shelf, id: game.id)
        return VStack(alignment: .leading, spacing: 30) {
            Button { pick(game.id) } label: {
                TVGameArt(game: game, covers: covers, icons: vm.appIcons, sunshineArt: art(game), shape: .portrait)
                    .frame(width: TVLayout.poster.width, height: TVLayout.poster.height)
                    .overlay(alignment: .bottomLeading) {
                        if game.isRunning { TVRunningBadge().padding(16) }
                    }
            }
            .buttonStyle(.card)
            .focused($focus, equals: .card(shelf: shelf, id: game.id))
            .contextMenu { menu(game) }
            .accessibilityLabel(game.title)
            .accessibilityValue(game.isRunning ? "Running, \(game.source.title)" : game.source.title)
            // The Apple TV pattern: the title shows under the focused poster only.
            Text(game.title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(palette.text1)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: TVLayout.poster.width, alignment: .leading)
                .opacity(focused ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: focused)
                .accessibilityHidden(true)
        }
        .onAppear { TVLibrary.loadSunshineArt(for: game, sunshine: sunshine) }
    }

    private var desktopCard: some View {
        Button { pick(Self.desktopKey) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: vm.metrics.sessionLocked == true ? "lock.display" : "display")
                    .font(.system(size: 56, weight: .regular))
                    .foregroundStyle(palette.text2)
                    .padding(.bottom, 12)
                Text("Desktop")
                    .font(.headline)
                    .foregroundStyle(palette.text1)
                Text(vm.metrics.sessionLocked == true ? "Locked · unlock while streaming" : "The PC's whole screen")
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(28)
            .frame(width: TVLayout.wide.width, height: TVLayout.wide.height, alignment: .bottomLeading)
            .background(palette.surface2)
        }
        .buttonStyle(.card)
        .focused($focus, equals: .card(shelf: "desktop", id: Self.desktopKey))
        .accessibilityLabel("Desktop")
    }

    @ViewBuilder
    private func menu(_ game: OrbitLibraryGame) -> some View {
        Button { router.streamGame(game, vm: vm, sunshine: sunshine, library: library, streamSettings: streamSettings) } label: {
            Label("Stream", systemImage: "play.fill")
        }
        if game.canLaunch, !game.isRunning {
            Button { router.launchOnPC(game, vm: vm, library: library) } label: { Label("Launch on PC", systemImage: "desktopcomputer") }
        }
        if game.isRunning {
            Button(role: .destructive) { confirmQuit = game } label: { Label("Quit on PC", systemImage: "xmark") }
        }
    }
}

// MARK: - Shelves

enum TVPlayShelves {
    struct Launcher {
        var source: OrbitGameSource
        var games: [OrbitLibraryGame]
    }

    /// Running games, then the most recently played (at most 10).
    static func continueGames(_ games: [OrbitLibraryGame]) -> [OrbitLibraryGame] {
        Array(OrbitGameSort.recentlyPlayed.sorted(games.filter { $0.isRunning || $0.lastPlayed != nil }).prefix(10))
    }

    /// One shelf per launcher with games, in the usual launcher order; Sunshine's apps have their own shelf.
    static func launchers(_ games: [OrbitLibraryGame]) -> [Launcher] {
        let grouped = Dictionary(grouping: games.filter { $0.source != .sunshine }, by: \.source)
        return grouped.keys.sorted().map { Launcher(source: $0, games: OrbitGameSort.name.sorted(grouped[$0] ?? [])) }
    }
}

// MARK: - Backdrop

/// The hero's game, full bleed and darkened toward the text and the shelves; it cross-fades when the focus moves.
struct TVPlayBackdrop: View {
    let game: OrbitLibraryGame?
    @ObservedObject var covers: OrbitGameCoverStore
    var sunshineArt: UIImage?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            palette.bg0
            artwork
                .id(game?.id ?? "desktop")
                .transition(.opacity)
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.45), .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: palette.bg0.opacity(0), location: 0.3),
                                   .init(color: palette.bg0.opacity(0.85), location: 0.62),
                                   .init(color: palette.bg0, location: 0.82)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: game?.id)
        .task(id: game?.id) { if let game { await covers.load(game) } }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var artwork: some View {
        if let game {
            if let image = covers.image(for: game) ?? sunshineArt {
                // Portrait covers are blurred: cropped to 16:9 they would show only a sliver.
                let portrait = image.size.height > image.size.width
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .blur(radius: portrait ? 40 : 0)
                            .opacity(portrait ? 0.8 : 1)
                    }
                    .clipped()
            } else {
                Rectangle().fill(TVTonalArt.gradient(for: game.title))
            }
        } else {
            Rectangle().fill(LinearGradient(colors: [palette.surface2, palette.bg0], startPoint: .topTrailing, endPoint: .bottomLeading))
        }
    }
}
