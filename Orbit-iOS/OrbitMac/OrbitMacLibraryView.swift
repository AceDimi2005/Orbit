import AppKit
import MoonlightCore
import SwiftUI

/// Play (§5.2 on the Mac): the PC's game library from every launcher (Shared/OrbitGameLibrary.swift) with launcher
/// filters, sort, search and a Game detail sheet; Sunshine's own app list for an older PC Companion. Streams play in
/// Orbit's own window (video, audio, mouse, keyboard, controllers) through Sunshine, or in the Moonlight app.
/// A game that isn't a Sunshine app streams the desktop and asks the PC to open it.
struct MacLibraryView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    @AppStorage(MacStreamBackend.storageKey) private var streamBackendRaw = MacStreamBackend.orbit.rawValue
    @AppStorage(MacPlayFilter.storageKey) private var filterRaw = "all"
    @AppStorage("mac.play.sort") private var sortRaw = OrbitGameSort.recentlyPlayed.rawValue
    @State private var search = ""
    @State private var note: String?
    @State private var noteTask: Task<Void, Never>?
    @State private var moonlightInstalled: Bool?
    @State private var detail: OrbitLibraryGame?
    @StateObject private var sunshine = MoonlightHostCoordinator()
    @StateObject private var library = OrbitGameLibraryController()
    @StateObject private var covers = OrbitGameCoverStore()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @Environment(\.openWindow) private var openWindow
    @State private var showsPairing = false
    @State private var showsUnlockPrompt = false
    @State private var showsUnlockOnly = false
    @State private var confirmForgetPairing = false
    @State private var showsSecondScreen = false
    /// A stream waiting on Second Screen (this Mac shows it, or it was left on for this PC).
    @State private var secondScreenCheck: OrbitSecondScreenStreamCheck?

    private static let moonlightSite = "https://moonlight-stream.org"

    private var sunshineKey: String {
        "\(vm.selectedPCID)|\(vm.currentPC?.address ?? "")|\(vm.currentPC?.secondaryHost ?? "")|\(vm.usingSecondaryAddress)|\(vm.metrics.isOnline)|\(vm.sunshineInfo?.httpPort ?? 0)|\(vm.isDemoMode)"
    }

    private var libraryKey: String { "\(vm.selectedPCID)|\(vm.isDemoMode)|\(vm.metrics.isOnline)" }

    private func syncSunshine() async {
        guard !vm.isDemoMode, let pc = vm.currentPC else { return }
        // Sunshine runs on the same PC: try its secondary address too, first while the agent only answers there.
        sunshine.configure(pcID: pc.id, address: pc.address, secondaryAddress: pc.secondaryHost, preferSecondary: vm.usingSecondaryAddress,
                           httpPort: vm.sunshineInfo?.httpPort ?? 47989, httpsPort: vm.sunshineInfo?.httpsPort ?? 47984)
        if vm.metrics.isOnline { await sunshine.refresh() }
    }

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: 28) {
                if vm.isDemoMode { MacDemoLine { vm.setDemoMode(false); vm.showSettings(.pcs) } }
                if vm.currentPC == nil && !vm.isDemoMode {
                    OrbitEmptyState(icon: "play.rectangle", title: "Pair your PC",
                                    message: "Pair your PC to play its games on this Mac.",
                                    actionTitle: "Find my PC", actionIsPrimary: true) { vm.showSettings(.pcs) }
                        .padding(.top, 40)
                } else {
                    if !isOnline { offlineState }
                    if isOnline { desktopGroup }
                    if !continueGames.isEmpty && isOnline { continueShelf }
                    librarySection
                    if isOnline || vm.isDemoMode {
                        VStack(alignment: .leading, spacing: 12) {
                            OrbitSectionHeader("This Mac as…", topPadding: 0)
                            MacSecondScreenCard(context: vm.streamDisplayContext, host: sunshine) { showsSecondScreen = true }
                        }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { toast }
        .task { moonlightInstalled = Self.detectMoonlight() }
        .task(id: sunshineKey) { await syncSunshine() }
        .task(id: libraryKey) { await libraryLoop() }
        .secondScreenStreamGuard($secondScreenCheck, context: vm.streamDisplayContext, host: sunshine)
        .onChange(of: vm.pendingStreamAction, initial: true) { _, action in
            guard let action else { return }
            vm.pendingStreamAction = nil
            switch action {
            case .desktop: Task { await syncSunshine(); streamDesktop() }
            case .settings: vm.showSettings(.streaming)
            case .secondScreen: showsSecondScreen = true
            case .game(let key): Task { await streamPending(key) }
            }
        }
        .sheet(isPresented: $showsPairing) {
            MoonlightPairingView(host: sunshine, pcName: pcName, accent: theme.accent, automation: pairingAutomation) { showsPairing = false }
                .frame(width: 520)
                .background(palette.bg0)
        }
        // "Unlock PC": the password first, then the stream window, which signs in by itself.
        .sheet(isPresented: $showsUnlockPrompt) {
            MoonlightUnlockPromptSheet(host: sunshine, pcName: pcName, accent: theme.accent) { secret in
                guard let app = sunshine.desktopApp else { secret.discard(); return }
                startStream(app, signIn: secret)
            }
        }
        // "Unlock only": the PIN or password through a short headless connection; no stream window opens.
        .sheet(isPresented: $showsUnlockOnly) {
            MoonlightUnlockOnlySheet(host: sunshine, pcName: pcName, accent: theme.accent)
        }
        .sheet(isPresented: $showsSecondScreen) {
            MacSecondScreenSheet(host: sunshine, onPair: { showsSecondScreen = false; showsPairing = true }) { showsSecondScreen = false }
                .environmentObject(vm)
        }
        .sheet(item: $detail) { game in
            MacGameDetailSheet(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game),
                               streamReason: streamReason, streamsSunshineApp: sunshineApp(for: game) != nil,
                               onStream: { streamGame(game) },
                               onLaunch: { launchOnPC(game) },
                               onQuit: { quit(game) })
                .environment(\.orbitPalette, palette)
        }
        .confirmationDialog("Forget the Sunshine pairing?", isPresented: $confirmForgetPairing, titleVisibility: .visible) {
            Button("Forget Pairing", role: .destructive) { sunshine.forgetPairing() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Orbit drops its Sunshine pairing for \(pcName). Remove \"\(MoonlightHostCoordinator.deviceName)\" in Sunshine's web UI too if you no longer want it listed.")
        }
        .onChange(of: vm.selectedPCID) { _, _ in
            search = ""
            note = nil
        }
    }

    // MARK: - Derived state

    private var pcName: String { vm.selectedPCName }
    private var isOnline: Bool { vm.metrics.isOnline || vm.isDemoMode }
    private var filter: MacPlayFilter { MacPlayFilter(storage: filterRaw) }
    private var sort: OrbitGameSort { OrbitGameSort(rawValue: sortRaw) ?? .recentlyPlayed }

    /// An older PC Companion: Sunshine's apps stand in for the library.
    private var usesSunshineList: Bool { !vm.isDemoMode && library.support == .olderAgent }

    private var allGames: [OrbitLibraryGame] {
        if usesSunshineList { return MacPlayLibrary.sunshineGames(vm.games, runningTitle: sunshine.runningAppTitle ?? vm.metrics.activeGame) }
        return MacPlayLibrary.libraryGames(library.games, sunshineRunningTitle: vm.isDemoMode ? nil : sunshine.runningAppTitle)
    }

    private var shownGames: [OrbitLibraryGame] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = allGames.filter { filter.matches($0) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        return sort.sorted(filtered)
    }

    private var continueGames: [OrbitLibraryGame] { MacPlayLibrary.continueGames(allGames) }

    private var streamBackend: MacStreamBackend { MacStreamBackend(rawValue: streamBackendRaw) ?? .orbit }
    private var usesMoonlightApp: Bool { streamBackend == .moonlight }
    /// Built-in streaming needs the Sunshine pairing; the Moonlight app only needs the PC online.
    private var canStream: Bool {
        guard vm.metrics.isOnline, !vm.isDemoMode else { return false }
        return usesMoonlightApp ? moonlightInstalled == true : (sunshine.isPaired && sunshine.reachable)
    }

    /// Why Stream can't start right now (shown in Game detail), nil when it can.
    private var streamReason: String? {
        if vm.isDemoMode { return "Demo mode shows sample games. Connect your PC to stream." }
        if !vm.metrics.isOnline { return "Wake the PC to stream." }
        if usesMoonlightApp { return moonlightInstalled == true ? nil : "The Moonlight app isn't installed on this Mac." }
        if !sunshine.reachable { return "Sunshine isn't answering on the PC. Check that it's running." }
        if !sunshine.isPaired { return "Pair with Sunshine once to stream here." }
        return nil
    }

    /// Sunshine's Web UI on the paired PC (its documented default port is 47990).
    private var sunshineWebURL: URL? {
        guard !vm.isDemoMode, let pc = vm.currentPC else { return nil }
        let host = vm.connectionHost(for: pc).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !host.contains(":"), !host.contains("/") else { return nil }
        return URL(string: "https://\(host):47990/")
    }

    private var settingsSummary: String {
        if usesMoonlightApp { return "Streams open in the Moonlight app with its own settings." }
        let settings = streamSettings.settings
        let size = settings.pixelSize(hostSupportsHEVC: sunshine.hostSupportsHEVC)
        var parts = [size.shortTitle, "\(settings.frameRate) fps", "\(settings.bitrateKbps(for: size) / 1000) Mbps"]
        parts.append(settings.codec == .h264 || !MoonlightDeviceCapabilities.supportsHEVC ? "H.264" : "HEVC")
        if settings.requestsHDR { parts.append("HDR") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Desktop and Sunshine

    /// "Stream desktop" (the one prominent action here) and what Sunshine needs first, as rows.
    private var desktopGroup: some View {
        OrbitListGroup {
            HStack(spacing: 12) {
                Image(systemName: "display")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .frame(width: OrbitSpacing.rowIconColumn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Desktop").font(.orbitBody).foregroundStyle(palette.text1)
                    Text(settingsSummary)
                        .font(.orbitFootnote.monospacedDigit())
                        .foregroundStyle(palette.text2)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if sunshine.isRefreshing || sunshine.isPairing { ProgressView().controlSize(.small) }
                Button {
                    if stream.session?.isActive == true { openWindow(id: "stream") } else { streamDesktop() }
                } label: {
                    Label(stream.session?.isActive == true ? "Return to stream" : "Stream desktop",
                          systemImage: usesMoonlightApp ? "arrow.up.forward.app" : "play.fill")
                }
                .buttonStyle(OrbitPrimaryButtonStyle(size: .compact, fullWidth: false))
                .help(usesMoonlightApp ? "Open the desktop stream in the Moonlight app (⇧⌘S)" : "Stream the PC desktop in a window (⇧⌘S)")
                Menu {
                    Button("Stream Settings…") { vm.showSettings(.streaming) }
                    Button("Refresh") { Task { await refresh(rescan: false) } }
                    if let url = sunshineWebURL { Button("Open Sunshine Web UI") { NSWorkspace.shared.open(url) } }
                    if usesMoonlightApp { Button(moonlightInstalled == true ? "Open Moonlight" : "Get Moonlight") { vm.openMoonlight() } }
                    if library.support == .supported { Button("Scan the PC for Games Again") { Task { await refresh(rescan: true) } } }
                    if sunshine.isBusy, !vm.isDemoMode { Button("Quit Sunshine Session") { Task { await sunshine.quitRunningApp() } } }
                    if sunshine.isPaired, !vm.isDemoMode {
                        Divider()
                        Button("Forget Sunshine Pairing…", role: .destructive) { confirmForgetPairing = true }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 60)
            if let status = sunshineStatusRow {
                OrbitListDivider()
                status
            }
        }
    }

    /// What Sunshine needs before a stream can start: pairing, unlocking the PC, or a reason.
    private var sunshineStatusRow: AnyView? {
        guard !vm.isDemoMode, vm.metrics.isOnline, !usesMoonlightApp else { return nil }
        if sunshine.isPairing {
            return AnyView(statusRow("Pairing with Sunshine…", subtitle: sunshine.statusText, symbol: "link") {
                Button("Cancel") { sunshine.cancelPairing() }.buttonStyle(OrbitSecondaryButtonStyle(size: .mini))
            })
        }
        if !sunshine.isPaired {
            let automatic = pairingAutomation?.canSubmitPIN == true
            return AnyView(statusRow(sunshine.reachable ? "Pair with Sunshine" : "Sunshine isn't answering",
                                     subtitle: sunshine.reachable ? "Once, so Orbit can stream \(pcName) here." : (sunshine.lastError ?? "Check that Sunshine runs on \(pcName)."),
                                     symbol: "link") {
                Button(automatic ? "Pair automatically" : "Pair…") { showsPairing = true }
                    .buttonStyle(OrbitSecondaryButtonStyle(size: .mini))
                    .disabled(!sunshine.reachable)
            })
        }
        if vm.metrics.sessionLocked == true {
            return AnyView(statusRow("\(pcName) is locked", subtitle: "Enter the Windows PIN or password: sign in and stream, or only sign in. Nothing is saved.", symbol: "lock") {
                HStack(spacing: 6) {
                    Button("Unlock only…") { showsUnlockOnly = true }
                        .buttonStyle(OrbitSecondaryButtonStyle(size: .mini))
                    Button("Unlock and stream…") { showsUnlockPrompt = true }
                        .buttonStyle(OrbitSecondaryButtonStyle(size: .mini))
                }
                .disabled(!canStream || sunshine.desktopApp == nil)
            })
        }
        if let error = sunshine.lastError {
            return AnyView(statusRow("Sunshine", subtitle: error, symbol: "exclamationmark.triangle") { EmptyView() })
        }
        return nil
    }

    private func statusRow<Accessory: View>(_ title: String, subtitle: String, symbol: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        OrbitListRow(title, systemImage: symbol, subtitle: subtitle, showsChevron: false, accessory: accessory)
    }

    // MARK: - Offline

    private var offlineState: some View {
        OrbitEmptyState(icon: "power", title: "\(pcName) is asleep",
                        message: vm.currentPC?.macAddress.isEmpty == true
                            ? "Connect once while the PC is on so Orbit can save its MAC address for waking."
                            : "Wake it to play. Your games stay listed below.",
                        actionTitle: vm.isWaking ? "Waking…" : "Wake PC", actionIsPrimary: true) { Task { await vm.wakePC() } }
            .disabled(vm.isWaking)
    }

    // MARK: - Continue

    private var continueShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader("Continue", topPadding: 0)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(continueGames) { game in
                        MacGameContinueCard(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game)) { detail = game }
                            .contextMenu { contextItems(game) }
                            .onAppear { loadSunshineArt(for: game) }
                    }
                }
            }
        }
    }

    // MARK: - Library

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    libraryTitle
                    Spacer(minLength: 8)
                    libraryControls
                }
                VStack(alignment: .leading, spacing: 10) {
                    libraryTitle
                    libraryControls
                }
            }
            if allGames.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MacPlayLibrary.filterOptions(allGames)) { option in
                            MacFilterChip(title: option.title, count: option.count, isSelected: option.filter == filter) {
                                withAnimation(OrbitMotion.state) { filterRaw = option.filter.storage }
                            }
                        }
                    }
                }
            }
            libraryContent
        }
        .opacity(isOnline ? 1 : 0.55)
    }

    private var libraryTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Library").font(.orbitSection).foregroundStyle(palette.text1)
            Text("\(allGames.count) \(allGames.count == 1 ? "game" : "games") · \(sort.title)\(usesSunshineList ? " · Sunshine apps" : "")")
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
        }
    }

    private var libraryControls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.text2)
                TextField("Search \(allGames.count) games", text: $search)
                    .textFieldStyle(.plain)
                    .onExitCommand { search = "" }
            }
            .padding(.horizontal, 10)
            .frame(width: 220, height: 28)
            .background(palette.surface2, in: Capsule())
            Menu {
                Picker("Sort by", selection: $sortRaw) {
                    ForEach(OrbitGameSort.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Sort")
            if library.isLoading || vm.isLoadingGames { ProgressView().controlSize(.small) }
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        if allGames.isEmpty {
            if library.isLoading || vm.isLoadingGames {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Reading the games on \(pcName)…").font(.orbitSubhead).foregroundStyle(palette.text2)
                }
                .padding(.vertical, 20)
            } else if let error = library.error {
                MacNotice(title: "Couldn't read the library", message: error, icon: "exclamationmark.triangle", tint: .orange)
            } else if isOnline {
                OrbitEmptyState(icon: "square.grid.2x2", title: "No games yet",
                                message: usesSunshineList
                                    ? "Sunshine on \(pcName) publishes no apps. Add them in its web UI, or update Orbit PC Companion to list every launcher's games."
                                    : "Orbit didn't find games from Steam, Epic, Xbox, GOG, EA, Ubisoft or Battle.net on \(pcName).",
                                actionTitle: "Refresh") { Task { await refresh(rescan: library.support == .supported) } }
            }
        } else if shownGames.isEmpty {
            OrbitEmptyState(icon: "magnifyingglass", title: "No matches",
                            message: search.isEmpty ? "No games from this launcher." : "No game matches “\(search)”.",
                            actionTitle: "Show all") { search = ""; filterRaw = "all" }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 176), spacing: 16, alignment: .top)], alignment: .leading, spacing: 20) {
                ForEach(shownGames) { game in
                    MacGameCoverCard(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game)) { detail = game }
                        .contextMenu { contextItems(game) }
                        .onAppear { loadSunshineArt(for: game) }
                }
            }
            .animation(OrbitMotion.state, value: shownGames.map(\.id))
        }
    }

    @ViewBuilder
    private func contextItems(_ game: OrbitLibraryGame) -> some View {
        Button("Stream") { streamGame(game) }
        if game.canLaunch, !game.isRunning { Button("Launch on PC") { launchOnPC(game) } }
        if game.isRunning { Button("Quit on PC", role: .destructive) { detail = game } }
        Button("Copy Name") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(game.title, forType: .string)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let note {
            Text(note)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .orbitGlass(in: Capsule())
                .padding(.bottom, 20)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    // MARK: - Art

    private func sunshineApp(for game: OrbitLibraryGame) -> MoonlightApp? {
        guard let name = game.sunshineApp else { return nil }
        return sunshine.app(titled: name)
    }

    private func sunshineArt(for game: OrbitLibraryGame) -> NSImage? {
        guard let app = sunshineApp(for: game) else { return nil }
        return MacSunshineArtCache.image(sunshine.artwork[app.id], key: "\(vm.selectedPCID)-\(app.id)")
    }

    private func loadSunshineArt(for game: OrbitLibraryGame) {
        guard !OrbitGameCoverStore.hasCoverSource(game), let app = sunshineApp(for: game) else { return }
        sunshine.loadArtwork(for: app)
    }

    // MARK: - Loading

    /// Loads the library when the PC or the connection changes, then keeps "Running" current while Play is open.
    private func libraryLoop() async {
        if vm.isDemoMode {
            library.showDemo()
            covers.configure(scope: "demo", makeClient: nil)
            return
        }
        library.select(pcID: vm.selectedPCID)
        covers.configure(scope: vm.selectedPCID, makeClient: vm.currentPC == nil ? nil : { [vm] in try vm.client() })
        guard vm.metrics.isOnline, vm.currentPC != nil else { return }
        vm.prepareAppIcons()
        await library.refresh { try vm.client() }
        if library.support == .olderAgent { await vm.refreshGames() }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, library.support == .supported else { continue }
            await library.refresh({ try vm.client() }, maxAge: 25)
        }
    }

    private func refresh(rescan: Bool) async {
        guard !vm.isDemoMode, vm.metrics.isOnline else { return }
        await library.refresh({ try vm.client() }, rescan: rescan && library.support == .supported)
        await vm.refreshGames()
        await sunshine.refresh()
    }

    // MARK: - Actions

    private func show(_ message: String) {
        noteTask?.cancel()
        withAnimation(OrbitMotion.state) { note = message }
        noteTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(OrbitMotion.state) { note = nil }
        }
    }

    /// The PC page asked for a game: wait for Sunshine and the library, then stream it (the desktop if it's unknown).
    private func streamPending(_ key: String) async {
        await syncSunshine()
        if !vm.isDemoMode, library.games.isEmpty, vm.metrics.isOnline { await library.refresh { try vm.client() } }
        if let game = allGames.first(where: { $0.id == key || $0.title.caseInsensitiveCompare(key) == .orderedSame }) {
            streamGame(game)
        } else if vm.isDemoMode {
            show("Demo mode: connect your PC to stream \(key).")
        } else if let app = sunshine.app(titled: key), canStream, !usesMoonlightApp {
            startStream(app)
        } else {
            streamDesktop()
        }
    }

    /// ⇧⌘S and "Stream desktop": stream the desktop, or start pairing when that is still missing.
    private func streamDesktop() {
        if vm.isDemoMode { show("Demo mode: connect your PC to stream its desktop."); return }
        guard vm.metrics.isOnline else { show("\(pcName) is asleep. Wake it, then stream again."); return }
        if usesMoonlightApp {
            if moonlightInstalled == true { vm.streamInMoonlight(appTitle: sunshine.desktopApp?.title ?? "Desktop") } else { open(Self.moonlightSite) }
            return
        }
        if canStream, let app = sunshine.desktopApp {
            startStream(app)
        } else if !sunshine.isPaired {
            if sunshine.reachable { showsPairing = true } else { show("Sunshine didn't answer on \(pcName). Is it running?") }
        } else if sunshine.desktopApp == nil {
            show("Sunshine publishes no apps yet. Add Desktop in its web UI, then refresh.")
        }
    }

    /// A Sunshine app streams itself; any other game streams the desktop and asks the PC to open it.
    private func streamGame(_ game: OrbitLibraryGame) {
        if vm.isDemoMode {
            library.markRunningDemo(game.id)
            show("Demo mode: connect your PC to stream \(game.title).")
            return
        }
        guard vm.metrics.isOnline else { show("\(pcName) is asleep. Wake it to stream."); return }
        if usesMoonlightApp {
            guard moonlightInstalled == true else { open(Self.moonlightSite); return }
            vm.streamInMoonlight(appTitle: game.sunshineApp ?? sunshine.desktopApp?.title ?? "Desktop")
            if game.sunshineApp == nil, !usesSunshineList, game.canLaunch, !game.isRunning { openLater(game) }
            return
        }
        guard sunshine.isPaired, sunshine.reachable else {
            if sunshine.reachable { showsPairing = true } else { show("Sunshine didn't answer on \(pcName). Is it running?") }
            return
        }
        if let app = sunshineApp(for: game) {
            startStream(app)
            return
        }
        guard let desktop = sunshine.desktopApp else { show("Sunshine publishes no apps yet. Add Desktop in its web UI."); return }
        startStream(desktop)
        guard !usesSunshineList, game.canLaunch, !game.isRunning else { return }
        openLater(game)
    }

    /// Gives Sunshine a moment to bring the desktop up, then opens the game on it.
    private func openLater(_ game: OrbitLibraryGame) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            do { try await library.launch(game) { try vm.client() } }
            catch { show("Couldn't open \(game.title): \(error.localizedDescription)") }
        }
    }

    private func launchOnPC(_ game: OrbitLibraryGame) {
        if vm.isDemoMode {
            library.markRunningDemo(game.id)
            show("Demo mode: \(game.title) would start on the PC.")
            return
        }
        if usesSunshineList {
            if let app = vm.games.first(where: { $0.title == (game.sunshineApp ?? game.title) }) {
                Task { await vm.launchGame(app); show(vm.statusBanner) }
            }
            return
        }
        Task { @MainActor in
            do {
                try await library.launch(game) { try vm.client() }
                show("Starting \(game.title) on \(pcName)…")
                try? await Task.sleep(for: .seconds(6))
                await library.refresh { try vm.client() }
            } catch {
                show(error.localizedDescription)
            }
        }
    }

    /// Quit on PC: Sunshine's own session when that is what runs, else the PC's close-active-game action.
    private func quit(_ game: OrbitLibraryGame) {
        library.markStopped(game.id)
        if vm.isDemoMode {
            Task { await vm.sendAction("kill_game") }
            show("Demo mode: \(game.title) would quit on the PC.")
            return
        }
        if let running = sunshine.runningAppTitle, let app = game.sunshineApp, running.caseInsensitiveCompare(app) == .orderedSame {
            Task { await sunshine.quitRunningApp() }
        } else {
            Task { await vm.sendAction("kill_game") }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            await library.refresh { try vm.client() }
        }
    }

    /// The agent on the PC can type the pairing PIN and start Sunshine (agent 4.3+).
    private var pairingAutomation: MoonlightPairingAutomation? {
        guard vm.metrics.isOnline, !vm.isDemoMode else { return nil }
        return MoonlightPairingAutomation(canSubmitPIN: vm.sunshineInfo?.canSubmitPin ?? false, canStartSunshine: vm.sunshineInfo?.canStart ?? false,
                                          sunshineRunning: vm.sunshineInfo?.running ?? true, client: { try vm.client() })
    }

    private func startStream(_ app: MoonlightApp, signIn: MoonlightSignInSecret? = nil) {
        let begin = {
            // Sized for the display the Stream window will fill: the open Stream window's, else the one in front.
            let target = MoonlightStreamTarget.make(settings: streamSettings.settings, hostSupportsHEVC: sunshine.hostSupportsHEVC,
                                                    screen: MacStreamWindowController.shared.targetScreen())
            stream.begin(.init(host: sunshine, app: app, pcName: pcName, settings: streamSettings.settings, target: target, signIn: signIn))
            openWindow(id: "stream")
        }
        // Never in place of the second screen's stream (which keeps Sunshine on the virtual display); ask first while
        // this PC still shows the extra display. A password typed for Unlock goes with the stream if it starts.
        if let check = OrbitSecondScreenStreamCheck(pcID: vm.streamDisplayContext.pcID, start: begin) { secondScreenCheck = check; return }
        begin()
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    private static func detectMoonlight() -> Bool {
        if let url = URL(string: "moonlight://"), NSWorkspace.shared.urlForApplication(toOpen: url) != nil { return true }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.moonlight-stream.Moonlight") != nil
    }
}

// MARK: - Stream window

/// The `stream` window: shows the live session, goes full screen when a stream starts (setting
/// `mac.streamFullScreen`) and leaves full screen before it closes itself once the stream ends.
struct MacStreamWindowView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.dismissWindow) private var dismissWindow
    @ObservedObject private var stream = MoonlightStreamController.shared
    @AppStorage(MacStreamWindowController.fullScreenKey) private var opensInFullScreen = true
    /// The stream ended and the window is on its way out (leaving full screen first): stay black.
    @State private var closing = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if stream.isPresented {
                MoonlightStreamScreen(controller: stream, accent: theme.accent)
            } else if !closing {
                VStack(spacing: 10) {
                    Image(systemName: "play.rectangle").font(.system(size: 34, weight: .medium)).foregroundStyle(.secondary)
                    Text("No stream running").font(.headline)
                    Text("Choose an app in Stream and press Stream, or press ⇧⌘S for the desktop.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .background(MacStreamWindowAccessor { window in
            MacStreamWindowController.shared.attach(window)
            presentCurrentStream()
        })
        .onAppear {
            closing = false
            presentCurrentStream()
        }
        .onChange(of: stream.request?.id) { _, _ in presentCurrentStream() }
        .onChange(of: stream.isPresented) { _, presented in
            if presented {
                closing = false
                presentCurrentStream()
            } else {
                closing = true
                // Closing a full-screen window would leave an empty black Space behind: leave full screen first.
                MacStreamWindowController.shared.leaveFullScreen {
                    if !MoonlightStreamController.shared.isPresented { dismissWindow(id: "stream") }
                }
            }
        }
    }

    private func presentCurrentStream() {
        guard stream.isPresented, let request = stream.request else { return }
        // A second screen always fills the display it was sized for.
        MacStreamWindowController.shared.streamStarted(request.id, displayID: request.target.displayID, fullScreen: opensInFullScreen || request.secondScreen)
    }
}

/// Hands the hosting `NSWindow` to `MacStreamWindowController` once the view is in it.
private struct MacStreamWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> MacStreamWindowAccessorView {
        let view = MacStreamWindowAccessorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: MacStreamWindowAccessorView, context: Context) {
        nsView.onWindow = onWindow
    }
}

@MainActor
private final class MacStreamWindowAccessorView: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { onWindow?(window) }
    }
}

/// The Stream window's full-screen life: entering true full screen on the display the stream was sized
/// for, and leaving it (waiting for the animation) before the window is dismissed, so no empty Space is
/// left behind. Full-screen changes made by the user (green button, ⌃⌥⇧F) go through the same
/// notifications, so the state stays right whoever started them.
@MainActor
final class MacStreamWindowController {
    static let shared = MacStreamWindowController()
    /// "Open streams in full screen" in Settings › General.
    nonisolated static let fullScreenKey = "mac.streamFullScreen"

    /// Full screen wanted for the current stream, on `displayID` (nil: wherever the window is).
    private struct PendingEnter { let displayID: UInt32? }

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    /// A full-screen animation is running; AppKit ignores toggles until it ends.
    private var transitioning = false
    private var transitionWatchdog: Task<Void, Never>?
    private var handledStreamID: UUID?
    private var pendingEnter: PendingEnter?
    private var exitCompletions: [() -> Void] = []
    private var exitGeneration = 0

    /// The display a new stream should be sized for: the open Stream window's, else the one in front.
    func targetScreen() -> NSScreen? {
        if let window, window.isVisible, let screen = window.screen { return screen }
        return NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    func attach(_ window: NSWindow) {
        guard window !== self.window else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        self.window = window
        transitioning = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        let center = NotificationCenter.default
        let events: [(Notification.Name, Bool)] = [
            (NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, true),
            (NSWindow.didEnterFullScreenNotification, false), (NSWindow.didExitFullScreenNotification, false),
        ]
        for (name, starts) in events {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if starts { self?.transitionStarted() } else { self?.transitionEnded() }
                }
            })
        }
        if pendingEnter != nil { enterWhenReady() }
    }

    /// A stream was requested in the window. Each stream asks once, so leaving full screen by hand sticks
    /// for that stream (reconnecting keeps it).
    func streamStarted(_ id: UUID, displayID: UInt32?, fullScreen: Bool) {
        guard id != handledStreamID else { return }
        handledStreamID = id
        pendingEnter = fullScreen ? PendingEnter(displayID: displayID) : nil
        if fullScreen { enterWhenReady() }
    }

    /// Leaves full screen if needed, then calls `completion` (right away when the window is not full screen).
    func leaveFullScreen(then completion: @escaping () -> Void) {
        pendingEnter = nil
        handledStreamID = nil
        guard let window, transitioning || window.styleMask.contains(.fullScreen) else { completion(); return }
        exitCompletions.append(completion)
        exitGeneration += 1
        let generation = exitGeneration
        if !transitioning { window.toggleFullScreen(nil) }
        // Never strand the window if AppKit does not report the end of the animation.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, self.exitGeneration == generation else { return }
            self.finishExit()
        }
    }

    private func transitionStarted() {
        transitioning = true
        transitionWatchdog?.cancel()
        transitionWatchdog = Task { [weak self] in
            // AppKit reports a failed transition only to the window's delegate, which SwiftUI owns.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.transitionEnded()
        }
    }

    private func transitionEnded() {
        transitionWatchdog?.cancel()
        transitionWatchdog = nil
        transitioning = false
        guard let window else { return }
        if !exitCompletions.isEmpty {
            if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { finishExit() }
            return
        }
        if pendingEnter != nil { enterWhenReady() }
    }

    private func finishExit() {
        let completions = exitCompletions
        exitCompletions = []
        completions.forEach { $0() }
        // A new stream may have started while the old one was leaving full screen.
        if pendingEnter != nil { enterWhenReady() }
    }

    /// Enters full screen once the window is on screen and no animation or exit is under way.
    private func enterWhenReady(attempt: Int = 0) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: attempt == 0 ? 50_000_000 : 100_000_000)
            self?.enterIfReady(attempt: attempt)
        }
    }

    private func enterIfReady(attempt: Int) {
        guard let pending = pendingEnter else { return }
        guard let window, window.isVisible else {
            // SwiftUI has not shown the window yet; `attach` tries again once it has.
            if attempt < 30 { enterWhenReady(attempt: attempt + 1) }
            return
        }
        guard !transitioning, exitCompletions.isEmpty else { return }   // `transitionEnded` resumes
        pendingEnter = nil
        guard !window.styleMask.contains(.fullScreen) else { return }
        move(window, toDisplay: pending.displayID)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toggleFullScreen(nil)
    }

    /// Full screen happens on the window's display, so it first moves to the display the stream was sized for.
    private func move(_ window: NSWindow, toDisplay displayID: UInt32?) {
        guard let displayID,
              let screen = NSScreen.screens.first(where: { MoonlightDeviceCapabilities.displayID(of: $0) == displayID }),
              window.screen.flatMap({ MoonlightDeviceCapabilities.displayID(of: $0) }) != displayID else { return }
        let area = screen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, area.width)
        frame.size.height = min(frame.height, area.height)
        frame.origin = CGPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2)
        window.setFrame(frame, display: true)
    }
}
