import MoonlightCore
import SwiftUI

// The PC tab's one prominent action (§3.9): stream what runs on the PC, the last game, or the desktop.
// It streams exactly like the Play tab: a Sunshine app streams itself, any other game streams the desktop
// and asks the PC to open it; Sunshine through `MoonlightHostCoordinator`, the stream through
// `MoonlightStreamController`, and the Second Screen check first. Art and "last played" come from the PC's
// game library (Shared/OrbitGameLibrary.swift); older PCs fall back to what this iPhone saw running.

/// The last game seen running on each PC: the "Recent" state for PCs without the game library.
enum PCRecentGameStore {
    struct Entry: Codable, Equatable {
        var title: String
        var lastSeen: Date
    }

    private static func key(_ pcID: String) -> String { "orbit.pc.lastGame.\(pcID)" }

    static func entry(pcID: String) -> Entry? {
        guard !pcID.isEmpty, let data = UserDefaults.standard.data(forKey: key(pcID)) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    /// Called while a game runs; writes at most once a minute.
    static func note(_ title: String, pcID: String, at date: Date = Date()) {
        guard !pcID.isEmpty, !title.isEmpty else { return }
        if let current = entry(pcID: pcID), current.title == title, date.timeIntervalSince(current.lastSeen) < 60 { return }
        if let data = try? JSONEncoder().encode(Entry(title: title, lastSeen: date)) {
            UserDefaults.standard.set(data, forKey: key(pcID))
        }
    }
}

struct StreamLaunchCard: View {
    @ObservedObject var vm: OrbitViewModel
    @StateObject private var sunshine = MoonlightHostCoordinator()
    @StateObject private var library = OrbitGameLibraryController()
    @StateObject private var covers = OrbitGameCoverStore()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @State private var showsPairing = false
    @State private var showsUnlockPrompt = false
    @State private var showsUnlockOnly = false
    @State private var confirmsQuit = false
    @State private var note: String?
    @State private var noteTask: Task<Void, Never>?
    @State private var secondScreenCheck: OrbitSecondScreenStreamCheck?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitTheme) private var theme

    private enum Mode: Equatable {
        /// A game runs on the PC. `game` is its library entry, when the library knows it.
        case playing(String, OrbitLibraryGame?)
        /// Nothing runs; the most recently played game.
        case recent(String, Date, OrbitLibraryGame?)
        case desktop
    }

    private var games: [OrbitLibraryGame] {
        PlayLibrary.libraryGames(library.games, sunshineRunningTitle: vm.isDemoMode ? nil : sunshine.runningAppTitle)
    }

    private var mode: Mode {
        if let active = vm.metrics.activeGame, !active.isEmpty {
            let match = games.first { $0.title.caseInsensitiveCompare(active) == .orderedSame }
                ?? games.first { $0.isRunning && !vm.isDemoMode }
            return .playing(match?.title ?? active, match)
        }
        if let running = games.first(where: \.isRunning) { return .playing(running.title, running) }
        if let last = games.filter({ $0.lastPlayed != nil }).max(by: { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }),
           let date = last.lastPlayed {
            return .recent(last.title, date, last)
        }
        // Older PC Companion: the last game this iPhone saw, when it can be streamed by name.
        if !vm.isDemoMode, let recent = PCRecentGameStore.entry(pcID: vm.selectedPCID), sunshine.app(titled: recent.title) != nil {
            return .recent(recent.title, recent.lastSeen, nil)
        }
        return .desktop
    }

    private var canStream: Bool { sunshine.isPaired && sunshine.reachable && vm.metrics.isOnline && !vm.isDemoMode }
    private var isReturning: Bool { stream.session?.isActive == true && !stream.isPresented }

    private var sunshineKey: String {
        "\(vm.selectedPCID)|\(vm.cleanHost())|\(vm.secondaryHost)|\(vm.usingSecondaryAddress)|\(vm.metrics.isOnline)|\(vm.sunshineInfo?.httpPort ?? 0)"
    }

    private var libraryKey: String {
        "\(vm.selectedPCID)|\(vm.isDemoMode)|\(vm.metrics.isOnline)|\(vm.hasSecureConnection)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.m) {
            HStack(alignment: .top, spacing: OrbitSpacing.s) {
                thumbnail
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.orbitHeadline)
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle)
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    statLine
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if hasMenu { menu }
            }
            primaryButton
            if case .recent = mode, canStream, !isReturning {
                Button("Stream desktop") { startDesktop() }
                    .buttonStyle(OrbitTextButtonStyle())
                    .frame(maxWidth: .infinity)
                    .padding(.top, -8)
            }
            if let note {
                Text(note)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            }
        }
        .padding(OrbitSpacing.cardPadding)
        .orbitCard()
        .animation(OrbitMotion.state, value: mode)
        .animation(OrbitMotion.state, value: note)
        .task(id: sunshineKey) { await syncSunshine() }
        .task(id: libraryKey) { await loadLibrary() }
        .onChange(of: vm.metrics.activeGame, initial: true) { old, game in
            if let game, !vm.isDemoMode { PCRecentGameStore.note(game, pcID: vm.selectedPCID) }
            // A game started or ended: the library knows its new "last played" and running state.
            if old != game, !vm.isDemoMode, vm.hasSecureConnection, vm.metrics.isOnline {
                Task { await library.refresh({ try vm.companionClient() }, maxAge: 10) }
            }
        }
        .secondScreenStreamGuard($secondScreenCheck, context: vm.streamDisplayContext, host: sunshine)
        .sheet(isPresented: $showsPairing) {
            MoonlightPairingView(host: sunshine, pcName: vm.selectedPCName, accent: theme.accent, automation: pairingAutomation) { showsPairing = false }
                .presentationDetents([.large])
                .presentationBackground(theme.background)
        }
        // "Unlock and stream": the password first, then the stream, shown once this sheet has closed.
        .sheet(isPresented: $showsUnlockPrompt, onDismiss: { stream.presentPendingStream() }) {
            MoonlightUnlockPromptSheet(host: sunshine, pcName: vm.selectedPCName, accent: theme.accent) { secret in
                guard let app = sunshine.desktopApp else { secret.discard(); return }
                startStream(app, signIn: secret, present: false)
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(theme.background)
        }
        // "Unlock only": the PIN or password through a short headless connection; no stream opens.
        .sheet(isPresented: $showsUnlockOnly) {
            MoonlightUnlockOnlySheet(host: sunshine, pcName: vm.selectedPCName, accent: theme.accent)
                .presentationDetents([.medium, .large])
                .presentationBackground(theme.background)
        }
        .confirmationDialog(quitTitle, isPresented: $confirmsQuit, titleVisibility: .visible) {
            Button("Quit game", role: .destructive) { quitGame() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress in the game may be lost.")
        }
    }

    // MARK: Words

    private var title: String {
        switch mode {
        case .playing(let game, _), .recent(let game, _, _): return game
        case .desktop: return "Desktop"
        }
    }

    private var subtitle: String? {
        switch mode {
        case .playing(_, let game):
            let place = "Running on \(vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName)"
            guard let source = game?.source, source != .sunshine else { return place }
            return "\(place) · \(source.title)"
        case .recent(_, let date, let game):
            let played = "Last played \(date.formatted(.relative(presentation: .named)))"
            guard let source = game?.source, source != .sunshine else { return played }
            return "\(played) · \(source.title)"
        case .desktop:
            if vm.isDemoMode || !vm.metrics.isOnline { return "Your PC's screen, on this \(OrbitWebcamDevice.word)." }
            if !sunshine.isPaired { return sunshine.reachable ? "Pair with Sunshine once to stream." : "Sunshine isn't answering on the PC." }
            return sunshine.reachable ? settingsSummary : "Sunshine isn't answering on the PC."
        }
    }

    @ViewBuilder
    private var statLine: some View {
        if case .playing = mode, let fps = vm.metrics.fps, fps > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: PCFormat.whole(fps))
                    .orbitNumberFont(.inline)
                    .foregroundStyle(palette.text1)
                    .contentTransition(.numericText())
                Text(verbatim: "fps · \(PCFormat.number(1000 / fps)) ms")
                    .font(.orbitFootnote.monospacedDigit())
                    .foregroundStyle(palette.text2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
    }

    private var settingsSummary: String {
        let settings = streamSettings.settings
        let size = settings.pixelSize(hostSupportsHEVC: sunshine.hostSupportsHEVC)
        return "\(size.shortTitle) · \(settings.frameRate) fps · \(settings.bitrateKbps(for: size) / 1000) Mbps"
    }

    private var quitTitle: String { "Quit \(title) on the PC?" }

    // MARK: Thumbnail

    /// 56 × 75 portrait art: the game's cover (or icon, or monogram), or the display glyph for the desktop.
    @ViewBuilder
    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group {
            switch mode {
            case .playing(_, .some(let game)), .recent(_, _, .some(let game)):
                GameArtwork(game: game, covers: covers, icons: vm.appIcons, shape: .portrait)
            case .playing(let title, nil), .recent(let title, _, nil):
                palette.surface2.overlay {
                    Text(verbatim: OrbitLibraryGame(id: "", source: .sunshine, title: title).monogram)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(4)
                }
            case .desktop:
                palette.surface2.overlay {
                    Image(systemName: "display")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(palette.text3)
                }
            }
        }
        .frame(width: 56, height: 75)
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }

    // MARK: Menu

    private var playingGame: OrbitLibraryGame? {
        if case .playing(_, let game) = mode { return game }
        return nil
    }

    private var recentGame: OrbitLibraryGame? {
        if case .recent(_, _, let game) = mode { return game }
        return nil
    }

    private var isPlaying: Bool {
        if case .playing = mode { return true }
        return false
    }

    private var canLaunchRecent: Bool {
        guard let game = recentGame else { return false }
        return game.canLaunch && game.source != .sunshine && (vm.metrics.isOnline || vm.isDemoMode)
    }

    private var hasMenu: Bool {
        (isPlaying && vm.metrics.isOnline) || canLaunchRecent || showsUnlockOption
    }

    private var showsUnlockOption: Bool {
        vm.metrics.sessionLocked == true && canStream && sunshine.desktopApp != nil && !isReturning
    }

    private var menu: some View {
        Menu {
            if showsUnlockOption {
                Button("Unlock and stream…", systemImage: "lock.open") { showsUnlockPrompt = true }
                Button("Unlock only…", systemImage: "lock.open.fill") { showsUnlockOnly = true }
            }
            if let game = recentGame, canLaunchRecent {
                Button("Launch on PC", systemImage: "desktopcomputer") { launchOnPC(game) }
            }
            if isPlaying {
                Button("Quit game…", systemImage: "xmark.circle", role: .destructive) {
                    OrbitHaptics.warning()
                    confirmsQuit = true
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.text1)
                .frame(width: 36, height: 36)
                .background(palette.surface3, in: Circle())
                .frame(width: OrbitSpacing.minTapTarget, height: OrbitSpacing.minTapTarget)
                .contentShape(Circle())
        }
        .padding(-4)
        .accessibilityLabel("More")
    }

    // MARK: Primary

    private var primaryButton: some View {
        Button(action: primaryAction) { primaryLabel }
            .buttonStyle(OrbitPrimaryButtonStyle())
            .disabled(primaryDisabled)
    }

    @ViewBuilder
    private var primaryLabel: some View {
        if isReturning {
            Label("Return to stream", systemImage: "play.fill")
        } else if !vm.isDemoMode && !sunshine.isPaired {
            Label("Set up streaming", systemImage: "link")
        } else {
            switch mode {
            case .playing(let game, _), .recent(let game, _, _):
                ViewThatFits(in: .horizontal) {
                    Label("Stream \(game)", systemImage: "play.fill").lineLimit(1)
                    Label("Stream game", systemImage: "play.fill").lineLimit(1)
                }
            case .desktop:
                Label("Stream desktop", systemImage: "play.fill")
            }
        }
    }

    private var primaryDisabled: Bool {
        if isReturning || vm.isDemoMode { return false }
        guard vm.metrics.isOnline else { return true }
        if !sunshine.isPaired { return false }
        return !canStream || sunshine.desktopApp == nil
    }

    private func primaryAction() {
        if isReturning { stream.isPresented = true; return }
        if vm.isDemoMode {
            // A sample frame of the demo PC's screen; with a real PC this starts the stream.
            OrbitHaptics.press()
            vm.openDesktopPreview()
            return
        }
        guard sunshine.isPaired else { showsPairing = true; return }
        OrbitHaptics.press()
        switch mode {
        case .playing(let name, let game):
            // Already running: its Sunshine app, else the desktop it runs on.
            if let app = sunshineApp(name, game) ?? sunshine.desktopApp { startStream(app) }
        case .recent(let name, _, let game):
            if let app = sunshineApp(name, game) {
                startStream(app)
            } else if let game, let desktop = sunshine.desktopApp {
                // Like Play: stream the desktop, then ask the PC to open the game on it.
                startStream(desktop)
                guard game.canLaunch else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    do { try await library.launch(game) { try vm.companionClient() } }
                    catch { show("Couldn't open \(game.title): \(error.localizedDescription)") }
                }
            } else {
                startDesktop()
            }
        case .desktop:
            startDesktop()
        }
    }

    private func sunshineApp(_ title: String, _ game: OrbitLibraryGame?) -> MoonlightApp? {
        if let name = game?.sunshineApp, let app = sunshine.app(titled: name) { return app }
        return sunshine.app(titled: title)
    }

    private func startDesktop() {
        if let app = sunshine.desktopApp { startStream(app) }
    }

    private func startStream(_ app: MoonlightApp, signIn: MoonlightSignInSecret? = nil, present: Bool = true) {
        let begin = { stream.begin(.init(host: sunshine, app: app, pcName: vm.selectedPCName, settings: streamSettings.settings, signIn: signIn), present: present) }
        // Never in place of a second screen's stream; ask first while this PC still shows the extra display.
        if let check = OrbitSecondScreenStreamCheck(pcID: vm.streamDisplayContext.pcID, start: begin) { secondScreenCheck = check; return }
        begin()
    }

    private func launchOnPC(_ game: OrbitLibraryGame) {
        OrbitHaptics.press()
        if vm.isDemoMode {
            library.markRunningDemo(game.id)
            show("Demo mode: \(game.title) would start on the PC.")
            return
        }
        Task { @MainActor in
            do {
                try await library.launch(game) { try vm.companionClient() }
                show("Starting \(game.title) on \(vm.selectedPCName)…")
                try? await Task.sleep(for: .seconds(6))
                await library.refresh { try vm.companionClient() }
            } catch {
                OrbitHaptics.error()
                show(error.localizedDescription)
            }
        }
    }

    /// Sunshine's own session when that is what runs, else the PC's close-active-game action (like Play).
    private func quitGame() {
        library.markStopped(playingGame?.id)
        if !vm.isDemoMode, let running = sunshine.runningAppTitle, let app = playingGame?.sunshineApp,
           running.caseInsensitiveCompare(app) == .orderedSame {
            Task { await sunshine.quitRunningApp() }
            OrbitHaptics.success()
            return
        }
        Task { if await vm.sendPowerAction("kill_game") { OrbitHaptics.success() } else { OrbitHaptics.error() } }
    }

    private func show(_ message: String) {
        noteTask?.cancel()
        note = message
        noteTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            note = nil
        }
    }

    // MARK: Loading

    private var pairingAutomation: MoonlightPairingAutomation? {
        guard vm.metrics.isOnline, !vm.isDemoMode else { return nil }
        return MoonlightPairingAutomation(canSubmitPIN: vm.sunshineInfo?.canSubmitPin ?? false, canStartSunshine: vm.sunshineInfo?.canStart ?? false,
                                          sunshineRunning: vm.sunshineInfo?.running ?? true, client: { try vm.companionClient() })
    }

    private func syncSunshine() async {
        guard !vm.isDemoMode else { return }
        sunshine.configure(pcID: vm.selectedPCID, address: vm.cleanHost(), secondaryAddress: vm.secondaryHost,
                           preferSecondary: vm.usingSecondaryAddress,
                           httpPort: vm.sunshineInfo?.httpPort ?? 47989, httpsPort: vm.sunshineInfo?.httpsPort ?? 47984)
        if vm.metrics.isOnline { await sunshine.refresh() }
    }

    /// The PC's game library: the cached copy first, then one fresh answer, then every couple of minutes.
    private func loadLibrary() async {
        if vm.isDemoMode {
            library.showDemo()
            covers.configure(scope: "demo", makeClient: nil)
            return
        }
        library.select(pcID: vm.selectedPCID)
        let makeClient: (() throws -> OrbitAPIClient)? = vm.hasSecureConnection ? { [vm] in try vm.companionClient() } : nil
        covers.configure(scope: vm.selectedPCID, makeClient: makeClient)
        guard vm.metrics.isOnline, vm.hasSecureConnection else { return }
        vm.prepareAppIcons()
        await library.refresh({ try vm.companionClient() }, maxAge: 30)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, library.support == .supported else { continue }
            await library.refresh({ try vm.companionClient() }, maxAge: 100)
        }
    }
}
