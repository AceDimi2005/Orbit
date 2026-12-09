import MoonlightCore
import SwiftUI

// MARK: - Classic Stream Library

struct ClassicGameLibraryView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var searchText = ""
    @StateObject private var sunshine = MoonlightHostCoordinator()
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @ObservedObject private var stream = MoonlightStreamController.shared
    @State private var showsPairing = false
    @State private var showsStreamSettings = false
    @State private var showsUnlockPrompt = false
    @State private var showsUnlockOnly = false
    @State private var secondScreenCheck: OrbitSecondScreenStreamCheck?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.orbitTheme) private var theme

    private var libraryGames: [SunshineGame] {
        if !vm.games.isEmpty || !sunshine.isPaired { return vm.games }
        return sunshine.apps.map {
            SunshineGame(id: "sunshine-\($0.id)", title: $0.title, genre: $0.supportsHDR ? "Sunshine · HDR" : "Sunshine", iconSymbol: "gamecontroller.fill", accentHex: "5CDBFF")
        }
    }

    private var filteredGames: [SunshineGame] {
        searchText.isEmpty ? libraryGames : libraryGames.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    private var sunshineKey: String {
        "\(vm.selectedPCID)|\(vm.cleanHost())|\(vm.secondaryHost)|\(vm.usingSecondaryAddress)|\(vm.metrics.isOnline)|\(vm.sunshineInfo?.httpPort ?? 0)"
    }

    private var canStream: Bool { sunshine.isPaired && sunshine.reachable && vm.metrics.isOnline && !vm.isDemoMode }

    private var pairingAutomation: MoonlightPairingAutomation? {
        guard vm.metrics.isOnline, !vm.isDemoMode else { return nil }
        return MoonlightPairingAutomation(
            canSubmitPIN: vm.sunshineInfo?.canSubmitPin ?? false,
            canStartSunshine: vm.sunshineInfo?.canStart ?? false,
            sunshineRunning: vm.sunshineInfo?.running ?? true,
            client: { try vm.companionClient() }
        )
    }

    private func syncSunshine() async {
        guard !vm.isDemoMode else { return }
        sunshine.configure(
            pcID: vm.selectedPCID,
            address: vm.cleanHost(),
            secondaryAddress: vm.secondaryHost,
            preferSecondary: vm.usingSecondaryAddress,
            httpPort: vm.sunshineInfo?.httpPort ?? 47989,
            httpsPort: vm.sunshineInfo?.httpsPort ?? 47984
        )
        if vm.metrics.isOnline { await sunshine.refresh() }
    }

    private var adaptiveGameColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 14)]
        }
        return [GridItem(.adaptive(minimum: 160, maximum: 300), spacing: 14)]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ClassicAmbientBackground(isOnline: vm.metrics.isOnline)
                libraryContent
            }
            .navigationTitle("Stream")
            .searchable(text: $searchText, prompt: "Search games & apps")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        OrbitHaptics.tap()
                        Task { await vm.fetchSunshineApps(); await sunshine.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!vm.metrics.isOnline)
                    .accessibilityLabel("Refresh library")

                    Menu {
                        Button("Stream Settings…", systemImage: "slider.horizontal.3") { showsStreamSettings = true }
                        Button("Desktop Preview", systemImage: "display") {
                            vm.openDesktopPreview()
                        }
                        .disabled(!vm.metrics.isOnline)
                        Divider()
                        if sunshine.isPaired {
                            Button("Quit Sunshine Session", systemImage: "stop.circle") { Task { await sunshine.quitRunningApp() } }
                                .disabled(!sunshine.isBusy)
                            Button("Forget Sunshine Pairing", systemImage: "link.badge.minus", role: .destructive) { sunshine.forgetPairing() }
                        } else {
                            Button("Pair with Sunshine…", systemImage: "link") { showsPairing = true }
                                .disabled(!vm.metrics.isOnline || vm.isDemoMode)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Stream Menu")
                }
            }
        }
        .task(id: sunshineKey) { await syncSunshine() }
        .task(id: vm.streamDisplayContext.identity) { await OrbitSecondScreenSession.shared.checkIfLeftOn(context: vm.streamDisplayContext) }
        .secondScreenStreamGuard($secondScreenCheck, context: vm.streamDisplayContext, host: sunshine)
        .sheet(isPresented: $showsPairing) {
            MoonlightPairingView(host: sunshine, pcName: vm.selectedPCName, accent: theme.classicAccent, automation: pairingAutomation) { showsPairing = false }
                .presentationDetents([.large])
                .presentationBackground(theme.classicBackground)
        }
        .sheet(isPresented: $showsStreamSettings) {
            MoonlightStreamSettingsView(
                store: streamSettings,
                accent: theme.classicAccent,
                hostSupportsHEVC: sunshine.hostSupportsHEVC,
                displaySetup: vm.streamDisplayContext
            ) { showsStreamSettings = false }
                .presentationBackground(theme.classicBackground)
        }
        .sheet(isPresented: $showsUnlockPrompt, onDismiss: { stream.presentPendingStream() }) {
            MoonlightUnlockPromptSheet(host: sunshine, pcName: vm.selectedPCName, accent: theme.classicAccent) { secret in
                guard let app = sunshine.desktopApp else { secret.discard(); return }
                startStream(app, signIn: secret, present: false)
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(theme.classicBackground)
        }
        // "Unlock only": the PIN or password through a short headless connection; no stream opens.
        .sheet(isPresented: $showsUnlockOnly) {
            MoonlightUnlockOnlySheet(host: sunshine, pcName: vm.selectedPCName, accent: theme.classicAccent)
                .presentationDetents([.medium, .large])
                .presentationBackground(theme.classicBackground)
        }
    }

    private var libraryContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SecondScreenLeftOnBanner(vm: vm, host: sunshine)
                if !vm.metrics.isOnline {
                    ClassicNotice(title: "PC Offline", message: "Connect or wake your PC to stream or launch Sunshine apps.", icon: "wifi.slash", tint: .orange)
                } else if !vm.isDemoMode {
                    streamHero
                }
                if filteredGames.isEmpty {
                    ClassicEmptyState(
                        icon: searchText.isEmpty ? "gamecontroller" : "magnifyingglass",
                        title: searchText.isEmpty ? "No Sunshine Apps" : "No Matches",
                        message: searchText.isEmpty ? "Apps configured in Sunshine on your PC appear here automatically." : "Try a different search term.",
                        tint: theme.classicAccent,
                        actionTitle: searchText.isEmpty && vm.metrics.isOnline ? "Refresh" : nil,
                        action: { Task { await vm.fetchSunshineApps() } }
                    )
                    .padding(.vertical, 24)
                } else {
                    ClassicSectionHeader("Apps", icon: "square.grid.2x2") {
                        Text(canStream ? "Tap to stream · hold for more" : "Tap to launch on the PC")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: adaptiveGameColumns, spacing: 14) {
                        ForEach(filteredGames) { game in
                            let app = sunshine.app(titled: game.title)
                            ClassicGameCoverCard(
                                game: game,
                                artwork: app.flatMap { sunshine.artwork[$0.id] },
                                isRunning: app != nil && app?.id == sunshine.info?.currentGame,
                                streamsHere: canStream && app != nil,
                                onLaunch: { play(game) },
                                onStream: canStream ? app.map { app in { startStream(app) } } : nil,
                                onLaunchOnPC: { OrbitHaptics.press(); Task { await vm.smartLaunch(game: game) } },
                                onSettings: { showsStreamSettings = true }
                            )
                            .disabled(!vm.metrics.isOnline)
                            .opacity(vm.metrics.isOnline ? 1 : 0.55)
                            .onAppear { if let app { sunshine.loadArtwork(for: app) } }
                        }
                    }
                }
            }
            .frame(maxWidth: 1400)
            .padding(18)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await vm.fetchSunshineApps(); await sunshine.refresh() }
    }

    private var sunshineTint: Color {
        switch sunshine.statusTone {
        case .good: return .mint
        case .active: return theme.classicAccent
        case .warning: return .orange
        case .neutral: return .secondary
        }
    }

    private var settingsSummary: String {
        let settings = streamSettings.settings
        let size = settings.pixelSize(hostSupportsHEVC: sunshine.hostSupportsHEVC)
        var parts = [size.shortTitle, "\(settings.frameRate) fps", "\(settings.bitrateKbps(for: size) / 1000) Mbps"]
        parts.append(settings.codec == .h264 ? "H.264" : (MoonlightDeviceCapabilities.supportsHEVC ? "HEVC" : "H.264"))
        if settings.requestsHDR { parts.append("HDR") }
        return parts.joined(separator: " · ")
    }

    private var streamHero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ClassicIconBadge(systemName: "play.rectangle.fill", tint: theme.classicAccent, size: 44, filled: sunshine.isPaired)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Stream \(vm.selectedPCName)")
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        ClassicStatusPill(text: sunshine.statusText, tint: sunshineTint, pulsing: sunshine.isBusy)
                        if sunshine.isPaired {
                            ClassicStatChip(label: "Apps", value: "\(sunshine.apps.count)")
                        } else if sunshine.reachable, let info = sunshine.info, !info.hostname.isEmpty {
                            ClassicStatChip(label: "Host", value: info.hostname)
                        }
                        if sunshine.reachable, sunshine.isUsingSecondary {
                            ClassicStatChip(label: "Via", value: "Remote", icon: "point.3.connected.trianglepath.dotted")
                                .accessibilityLabel("Streaming through the secondary IP \(sunshine.activeAddress)")
                        }
                    }
                }
                Spacer(minLength: 6)
                if sunshine.isRefreshing { ProgressView().tint(theme.classicAccent) }
            }

            Text(sunshine.summary(pcName: vm.selectedPCName))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = sunshine.lastError, !sunshine.isPairing {
                Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            if sunshine.isPaired {
                HStack(spacing: 10) {
                    Button {
                        OrbitHaptics.press()
                        if let app = sunshine.desktopApp { startStream(app) }
                    } label: {
                        Label(sunshine.isBusy ? "Resume Stream" : "Stream Desktop", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 16))
                    .disabled(!canStream || sunshine.desktopApp == nil)

                    Button {
                        OrbitHaptics.tap()
                        showsStreamSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 46)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 16))
                    .accessibilityLabel("Stream settings")

                    if vm.metrics.sessionLocked == true {
                        Menu {
                            Button("Unlock and stream…", systemImage: "lock.open") {
                                OrbitHaptics.press()
                                showsUnlockPrompt = true
                            }
                            Button("Unlock only…", systemImage: "lock.open.fill") {
                                OrbitHaptics.press()
                                showsUnlockOnly = true
                            }
                        } label: {
                            Image(systemName: "lock.open.fill")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 46)
                                .padding(.vertical, 12)
                        }
                        .menuStyle(.button)
                        .buttonStyle(ClassicGlassButtonStyle(tint: .yellow, cornerRadius: 16))
                        .disabled(!canStream || sunshine.desktopApp == nil)
                        .accessibilityLabel("Unlock the PC")
                        .accessibilityHint("Sign in with the Windows PIN or password, with or without opening the stream")
                    }

                    if sunshine.isBusy {
                        Button {
                            OrbitHaptics.warning()
                            Task { await sunshine.quitRunningApp() }
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 46)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(ClassicGlassButtonStyle(tint: .orange, cornerRadius: 16))
                        .accessibilityLabel("Quit the running app")
                    }
                }
                Text(settingsSummary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    OrbitHaptics.tap()
                    showsPairing = true
                } label: {
                    Label("Pair with Sunshine", systemImage: "link")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 16))
                .disabled(!sunshine.reachable)
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 24, tint: theme.classicAccent, elevated: true)
    }

    private func play(_ game: SunshineGame) {
        OrbitHaptics.press()
        if canStream, let app = sunshine.app(titled: game.title) {
            startStream(app)
        } else {
            Task { await vm.smartLaunch(game: game) }
        }
    }

    private func startStream(_ app: MoonlightApp, signIn: MoonlightSignInSecret? = nil, present: Bool = true) {
        let begin = {
            stream.begin(.init(host: sunshine, app: app, pcName: vm.selectedPCName, settings: streamSettings.settings, signIn: signIn), present: present)
        }
        if let check = OrbitSecondScreenStreamCheck(pcID: vm.streamDisplayContext.pcID, start: begin) {
            secondScreenCheck = check
            return
        }
        begin()
    }
}

struct ClassicGameCoverCard: View {
    let game: SunshineGame
    var artwork: Data? = nil
    var isRunning = false
    var streamsHere = false
    let onLaunch: () -> Void
    var onStream: (() -> Void)? = nil
    var onLaunchOnPC: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @Environment(\.orbitTheme) private var theme

    private var accent: Color { theme.classicIsFlat ? theme.classicAccent : Color(hex: game.accentHex) }

    var body: some View {
        Button(action: onLaunch) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            theme.classicIsFlat
                                ? AnyShapeStyle(Color.white.opacity(0.06))
                                : AnyShapeStyle(LinearGradient(
                                    colors: [accent.opacity(0.55), accent.opacity(0.16), Color.black.opacity(0.25)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        )
                    if artwork != nil {
                        MoonlightArtwork(data: artwork)
                    } else {
                        if !theme.classicIsFlat {
                            Circle()
                                .fill(accent.opacity(0.35))
                                .frame(width: 120, height: 120)
                                .blur(radius: 30)
                                .offset(x: 30, y: 30)
                        }
                        Image(systemName: game.iconSymbol)
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(theme.classicIsFlat ? Color.white.opacity(0.9) : .white)
                            .shadow(color: reduceGlow || theme.classicIsFlat ? .clear : accent.opacity(0.8), radius: 14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if isRunning {
                        Text("RUNNING")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(accent, in: Capsule())
                            .padding(10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    Image(systemName: streamsHere ? "play.rectangle.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.92), in: Circle())
                        .padding(10)
                }
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))

                VStack(alignment: .leading, spacing: 4) {
                    Text(game.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    Text(streamsHere ? "Tap to stream" : (game.genre.isEmpty ? "Sunshine app" : game.genre))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.top, 10)
            }
            .padding(12)
            .classicLiquidGlass(cornerRadius: 22, tint: accent)
        }
        .buttonStyle(.classicPressable)
        .contextMenu {
            if let onStream { Button("Stream Here", systemImage: "play.rectangle.fill", action: onStream) }
            if let onLaunchOnPC { Button("Launch on PC Only", systemImage: "desktopcomputer", action: onLaunchOnPC) }
            if let onSettings { Button("Stream Settings…", systemImage: "slider.horizontal.3", action: onSettings) }
        }
        .accessibilityLabel(streamsHere ? "Stream \(game.title)" : "Launch \(game.title) on PC")
    }
}
