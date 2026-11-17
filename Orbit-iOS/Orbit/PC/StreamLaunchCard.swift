import MoonlightCore
import SwiftUI

// The PC tab's one prominent action (§3.9): stream what runs on the PC, the last game, or the desktop.
// It starts streams exactly like the Stream tab: Sunshine through `MoonlightHostCoordinator`, the stream
// through `MoonlightStreamController`, and the Second Screen check first. Game art comes later with the
// Play tab; until then the thumbnail is a monogram.

/// The last game seen running on each PC, for the card's "Recent" state.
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
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @State private var showsPairing = false
    @State private var showsUnlockPrompt = false
    @State private var confirmsQuit = false
    @State private var showsDemoNote = false
    @State private var secondScreenCheck: OrbitSecondScreenStreamCheck?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitTheme) private var theme

    private enum Mode: Equatable {
        case playing(String)
        case recent(String, Date)
        case desktop
    }

    private var mode: Mode {
        if let game = vm.metrics.activeGame, !game.isEmpty { return .playing(game) }
        // A recent game is offered only when it can be streamed by name (a Sunshine app); launcher games
        // arrive with the Play tab.
        if !vm.isDemoMode, let recent = PCRecentGameStore.entry(pcID: vm.selectedPCID), sunshine.app(titled: recent.title) != nil {
            return .recent(recent.title, recent.lastSeen)
        }
        return .desktop
    }

    private var canStream: Bool { sunshine.isPaired && sunshine.reachable && vm.metrics.isOnline && !vm.isDemoMode }
    private var isReturning: Bool { stream.session?.isActive == true && !stream.isPresented }

    private var sunshineKey: String {
        "\(vm.selectedPCID)|\(vm.cleanHost())|\(vm.secondaryHost)|\(vm.usingSecondaryAddress)|\(vm.metrics.isOnline)|\(vm.sunshineInfo?.httpPort ?? 0)"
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
        }
        .padding(OrbitSpacing.cardPadding)
        .orbitCard()
        .animation(OrbitMotion.state, value: mode)
        .task(id: sunshineKey) { await syncSunshine() }
        .onChange(of: vm.metrics.activeGame, initial: true) { _, game in
            if let game, !vm.isDemoMode { PCRecentGameStore.note(game, pcID: vm.selectedPCID) }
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
        .confirmationDialog(quitTitle, isPresented: $confirmsQuit, titleVisibility: .visible) {
            Button("Quit game", role: .destructive) {
                Task { if await vm.sendPowerAction("kill_game") { OrbitHaptics.success() } else { OrbitHaptics.error() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress in the game may be lost.")
        }
        .alert("Streaming needs your PC", isPresented: $showsDemoNote) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("In demo mode there is no screen to stream. Connect your PC to play it here.")
        }
    }

    // MARK: Pieces

    private var title: String {
        switch mode {
        case .playing(let game), .recent(let game, _): return game
        case .desktop: return "Desktop"
        }
    }

    private var subtitle: String? {
        switch mode {
        case .playing:
            return "Running on \(vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName)"
        case .recent(_, let date):
            return "Last played \(date.formatted(.relative(presentation: .named)))"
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

    /// 56 × 75 portrait thumbnail: initials on `surface2`, or the display glyph for the desktop.
    private var thumbnail: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(palette.surface2)
            .frame(width: 56, height: 75)
            .overlay {
                if case .desktop = mode {
                    Image(systemName: "display")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(palette.text3)
                } else {
                    Text(verbatim: Self.initials(title))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(4)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }

    /// "Cyberpunk 2077" → "C2", "Hades II" → "HI", "Desktop" → "D".
    static func initials(_ title: String) -> String {
        let words = title.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == ":" }).filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        let letters = words.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }
        return letters.isEmpty ? "?" : letters.joined()
    }

    private var hasMenu: Bool {
        if case .playing = mode, vm.metrics.isOnline { return true }
        return showsUnlockOption
    }

    private var showsUnlockOption: Bool {
        vm.metrics.sessionLocked == true && canStream && sunshine.desktopApp != nil && !isReturning
    }

    private var menu: some View {
        Menu {
            if showsUnlockOption {
                Button("Unlock and stream…", systemImage: "lock.open") { showsUnlockPrompt = true }
            }
            if case .playing = mode {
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

    private var quitTitle: String {
        if case .playing(let game) = mode { return "Quit \(game) on the PC?" }
        return "Quit the game on the PC?"
    }

    // MARK: Primary

    private var primaryButton: some View {
        Button(action: primaryAction) {
            primaryLabel
        }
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
            case .playing(let game), .recent(let game, _):
                ViewThatFits(in: .horizontal) {
                    Label("Stream \(game)", systemImage: "play.fill").lineLimit(1).fixedSize()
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
        if vm.isDemoMode { showsDemoNote = true; return }
        guard sunshine.isPaired else { showsPairing = true; return }
        switch mode {
        case .playing(let game), .recent(let game, _):
            // A game that is also a Sunshine app streams as that app; anything else runs on the desktop.
            if let app = sunshine.app(titled: game) ?? sunshine.desktopApp { startStream(app) }
        case .desktop:
            startDesktop()
        }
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

    // MARK: Sunshine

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
}
