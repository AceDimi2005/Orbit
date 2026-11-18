import MoonlightCore
import SwiftUI
import UIKit

// Second Screen on Apple TV (DESIGN F9, Orbit Pro, Labs): Play › Second Screen. The PC gets a virtual display at
// the TV's output size (1080p or 4K) next to its monitor, and Orbit streams it here; the Siri Remote moves the PC's
// pointer. Ending the stream (Menu) turns the virtual display off again. The session, the PC calls and every check
// are shared with iPhone, iPad and Mac (`OrbitSecondScreenSession`, Shared/OrbitStreamDisplay*.swift); only the views
// are the TV's. Apple TV always streams 16:9, so it has no Fill Screen setup.

extension OrbitTVViewModel {
    /// The selected PC, for Second Screen. Demo mode is a PC of its own ("demo"), so the sample state never mixes with
    /// what the paired PC reported.
    var streamDisplayContext: OrbitStreamDisplayContext {
        let pc = currentPC
        let name = isDemoMode ? metrics.hostname : (pc?.name ?? metrics.hostname)
        return OrbitStreamDisplayContext(pcID: isDemoMode ? "demo" : (pc?.id ?? ""), pcName: name.isEmpty ? "your PC" : name,
                                         isDemo: isDemoMode, isOnline: metrics.isOnline, hasPC: isDemoMode || pc != nil,
                                         canStartSunshine: sunshineInfo?.canStart ?? false, makeClient: { try self.client() })
    }
}

// MARK: - Play tab entry

/// The Play tab's Second Screen card (in "Desktop & Sunshine apps"). It also warns while the PC still has the second
/// screen on although this Apple TV does not stream it (left on by a stream that ended without turning it off, or by
/// another device): every stream from it then shows the extra display. Turn Off is on the page and is never Pro-gated.
struct TVSecondScreenCard: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    /// The shared Sunshine host (kept for the left-on check's context).
    let host: MoonlightHostCoordinator
    var onOpen: () -> Void
    @ObservedObject private var session = OrbitSecondScreenSession.shared
    @Environment(\.orbitPalette) private var palette

    private var context: OrbitStreamDisplayContext { vm.streamDisplayContext }
    private var pcID: String { context.pcID }
    private var leftOn: Bool { session.isLeftOn(pcID) && (context.isOnline || context.isDemo) }
    private var stoppingHere: Bool {
        if case .stopping = session.phase, session.sessionPCID == pcID { return true }
        return false
    }

    private var status: String {
        if stoppingHere { return "Turning off…" }
        if leftOn { return "Still on · open to turn it off" }
        if session.isStreaming { return "On" }
        if session.isBusy { return "Working…" }
        if session.isActiveOnPC(pcID) { return "On" }
        return "This Apple TV as an extra display"
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 56, weight: .regular))
                        .foregroundStyle(palette.text2)
                    Spacer()
                    TVBadge("Labs")
                }
                Spacer(minLength: 0)
                Text("Second Screen")
                    .font(.headline)
                    .foregroundStyle(palette.text1)
                HStack(spacing: 10) {
                    if leftOn || session.isStreaming || session.isActiveOnPC(pcID) {
                        Circle().fill(leftOn ? palette.warning : palette.positive).frame(width: 12, height: 12)
                    }
                    Text(status)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .font(.callout)
                .foregroundStyle(leftOn ? palette.warning : palette.text2)
            }
            .padding(28)
            .frame(width: TVLayout.wide.width, height: TVLayout.wide.height, alignment: .topLeading)
            .background(palette.surface2)
        }
        .buttonStyle(.card)
        .accessibilityLabel("Second Screen, Labs")
        .accessibilityValue(status)
        .accessibilityHint("Use this Apple TV as a second screen for \(context.pcName) (Orbit Pro)")
        .task(id: context.identity) { await session.checkIfLeftOn(context: context) }
    }
}

// MARK: - The page

/// Requirements, side, Start / Turn Off. Presented full screen from the shell: when the stream begins it closes
/// (`onStreamBegan`) and the tab presents the stream once the page has gone.
struct TVSecondScreenSheet: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @ObservedObject var host: MoonlightHostCoordinator
    /// Closes the page and pairs Orbit with Sunshine.
    var onPair: () -> Void
    /// The second screen's stream was requested: close the page so the stream can show.
    var onStreamBegan: () -> Void
    var onClose: () -> Void
    @ObservedObject private var session = OrbitSecondScreenSession.shared
    @ObservedObject private var store = OrbitProStore.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @AppStorage(OrbitSecondScreenPosition.storageKey) private var positionRaw = OrbitSecondScreenPosition.right.rawValue
    @AppStorage(OrbitSecondScreenScaleTip.dismissedKey) private var scaleTipDismissed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var focusSpace
    @State private var confirmStop = false
    @State private var confirmRevert = false
    @State private var showsPaywall = false
    @State private var savingLogin = false
    @State private var loginMessage: String?
    @State private var loginFailed = false
    @State private var quittingApp = false
    @FocusState fileprivate var readingHowItWorks: Bool
    @Environment(\.orbitPalette) private var palette

    private var context: OrbitStreamDisplayContext { vm.streamDisplayContext }
    private var pcName: String { context.pcName }
    private var position: OrbitSecondScreenPosition { OrbitSecondScreenPosition(rawValue: positionRaw) ?? .right }
    private var settingsForScreen: MoonlightStreamSettings { OrbitSecondScreenSession.streamSettings(from: streamSettings.settings) }
    /// The TV's output mode (Apple TV always streams 16:9, so this is 1920 × 1080 or 3840 × 2160).
    private var target: MoonlightStreamTarget { MoonlightStreamTarget.make(settings: settingsForScreen, hostSupportsHEVC: host.hostSupportsHEVC) }
    private var refreshRate: Int { OrbitSecondScreenSession.refreshRate(for: settingsForScreen) }
    /// The PC's state, when it belongs to the selected PC.
    private var status: OrbitStreamDisplayStatus? { session.statusPCID == context.pcID ? session.status : nil }
    private var isActiveOnPC: Bool { status?.secondScreen.active == true }
    /// The running session (if any) belongs to this PC.
    private var sessionIsHere: Bool { session.sessionPCID == nil || session.sessionPCID == context.pcID }

    var body: some View {
        ZStack {
            palette.bg0.ignoresSafeArea()
            if store.isProUnlocked {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        header
                        availabilityNotice
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 22) {
                                actionCard
                                messages
                                if showsSetup { positionCard }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .focusSection()
                            VStack(alignment: .leading, spacing: 22) {
                                if showsSetup { requirementsCard }
                                howItWorksCard
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .focusSection()
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.top, 30)
                    .padding(.bottom, 50)
                }
                .focusScope(focusSpace)
            } else {
                lockedPage
            }
        }
        .task(id: context.identity) {
            await reload(force: false)
            // Stay current while the page is open (another device starting or ending a stream, say).
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { break }
                if store.isProUnlocked, !session.isBusy, !session.isStreaming, vm.metrics.isOnline, !vm.isDemoMode {
                    await session.refresh(context: context, quiet: true)
                }
            }
        }
        #if DEBUG
        .task { await TVSecondScreenSelfTest.run(sheet: self) }
        #endif
        .fullScreenCover(isPresented: $showsPaywall) {
            OrbitProUnlockView(accent: palette.accent, reason: "Using this Apple TV as an extra display for your PC is part of Orbit Pro.") { showsPaywall = false }
        }
        .confirmationDialog("Turn off the second screen?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Turn Off", role: .destructive) { session.stop(context: context, host: host) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Orbit ends the stream, turns the virtual display on \(pcName) off and puts Sunshine's display settings back.")
        }
        .confirmationDialog("Undo Orbit's changes on \(pcName)?", isPresented: $confirmRevert, titleVisibility: .visible) {
            Button("Undo Changes", role: .destructive) { session.revert(context: context) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Fill Screen and the second screen turn off, and Sunshine's display settings go back to how they were before Orbit changed them. Sunshine restarts once.")
        }
    }

    /// Orbit changed Sunshine's settings on this PC (the PC kept the previous ones) and nothing streams here.
    private var canUndo: Bool {
        status?.savedConfig.available == true && sessionIsHere && !session.isStreaming
    }

    private var showsSetup: Bool {
        switch session.availability {
        case .available, .demo: return true
        default: return false
        }
    }

    // MARK: Header

    private var statusText: (text: String, tint: Color) {
        if !sessionIsHere { return ("Running for \(session.sessionPCName)", palette.warning) }
        switch session.phase {
        case .preparing, .waitingForSunshine: return ("Starting…", palette.accentText)
        case .stopping: return ("Turning off…", palette.warning)
        case .streaming: return ("Streaming", palette.accentText)
        case .idle: break
        }
        if vm.isDemoMode { return ("Demo", palette.warning) }
        if !context.hasPC { return ("No PC", palette.text3) }
        if !vm.metrics.isOnline { return ("PC offline", palette.warning) }
        return isActiveOnPC ? ("On", palette.accentText) : ("Off", palette.text3)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text("Second Screen")
                        .font(.title2.bold())
                        .foregroundStyle(palette.text1)
                    TVBadge("Labs")
                    TVStatusLabel(text: statusText.text, tint: statusText.tint)
                }
                Text("This Apple TV as an extra display for \(pcName). Windows sees a new monitor next to its own and Orbit streams it here.")
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 20)
            if session.isRefreshing { ProgressView() }
            Button { Task { await reload(force: true) } } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                .buttonStyle(.bordered)
                .disabled(session.isRefreshing)
            Button(action: onClose) { Label("Done", systemImage: "checkmark") }
                .buttonStyle(.bordered)
        }
        .focusSection()
    }

    // MARK: Messages

    @ViewBuilder
    private var messages: some View {
        if let problem = session.problem, sessionIsHere {
            messageCard(problem.title, problem.message, icon: "exclamationmark.triangle.fill", tint: palette.warning)
        }
        if let notice = session.notice, sessionIsHere {
            messageCard(notice.title, notice.message, icon: notice.symbol, tint: notice.kind == .demo ? palette.warning : palette.accentText)
        }
        if let hint = session.placementHint, sessionIsHere, isActiveOnPC || session.isStreaming {
            messageCard("Put it on the \(status?.secondScreen.position ?? position.rawValue)", hint, icon: "arrow.left.and.right.square", tint: palette.accentText)
        }
        // Once, from the first start: Windows sizes text for a desktop monitor on the new display.
        if !scaleTipDismissed, sessionIsHere, session.isStarting || session.isStreaming || isActiveOnPC {
            VStack(alignment: .leading, spacing: 12) {
                messageRow("Text too small?", OrbitSecondScreenScaleTip.message(device: "this Apple TV"), icon: "textformat.size", tint: palette.accentText)
                Button { scaleTipDismissed = true } label: { Text("Got It") }
                    .buttonStyle(.bordered)
            }
            .tvSurface()
            .focusSection()
        }
    }

    @ViewBuilder
    private var availabilityNotice: some View {
        if !context.hasPC {
            // Nothing to check yet: without a paired PC the session only knows that it is "offline".
            messageCard("Pair a PC first", "Add your PC in Settings, or import it from your iPhone, then come back to use this Apple TV as its second screen.",
                        icon: "desktopcomputer", tint: palette.warning)
        } else {
            switch session.availability {
            case .offline:
                messageCard("\(pcName) is offline", "Wake it or connect to it to use this Apple TV as its second screen.", icon: "wifi.slash", tint: palette.warning)
            case .olderAgent:
                messageCard("Update Orbit PC Companion", "The companion on \(pcName) doesn't support Second Screen yet. \(OrbitStreamDisplayErrors.updateHint)",
                            icon: "arrow.down.circle.fill", tint: palette.warning)
            case .failed(let problem):
                messageCard(problem.title, problem.message, icon: "exclamationmark.triangle.fill", tint: palette.warning)
            case .unknown, .checking:
                HStack(spacing: 16) {
                    ProgressView()
                    Text("Checking \(pcName)…").font(.callout).foregroundStyle(palette.text2)
                }
                .tvSurface()
            case .demo:
                messageCard("Demo mode", "This is a sample PC. Pair your own PC to use this Apple TV as its second screen.", icon: "info.circle", tint: palette.text2)
            case .available:
                EmptyView()
            }
        }
    }

    private func messageRow(_ title: String, _ text: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(palette.text1)
                Text(text).font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func messageCard(_ title: String, _ text: String, icon: String, tint: Color) -> some View {
        messageRow(title, text, icon: icon, tint: tint)
            .tvSurface()
    }

    // MARK: Action

    private var startBlocker: String? {
        session.startBlocker(context: context, host: host, size: target.size.displaySize)
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch session.phase {
            case .preparing(let text) where sessionIsHere:
                TVDisplayWorkRow(title: text, waitsForPrompt: status?.lists(target.size.displaySize, refreshRate: refreshRate) != true,
                                 detail: "Then Sunshine restarts on the PC to use it. This can take up to a minute.")
            case .waitingForSunshine where sessionIsHere:
                TVDisplayWorkRow(title: "Waiting for Sunshine to restart…", detail: "The stream opens as soon as Sunshine answers again.")
            case .stopping(let text) where sessionIsHere:
                TVDisplayWorkRow(title: text, detail: "Sunshine restarts on the PC to put its display settings back.")
            default:
                if isActiveOnPC && sessionIsHere {
                    Text("The second screen is on").font(.headline).foregroundStyle(palette.text1)
                    Text(session.isStreaming
                         ? "It is streaming to this Apple TV. Press Menu on the Siri Remote during the stream to stop it."
                         : "\(pcName) still has the virtual display. Show it here again, or turn it off so Sunshine \(status?.fill.enabled == true ? "goes back to Fill Screen" : "streams the main monitor").")
                        .font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 18) {
                        if !session.isStreaming {
                            Button { start() } label: { Label("Show It Here", systemImage: "play.fill") }
                                .tvPrimaryButton()
                                .disabled(startBlocker != nil)
                                .prefersDefaultFocus(true, in: focusSpace)
                        }
                        Button { confirmStop = true } label: { Label("Turn Off", systemImage: "power") }
                            .buttonStyle(.bordered)
                            .disabled(!session.canTurnOff(context.pcID))
                    }
                    if let startBlocker, !session.isStreaming {
                        Text(startBlocker).font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Button { start() } label: { Label("Start Second Screen", systemImage: "rectangle.on.rectangle") }
                        .tvPrimaryButton()
                        .disabled(startBlocker != nil || session.isBusy)
                        .prefersDefaultFocus(true, in: focusSpace)
                        .accessibilityHint(startBlocker ?? "Turns on the virtual display on \(pcName) and streams it here")
                    Text(startBlocker ?? "Orbit turns on the virtual display, Sunshine restarts once, then the stream opens here. Press Menu during the stream to turn it off again.")
                        .font(.callout)
                        .foregroundStyle(startBlocker == nil ? palette.text2 : palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tvSurface()
    }

    // MARK: Side

    private var positionCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Where it goes").font(.headline).foregroundStyle(palette.text1)
            HStack(spacing: 16) {
                ForEach(OrbitSecondScreenPosition.allCases) { side in
                    Button { choose(side) } label: {
                        Label(side.title, systemImage: side == position ? "checkmark.circle.fill" : (side == .left ? "arrow.left" : "arrow.right"))
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isBusy || session.isMoving || !sessionIsHere)
                    .accessibilityAddTraits(side == position ? .isSelected : [])
                }
                if session.isMoving {
                    ProgressView()
                    Text("Moving it…").font(.callout).foregroundStyle(palette.text2)
                }
            }
            .accessibilityLabel("Side of the PC's main monitor")

            HStack(spacing: 14) {
                if position == .left { tvTile; monitorTile } else { monitorTile; tvTile }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.9), value: position)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("This Apple TV sits to the \(position.rawValue) of \(pcName)'s main monitor")

            Text("Windows puts the virtual display to the \(position.rawValue) of its main monitor: move the pointer past that edge to reach it. You can change the side while it's on.")
                .font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            Text("Size: \(target.size.description) at \(refreshRate) Hz, this Apple TV's output.")
                .font(.callout.weight(.semibold)).foregroundStyle(palette.text2)
        }
        .tvSurface()
    }

    private var monitorTile: some View {
        VStack(spacing: 6) {
            Image(systemName: "display").font(.system(size: 48))
            Text(pcName).font(.callout.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(palette.text2)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var tvTile: some View {
        VStack(spacing: 6) {
            Image(systemName: "appletv").font(.system(size: 48))
            Text("This Apple TV").font(.callout.weight(.semibold))
        }
        .foregroundStyle(palette.accentText)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.accentText.opacity(0.35), lineWidth: 1))
    }

    // MARK: Requirements

    private var hostChecks: [OrbitDisplayCheck] {
        OrbitSecondScreenSession.hostChecks(host: host, isDemo: vm.isDemoMode, pcName: pcName)
    }

    private var requirementsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What it needs").font(.headline).foregroundStyle(palette.text1)
            ForEach(hostChecks) { check in
                VStack(alignment: .leading, spacing: 10) {
                    TVDisplayCheckRow(check: check)
                    if check.kind == .pairing, check.state == .missing {
                        Button(action: onPair) { Label("Pair with Sunshine", systemImage: "link") }
                            .buttonStyle(.bordered)
                            .disabled(!vm.metrics.isOnline || !host.reachable)
                    }
                }
            }
            if let status {
                ForEach(status.secondScreenChecks) { check in
                    VStack(alignment: .leading, spacing: 10) {
                        TVDisplayCheckRow(check: check)
                        checkAction(check, status: status)
                    }
                }
                // The PC's own words when it isn't ready for another reason (Start may still sort it out).
                if let note = status.pcNote {
                    TVDisplayCheckRow(check: OrbitDisplayCheck(kind: .idle, title: "Note from \(pcName)", detail: note, state: .unknown))
                }
            }
            if let loginMessage {
                Text(loginMessage).font(.callout).foregroundStyle(loginFailed ? palette.warning : palette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tvSurface()
    }

    @ViewBuilder
    private func checkAction(_ check: OrbitDisplayCheck, status: OrbitStreamDisplayStatus) -> some View {
        switch check.kind {
        case .login where check.state == .missing:
            // Missing, or turned down by Sunshine (not while Sunshine is stopped: the login may be fine).
            TVSunshineLoginForm(pcName: pcName, isSaving: savingLogin) { name, secret in
                await saveLogin(username: name, password: secret)
            }
        case .sunshine where status.sunshineStopped && context.canStartSunshine:
            Button {
                Task {
                    await session.startSunshine(context: context)
                    await host.refresh()
                }
            } label: {
                Label(session.isStartingSunshine ? "Starting Sunshine…" : "Start Sunshine on \(pcName)", systemImage: "play.circle.fill")
            }
            .buttonStyle(.bordered)
            .disabled(session.isStartingSunshine)
        case .driver where check.state != .done && status.offersInstallCommand:
            VStack(alignment: .leading, spacing: 8) {
                Text(status.driverInstallCommand)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(palette.text1)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Install command: \(status.driverInstallCommand)")
                Text("On the PC, Orbit PC Companion's tray menu (Set up full-screen streaming…) copies this command for you.")
                    .font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 42)
        case .idle where status.appRunning == true && status.streamActive != true && host.isPaired:
            // Only an app left running with nobody watching: quitting it never ends someone's stream.
            Button {
                quittingApp = true
                Task {
                    await host.quitRunningApp()
                    await session.refresh(context: context, force: true)
                    quittingApp = false
                }
            } label: {
                Label(quittingApp ? "Quitting…" : "Quit \(host.runningAppTitle ?? "the app") in Sunshine", systemImage: "stop.fill")
            }
            .buttonStyle(.bordered)
            .disabled(quittingApp)
        default:
            EmptyView()
        }
    }

    // MARK: How it works

    private var howItWorksCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How it works").font(.headline).foregroundStyle(palette.text1)
            bullet("display.2", "Orbit adds a virtual display (the free Virtual Display Driver) at this Apple TV's output size and has Sunshine stream it, so it fills the TV.")
            bullet("appletvremote.gen4.fill", "The Siri Remote's touch surface moves the PC's pointer and a click selects; Play/Pause right-clicks. Game controllers paired with the Apple TV work too.")
            bullet("speaker.wave.2", "Sound keeps playing on \(pcName), as with any other monitor; this Apple TV stays quiet.")
            bullet("textformat.size", OrbitSecondScreenScaleTip.message(device: "this Apple TV"))
            bullet("stop.circle", "Menu ends the stream, which turns the virtual display off and puts Sunshine's settings back. Normal streams then \(status?.fill.enabled == true ? "fill the screen again, as Fill Screen is on" : "show the main monitor again").")
            bullet("flask", canUndo
                   ? "Labs: this relies on the driver and on Sunshine switching displays, which can behave differently on some PCs. If something looks wrong, Undo Orbit's Changes puts Sunshine's display settings back."
                   : "Labs: this relies on the driver and on Sunshine switching displays, which can behave differently on some PCs. Orbit saves Sunshine's display settings before changing them, so they can always be put back.")
            if canUndo {
                Button { confirmRevert = true } label: { Label("Undo Orbit's Changes…", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.bordered)
                    .disabled(session.isBusy)
                    .accessibilityHint("Turns Fill Screen and the second screen off and puts Sunshine's display settings back")
                    .padding(.top, 4)
            }
        }
        .tvSurface()
        // Without its Undo button nothing here takes focus, so the remote could never scroll down to the last lines:
        // the card itself takes focus then, with an outline.
        .focusable(!canUndo)
        .focused($readingHowItWorks)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(palette.text1, lineWidth: readingHowItWorks && !canUndo ? 3 : 0))
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.callout.weight(.semibold)).foregroundStyle(palette.accentText).frame(width: 28).accessibilityHidden(true)
            Text(text).font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Without Orbit Pro

    private var lockedPage: some View {
        VStack(spacing: 24) {
            Image(systemName: "lock.fill")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(palette.text3)
            HStack(spacing: 14) {
                Text("Second Screen").font(.title2.bold()).foregroundStyle(palette.text1)
                TVBadge("Labs")
            }
            Text("Using this Apple TV as an extra display for your PC is part of Orbit Pro.")
                .font(.callout)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
            HStack(spacing: 20) {
                Button { showsPaywall = true } label: { Label("Unlock with Orbit Pro", systemImage: "crown.fill") }
                    .tvPrimaryButton()
                Button(action: onClose) { Text("Close") }
                    .buttonStyle(.bordered)
            }
            .focusSection()
        }
        .frame(maxWidth: 1100)
        .padding(60)
    }

    // MARK: Actions

    private func choose(_ side: OrbitSecondScreenPosition) {
        guard side != position else { return }
        positionRaw = side.rawValue
        if isActiveOnPC { session.move(to: side, context: context, baseSettings: streamSettings.settings) }
    }

    fileprivate func start() {
        session.start(context: context, host: host, baseSettings: streamSettings.settings, target: target, position: position,
                      presentStream: false) { onStreamBegan() }
    }

    fileprivate func reload(force: Bool) async {
        guard store.isProUnlocked else { return }
        if !vm.isDemoMode, vm.metrics.isOnline, force || host.lastRefreshed == nil { await host.refresh() }
        await session.refresh(context: context, force: force)
    }

    fileprivate func saveLogin(username: String, password: String) async -> Bool {
        savingLogin = true
        loginMessage = nil
        defer { savingLogin = false }
        let result = await session.saveLogin(context: context, username: username, password: password)
        loginMessage = result.message
        loginFailed = !result.accepted
        return result.saved
    }
}

// MARK: - Rows

/// One requirement with its state icon, in the TV's type sizes.
private struct TVDisplayCheckRow: View {
    @Environment(\.orbitPalette) private var palette
    let check: OrbitDisplayCheck

    private var icon: (name: String, tint: Color) {
        switch check.state {
        case .done: return ("checkmark.circle.fill", palette.accentText)
        case .missing: return ("exclamationmark.circle.fill", palette.warning)
        case .unknown: return ("questionmark.circle", palette.text3)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon.name)
                .font(.headline)
                .foregroundStyle(icon.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.title).font(.callout.weight(.semibold)).foregroundStyle(palette.text1)
                if let detail = check.detail {
                    Text(detail).font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(check.title): \(check.state == .done ? "done" : (check.state == .missing ? "needed" : "not known"))")
        .accessibilityValue(check.detail ?? "")
    }
}

/// "Approve the Windows PowerShell prompt on your PC" and the other waits, while the PC works.
private struct TVDisplayWorkRow: View {
    @Environment(\.orbitPalette) private var palette
    let title: String
    var waitsForPrompt = false
    var detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            ProgressView().padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).foregroundStyle(palette.text1)
                if waitsForPrompt {
                    Text("Approve the Windows PowerShell prompt on your PC.")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.warning)
                    Text("Windows may ask once for administrator permission to add a screen size. Approve it within a minute; if you decline or nobody answers, nothing changes.")
                        .font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
                }
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Saves Sunshine's web UI login on the PC (the route pairing uses). Each field opens the TV keyboard.
private struct TVSunshineLoginForm: View {
    @Environment(\.orbitPalette) private var palette
    var pcName: String
    var isSaving: Bool
    var onSave: (_ username: String, _ password: String) async -> Bool
    @State private var username = ""
    @State private var password = ""

    private var canSave: Bool { !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !isSaving }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Sunshine username", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.username)
            SecureField("Sunshine password", text: $password)
                .textContentType(.password)
            Button {
                let name = username.trimmingCharacters(in: .whitespaces), secret = password
                Task { if await onSave(name, secret) { password = "" } }
            } label: {
                Label(isSaving ? "Saving…" : "Save on \(pcName)", systemImage: "checkmark")
            }
            .tvPrimaryButton()
            .disabled(!canSave)
            Text("The login you use for Sunshine's web UI on the PC. It is stored on the PC next to Orbit's token, never on this Apple TV.")
                .font(.callout).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 700, alignment: .leading)
        .padding(.leading, 42)
        .focusSection()
    }
}

#if DEBUG
/// Second Screen without a remote, for the headless tvOS Simulator (Debug builds only).
///
/// `ORBIT_TV_SECOND_SCREEN=1` (as `SIMCTL_CHILD_ORBIT_TV_SECOND_SCREEN` with `xcrun simctl launch`) opens Play ›
/// Second Screen; `card` instead shows the Play tab with its Second Screen card. `ORBIT_SELFTEST_ACTION=` runs steps
/// in order, 4 s apart, and prints the session's state after each: `start` (as Start does), `off` (Turn Off), `revert`
/// (Undo Orbit's Changes), `refresh` (Check Again), `left` / `right` (the side), `login` (saves `ORBIT_SELFTEST_LOGIN`,
/// "user:password", on the PC), `tip` (Got It on the text-size tip), `how` (focus on How it works, which scrolls there). `-orbit.pro.debugOverride "<true/>"` unlocks Orbit Pro.
/// `ORBIT_TV_TEST_PC="name|host|securePort|fingerprint|token"` saves that PC as paired (see `OrbitTVViewModel.debugAddTestPC`).
@MainActor
enum TVSecondScreenSelfTest {
    static var mode: String? { ProcessInfo.processInfo.environment["ORBIT_TV_SECOND_SCREEN"] }

    static func run(sheet: TVSecondScreenSheet) async {
        guard mode != nil else { return }
        let session = OrbitSecondScreenSession.shared
        try? await Task.sleep(for: .seconds(5))   // the PC's readiness arrives
        log("open", session)
        let environment = ProcessInfo.processInfo.environment
        for action in (environment["ORBIT_SELFTEST_ACTION"] ?? "").split(separator: ",").map(String.init) {
            try? await Task.sleep(for: .seconds(4))
            let context = sheet.vm.streamDisplayContext
            switch action {
            case "start": sheet.start()
            case "off": session.stop(context: context, host: sheet.host)
            case "revert": session.revert(context: context)
            case "refresh": await sheet.reload(force: true)
            case "left", "right":
                UserDefaults.standard.set(action, forKey: OrbitSecondScreenPosition.storageKey)
                if session.isActiveOnPC(context.pcID), let side = OrbitSecondScreenPosition(rawValue: action) {
                    session.move(to: side, context: context, baseSettings: MoonlightStreamSettingsStore.shared.settings)
                }
            case "login":
                let parts = (environment["ORBIT_SELFTEST_LOGIN"] ?? "").split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2 { _ = await sheet.saveLogin(username: parts[0], password: parts[1]) }
            case "tip":
                UserDefaults.standard.set(true, forKey: OrbitSecondScreenScaleTip.dismissedKey)
            case "how":
                sheet.$readingHowItWorks.wrappedValue = true
            default:
                break
            }
            for _ in 0..<400 where session.isBusy || session.isMoving { try? await Task.sleep(for: .milliseconds(500)) }
            log(action, session)
        }
    }

    private static func log(_ step: String, _ session: OrbitSecondScreenSession) {
        let stream = MoonlightStreamController.shared
        let pc = session.status
        print("selftest: \(step) → availability \(session.availability) · phase \(session.phase) · on \(pc?.secondScreen.active == true) (\(pc?.secondScreen.position ?? "-")) · stream \(stream.request.map { "\($0.app.title) second screen \($0.secondScreen) \($0.target.size)" } ?? "none") · problem \(session.problem.map { "\($0.title): \($0.message)" } ?? "none") · notice \(session.notice?.message ?? "none")")
    }
}
#endif
