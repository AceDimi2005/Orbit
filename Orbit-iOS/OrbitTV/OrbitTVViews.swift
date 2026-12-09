import MoonlightCore
import SwiftUI
import UIKit

// The Apple TV app's shell: the native top tab bar (Play · PC · Audio · Settings), the full-screen pages every tab can
// open (Power, Sunshine pairing, Second Screen, Stream quality, Unlock), the Windows shutdown countdown banner and
// the stream itself. The tabs are in TVPlayTab.swift, TVPCTab.swift, TVAudioTab.swift and TVSettingsTab.swift; the
// building blocks in TVComponents.swift.

// MARK: - Root

struct OrbitTVRootView: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    /// One Sunshine host, one game library and one cover store for every tab (Play, PC's Now playing, Settings).
    @StateObject private var sunshine = MoonlightHostCoordinator()
    @StateObject private var library = OrbitGameLibraryController()
    @StateObject private var covers = OrbitGameCoverStore()
    @StateObject private var router = TVRouter()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        ZStack {
            palette.bg0.ignoresSafeArea()
            VStack(spacing: 0) {
                TVPowerCountdownBanner()
                TabView(selection: $vm.selectedTab) {
                    TVPlayTab()
                        .tabItem { Text("Play") }
                        .tag(TVTab.play.rawValue)
                    TVPCTab()
                        .tabItem { Text("PC") }
                        .tag(TVTab.pc.rawValue)
                    TVAudioTab()
                        .tabItem { Text("Audio") }
                        .tag(TVTab.audio.rawValue)
                    TVSettingsTab()
                        .tabItem { Text("Settings") }
                        .tag(TVTab.settings.rawValue)
                }
            }
        }
        .environmentObject(sunshine)
        .environmentObject(library)
        .environmentObject(covers)
        .environmentObject(router)
        .overlay(alignment: .bottom) { TVToast(text: router.toast) }
        // The Siri Remote's Play/Pause controls the PC's media whenever no stream is open.
        .onPlayPauseCommand {
            Task { await vm.sendAction("media_play_pause") }
        }
        .fullScreenCover(isPresented: $stream.isPresented) {
            MoonlightStreamScreen(controller: stream, accent: palette.accent)
        }
        .fullScreenCover(isPresented: $router.showsPower) {
            TVPowerPage().environmentObject(vm).environmentObject(router)
        }
        .fullScreenCover(isPresented: $router.showsPairing) {
            TVSunshinePairingPage(host: sunshine).environmentObject(vm).environmentObject(router)
        }
        .fullScreenCover(isPresented: $router.showsStreamSettings) {
            MoonlightStreamSettingsView(store: streamSettings, accent: palette.accent, hostSupportsHEVC: sunshine.hostSupportsHEVC) {
                router.showsStreamSettings = false
            }
        }
        // Full screen (a tvOS sheet is a small card). The second screen's stream starts with the page open: it shows
        // once the page has gone.
        .fullScreenCover(isPresented: $router.showsSecondScreen, onDismiss: { stream.presentPendingStream() }) {
            TVSecondScreenSheet(host: sunshine, onPair: {
                router.showsSecondScreen = false
                router.showsPairing = true
            }, onStreamBegan: { router.showsSecondScreen = false }) { router.showsSecondScreen = false }
                .environmentObject(vm)
        }
        // "Unlock PC": the password first; the stream launches right away and shows once this page has closed.
        .fullScreenCover(isPresented: $router.showsUnlock, onDismiss: { stream.presentPendingStream() }) {
            MoonlightUnlockPromptSheet(host: sunshine, pcName: vm.metrics.hostname, accent: palette.accent) { secret in
                guard let app = sunshine.desktopApp else { secret.discard(); return }
                router.startStream(app, vm: vm, sunshine: sunshine, streamSettings: streamSettings, signIn: secret, present: false)
            }
        }
        // "Unlock only": the PIN or password through a short headless connection; no stream opens.
        .fullScreenCover(isPresented: $router.showsUnlockOnly) {
            MoonlightUnlockOnlySheet(host: sunshine, pcName: vm.metrics.hostname, accent: palette.accent)
        }
        .secondScreenStreamGuard($router.secondScreenCheck, context: vm.streamDisplayContext, host: sunshine)
        .onChange(of: vm.metrics.sessionLocked, initial: true) { _, locked in stream.pcLocked = locked == true }
        .task(id: sunshineKey) { await syncSunshine() }
        .task(id: libraryKey) { await libraryLoop() }
        #if DEBUG
        .task { await TVDebugHooks.apply(vm: vm, router: router) }
        #endif
    }

    // MARK: Sunshine and the library, for every tab

    private var sunshineKey: String {
        "\(vm.currentPC?.id ?? "")|\(vm.currentPC?.address ?? "")|\(vm.currentPC?.secondaryHost ?? "")|\(vm.usingSecondaryAddress)|\(vm.metrics.isOnline)|\(vm.sunshineInfo?.httpPort ?? 0)|\(vm.isDemoMode)"
    }

    private func syncSunshine() async {
        guard !vm.isDemoMode, let pc = vm.currentPC else { return }
        // Sunshine runs on the same PC: try its secondary address too, first while the agent only answers there.
        sunshine.configure(pcID: pc.id, address: pc.address, secondaryAddress: pc.secondaryHost, preferSecondary: vm.usingSecondaryAddress,
                           httpPort: vm.sunshineInfo?.httpPort ?? 47989, httpsPort: vm.sunshineInfo?.httpsPort ?? 47984)
        if vm.metrics.isOnline { await sunshine.refresh() }
    }

    private var libraryKey: String { "\(vm.isDemoMode)|\(vm.currentPC?.id ?? "")|\(vm.metrics.isOnline)" }

    /// Loads the library when the PC or the connection changes, then keeps "Running" current.
    private func libraryLoop() async {
        if vm.isDemoMode {
            library.showDemo()
            covers.configure(scope: "demo", makeClient: nil)
            return
        }
        guard let pc = vm.currentPC else {
            library.select(pcID: "")
            return
        }
        library.select(pcID: pc.id)
        covers.configure(scope: pc.id, makeClient: { [vm] in try vm.client(for: pc) })
        guard vm.metrics.isOnline else { return }
        vm.prepareAppIcons()
        await library.refresh { try vm.client(for: pc) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, library.support == .supported else { continue }
            await library.refresh({ try vm.client(for: pc) }, maxAge: 25)
        }
    }
}

// MARK: - Router

/// What the shell presents (full-screen pages and the toast), and the stream actions every tab shares.
@MainActor
final class TVRouter: ObservableObject {
    @Published var showsPower = false
    @Published var showsPairing = false
    @Published var showsStreamSettings = false
    @Published var showsSecondScreen = false
    @Published var showsUnlock = false
    @Published var showsUnlockOnly = false
    /// A stream waiting on Second Screen (running here, or left on for this PC).
    @Published var secondScreenCheck: OrbitSecondScreenStreamCheck?
    @Published private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    func show(_ message: String) {
        toastTask?.cancel()
        withAnimation(OrbitMotion.state) { toast = message }
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(OrbitMotion.state) { self?.toast = nil }
        }
    }

    /// Sends an action to the PC and says how it went ("Locked Gaming PC").
    func run(_ action: String, done: String, vm: OrbitTVViewModel) async {
        await vm.sendAction(action)
        show(vm.statusBanner.hasPrefix("Action failed") ? vm.statusBanner : done)
    }

    // MARK: Streaming

    func availability(vm: OrbitTVViewModel, sunshine: MoonlightHostCoordinator) -> TVStreamAvailability {
        if vm.isDemoMode { return .demo }
        if vm.currentPC == nil { return .noPC }
        if !vm.metrics.isOnline { return .offline }
        if sunshine.isPaired && sunshine.reachable { return .ready }
        if !sunshine.isPaired, sunshine.reachable { return .needsPairing }
        return .sunshineUnavailable
    }

    func startStream(_ app: MoonlightApp, vm: OrbitTVViewModel, sunshine: MoonlightHostCoordinator,
                     streamSettings: MoonlightStreamSettingsStore, signIn: MoonlightSignInSecret? = nil, present: Bool = true) {
        let stream = MoonlightStreamController.shared
        let begin = { stream.begin(.init(host: sunshine, app: app, pcName: vm.metrics.hostname, settings: streamSettings.settings, signIn: signIn), present: present) }
        // Never in place of a second screen's stream; ask first while this PC still shows the extra display.
        // A password typed for Unlock goes with the stream if it starts, and is released with the check if not.
        if let check = OrbitSecondScreenStreamCheck(pcID: vm.streamDisplayContext.pcID, start: begin) { secondScreenCheck = check; return }
        begin()
    }

    /// Whether streaming can start; otherwise says why (or opens pairing). False when it can't.
    private func canStream(vm: OrbitTVViewModel, sunshine: MoonlightHostCoordinator, what: String) -> Bool {
        switch availability(vm: vm, sunshine: sunshine) {
        case .ready:
            return true
        case .needsPairing:
            showsPairing = true
        case .demo:
            show("Demo mode: connect your PC to stream \(what).")
        case let other:
            if let reason = other.reason { show(reason) }
        }
        return false
    }

    func streamDesktop(vm: OrbitTVViewModel, sunshine: MoonlightHostCoordinator, streamSettings: MoonlightStreamSettingsStore) {
        guard canStream(vm: vm, sunshine: sunshine, what: "its desktop") else { return }
        guard let app = sunshine.desktopApp else { show("Sunshine on \(vm.metrics.hostname) has no Desktop app."); return }
        startStream(app, vm: vm, sunshine: sunshine, streamSettings: streamSettings)
    }

    /// A Sunshine app streams itself; any other game streams the desktop and asks the PC to open it.
    func streamGame(_ game: OrbitLibraryGame, vm: OrbitTVViewModel, sunshine: MoonlightHostCoordinator,
                    library: OrbitGameLibraryController, streamSettings: MoonlightStreamSettingsStore) {
        if vm.isDemoMode { library.markRunningDemo(game.id) }
        guard canStream(vm: vm, sunshine: sunshine, what: game.title) else { return }
        if let name = game.sunshineApp, let app = sunshine.app(titled: name) {
            startStream(app, vm: vm, sunshine: sunshine, streamSettings: streamSettings)
            return
        }
        guard let desktop = sunshine.desktopApp else { show("Sunshine on \(vm.metrics.hostname) has no Desktop app."); return }
        startStream(desktop, vm: vm, sunshine: sunshine, streamSettings: streamSettings)
        guard library.support == .supported, game.canLaunch, !game.isRunning else { return }
        Task { @MainActor [weak self] in
            // Give Sunshine a moment to bring the desktop up, then open the game on it.
            try? await Task.sleep(for: .seconds(2))
            do { try await library.launch(game) { try vm.client() } }
            catch { self?.show("Couldn't open \(game.title): \(error.localizedDescription)") }
        }
    }

    func launchOnPC(_ game: OrbitLibraryGame, vm: OrbitTVViewModel, library: OrbitGameLibraryController) {
        if vm.isDemoMode {
            library.markRunningDemo(game.id)
            vm.metrics.activeGame = game.title
            show("Demo mode: \(game.title) would start on the PC.")
            return
        }
        if library.support != .supported || game.source == .sunshine {
            // An older PC Companion: Sunshine starts the app on the PC.
            let item = TVSunshineGame(id: game.id, title: game.sunshineApp ?? game.title, genre: "Sunshine", iconSymbol: "play.rectangle", accentHex: "64D2FF")
            Task {
                await vm.launchGame(item)
                show("Starting \(game.title) on \(vm.metrics.hostname)…")
            }
            return
        }
        Task { @MainActor [weak self] in
            do {
                try await library.launch(game) { try vm.client() }
                self?.show("Starting \(game.title) on \(vm.metrics.hostname)…")
                try? await Task.sleep(for: .seconds(6))
                await library.refresh { try vm.client() }
            } catch {
                self?.show(error.localizedDescription)
            }
        }
    }

    /// Quit on PC: Sunshine's own session when that is what runs, else the PC's close-the-game action.
    func quit(_ title: String, sunshineApp: String?, vm: OrbitTVViewModel, sunshine: MoonlightHostCoordinator,
              library: OrbitGameLibraryController) {
        library.markStopped()
        if !vm.isDemoMode, let running = sunshine.runningAppTitle, let app = sunshineApp, running.caseInsensitiveCompare(app) == .orderedSame {
            Task { await sunshine.quitRunningApp() }
        } else {
            Task { await vm.sendAction("kill_game") }
        }
        show(vm.isDemoMode ? "Demo mode: \(title) would quit on the PC." : "Quitting \(title)…")
        guard !vm.isDemoMode else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            await library.refresh { try vm.client() }
        }
    }
}

/// Why Stream can or can't stream right now.
enum TVStreamAvailability: Equatable {
    case ready, needsPairing, sunshineUnavailable, offline, demo, noPC

    var reason: String? {
        switch self {
        case .ready: nil
        case .needsPairing: "Pair with Sunshine once to stream here."
        case .sunshineUnavailable: "Sunshine isn't answering on the PC. Check that it's running."
        case .offline: "Wake the PC to stream."
        case .demo: "Demo mode shows sample games. Connect your PC to stream."
        case .noPC: "Add your PC in Settings to stream."
        }
    }
}

// MARK: - The library, as the tabs show it

enum TVLibrary {
    /// Sunshine's "Desktop" app has its own card, so it never shows as a game.
    static func isDesktop(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Desktop") == .orderedSame
    }

    /// Every game: the PC's library, or Sunshine's apps from an older PC Companion (which has no `library`).
    @MainActor
    static func games(vm: OrbitTVViewModel, library: OrbitGameLibraryController, sunshine: MoonlightHostCoordinator) -> [OrbitLibraryGame] {
        let running = vm.isDemoMode ? nil : sunshine.runningAppTitle
        let usesSunshineList = !vm.isDemoMode && (library.support == .olderAgent || (library.support == .unknown && library.games.isEmpty))
        if usesSunshineList {
            let titles = vm.games.isEmpty ? sunshine.apps.map(\.title) : vm.games.map(\.title)
            var seen = Set<String>()
            return titles.compactMap { title in
                guard !isDesktop(title), !title.isEmpty, seen.insert(title.lowercased()).inserted else { return nil }
                return OrbitLibraryGame(id: "sunshine:\(title)", source: .sunshine, title: title,
                                        isRunning: running.map { $0.caseInsensitiveCompare(title) == .orderedSame } ?? false,
                                        sunshineApp: title, canLaunch: true)
            }
        }
        return library.games.compactMap { game in
            guard !(game.source == .sunshine && isDesktop(game.title)) else { return nil }
            guard !game.isRunning, let running, let app = game.sunshineApp, app.caseInsensitiveCompare(running) == .orderedSame else { return game }
            var updated = game
            updated.isRunning = true
            return updated
        }
    }

    /// The game running on the PC, by the library or by the PC's foreground game.
    @MainActor
    static func runningGame(in games: [OrbitLibraryGame], vm: OrbitTVViewModel) -> OrbitLibraryGame? {
        if let running = games.first(where: \.isRunning) { return running }
        guard let title = vm.metrics.activeGame, !title.isEmpty else { return nil }
        return games.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    @MainActor
    static func sunshineArt(for game: OrbitLibraryGame, sunshine: MoonlightHostCoordinator, pcID: String) -> UIImage? {
        guard let name = game.sunshineApp, let app = sunshine.app(titled: name) else { return nil }
        return TVSunshineArtCache.image(sunshine.artwork[app.id], key: "\(pcID)-\(app.id)")
    }

    /// Sunshine's box art only for games without a cover of their own.
    @MainActor
    static func loadSunshineArt(for game: OrbitLibraryGame, sunshine: MoonlightHostCoordinator) {
        guard !OrbitGameCoverStore.hasCoverSource(game), let name = game.sunshineApp, let app = sunshine.app(titled: name) else { return }
        sunshine.loadArtwork(for: app)
    }
}

// MARK: - Toast

/// A short message at the bottom of the screen that goes away by itself (never takes focus).
struct TVToast: View {
    var text: String?
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        if let text {
            Text(text)
                .font(.callout.weight(.medium))
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 36)
                .padding(.vertical, 20)
                .frame(maxWidth: 1200)
                .orbitGlass(in: Capsule())
                .padding(.bottom, 60)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

// MARK: - Windows' shutdown countdown

/// Windows' 30-second warning after Shut down or Restart: a banner above the tab bar on every tab, with Cancel
/// focused as soon as it appears.
struct TVPowerCountdownBanner: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var cancelFocused: Bool

    var body: some View {
        if vm.metrics.isOnline || vm.isDemoMode, vm.powerCountdown.visible() != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let countdown = vm.powerCountdown.visible(at: context.date) {
                    content(countdown, at: context.date)
                }
            }
            .padding(.horizontal, 80)
            .padding(.top, 40)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func content(_ countdown: OrbitPowerCountdown, at date: Date) -> some View {
        let running = countdown.isRunning(at: date)
        let fraction = Double(countdown.secondsLeft(at: date)) / 30
        return HStack(spacing: 32) {
            OrbitRing(progress: running ? min(1, fraction) : nil, tint: palette.warning, lineWidth: 8)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(countdown.summary(at: date))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(palette.text1)
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                Text(vm.powerCancelError ?? countdown.detail(at: date))
                    .font(.callout)
                    .foregroundStyle(vm.powerCancelError == nil ? palette.text2 : palette.danger)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(countdown.spokenSummary(at: date))
            Spacer(minLength: 24)
            if running {
                Button {
                    Task { await vm.cancelPowerCountdown() }
                } label: {
                    Text(vm.isCancellingPower ? "Cancelling…" : countdown.cancelTitle)
                }
                .tvPrimaryButton()
                .focused($cancelFocused)
                .disabled(vm.isCancellingPower)
            }
        }
        .tvSurface(padding: 28)
        .focusSection()
        .onAppear { cancelFocused = running }
    }
}

// MARK: - Sunshine pairing

/// Pairing this Apple TV with Sunshine on the PC: automatically (the Orbit agent types the PIN into Sunshine, with the
/// login saved from iPhone or Mac) or with a PIN typed on the PC.
struct TVSunshinePairingPage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var router: TVRouter
    @ObservedObject var host: MoonlightHostCoordinator
    @Environment(\.orbitPalette) private var palette
    @State private var automaticError: String?

    var body: some View {
        ZStack {
            palette.bg0.ignoresSafeArea()
            VStack(spacing: 40) {
                VStack(spacing: 14) {
                    Text("Pair with Sunshine")
                        .font(.title2.bold())
                        .foregroundStyle(palette.text1)
                    Text(host.summary(pcName: vm.metrics.hostname))
                        .font(.callout)
                        .foregroundStyle(palette.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if host.isPairing, let pin = host.pairingPIN {
                    pinView(pin)
                } else if host.isPaired {
                    TVStatusLabel(text: "Paired. You can stream \(vm.metrics.hostname) here.", tint: palette.positive)
                }
                if let error = automaticError ?? (host.isPairing ? nil : host.lastError) {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(palette.danger)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                buttons
            }
            .frame(maxWidth: 1300)
            .padding(80)
        }
        .onDisappear { if host.isPairing { host.cancelPairing() } }
    }

    private func pinView(_ pin: String) -> some View {
        VStack(spacing: 28) {
            HStack(spacing: 20) {
                ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit))
                        .font(.system(size: 88, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.text1)
                        .frame(width: 120, height: 150)
                        .background(palette.surface1, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PIN \(pin.map(String.init).joined(separator: " "))")
            Text(host.pairingStage ?? "Waiting for the PIN…")
                .font(.headline)
                .foregroundStyle(palette.accentText)
            Text("On the PC, open Sunshine's web page (https://localhost:\(String(vm.sunshineInfo?.webUIPort ?? 47990))/pin), type this PIN and a name for this Apple TV.")
                .font(.callout)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 32) {
            if host.isPaired {
                Button("Done") { router.showsPairing = false }
                    .tvPrimaryButton()
            } else if host.isPairing {
                Button("Cancel") {
                    host.cancelPairing()
                    router.showsPairing = false
                }
                .buttonStyle(.bordered)
            } else {
                if vm.sunshineInfo?.canSubmitPin == true {
                    Button("Pair automatically") { pairAutomatically() }
                        .tvPrimaryButton()
                        .disabled(!host.reachable)
                    Button("Pair with PIN") { host.beginPairing() }
                        .buttonStyle(.bordered)
                        .disabled(!host.reachable)
                } else {
                    Button("Pair with PIN") { host.beginPairing() }
                        .tvPrimaryButton()
                        .disabled(!host.reachable)
                }
                Button("Not now") { router.showsPairing = false }
                    .buttonStyle(.bordered)
            }
        }
        .focusSection()
    }

    /// Generates the PIN and has the Orbit agent type it into Sunshine (login saved from iPhone or Mac).
    private func pairAutomatically() {
        automaticError = nil
        host.beginPairing()
        guard let pin = host.pairingPIN else { return }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard host.isPairing, host.pairingPIN == pin else { return }
            do {
                try await MoonlightPairingAutomation(canSubmitPIN: true, canStartSunshine: false, sunshineRunning: true, client: { try vm.client() }).submitPIN(pin)
            } catch {
                automaticError = "Automatic PIN entry failed: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription). Type the PIN on the PC instead."
            }
        }
    }
}

// MARK: - Debug hooks

#if DEBUG
/// Screenshots in the headless tvOS Simulator (no remote): pass these as `SIMCTL_CHILD_…` variables to `xcrun simctl launch`.
/// - `ORBIT_TV_DEMO=1`: demo mode (sample PC, games, audio, processes) after the launch-time iPhone sync.
/// - `ORBIT_TV_TAB=0…3`: Play, PC, Audio, Settings.
/// - `ORBIT_TV_PAGE=power|pairing|streamSettings|secondScreen|unlock|unlockOnly`: opens that full-screen page.
/// - `ORBIT_TV_COUNTDOWN=shutdown|restart`: in demo mode, a running Windows countdown (the banner with Cancel).
/// - `ORBIT_TV_SECOND_SCREEN=1`: Second Screen's page and its self-test (`card`: only the Play tab with its card).
@MainActor
enum TVDebugHooks {
    static func apply(vm: OrbitTVViewModel, router: TVRouter) async {
        let environment = ProcessInfo.processInfo.environment
        // `-orbitStreamSettings resolution` opens Stream quality on that list; `ORBIT_TV_SECOND_SCREEN=1` opens Second Screen.
        if UserDefaults.standard.string(forKey: "orbitStreamSettings") != nil { router.showsStreamSettings = true }
        if let mode = TVSecondScreenSelfTest.mode, mode != "card" {
            try? await Task.sleep(for: .seconds(3))
            router.showsSecondScreen = true
        }
        guard environment["ORBIT_TV_PAGE"] != nil || environment["ORBIT_TV_COUNTDOWN"] != nil else { return }
        try? await Task.sleep(for: .seconds(4))
        if let action = environment["ORBIT_TV_COUNTDOWN"], vm.isDemoMode { await vm.sendAction(action) }
        switch environment["ORBIT_TV_PAGE"] {
        case "power": router.showsPower = true
        case "pairing": router.showsPairing = true
        case "streamSettings": router.showsStreamSettings = true
        case "secondScreen": router.showsSecondScreen = true
        case "unlock": router.showsUnlock = true
        case "unlockOnly": router.showsUnlockOnly = true
        default: break
        }
    }
}
#endif
