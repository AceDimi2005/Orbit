import SwiftUI
import WatchKit

// The PC page (premium redesign §6.4): the PC name with its status dot, three rings (CPU · GPU · Memory) at 46 pt,
// one line ("Neon Drift · 115 fps"), then two capsules, Lock and Power. Power opens a list (Sleep, Restart,
// Shut down) where each action asks first. While Windows counts down after Shut down or Restart, a big ring with
// the time left and Cancel replaces the rings. Further down: game, desktop and display shortcuts, the Slides
// remote and the iPhone's Live Activity.

struct WatchPCPage: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @Environment(\.orbitPalette) private var palette
    @State private var showPCSwitcher = false
    @State private var showUnlock = false
    @State private var showGames = false
    @State private var confirmQuitGame = false

    private var hasReadings: Bool { vm.isTelemetryFresh && vm.telemetryAvailable }
    private var needsPairing: Bool { !vm.isWatchDemo && !vm.hasDirectCredentials && vm.savedPCs.isEmpty }
    private var controlsEnabled: Bool { vm.canControlPC }
    private var showsCountdown: Bool { vm.isOnline && vm.powerCountdown.visible() != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                if needsPairing {
                    pairingCard
                } else {
                    if showsCountdown {
                        WatchCountdownHero(vm: vm)
                    } else {
                        WatchRingCluster(vm: vm, hasReadings: hasReadings)
                        statusLine
                    }
                    mainActions
                    more
                }
                WatchFeedback(message: vm.statusMessage)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 20)
        }
        .watchPageBackground()
        .sheet(isPresented: $showPCSwitcher) { pcSwitcher }
        .sheet(isPresented: $showUnlock) { WatchUnlockSheet(vm: vm) }
        .sheet(isPresented: $showGames) { gameLibrary }
        .sheet(isPresented: $vm.showsPowerOptions) { WatchPowerSheet(vm: vm) }
        .confirmationDialog("Quit \(vm.activeGame ?? "the game")?", isPresented: $confirmQuitGame, titleVisibility: .visible) {
            Button("Quit game", role: .destructive) { send("kill_game") }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved game progress may be lost.")
        }
    }

    // MARK: Header

    private var header: some View {
        Button { showPCSwitcher = true } label: {
            HStack(spacing: 6) {
                WatchStatusDot(vm: vm)
                Text(vm.pcName)
                    .font(.headline)
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.glyph)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(vm.pcName), \(spokenStatus). Choose PC")
    }

    private var spokenStatus: String {
        if vm.isOnline && vm.sessionLocked { return "locked" }
        if vm.isTelemetryFresh { return "online" }
        return vm.isOnline ? "readings not updated" : "offline"
    }

    // MARK: Status line

    /// One line under the rings: the game and its frame rate, else the power draw, else how fresh the readings are.
    private var statusLine: some View {
        Text(statusText)
            .font(.footnote)
            .foregroundStyle(palette.text2)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private var statusText: String {
        guard vm.isOnline else {
            guard let updated = vm.lastTelemetryAt else {
                return vm.hasDirectCredentials || vm.isPhoneReachable ? "Waiting for the PC" : "Offline · open Orbit on iPhone"
            }
            return "Offline · seen \(Self.relative(updated))"
        }
        guard vm.telemetryAvailable else { return "Readings aren't available yet" }
        if !vm.isTelemetryFresh, let updated = vm.lastTelemetryAt { return "Updated \(Self.relative(updated))" }
        if let game = vm.activeGame, !game.isEmpty {
            if let fps = vm.fps, fps > 0 { return "\(game) · \(Int(fps.rounded())) fps" }
            return "Playing \(game)"
        }
        if vm.cpuPowerWatts != nil || vm.gpuPowerWatts != nil {
            let watts = Int(((vm.cpuPowerWatts ?? 0) + (vm.gpuPowerWatts ?? 0)).rounded())
            return "Drawing \(watts) W"
        }
        return vm.pingMs > 0 ? "Live · \(vm.pingMs) ms" : "Live"
    }

    private static func relative(_ date: Date) -> String {
        let elapsed = max(0, Int(Date().timeIntervalSince(date)))
        if elapsed < 60 { return "\(elapsed) s ago" }
        if elapsed < 3600 { return "\(elapsed / 60) min ago" }
        return "\(elapsed / 3600) h ago"
    }

    // MARK: Lock and Power

    @ViewBuilder
    private var mainActions: some View {
        if vm.isOnline {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { lockButton; powerButton }
                VStack(spacing: 6) { lockButton; powerButton }
            }
        } else {
            Button {
                Task { await vm.wakePC() }
            } label: {
                Label(vm.isWaking ? "Waking…" : "Wake PC", systemImage: "power")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .buttonStyle(WatchCapsuleButtonStyle(kind: .primary))
            .disabled(vm.isWaking || !(vm.isWatchDemo || !vm.macAddress.isEmpty || vm.isPhoneReachable))
            if !vm.isWatchDemo && !vm.isPhoneReachable {
                Text("Waking goes through Orbit on your iPhone nearby.")
                    .font(.caption2)
                    .foregroundStyle(palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private var lockButton: some View {
        if vm.sessionLocked {
            Button { showUnlock = true } label: {
                Label(vm.isUnlocking ? "Signing in…" : "Unlock", systemImage: "lock.open.fill")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .buttonStyle(WatchCapsuleButtonStyle())
            .disabled(vm.isUnlocking || !(vm.isPhoneReachable || vm.isWatchDemo))
        } else {
            Button { send("lock") } label: {
                Label("Lock", systemImage: "lock.fill")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .buttonStyle(WatchCapsuleButtonStyle())
            .disabled(!controlsEnabled)
        }
    }

    private var powerButton: some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            vm.showsPowerOptions = true
        } label: {
            Label("Power", systemImage: "power")
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .buttonStyle(WatchCapsuleButtonStyle())
        .disabled(!controlsEnabled)
    }

    // MARK: More (depth on demand)

    @ViewBuilder
    private var more: some View {
        if vm.isOnline, let game = vm.activeGame, !game.isEmpty {
            WatchSectionLabel(title: "Game")
            WatchActionButton(title: "Quit \(game)", symbol: "xmark.app", destructive: true, enabled: controlsEnabled) {
                WKInterfaceDevice.current().play(.click)
                confirmQuitGame = true
            }
        } else if !vm.games.isEmpty {
            WatchSectionLabel(title: "Game")
        }
        if !vm.games.isEmpty {
            WatchActionButton(title: "Launch a game", symbol: "gamecontroller", enabled: controlsEnabled) { showGames = true }
        }

        WatchSectionLabel(title: "Desktop")
        WatchActionButton(title: "Show desktop", symbol: "menubar.dock.rectangle", enabled: controlsEnabled) { send("show_desktop") }
        WatchActionButton(title: "Switch app", symbol: "macwindow.on.rectangle", enabled: controlsEnabled) { send("alt_tab") }
        WatchActionButton(title: "Task View", symbol: "rectangle.3.group", enabled: controlsEnabled) { send("task_view") }
        WatchActionButton(title: "Take screenshot", symbol: "camera.viewfinder", enabled: controlsEnabled) { send("screenshot") }
        WatchActionButton(title: "Slides remote", symbol: "rectangle.inset.filled.and.person.filled") {
            WKInterfaceDevice.current().play(.click)
            vm.selectedTab = WatchPage.slides
        }

        WatchSectionLabel(title: "Display")
        WatchActionButton(title: "Toggle HDR", symbol: "sun.max", enabled: controlsEnabled) { send("toggle_hdr") }
        WatchActionButton(title: "Extend displays", symbol: "display.2", enabled: controlsEnabled) { send("restore_display") }

        WatchSectionLabel(title: "iPhone")
        WatchActionButton(title: vm.isLiveActivityActive ? "Stop Live Activity" : "Start Live Activity", symbol: "waveform.path",
                          tint: vm.isLiveActivityActive ? palette.accentText : nil,
                          enabled: vm.isPhoneReachable || vm.isWatchDemo) {
            vm.togglePhoneLiveActivity()
        }
        Text("Shows on your iPhone's Lock Screen. Keep Orbit open there to refresh it.")
            .font(.caption2)
            .foregroundStyle(palette.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private func send(_ action: String) { Task { await vm.sendPowerAction(action) } }

    // MARK: Not paired

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your PC on your wrist")
                .font(.headline)
                .foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            Text("Pair your Windows PC in Orbit on iPhone, then open both apps nearby to bring your PCs here.")
                .font(.footnote)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            Button { vm.requestSyncFromPhone() } label: {
                Text("Sync from iPhone")
            }
            .buttonStyle(WatchCapsuleButtonStyle(kind: .primary))
        }
        .padding(12)
        .background(palette.surface1, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: Sheets

    private var pcSwitcher: some View {
        NavigationStack {
            List {
                if vm.savedPCs.isEmpty {
                    Text("Pair and save PCs in Orbit on iPhone, then sync them to your watch.")
                        .font(.footnote)
                }
                ForEach(vm.savedPCs) { pc in
                    Button {
                        vm.selectPC(pc)
                        showPCSwitcher = false
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pc.name)
                                    .font(.footnote.weight(.semibold))
                                    .lineLimit(2)
                                Text(verbatim: pc.address)
                                    .font(.caption2)
                                    .foregroundStyle(palette.text2)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                            if pc.id == vm.selectedPCID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(palette.accentText)
                                    .accessibilityLabel("Selected")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Button("Refresh readings") {
                    showPCSwitcher = false
                    Task { await vm.refreshTelemetry() }
                }
                Button("Sync from iPhone") { vm.requestSyncFromPhone() }
            }
            .navigationTitle("Your PCs")
        }
    }

    private var gameLibrary: some View {
        NavigationStack {
            List(vm.games) { game in
                Button {
                    vm.launchGame(game)
                    showGames = false
                } label: {
                    HStack(spacing: 8) {
                        Text(game.title)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill")
                            .font(.caption2)
                            .foregroundStyle(palette.glyph)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 6)
                }
                .disabled(!controlsEnabled)
            }
            .navigationTitle("Launch on PC")
        }
    }
}

// MARK: - Rings

/// CPU · GPU · Memory at 46 pt (stroke 6): the value inside in rounded body bold, the label and a caption under it.
/// At accessibility text sizes the three become rows with a small ring.
struct WatchRingCluster: View {
    @ObservedObject var vm: OrbitWatchViewModel
    let hasReadings: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var items: [WatchRingStat.Item] {
        [
            .init(label: "CPU", percent: hasReadings ? vm.cpuUsage : nil, caption: temperature(vm.cpuTemp)),
            .init(label: "GPU", percent: hasReadings ? vm.gpuUsage : nil, caption: temperature(vm.gpuTemp)),
            .init(label: "Memory", percent: hasReadings ? vm.ramUsagePercent : nil,
                  caption: hasReadings && vm.ramUsedGB > 0 ? String(format: "%.1f GB", vm.ramUsedGB) : nil)
        ]
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                ForEach(items) { WatchRingStat(item: $0, compact: true) }
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                ForEach(items) { WatchRingStat(item: $0, compact: false) }
            }
            .padding(.top, 2)
        }
    }

    private func temperature(_ value: Double?) -> String? {
        guard hasReadings, let value else { return nil }
        return "\(Int(value.rounded()))°"
    }
}

struct WatchRingStat: View {
    struct Item: Identifiable {
        var id: String { label }
        let label: String
        let percent: Double?
        let caption: String?
    }

    let item: Item
    let compact: Bool
    @Environment(\.orbitPalette) private var palette

    private var fraction: Double? { item.percent.map { $0 / 100 } }
    private var valueText: String { item.percent.map { "\(Int($0.rounded()))" } ?? "—" }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 8) {
                    OrbitRing(progress: fraction, tint: palette.loadTint(fraction), lineWidth: 4)
                        .frame(width: 28, height: 28)
                    Text(item.label)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.text1)
                    Spacer(minLength: 4)
                    Text(verbatim: item.percent == nil ? "—" : "\(valueText)%")
                        .font(.system(.body, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.valueColor(fraction))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            } else {
                VStack(spacing: 3) {
                    OrbitRing(progress: fraction, tint: palette.loadTint(fraction), lineWidth: 6)
                        .frame(width: 46, height: 46)
                        .overlay {
                            Text(verbatim: valueText)
                                .font(.system(.body, design: .rounded).weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(palette.text1)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .allowsTightening(true)
                                .padding(7)
                                .contentTransition(.numericText())
                                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        }
                    Text(item.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let caption = item.caption {
                        Text(verbatim: caption)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.label)
        .accessibilityValue(item.percent == nil ? "No reading" : "\(valueText) percent\(item.caption.map { ", \($0)" } ?? "")")
    }
}

// MARK: - Countdown

/// Windows' warning after Shut down or Restart, in place of the rings: a ring in `warning` emptying over the time
/// left, "0:24" in the middle, what happens, and Cancel (through the iPhone, else straight to the PC's
/// `POST /api/power/cancel`; see `OrbitWatchViewModel.cancelPowerCountdown`).
struct WatchCountdownHero: View {
    @ObservedObject var vm: OrbitWatchViewModel
    /// The longest time left seen, so the ring starts full (Windows warns for 30 seconds).
    @State private var total: Double = 30
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let countdown = vm.powerCountdown.visible(at: context.date) {
                let left = countdown.secondsLeft(at: context.date)
                let running = countdown.isRunning(at: context.date)
                VStack(spacing: 6) {
                    OrbitRing(progress: running ? Double(left) / max(total, 1) : 0, tint: palette.warning, lineWidth: 8)
                        .frame(width: 96, height: 96)
                        .overlay {
                            Text(verbatim: running ? countdown.clock(at: context.date) : "0:00")
                                .font(.system(.title2, design: .rounded).weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(palette.text1)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .padding(14)
                                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(countdown.spokenSummary(at: context.date))
                    Text(running ? untilText(countdown) : (countdown.isRestart ? "Restarting…" : "Shutting down…"))
                        .font(.footnote)
                        .foregroundStyle(palette.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if vm.statusMessage.hasPrefix("Couldn't cancel") {
                        Text(vm.statusMessage)
                            .font(.caption2)
                            .foregroundStyle(palette.danger)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if running {
                        Button {
                            Task { await vm.cancelPowerCountdown() }
                        } label: {
                            Text(vm.isCancellingPower ? "Cancelling…" : "Cancel")
                        }
                        .buttonStyle(WatchCapsuleButtonStyle(kind: .primary))
                        .disabled(vm.isCancellingPower)
                        .accessibilityLabel(countdown.cancelTitle)
                    } else {
                        Text(countdown.detail(at: context.date))
                            .font(.caption2)
                            .foregroundStyle(palette.text3)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .onAppear { total = max(30, Double(left)) }
                .onChange(of: countdown) { _, new in total = max(30, Double(new.secondsLeft())) }
            }
        }
    }

    private func untilText(_ countdown: OrbitPowerCountdown) -> String {
        countdown.isRestart ? "until \(vm.pcName) restarts" : "until \(vm.pcName) shuts down"
    }
}

// MARK: - Power list

/// Sleep · Restart · Shut down, each with a confirm step in the same sheet (no dialog stacked on top).
/// Offline, it offers only Wake PC.
struct WatchPowerSheet: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirming: Action?
    @State private var isSending = false

    enum Action: String, CaseIterable, Identifiable {
        case sleep, restart, shutdown
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sleep: "Sleep"
            case .restart: "Restart"
            case .shutdown: "Shut down"
            }
        }
        var symbol: String {
            switch self {
            case .sleep: "moon"
            case .restart: "arrow.clockwise"
            case .shutdown: "power"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    if let action = confirming {
                        confirmStep(action)
                    } else if !vm.isOnline {
                        Text("\(vm.pcName) is offline.")
                            .font(.footnote)
                            .foregroundStyle(palette.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            Task {
                                await vm.wakePC()
                                dismiss()
                            }
                        } label: {
                            Text(vm.isWaking ? "Waking…" : "Wake PC")
                        }
                        .buttonStyle(WatchCapsuleButtonStyle(kind: .primary))
                        .disabled(vm.isWaking)
                    } else {
                        ForEach(Action.allCases) { action in
                            WatchActionButton(title: action.title, symbol: action.symbol,
                                              destructive: action == .shutdown, enabled: vm.canControlPC) {
                                WKInterfaceDevice.current().play(.click)
                                withAnimation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion)) {
                                    confirming = action
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("Power")
        }
    }

    private func confirmStep(_ action: Action) -> some View {
        VStack(spacing: 8) {
            Image(systemName: action.symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(action == .shutdown ? palette.danger : palette.text1)
                .accessibilityHidden(true)
            Text("\(action.title) \(vm.pcName)?")
                .font(.headline)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(message(action))
                .font(.caption2)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                send(action)
            } label: {
                Text(isSending ? "Sending…" : action.title)
            }
            .buttonStyle(WatchCapsuleButtonStyle(kind: action == .sleep ? .primary : .destructive))
            .disabled(isSending)
            Button("Back") {
                withAnimation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion)) {
                    confirming = nil
                }
            }
            .buttonStyle(WatchCapsuleButtonStyle())
            .disabled(isSending)
        }
    }

    private func message(_ action: Action) -> String {
        switch action {
        case .sleep: "Open apps stay as they are. Wake it again from Orbit."
        case .restart, .shutdown: "Save your open work first. If Windows shows its warning, you can cancel it here."
        }
    }

    private func send(_ action: Action) {
        guard !isSending else { return }
        isSending = true
        Task {
            await vm.sendPowerAction(action.rawValue)
            isSending = false
            // The PC page shows Windows' countdown with Cancel, if there is one.
            dismiss()
        }
    }
}
