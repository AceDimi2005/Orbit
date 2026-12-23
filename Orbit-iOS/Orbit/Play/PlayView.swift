import MoonlightCore
import SwiftUI
import UIKit

/// The Play tab (§5.2): every game on the PC (Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net and Sunshine's apps),
/// a Continue shelf, the desktop stream, launcher chips, a cover grid, Game detail, and "This iPhone as…".
/// With an older PC Companion (no `library` feature) it lists Sunshine's apps, as the Stream tab did.
struct PlayView: View {
    @ObservedObject var vm: OrbitViewModel
    @StateObject private var library = OrbitGameLibraryController()
    @StateObject private var covers = OrbitGameCoverStore()
    @StateObject private var sunshine = MoonlightHostCoordinator()
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var proStore = OrbitProStore.shared
    @ObservedObject private var secondScreen = OrbitSecondScreenSession.shared
    @AppStorage(PlayLauncherFilter.storageKey) private var filterStorage = "all"
    @AppStorage(OrbitGameSort.storageKey) private var sortStorage = OrbitGameSort.recentlyPlayed.rawValue
    @State private var searchText = ""
    @State private var detail: PlayDetailItem?
    @State private var showsPairing = false
    @State private var showsStreamSettings = false
    @State private var showsUnlockPrompt = false
    @State private var showsUnlockOnly = false
    /// A stream waiting on Second Screen (running here, or left on for this PC).
    @State private var secondScreenCheck: OrbitSecondScreenStreamCheck?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var width: CGFloat = 393
    /// The game a controller has chosen; its art and name fill the page (GamesView.swift).
    @State private var spotlight: String?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A controller is connected: large covers and the chosen game's art, instead of the touch layout.
    private var usesController: Bool { PadNavigator.shared.isOn }

    // MARK: State

    private var gutter: CGFloat { OrbitSpacing.gutter(forWidth: width) }
    private var sort: OrbitGameSort { OrbitGameSort(rawValue: sortStorage) ?? .recentlyPlayed }
    private var isOnline: Bool { vm.metrics.isOnline }
    private var isDemo: Bool { vm.isDemoMode }

    /// Sunshine's apps stand in for the library: an older PC Companion, or a PC without the encrypted connection.
    private var usesSunshineList: Bool {
        !isDemo && (!vm.hasSecureConnection || library.support == .olderAgent)
    }

    private var allGames: [OrbitLibraryGame] {
        if usesSunshineList {
            return PlayLibrary.sunshineGames(agentApps: vm.games, streamApps: sunshine.apps, runningTitle: sunshine.runningAppTitle)
        }
        return PlayLibrary.libraryGames(library.games, sunshineRunningTitle: isDemo ? nil : sunshine.runningAppTitle)
    }

    private var filterOptions: [PlayFilterOption] { PlayLibrary.filterOptions(allGames) }

    /// The stored chip, or All when that launcher has no games on this PC (the stored choice is kept).
    private var activeFilter: PlayLauncherFilter {
        let stored = PlayLauncherFilter(storage: filterStorage)
        return filterOptions.contains { $0.filter == stored } ? stored : .all
    }

    private var filterBinding: Binding<PlayLauncherFilter> {
        Binding(get: { activeFilter }, set: { filterStorage = $0.storage })
    }

    private var visibleGames: [OrbitLibraryGame] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let games = allGames.filter { activeFilter.matches($0) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        return sort.sorted(games)
    }

    private var continueGames: [OrbitLibraryGame] { PlayLibrary.continueGames(allGames) }

    private var canStream: Bool { sunshine.isPaired && sunshine.reachable && isOnline && !isDemo }

    private var availability: PlayStreamAvailability {
        if isDemo { return .demo }
        if !isOnline { return .offline }
        if canStream { return .ready }
        if !sunshine.isPaired, sunshine.reachable { return .needsPairing }
        return .sunshineUnavailable
    }

    /// The cached library of an asleep PC is shown dimmed under the offline state.
    private var showsOffline: Bool { !isDemo && !isOnline }

    private var sunshineKey: String {
        "\(vm.selectedPCID)|\(vm.cleanHost())|\(vm.secondaryHost)|\(vm.usingSecondaryAddress)|\(isOnline)|\(vm.sunshineInfo?.httpPort ?? 0)"
    }

    private var libraryKey: String { "\(vm.selectedPCID)|\(vm.connectionID)|\(isOnline)|\(isDemo)|\(vm.hasSecureConnection)" }

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize { return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2) }
        if sizeClass == .regular { return [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 12, alignment: .top)] }
        // An iPhone on its side: three across would make each cover taller than the screen.
        if verticalSize == .compact { return [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 12, alignment: .top)] }
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
    }

    /// The pairing walkthrough's shortcuts on the PC (agent 4.3+).
    private var pairingAutomation: MoonlightPairingAutomation? {
        guard isOnline, !isDemo else { return nil }
        return MoonlightPairingAutomation(canSubmitPIN: vm.sunshineInfo?.canSubmitPin ?? false, canStartSunshine: vm.sunshineInfo?.canStart ?? false,
                                          sunshineRunning: vm.sunshineInfo?.running ?? true, client: { try vm.companionClient() })
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SecondScreenLeftOnBanner(vm: vm, host: sunshine)
                        .padding(.horizontal, gutter)
                    if !usesController {
                        OrbitTipSequence(tips: [PlayTip()])
                            .padding(.horizontal, gutter)
                            .padding(.bottom, OrbitSpacing.s)
                    }
                    if showsOffline {
                        offlineState
                    }
                    Group {
                        if usesController, searchText.isEmpty {
                            gamesShelf
                        } else if !continueGames.isEmpty, searchText.isEmpty {
                            continueShelf
                        }
                        desktopSection
                        librarySection
                    }
                    .opacity(showsOffline ? 0.45 : 1)
                    .disabled(showsOffline)
                    deviceSection
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background { if usesController { GameBackdrop(game: spotlightGame, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for:)) } }
            .orbitCanvas()
            .navigationTitle("Play")
            .navigationBarTitleDisplayMode(usesController ? .inline : .automatic)
            .searchable(text: $searchText, prompt: Text(searchPrompt))
            .toolbar { toolbarContent }
            .refreshable { await refresh(rescan: true) }
            .overlay(alignment: .bottom) { toastView }
            // An inset, not an overlay: the chosen row scrolls to above it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if usesController, PadNavigator.shared.showsRing {
                    hints.padding(.bottom, 10).frame(maxWidth: .infinity).transition(.opacity)
                }
            }
        }
        .onPadPress(.previousFilter) { stepFilter(-1) }
        .onPadPress(.nextFilter) { stepFilter(1) }
        .onPadPress(.menu) { showsStreamSettings = true }
        .task(id: sunshineKey) { await syncSunshine() }
        .task(id: libraryKey) { await libraryLoop() }
        .task(id: vm.streamDisplayContext.identity) { await secondScreen.checkIfLeftOn(context: vm.streamDisplayContext) }
        .secondScreenStreamGuard($secondScreenCheck, context: vm.streamDisplayContext, host: sunshine)
        .sheet(item: $detail) { item in
            detailSheet(item)
        }
        .sheet(isPresented: $showsPairing) {
            MoonlightPairingView(host: sunshine, pcName: vm.selectedPCName, accent: palette.accent, automation: pairingAutomation) { showsPairing = false }
                .presentationDetents([.large])
                .presentationBackground(palette.bg0)
        }
        .sheet(isPresented: $showsStreamSettings) {
            MoonlightStreamSettingsView(store: streamSettings, accent: palette.accent,
                                        hostSupportsHEVC: sunshine.hostSupportsHEVC ?? MoonlightHostStore.record(for: vm.selectedPCID)?.supportsHEVC,
                                        displaySetup: vm.streamDisplayContext) { showsStreamSettings = false }
                .presentationBackground(palette.bg0)
        }
        // "Unlock PC": the password first, then the stream. The stream is launched as soon as the password
        // is in, and shown once this sheet has closed (one presentation at a time).
        .sheet(isPresented: $showsUnlockPrompt, onDismiss: { stream.presentPendingStream() }) {
            MoonlightUnlockPromptSheet(host: sunshine, pcName: vm.selectedPCName, accent: palette.accent) { secret in
                guard let app = sunshine.desktopApp else { secret.discard(); return }
                startStream(app, signIn: secret, present: false)
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(palette.bg0)
        }
        // "Unlock only": the PIN or password through a short headless connection; no stream opens.
        .sheet(isPresented: $showsUnlockOnly) {
            MoonlightUnlockOnlySheet(host: sunshine, pcName: vm.selectedPCName, accent: palette.accent)
                .presentationDetents([.medium, .large])
                .presentationBackground(palette.bg0)
        }
    }

    private var searchPrompt: String {
        allGames.isEmpty ? String(localized: "Search games") : String(localized: "Search \(allGames.count) games")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker(selection: $sortStorage) {
                    ForEach(OrbitGameSort.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                } label: {
                    Text("Sort by")
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .orbitToolbarIcon()
            .accessibilityLabel("Sort games")

            Button {
                showsStreamSettings = true
            } label: {
                Label("Stream settings", systemImage: "slider.horizontal.3")
            }
            .orbitToolbarIcon()
        }
    }

    // MARK: Sections

    private var offlineState: some View {
        Group {
            if !vm.isConfigured {
                OrbitEmptyState(icon: "desktopcomputer", title: String(localized: "No PC yet"),
                                message: String(localized: "Add your PC to see its games and stream them here."),
                                actionTitle: String(localized: "Set up a PC"), actionIsPrimary: true) {
                    vm.isShowingIPConfigSheet = true
                }
            } else {
                OrbitEmptyState(icon: vm.isWakingUp ? "power" : "moon.zzz",
                                title: vm.isWakingUp ? String(localized: "Waking \(vm.selectedPCName)…") : String(localized: "\(vm.selectedPCName) is asleep"),
                                message: allGames.isEmpty
                                    ? String(localized: "Wake it to see its games and stream them.")
                                    : String(localized: "Wake it to stream. These are the games it had last time."),
                                actionTitle: vm.isWakingUp ? nil : String(localized: "Wake PC"), actionIsPrimary: true) {
                    OrbitHaptics.press()
                    Task { await vm.wakePC() }
                }
            }
        }
        .padding(.horizontal, gutter)
        .padding(.bottom, 8)
    }

    // MARK: With a controller

    private var spotlightGame: OrbitLibraryGame? {
        allGames.first { $0.id == spotlight } ?? continueGames.first ?? visibleGames.first
    }

    /// The chosen game's name over a shelf of large covers: what was played last, or the library's first games.
    @ViewBuilder
    private var gamesShelf: some View {
        let games = continueGames.isEmpty ? Array(visibleGames.prefix(8)) : continueGames
        if !games.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                GameSpotlight(game: spotlightGame)
                    .padding(.horizontal, gutter)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 18) {
                        ForEach(games) { game in
                            GameShelfCard(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game),
                                          width: verticalSize == .compact ? 116 : 168) { open(game) }
                                .modifier(PadGame(isFirst: game.id == games.first?.id, choose: { spotlight = game.id }, stream: { streamGame(game) }))
                                .onAppear { loadSunshineArt(for: game) }
                        }
                    }
                    .padding(.vertical, 14)
                }
                .scrollClipDisabled()
                .contentMargins(.horizontal, gutter, for: .scrollContent)
            }
            .padding(.bottom, OrbitSpacing.item)
        }
    }

    private var hints: some View {
        let glyphs = PadNavigator.shared.glyphs
        return PadHintBar(hints: [.init(symbols: [glyphs.confirm], text: "Open"), .init(symbols: [glyphs.quick], text: "Stream"),
                                  .init(symbols: [glyphs.previousTab, glyphs.nextTab], text: "Tabs"),
                                  .init(symbols: [glyphs.previousFilter, glyphs.nextFilter], text: "Launchers")])
    }

    /// L2 and R2: the launcher chip before or after the chosen one.
    private func stepFilter(_ step: Int) {
        let filters = filterOptions.map(\.filter)
        guard filters.count > 2, let index = filters.firstIndex(of: activeFilter) else { return }
        OrbitHaptics.selection()
        withAnimation(OrbitMotion.state) { filterStorage = filters[(index + step + filters.count) % filters.count].storage }
    }

    private var continueShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader("Continue", topPadding: 0)
                .padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(continueGames) { game in
                        GameContinueCard(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game),
                                         width: dynamicTypeSize.isAccessibilitySize ? min(320, width - 2 * gutter) : 280) {
                            open(game)
                        }
                        .contextMenu { contextMenu(for: game) }
                        .onAppear { loadSunshineArt(for: game) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, gutter, for: .scrollContent)
        }
        .padding(.top, 8)
        .padding(.bottom, OrbitSpacing.item)
    }

    /// Stream desktop (or Pair), Unlock while the PC is locked, and Sunshine's state with its actions.
    private var desktopSection: some View {
        OrbitListGroup {
            if isDemo || sunshine.isPaired || !isOnline {
                Button(action: streamDesktop) {
                    OrbitListRow(sunshine.isBusy && canStream ? String(localized: "Resume stream") : String(localized: "Stream desktop"),
                                 systemImage: "display", subtitle: desktopSubtitle)
                }
                .buttonStyle(OrbitRowButtonStyle())
                .disabled(!isDemo && (!canStream || sunshine.desktopApp == nil))
            } else {
                Button { showsPairing = true } label: {
                    OrbitListRow(String(localized: "Pair with Sunshine"), systemImage: "link",
                                 subtitle: sunshine.reachable ? String(localized: "Pair once to stream games and the desktop here.")
                                                              : sunshine.summary(pcName: vm.selectedPCName))
                }
                .buttonStyle(OrbitRowButtonStyle())
                .disabled(!sunshine.reachable)
            }
            if canStream, vm.metrics.sessionLocked == true {
                OrbitListDivider()
                Button { OrbitHaptics.press(); showsUnlockPrompt = true } label: {
                    OrbitListRow(String(localized: "Unlock and stream"), systemImage: "lock.open",
                                 subtitle: String(localized: "Type the Windows password, then stream the desktop."))
                }
                .buttonStyle(OrbitRowButtonStyle())
                .disabled(sunshine.desktopApp == nil)
                OrbitListDivider()
                Button { OrbitHaptics.press(); showsUnlockOnly = true } label: {
                    OrbitListRow(String(localized: "Unlock only"), systemImage: "lock.open.fill",
                                 subtitle: String(localized: "Type the PIN or password and sign in, without streaming."))
                }
                .buttonStyle(OrbitRowButtonStyle())
                .disabled(sunshine.desktopApp == nil)
            }
            if !isDemo, isOnline, sunshine.isConfigured {
                OrbitListDivider()
                Menu {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh(rescan: false) } }
                    if sunshine.isPaired {
                        if sunshine.isBusy {
                            Button("Quit Sunshine session", systemImage: "stop.circle") { Task { await sunshine.quitRunningApp() } }
                        }
                        Button("Forget Sunshine pairing", systemImage: "link.badge.minus", role: .destructive) { sunshine.forgetPairing() }
                    } else {
                        Button("Pair with Sunshine…", systemImage: "link") { showsPairing = true }
                            .disabled(!sunshine.reachable)
                    }
                } label: {
                    OrbitListRow(String(localized: "Sunshine"), systemImage: "sun.max", value: sunshine.statusText, showsChevron: false) {
                        if sunshine.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.glyph)
                        }
                    }
                }
                .buttonStyle(OrbitRowButtonStyle())
            }
        }
        .padding(.horizontal, gutter)
    }

    private var desktopSubtitle: String? {
        if isDemo { return String(localized: "Connect your PC to stream.") }
        if !isOnline { return nil }
        if let error = sunshine.lastError, !sunshine.isPairing { return error }
        if !sunshine.reachable { return sunshine.summary(pcName: vm.selectedPCName) }
        if let title = sunshine.runningAppTitle, !PlayLibrary.isDesktop(title) { return String(localized: "\(title) is open in Sunshine.") }
        return settingsSummary
    }

    private var settingsSummary: String {
        let settings = streamSettings.settings
        let size = settings.pixelSize(hostSupportsHEVC: sunshine.hostSupportsHEVC)
        var parts = [size.shortTitle, "\(settings.frameRate) fps", "\(settings.bitrateKbps(for: size) / 1000) Mbps"]
        if settings.requestsHDR { parts.append("HDR") }
        return parts.joined(separator: " · ")
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader("Library", topPadding: 0) {
                if !allGames.isEmpty {
                    Text(libraryCaption)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(.horizontal, gutter)

            if usesSunshineList, isOnline, vm.hasSecureConnection {
                Text("Update PC Companion on \(vm.selectedPCName) to see games from Steam, Epic and every other launcher.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, gutter)
            }

            if filterOptions.count > 2 {
                LauncherFilterBar(options: filterOptions, selection: filterBinding, gutter: gutter)
            }

            libraryContent
                .padding(.horizontal, gutter)
        }
        .padding(.top, OrbitSpacing.section)
    }

    private var libraryCaption: String {
        let count = visibleGames.count
        let games = count == 1 ? String(localized: "1 game") : String(localized: "\(count) games")
        return "\(games) · \(sort.title)"
    }

    @ViewBuilder
    private var libraryContent: some View {
        if !visibleGames.isEmpty {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                ForEach(visibleGames) { game in
                    GameCoverCard(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game)) {
                        open(game)
                    }
                    .modifier(PadGame(isFirst: false, choose: { spotlight = game.id }, stream: { streamGame(game) }))
                    .contextMenu { contextMenu(for: game) }
                    .onAppear { loadSunshineArt(for: game) }
                }
            }
        } else if !searchText.isEmpty || (activeFilter != .all && !allGames.isEmpty) {
            OrbitEmptyState(icon: "magnifyingglass", title: String(localized: "No matches"),
                            message: String(localized: "Try another name, or choose All."))
        } else if library.isLoading || (sunshine.isRefreshing && usesSunshineList) {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 160)
        } else if showsOffline {
            EmptyView()
        } else if let error = library.error, !usesSunshineList {
            OrbitEmptyState(icon: "exclamationmark.triangle", title: String(localized: "Couldn't load games"), message: error,
                            actionTitle: String(localized: "Try again")) {
                Task { await refresh(rescan: false) }
            }
        } else if usesSunshineList {
            OrbitEmptyState(icon: "square.stack", title: String(localized: "No Sunshine apps"),
                            message: String(localized: "Apps you add in Sunshine on the PC appear here."),
                            actionTitle: isOnline ? String(localized: "Refresh") : nil) {
                Task { await refresh(rescan: false) }
            }
        } else {
            OrbitEmptyState(icon: "square.stack", title: String(localized: "No games found"),
                            message: String(localized: "Orbit looks in Steam, Epic, GOG, Xbox, EA, Ubisoft and Battle.net on the PC."),
                            actionTitle: isOnline && library.support == .supported ? String(localized: "Scan again") : nil) {
                Task { await refresh(rescan: true) }
            }
        }
    }

    /// Second display and Webcam (both Orbit Pro, both Labs): their one home.
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader(String(localized: "This \(OrbitWebcamDevice.word) as…"), topPadding: 0)
            OrbitListGroup {
                NavigationLink {
                    OrbitProGate(title: "Second Screen", message: "Using this iPhone or iPad as an extra display for your PC is part of Orbit Pro.") {
                        SecondScreenView(vm: vm)
                    }
                } label: {
                    OrbitListRow(String(localized: "Second display"), systemImage: "rectangle.on.rectangle",
                                 subtitle: String(localized: "An extra screen for \(vm.selectedPCName)")) {
                        badges(isOn: secondScreen.isStreaming || secondScreen.isActiveOnPC(vm.streamDisplayContext.pcID))
                    }
                }
                .buttonStyle(OrbitRowButtonStyle())
                OrbitListDivider()
                NavigationLink {
                    WebcamScreen(vm: vm)
                } label: {
                    OrbitListRow(String(localized: "Webcam"), systemImage: "web.camera",
                                 subtitle: String(localized: "For calls and streams on the PC")) {
                        badges(isOn: false)
                    }
                }
                .buttonStyle(OrbitRowButtonStyle())
            }
        }
        .padding(.horizontal, gutter)
        .padding(.top, OrbitSpacing.section)
    }

    @ViewBuilder
    private func badges(isOn: Bool) -> some View {
        if isOn {
            OrbitBadge(text: String(localized: "ON"))
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    if !proStore.isProUnlocked { OrbitBadge(text: String(localized: "PRO"), isPro: true) }
                    OrbitBadge(text: String(localized: "LABS"))
                }
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Text(toast)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .orbitGlass(in: Capsule())
                .padding(.horizontal, gutter)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Detail

    private func detailSheet(_ item: PlayDetailItem) -> some View {
        // Live data (running state) when the game is still in the list; the tapped copy otherwise.
        let game = allGames.first { $0.id == item.id } ?? item.game
        return GameDetailSheet(game: game, covers: covers, icons: vm.appIcons, sunshineArt: sunshineArt(for: game),
                               pcName: vm.selectedPCName, availability: availability,
                               streamsSunshineApp: sunshineApp(for: game) != nil || (usesSunshineList && game.sunshineApp != nil),
                               canLaunchOnPC: usesSunshineList || game.canLaunch, isOnline: isOnline || isDemo,
                               onStream: { afterDetail { streamGame(game) } },
                               onLaunch: { afterDetail { launchOnPC(game) } },
                               onQuit: { quit(game) })
            .presentationDetents([.large])
            .modifier(GameDetailSheetSizing())
            .presentationBackground(palette.bg0)
            .presentationDragIndicator(.visible)
    }

    /// Closes Game detail, then acts: the stream's full-screen cover and the pairing sheet can't open over it.
    private func afterDetail(_ action: @escaping () -> Void) {
        detail = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            action()
        }
    }

    @ViewBuilder
    private func contextMenu(for game: OrbitLibraryGame) -> some View {
        Button("Stream", systemImage: "play.fill") { streamGame(game) }
            .disabled(availability != .ready && availability != .demo)
        Button("Launch on PC", systemImage: "desktopcomputer") { launchOnPC(game) }
            .disabled(!(usesSunshineList || game.canLaunch) || game.isRunning || (!isOnline && !isDemo))
        if game.isRunning {
            Button("Quit on PC", systemImage: "xmark.circle", role: .destructive) { detail = PlayDetailItem(game: game) }
        }
        Button("Copy name", systemImage: "doc.on.doc") { UIPasteboard.general.string = game.title }
    }

    private func open(_ game: OrbitLibraryGame) {
        detail = PlayDetailItem(game: game)
    }

    // MARK: Art

    private func sunshineApp(for game: OrbitLibraryGame) -> MoonlightApp? {
        guard let name = game.sunshineApp else { return nil }
        return sunshine.app(titled: name)
    }

    private func sunshineArt(for game: OrbitLibraryGame) -> UIImage? {
        guard let app = sunshineApp(for: game) else { return nil }
        return PlaySunshineArtCache.image(sunshine.artwork[app.id], key: "\(vm.selectedPCID)-\(app.id)")
    }

    /// Sunshine's box art only for games without a cover of their own.
    private func loadSunshineArt(for game: OrbitLibraryGame) {
        guard !OrbitGameCoverStore.hasCoverSource(game), let app = sunshineApp(for: game) else { return }
        sunshine.loadArtwork(for: app)
    }

    // MARK: Loading

    private func syncSunshine() async {
        guard !isDemo else { return }
        // Sunshine runs on the same PC: try its secondary address too, first while the agent only answers there.
        sunshine.configure(pcID: vm.selectedPCID, address: vm.cleanHost(), secondaryAddress: vm.secondaryHost,
                           preferSecondary: vm.usingSecondaryAddress,
                           httpPort: vm.sunshineInfo?.httpPort ?? 47989, httpsPort: vm.sunshineInfo?.httpsPort ?? 47984)
        if isOnline { await sunshine.refresh() }
    }

    /// Loads the library when the PC or the connection changes, then keeps "Running" current while Play is open.
    private func libraryLoop() async {
        if isDemo {
            library.showDemo()
            covers.configure(scope: "demo", makeClient: nil)
            return
        }
        library.select(pcID: vm.selectedPCID)
        let makeClient: (() throws -> OrbitAPIClient)? = vm.hasSecureConnection ? { [vm] in try vm.companionClient() } : nil
        covers.configure(scope: vm.selectedPCID, makeClient: makeClient)
        guard isOnline, vm.hasSecureConnection else { return }
        vm.prepareAppIcons()
        await library.refresh { try vm.companionClient() }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, library.support == .supported else { continue }
            await library.refresh({ try vm.companionClient() }, maxAge: 25)
        }
    }

    private func refresh(rescan: Bool) async {
        guard !isDemo, isOnline else { return }
        if vm.hasSecureConnection {
            await library.refresh({ try vm.companionClient() }, rescan: rescan && library.support == .supported)
        }
        await vm.fetchSunshineApps()
        await sunshine.refresh()
    }

    // MARK: Actions

    private func show(_ message: String) {
        toastTask?.cancel()
        withAnimation(OrbitMotion.state) { toast = message }
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(OrbitMotion.state) { toast = nil }
        }
    }

    private func streamDesktop() {
        if isDemo { show(String(localized: "Demo mode: connect your PC to stream its desktop.")); return }
        OrbitHaptics.press()
        if let app = sunshine.desktopApp { startStream(app) }
    }

    /// A Sunshine app streams itself; any other game streams the desktop and asks the PC to open it.
    private func streamGame(_ game: OrbitLibraryGame) {
        switch availability {
        case .demo:
            library.markRunningDemo(game.id)
            show(String(localized: "Demo mode: connect your PC to stream \(game.title)."))
            return
        case .needsPairing:
            showsPairing = true
            return
        case .offline, .sunshineUnavailable:
            if let reason = availability.reason { show(reason) }
            return
        case .ready:
            break
        }
        OrbitHaptics.press()
        if let app = sunshineApp(for: game) {
            startStream(app)
            return
        }
        guard let desktop = sunshine.desktopApp else { return }
        startStream(desktop)
        guard !usesSunshineList, game.canLaunch, !game.isRunning else { return }
        Task { @MainActor in
            // Give Sunshine a moment to bring the desktop up, then open the game on it.
            try? await Task.sleep(for: .seconds(2))
            do { try await library.launch(game) { try vm.companionClient() } }
            catch { show(String(localized: "Couldn't open \(game.title): \(error.localizedDescription)")) }
        }
    }

    private func launchOnPC(_ game: OrbitLibraryGame) {
        OrbitHaptics.press()
        if isDemo {
            library.markRunningDemo(game.id)
            show(String(localized: "Demo mode: \(game.title) would start on the PC."))
            return
        }
        if usesSunshineList {
            Task { await vm.smartLaunch(game: PlayLibrary.sunshineLaunchItem(game)) }
            return
        }
        Task { @MainActor in
            do {
                try await library.launch(game) { try vm.companionClient() }
                show(String(localized: "Starting \(game.title) on \(vm.selectedPCName)…"))
                try? await Task.sleep(for: .seconds(6))
                await library.refresh { try vm.companionClient() }
            } catch {
                OrbitHaptics.error()
                show(error.localizedDescription)
            }
        }
    }

    /// Quit on PC: Sunshine's own session when that is what runs, else the PC's close-active-game action.
    private func quit(_ game: OrbitLibraryGame) {
        library.markStopped(game.id)
        if isDemo {
            Task { await vm.sendPowerAction("kill_game") }
            show(String(localized: "Demo mode: \(game.title) would quit on the PC."))
            return
        }
        if let running = sunshine.runningAppTitle, let app = game.sunshineApp, running.caseInsensitiveCompare(app) == .orderedSame {
            Task { await sunshine.quitRunningApp() }
        } else {
            Task { await vm.sendPowerAction("kill_game") }
        }
        OrbitHaptics.success()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            await library.refresh { try vm.companionClient() }
        }
    }

    private func startStream(_ app: MoonlightApp, signIn: MoonlightSignInSecret? = nil, present: Bool = true) {
        let begin = { stream.begin(.init(host: sunshine, app: app, pcName: vm.selectedPCName, settings: streamSettings.settings, signIn: signIn), present: present) }
        // Never in place of a second screen's stream; ask first while this PC still shows the extra display.
        // A password typed for Unlock goes with the stream if it starts, and is released with the check if not.
        if let check = OrbitSecondScreenStreamCheck(pcID: vm.streamDisplayContext.pcID, start: begin) { secondScreenCheck = check; return }
        begin()
    }
}

/// A game's buttons on a controller: choosing it puts it in the spotlight, Square streams it right away.
private struct PadGame: ViewModifier {
    let isFirst: Bool
    let choose: () -> Void
    let stream: () -> Void

    func body(content: Content) -> some View {
        content.padPreferred(isFirst).onPadFocus(choose).padQuick(stream)
    }
}

/// The game a Game detail sheet was opened for.
struct PlayDetailItem: Identifiable {
    let game: OrbitLibraryGame
    var id: String { game.id }
}
