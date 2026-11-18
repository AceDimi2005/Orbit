import SwiftUI

// The Power sheet: the one place in the iPhone and iPad app where Sleep, Restart and Shut down start
// (Deck buttons, Siri and Shortcuts, widgets and the Watch keep their own confirmations). It holds the
// confirmation step in the same sheet, the "Later" automation (sleep or shut down when downloads finish),
// Wake PC while the PC is offline, and Windows' countdown with Cancel while one runs.
// Opened from the PC tab's quick row, the activity accessory and `orbit://shutdown|sleep|restart`
// (which open it on the confirmation step).

/// Sleep, Restart and Shut down as the agent names them (`POST /api/action/<rawValue>`).
enum PCPowerAction: String, CaseIterable, Identifiable {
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

    /// The confirmation step's question.
    func question(_ pcName: String) -> String {
        switch self {
        case .sleep: "Put \(pcName) to sleep?"
        case .restart: "Restart \(pcName)?"
        case .shutdown: "Shut down \(pcName)?"
        }
    }

    /// Sleep loses nothing; Restart and Shut down can lose unsaved work, so they confirm in red.
    var isDestructive: Bool { self != .sleep }

    /// `orbit://sleep`, `orbit://restart`, `orbit://shutdown`.
    init?(linkHost: String?) {
        guard let host = linkHost?.lowercased(), let action = PCPowerAction(rawValue: host) else { return nil }
        self = action
    }
}

/// Opens the Power sheet (`OrbitViewModel.powerSheet`), optionally straight on a confirmation step.
struct OrbitPowerSheetRequest: Identifiable, Equatable {
    let id = UUID()
    var confirm: PCPowerAction? = nil
    /// An `orbit://` link asked for it: any app or web page can open one, so the step says where it came from.
    var fromLink = false
}

struct PowerSheet: View {
    @ObservedObject var vm: OrbitViewModel
    let request: OrbitPowerSheetRequest
    @StateObject private var automation = OrbitPCAutomationModel()
    @State private var confirming: PCPowerAction?
    @State private var isSending = false
    @State private var sendError: String?
    /// The PC has Windows' 30-second warning (`powerCountdown` in its capabilities); nil while unknown.
    @State private var warnsFirst: Bool?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(vm: OrbitViewModel, request: OrbitPowerSheetRequest) {
        self.vm = vm
        self.request = request
        _confirming = State(initialValue: request.confirm)
    }

    private var pcName: String { vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName }
    private var isOnline: Bool { vm.metrics.isOnline }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let gutter = OrbitSpacing.gutter(forWidth: geometry.size.width)
                ScrollView {
                    Group {
                        if let confirming {
                            confirmStep(confirming)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        } else {
                            overview
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, gutter)
                    .padding(.top, OrbitSpacing.l)
                    .padding(.bottom, OrbitSpacing.xl)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                // The title row carries the close button, so no empty bar sits above "Power".
                .overlay(alignment: .topTrailing) {
                    closeButton
                        .padding(.trailing, gutter - 4)
                        .padding(.top, OrbitSpacing.s)
                }
            }
            .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: confirming)
            .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: vm.powerCountdown.countdown)
            .navigationTitle("Power")
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(OrbitSheetBackground())
        .task(id: vm.connectionID) { await keepFresh() }
        .onAppear { if confirming != nil { OrbitHaptics.warning() } }
        .orbitAppearance()
    }

    // MARK: Overview

    @ViewBuilder
    private var overview: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
            header
            if let countdown = vm.powerCountdown.visible() {
                PowerCountdownHero(vm: vm, countdown: countdown, pcName: pcName)
            } else if !isOnline {
                offlineState
            } else {
                actions
            }
            if isOnline || automation.rule != nil {
                later
            }
        }
    }

    /// A glass circle over the sheet's top-right corner (44 pt to tap).
    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.text1)
                .frame(width: 36, height: 36)
                .orbitGlass(in: Circle(), interactive: true)
                .frame(width: OrbitSpacing.minTapTarget, height: OrbitSpacing.minTapTarget)
                .contentShape(Circle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel("Close")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Power")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .accessibilityAddTraits(.isHeader)
            OrbitStatusPill(statusKind, text: "\(pcName) · \(statusWord)")
        }
        .padding(.trailing, OrbitSpacing.minTapTarget)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusKind: OrbitStatusKind {
        if vm.isWakingUp { return .waking }
        if vm.isDemoMode { return .demo }
        if isOnline, vm.metrics.sessionLocked == true { return .locked }
        return isOnline ? .online : .offline
    }

    private var statusWord: String {
        if vm.isWakingUp { return "Waking…" }
        if vm.isDemoMode { return "Demo" }
        if isOnline, vm.metrics.sessionLocked == true { return "Locked" }
        return isOnline ? "Online" : "Offline"
    }

    private var actions: some View {
        OrbitListGroup {
            ForEach(Array(PCPowerAction.allCases.enumerated()), id: \.element) { index, action in
                if index > 0 { OrbitListDivider(leadingInset: 64) }
                Button { startConfirming(action) } label: { actionRow(action) }
                    .buttonStyle(OrbitRowButtonStyle())
                    .accessibilityHint(consequence(action))
            }
        }
    }

    private func actionRow(_ action: PCPowerAction) -> some View {
        HStack(spacing: 12) {
            Image(systemName: action.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.text1)
                .frame(width: 36, height: 36)
                .background(palette.surface3, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .font(.orbitHeadline)
                    .foregroundStyle(action == .shutdown ? palette.danger : palette.text1)
                Text(consequence(action))
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.glyph)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, OrbitSpacing.m)
        .padding(.vertical, OrbitSpacing.s)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The line under each action: what happens next, in plain words.
    private func consequence(_ action: PCPowerAction) -> String {
        switch action {
        case .sleep:
            return canWake ? "Wake it again from Orbit." : "Wake-on-LAN isn't set up yet, so wake it at the PC."
        case .restart, .shutdown:
            return warnsFirst == true ? "Windows warns for 30 seconds first. You can cancel." : "Save your open work first."
        }
    }

    private var canWake: Bool { vm.isDemoMode || !vm.pcMAC.isEmpty }

    private var later: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("Later", topPadding: 0)
            OrbitListGroup {
                NavigationLink {
                    PowerLaterView(vm: vm, model: automation)
                } label: {
                    OrbitListRow("Sleep or shut down later", systemImage: "timer", value: laterValue)
                }
                .buttonStyle(OrbitRowButtonStyle())
            }
        }
    }

    private var laterValue: String? {
        if let rule = automation.rule {
            if rule.state == "countdown" { return "Counting down" }
            return rule.trigger == "task" ? "When an app finishes" : "When downloads finish"
        }
        return automation.features.isKnown || vm.isDemoMode ? "Off" : nil
    }

    // MARK: Offline

    private var offlineState: some View {
        VStack(spacing: 0) {
            Image(systemName: "power")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(palette.text3)
                .frame(width: 88, height: 88)
                .overlay(Circle().stroke(palette.track, lineWidth: 8).padding(4))
                .accessibilityHidden(true)
            Text(vm.isConfigured || vm.isDemoMode ? "\(pcName) is offline" : "No PC paired yet")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, OrbitSpacing.m)
            Text(wakeStatus)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, OrbitSpacing.xs)
            Button {
                Task { await vm.wakePC() }
            } label: {
                HStack(spacing: 8) {
                    if vm.isWakingUp { ProgressView().tint(palette.onPrimary) } else { Image(systemName: "power") }
                    Text(vm.isWakingUp ? "Waking…" : "Wake PC")
                }
            }
            .buttonStyle(OrbitPrimaryButtonStyle())
            .disabled(vm.isWakingUp || (!vm.isDemoMode && (!vm.isConfigured || vm.pcMAC.isEmpty)))
            .padding(.top, OrbitSpacing.xl)
            if !vm.isDemoMode {
                Button("Wake-on-LAN settings") { openSettings() }
                    .buttonStyle(OrbitTextButtonStyle())
                    .padding(.top, OrbitSpacing.xxs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, OrbitSpacing.xs)
    }

    private var wakeStatus: String {
        if vm.isDemoMode { return "Demo · the sample PC wakes right away." }
        guard vm.isConfigured else { return "Pair your PC first, then Orbit can wake it over your network." }
        if vm.pcMAC.isEmpty { return "No MAC address saved yet. Connect once while the PC is on, and Orbit saves it for waking." }
        return "MAC address saved. Orbit wakes it over your network."
    }

    private func openSettings() {
        dismiss()
        // Straight to this PC's page in Settings › PCs, where its Wake-on-LAN details are.
        if vm.isConfigured, !vm.selectedPCID.isEmpty { OrbitSettingsRouter.shared.pending = .pc(vm.selectedPCID) }
        // One sheet at a time: Settings opens once this one has gone.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            vm.isShowingIPConfigSheet = true
        }
    }

    // MARK: Confirmation step

    private func confirmStep(_ action: PCPowerAction) -> some View {
        let canSend = isOnline
        return VStack(spacing: 0) {
            Image(systemName: action.symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(action == .shutdown ? palette.danger : palette.text1)
                .frame(width: 56, height: 56)
                .background(palette.surface2, in: Circle())
                .accessibilityHidden(true)
            Text(action.question(pcName))
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, OrbitSpacing.m)
                .accessibilityAddTraits(.isHeader)
            Text(confirmMessage(action))
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, OrbitSpacing.xs)
            if request.fromLink && action == request.confirm {
                Text("A link asked Orbit to do this.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, OrbitSpacing.xs)
            }
            if !canSend {
                Text("\(pcName) is offline right now.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .padding(.top, OrbitSpacing.xs)
            }
            if let sendError {
                Text(sendError)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, OrbitSpacing.xs)
            }
            VStack(spacing: OrbitSpacing.s) {
                Group {
                    if action.isDestructive {
                        Button { send(action) } label: { confirmLabel(action) }
                            .buttonStyle(OrbitDestructiveButtonStyle())
                    } else {
                        Button { send(action) } label: { confirmLabel(action) }
                            .buttonStyle(OrbitPrimaryButtonStyle())
                    }
                }
                .disabled(isSending || !canSend)
                Button("Back") {
                    sendError = nil
                    confirming = nil
                }
                .buttonStyle(OrbitSecondaryButtonStyle(fullWidth: true))
                .disabled(isSending)
            }
            .padding(.top, OrbitSpacing.xl)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, OrbitSpacing.l)
    }

    private func confirmLabel(_ action: PCPowerAction) -> some View {
        HStack(spacing: 8) {
            if isSending { ProgressView().tint(action.isDestructive ? .white : palette.onPrimary) }
            Text(action.title)
        }
    }

    private func confirmMessage(_ action: PCPowerAction) -> String {
        switch action {
        case .sleep:
            return canWake ? "Open apps stay as they are. Wake it again from Orbit." :
                "Open apps stay as they are. Wake-on-LAN isn't set up, so you'll need to wake it at the PC."
        case .restart, .shutdown:
            return warnsFirst == true ? "Save your open work. Windows shows a warning you can cancel." :
                "Save your open work first. Unsaved changes in open apps may be lost."
        }
    }

    private func startConfirming(_ action: PCPowerAction) {
        sendError = nil
        OrbitHaptics.warning()
        confirming = action
    }

    private func send(_ action: PCPowerAction) {
        guard !isSending else { return }
        isSending = true
        sendError = nil
        Task {
            let sent = await vm.sendPowerAction(action.rawValue)
            isSending = false
            guard sent else {
                sendError = vm.statusLog
                OrbitHaptics.error()
                return
            }
            OrbitHaptics.success()
            // Windows counts down: stay and show the countdown with Cancel. Otherwise the PC is on its way.
            if action != .sleep, vm.powerCountdown.visible() != nil {
                confirming = nil
            } else {
                dismiss()
            }
        }
    }

    // MARK: Data

    /// What the PC can do (the 30-second warning, "Later"), then the automation rule every few seconds.
    private func keepFresh() async {
        automation.configure(vm)
        if vm.isDemoMode {
            warnsFirst = true
        } else if let link = OrbitPCLink.current(vm) {
            if let features = try? await OrbitFeatureStore.shared.features(for: link, maxAge: 300) {
                warnsFirst = features.has("powerCountdown")
            }
        }
        await automation.loadFeatures()
        while !Task.isCancelled {
            if scenePhase == .active { await automation.refreshLive() }
            do { try await Task.sleep(for: .seconds(3)) } catch { break }
        }
    }
}

// MARK: - Countdown hero

/// Windows' countdown at the top of the Power sheet: a ring in `warning` emptying over the time left, the
/// clock in the middle, and the one primary action, Cancel.
struct PowerCountdownHero: View {
    @ObservedObject var vm: OrbitViewModel
    let countdown: OrbitPowerCountdown
    let pcName: String
    /// The longest time left seen, so the ring starts full (Windows warns for 30 seconds).
    @State private var total: Double = 30
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = countdown.secondsLeft(at: context.date)
            let running = countdown.isRunning(at: context.date)
            VStack(spacing: 0) {
                OrbitRing(progress: running ? Double(left) / max(total, 1) : 0, tint: palette.warning, lineWidth: 10)
                    .frame(width: 120, height: 120)
                    .overlay {
                        Text(verbatim: running ? countdown.clock(at: context.date) : "0:00")
                            .orbitNumberFont(.hero)
                            .foregroundStyle(palette.text1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(16)
                            .contentTransition(.numericText(countsDown: true))
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(countdown.spokenSummary(at: context.date))
                Text(running ? untilText : (countdown.isRestart ? "Restarting…" : "Shutting down…"))
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, OrbitSpacing.s)
                if let error = vm.powerCancelError {
                    Text(error)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.danger)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, OrbitSpacing.xs)
                }
                if running {
                    Button {
                        Task {
                            if await vm.cancelPowerCountdown() {
                                OrbitHaptics.success()
                                OrbitActivityCenter.shared.notePowerCancelled(countdown.cancelledMessage)
                            } else {
                                OrbitHaptics.error()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if vm.isCancellingPower { ProgressView().tint(palette.onPrimary) }
                            Text(countdown.isRestart ? "Cancel restart" : "Cancel shutdown")
                        }
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    .disabled(vm.isCancellingPower)
                    .padding(.top, OrbitSpacing.l)
                } else {
                    Text(countdown.detail(at: context.date))
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text3)
                        .multilineTextAlignment(.center)
                        .padding(.top, OrbitSpacing.xs)
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear { total = max(30, Double(left)) }
            .onChange(of: countdown) { _, new in total = max(30, Double(new.secondsLeft())) }
        }
    }

    private var untilText: String {
        countdown.isRestart ? "until \(pcName) restarts" : "until \(pcName) shuts down"
    }
}

// MARK: - Sheet background

/// Native Liquid Glass at the medium detent on iOS 26; the flat canvas before it.
struct OrbitSheetBackground: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
        } else {
            content.presentationBackground(palette.bg0)
        }
    }
}
