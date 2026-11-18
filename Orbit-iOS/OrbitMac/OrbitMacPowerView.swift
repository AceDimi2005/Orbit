import SwiftUI

// Power on the Mac (§3.11, §6.2): the one place where Sleep, Restart and Shut down start in the main window is the
// toolbar's Power button, which opens this panel in a popover. The menu bar extra shows the same panel inline.
// It holds the confirmation step in place (no second dialog), "Later" (sleep or shut down when downloads finish),
// Wake PC while the PC is offline, and Windows' countdown with Cancel while one runs. The PC menu's Sleep…,
// Restart… and Shut Down… commands and `orbit://sleep|restart|shutdown` open it on the confirmation step.

/// Sleep, Restart and Shut down as the agent names them (`POST /api/action/<rawValue>`).
enum MacPowerConfirmation: String, CaseIterable, Identifiable {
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

    func question(_ pcName: String) -> String {
        switch self {
        case .sleep: "Put \(pcName) to sleep?"
        case .restart: "Restart \(pcName)?"
        case .shutdown: "Shut down \(pcName)?"
        }
    }

    /// Restart and Shut down can lose unsaved work, so they confirm in red.
    var isDestructive: Bool { self != .sleep }
}

/// Opens the Power popover, optionally straight on a confirmation step (`OrbitMacViewModel.showPower`).
struct MacPowerRequest: Equatable, Identifiable {
    let id = UUID()
    var confirm: MacPowerConfirmation?
    /// An `orbit://` link asked for it: the step says where it came from.
    var fromLink = false
}

extension OrbitMacViewModel {
    /// The toolbar's Power popover, on the confirmation step of `confirm` when given.
    func showPower(confirm: MacPowerConfirmation? = nil, fromLink: Bool = false) {
        powerRequest = MacPowerRequest(confirm: confirm, fromLink: fromLink)
    }
}

// MARK: - "Later" (sleep or shut down when downloads finish)

/// `GET /api/power/after`: `{"rule": null | {...}}`.
struct MacPowerRule: Decodable, Equatable {
    var trigger: String
    var taskID: String?
    var action: String
    var delaySeconds: Int?
    var state: String
    var countdownEndsAt: String?
}

private struct MacPowerAfter: Decodable { var rule: MacPowerRule? }
private struct MacPowerAfterBody: Encodable { var trigger = "downloads"; var action: String; var delaySeconds = 60 }
/// Any JSON object (the replies only matter for their status code).
private struct MacAnyReply: Decodable {}

/// What the selected PC can do (the 30-second warning, "Later") and the automation rule that is set up now.
@MainActor
final class MacPowerModel: ObservableObject {
    @Published private(set) var features: Set<String>?
    @Published private(set) var rule: MacPowerRule?
    @Published private(set) var isWorking = false
    @Published var error: String?
    private var key = ""
    private var isDemo = false

    var warnsFirst: Bool? { isDemo ? true : features.map { $0.contains("powerCountdown") } }
    var hasLater: Bool { isDemo || features?.contains("powerAfter") == true }

    /// Starts over for another PC (or demo mode).
    func configure(_ vm: OrbitMacViewModel) {
        let newKey = "\(vm.isDemoMode)|\(vm.selectedPCID)"
        guard newKey != key else { return }
        key = newKey
        isDemo = vm.isDemoMode
        features = nil
        rule = nil
        error = nil
    }

    func refresh(_ vm: OrbitMacViewModel) async {
        configure(vm)
        guard !isDemo, vm.metrics.isOnline, let client = try? vm.client() else { return }
        let current = key
        if features == nil {
            let found = try? await OrbitGameLibraryAPI.features(client)
            guard current == key else { return }
            features = found ?? []
        }
        guard features?.contains("powerAfter") == true else { return }
        if let reply: MacPowerAfter = try? await client.get("/api/power/after"), current == key {
            rule = reply.rule
        }
    }

    func schedule(_ action: MacPowerConfirmation, vm: OrbitMacViewModel) async {
        if isDemo {
            rule = MacPowerRule(trigger: "downloads", taskID: nil, action: action.rawValue, delaySeconds: 60, state: "waiting")
            return
        }
        guard !isWorking, let client = try? vm.client() else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let _: MacAnyReply = try await client.send("/api/power/after", method: "PUT", body: MacPowerAfterBody(action: action.rawValue))
            error = nil
            await refresh(vm)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func cancelRule(vm: OrbitMacViewModel) async {
        if isDemo { rule = nil; return }
        guard !isWorking, let client = try? vm.client() else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await client.data("/api/power/after", method: "DELETE")
            rule = nil
            error = nil
        } catch let failure as OrbitError where failure.statusCode == 404 {
            rule = nil
            error = nil
        } catch {
            self.error = "Couldn't cancel. \(error.localizedDescription)"
        }
    }

    static func describe(_ rule: MacPowerRule) -> String {
        let verb = rule.action == "shutdown" ? "Shuts down" : "Sleeps"
        if rule.state == "countdown" { return "\(verb) in a minute" }
        return rule.trigger == "task" ? "\(verb) when an app finishes" : "\(verb) when downloads finish"
    }
}

// MARK: - Panel

/// The Power sheet's content for the Mac: header, the three actions as rows, the confirmation step in place,
/// "Later", Wake PC while offline, and the countdown hero with Cancel.
struct MacPowerPanel: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    /// Opens on this confirmation step.
    var initialStep: MacPowerConfirmation? = nil
    var fromLink = false
    /// The menu bar extra shows it without the "Power" title.
    var showsTitle = true
    var onClose: (() -> Void)? = nil
    @StateObject private var model = MacPowerModel()
    @State private var step: Step = .overview
    @State private var isSending = false
    @State private var sendError: String?
    @State private var started = false
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Equatable {
        case overview
        case confirm(MacPowerConfirmation)
        case later
    }

    private var pcName: String { vm.selectedPCName }
    private var isOnline: Bool { vm.metrics.isOnline }
    private var canWake: Bool { vm.isDemoMode || !(vm.currentPC?.macAddress.isEmpty ?? true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch step {
            case .overview: overview
            case .confirm(let action): confirmStep(action)
            case .later: laterStep
            }
        }
        .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: step)
        .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: vm.powerCountdown.countdown)
        .onAppear {
            guard !started else { return }
            started = true
            if let initialStep { step = .confirm(initialStep) }
        }
        .task(id: "\(vm.selectedPCID)|\(vm.isDemoMode)|\(vm.metrics.isOnline)") {
            while !Task.isCancelled {
                await model.refresh(vm)
                do { try await Task.sleep(for: .seconds(4)) } catch { break }
            }
        }
    }

    // MARK: Overview

    @ViewBuilder
    private var overview: some View {
        if showsTitle { header }
        if let countdown = vm.powerCountdown.visible() {
            MacPowerCountdownHero(countdown: countdown, pcName: pcName)
        } else if !isOnline {
            offlineState
        } else {
            actions
        }
        if (isOnline && model.hasLater) || model.rule != nil {
            laterRow
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Power")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .accessibilityAddTraits(.isHeader)
            OrbitStatusPill(statusKind, text: "\(pcName) · \(statusWord)")
        }
    }

    private var statusKind: OrbitStatusKind {
        if vm.isWaking { return .waking }
        if vm.isDemoMode { return .demo }
        if isOnline, vm.metrics.sessionLocked == true { return .locked }
        return isOnline ? .online : .offline
    }

    private var statusWord: String {
        if vm.isWaking { return "Waking…" }
        if vm.isDemoMode { return "Demo" }
        if isOnline, vm.metrics.sessionLocked == true { return "Locked" }
        return isOnline ? "Online" : "Offline"
    }

    private var actions: some View {
        OrbitListGroup {
            ForEach(Array(MacPowerConfirmation.allCases.enumerated()), id: \.element) { index, action in
                if index > 0 { OrbitListDivider(leadingInset: 64) }
                Button { startConfirming(action) } label: { actionRow(action) }
                    .buttonStyle(OrbitRowButtonStyle())
                    .accessibilityHint(consequence(action))
            }
        }
    }

    private func actionRow(_ action: MacPowerConfirmation) -> some View {
        HStack(spacing: 12) {
            Image(systemName: action.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.text1)
                .frame(width: 34, height: 34)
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
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.glyph)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func consequence(_ action: MacPowerConfirmation) -> String {
        switch action {
        case .sleep:
            return canWake ? "Wake it again from Orbit." : "Wake-on-LAN isn't set up yet, so wake it at the PC."
        case .restart, .shutdown:
            return model.warnsFirst == true ? "Windows warns for 30 seconds first. You can cancel." : "Save your open work first."
        }
    }

    private var laterRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Later")
                .font(.orbitSection)
                .foregroundStyle(palette.text1)
            OrbitListGroup {
                Button { step = .later } label: {
                    OrbitListRow("Sleep or shut down later", systemImage: "timer",
                                 value: model.rule.map(MacPowerModel.describe) ?? "Off")
                }
                .buttonStyle(OrbitRowButtonStyle())
            }
        }
    }

    // MARK: Offline

    private var offlineState: some View {
        VStack(spacing: 0) {
            Image(systemName: "power")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(palette.text3)
                .frame(width: 80, height: 80)
                .overlay(Circle().stroke(palette.track, lineWidth: 8).padding(4))
                .accessibilityHidden(true)
            Text(vm.isConfigured ? "\(pcName) is offline" : "No PC paired yet")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            Text(wakeStatus)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
                .padding(.top, 6)
            Button {
                Task { await vm.wakePC() }
            } label: {
                HStack(spacing: 8) {
                    if vm.isWaking { ProgressView().controlSize(.small) } else { Image(systemName: "power") }
                    Text(vm.isWaking ? "Waking…" : "Wake PC")
                }
            }
            .buttonStyle(OrbitPrimaryButtonStyle(size: .compact))
            .disabled(vm.isWaking || !canWake)
            .padding(.top, 20)
            if !vm.isDemoMode, vm.currentPC != nil {
                Button("Wake-on-LAN settings") {
                    onClose?()
                    vm.showSettings(.pcs)
                }
                .buttonStyle(OrbitTextButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var wakeStatus: String {
        if vm.isDemoMode { return "Demo · the sample PC wakes right away." }
        guard let pc = vm.currentPC else { return "Pair your PC first, then Orbit can wake it over your network." }
        if pc.macAddress.isEmpty { return "No MAC address saved yet. Connect once while the PC is on, and Orbit saves it for waking." }
        return "MAC address saved. Orbit wakes it over your network."
    }

    // MARK: Confirmation step

    private func confirmStep(_ action: MacPowerConfirmation) -> some View {
        VStack(spacing: 0) {
            Image(systemName: action.symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(action == .shutdown ? palette.danger : palette.text1)
                .frame(width: 56, height: 56)
                .background(palette.surface2, in: Circle())
                .accessibilityHidden(true)
            Text(action.question(pcName))
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .accessibilityAddTraits(.isHeader)
            Text(confirmMessage(action))
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, 6)
            if fromLink && action == initialStep {
                Text("A link asked Orbit to do this.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .padding(.top, 6)
            }
            if !isOnline && !vm.isDemoMode {
                Text("\(pcName) is offline right now.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .padding(.top, 6)
            }
            if let sendError {
                Text(sendError)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            VStack(spacing: 10) {
                Group {
                    if action.isDestructive {
                        Button { send(action) } label: { confirmLabel(action) }
                            .buttonStyle(OrbitDestructiveButtonStyle(size: .compact))
                    } else {
                        Button { send(action) } label: { confirmLabel(action) }
                            .buttonStyle(OrbitPrimaryButtonStyle(size: .compact))
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isSending || (!isOnline && !vm.isDemoMode))
                Button("Back") {
                    sendError = nil
                    step = .overview
                }
                .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, fullWidth: true))
                .keyboardShortcut(.cancelAction)
                .disabled(isSending)
            }
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity)
    }

    private func confirmLabel(_ action: MacPowerConfirmation) -> some View {
        HStack(spacing: 8) {
            if isSending { ProgressView().controlSize(.small) }
            Text(action.title)
        }
    }

    private func confirmMessage(_ action: MacPowerConfirmation) -> String {
        switch action {
        case .sleep:
            return canWake ? "Open apps stay as they are. Wake it again from Orbit." :
                "Open apps stay as they are. Wake-on-LAN isn't set up, so you'll need to wake it at the PC."
        case .restart, .shutdown:
            return model.warnsFirst == true ? "Save your open work. Windows shows a warning you can cancel." :
                "Save your open work first. Unsaved changes in open apps may be lost."
        }
    }

    private func startConfirming(_ action: MacPowerConfirmation) {
        sendError = nil
        step = .confirm(action)
    }

    private func send(_ action: MacPowerConfirmation) {
        guard !isSending else { return }
        isSending = true
        sendError = nil
        Task {
            let sent = await vm.sendAction(action.rawValue)
            isSending = false
            guard sent else {
                sendError = vm.statusBanner
                return
            }
            // Windows counts down: stay and show the countdown with Cancel. Otherwise the PC is on its way.
            if action != .sleep, vm.powerCountdown.visible() != nil {
                step = .overview
            } else {
                step = .overview
                onClose?()
            }
        }
    }

    // MARK: Later

    private var laterStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { step = .overview } label: { Label("Power", systemImage: "chevron.left") }
                .buttonStyle(OrbitTextButtonStyle())
            Text("Sleep or shut down later")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            if !model.hasLater && !vm.isDemoMode {
                Text("Update Orbit PC Companion on \(pcName) to sleep or shut it down when its downloads finish.")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let rule = model.rule {
                OrbitListGroup {
                    OrbitListRow(MacPowerModel.describe(rule), systemImage: rule.action == "shutdown" ? "power" : "moon.zzz",
                                 subtitle: rule.state == "countdown" ? "The last download finished." : "Waiting for downloads on \(pcName).",
                                 showsChevron: false)
                }
                Button("Cancel", role: .destructive) { Task { await model.cancelRule(vm: vm) } }
                    .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, labelColor: palette.danger))
                    .disabled(model.isWorking)
            } else {
                OrbitListGroup {
                    ForEach([MacPowerConfirmation.sleep, .shutdown]) { action in
                        if action == .shutdown { OrbitListDivider() }
                        Button { Task { await model.schedule(action, vm: vm) } } label: {
                            OrbitListRow(action == .sleep ? "Sleep when downloads finish" : "Shut down when downloads finish",
                                         systemImage: action == .sleep ? "moon.zzz" : "power",
                                         showsChevron: false,
                                         titleColor: action == .shutdown ? palette.danger : nil)
                        }
                        .buttonStyle(OrbitRowButtonStyle())
                        .disabled(model.isWorking || (!isOnline && !vm.isDemoMode))
                    }
                }
                Text("Orbit waits for Steam, Epic Games and GOG downloads on \(pcName) to finish, then waits one more minute. You can cancel here or from the notification.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.error {
                Text(error)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Countdown hero

/// Windows' countdown in the Power panel: a ring in `warning` emptying over the time left, the clock in the middle,
/// and the one primary action, Cancel.
struct MacPowerCountdownHero: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    let countdown: OrbitPowerCountdown
    let pcName: String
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
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(countdown.spokenSummary(at: context.date))
                Text(running ? (countdown.isRestart ? "until \(pcName) restarts" : "until \(pcName) shuts down")
                     : (countdown.isRestart ? "Restarting…" : "Shutting down…"))
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                if let error = vm.powerCancelError {
                    Text(error)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.danger)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
                if running {
                    Button {
                        Task { await vm.cancelPowerCountdown() }
                    } label: {
                        HStack(spacing: 8) {
                            if vm.isCancellingPower { ProgressView().controlSize(.small) }
                            Text(countdown.isRestart ? "Cancel restart" : "Cancel shutdown")
                        }
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle(size: .compact))
                    .disabled(vm.isCancellingPower)
                    .padding(.top, 18)
                } else {
                    Text(countdown.detail(at: context.date))
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text3)
                        .multilineTextAlignment(.center)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear { total = max(30, Double(left)) }
            .onChange(of: countdown) { _, new in total = max(30, Double(new.secondsLeft())) }
        }
    }
}

// MARK: - Countdown banner

/// Windows' 30-second warning after Shut Down or Restart, at the top of the detail view and in the menu bar extra:
/// a small ring in `warning`, "Shutting down in 0:24" and a compact Cancel. Clicking the text opens the Power popover.
struct MacPowerCountdownBanner: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    var compact = false
    @State private var total: Double = 30
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let countdown = vm.powerCountdown.visible(at: context.date) {
                let running = countdown.isRunning(at: context.date)
                let left = countdown.secondsLeft(at: context.date)
                HStack(alignment: .center, spacing: 12) {
                    OrbitRing(progress: running ? Double(left) / max(total, 1) : 0, tint: palette.warning, lineWidth: 3)
                        .frame(width: 24, height: 24)
                    Button {
                        if !compact { vm.showPower() }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(countdown.summary(at: context.date))
                                .font(.orbitSubheadStrong.monospacedDigit())
                                .foregroundStyle(palette.text1)
                                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                            Text(vm.powerCancelError ?? countdown.detail(at: context.date))
                                .font(.orbitFootnote)
                                .foregroundStyle(vm.powerCancelError == nil ? palette.text2 : palette.danger)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(countdown.spokenSummary(at: context.date))
                    if running {
                        Button {
                            Task { await vm.cancelPowerCountdown() }
                        } label: {
                            if vm.isCancellingPower { ProgressView().controlSize(.small) } else { Text("Cancel") }
                        }
                        .buttonStyle(OrbitPrimaryButtonStyle(size: .mini, fullWidth: false))
                        .disabled(vm.isCancellingPower)
                        .help(countdown.cancelTitle)
                        .accessibilityLabel(countdown.cancelTitle)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface1, in: RoundedRectangle(cornerRadius: compact ? 14 : 18, style: .continuous))
                .onAppear { total = max(30, Double(left)) }
                .onChange(of: countdown) { _, new in total = max(30, Double(new.secondsLeft())) }
            }
        }
    }
}
