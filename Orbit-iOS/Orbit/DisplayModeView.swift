import SwiftUI

/// PC › Display: Win+P from the iPhone (PC screen only, Duplicate, Extend or Second screen only), Wake display and
/// HDR, and the displays Windows sees. The PC side is `orbit_display_mode.py` (Shared/OrbitPCDisplayAudio.swift).
struct DisplayModeView: View {
    @ObservedObject var vm: OrbitViewModel
    @StateObject private var model = OrbitDisplayModeController()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.orbitPalette) private var palette
    @State private var actionMessage: String?
    @State private var sendingAction: String?
    @State private var actionError: String?

    private var canUsePC: Bool { !vm.isDemoMode && vm.metrics.isOnline }

    var body: some View {
        List {
            if vm.isDemoMode {
                Section { PCSubpageMessage(text: "Demo · sample displays. Connect your PC to change them.") }
                    .orbitRow()
            }
            if let error = model.error ?? actionError {
                Section { PCSubpageMessage(text: error, kind: .error) }
                    .orbitRow()
            } else if let message = model.message ?? actionMessage {
                Section { PCSubpageMessage(text: message, kind: .success) }
                    .orbitRow()
            }

            if model.olderAgent {
                Section {
                    OrbitEmptyState(icon: "arrow.down.circle", title: "Update the PC Companion",
                                    message: "Changing the display mode needs PC Companion 4.6.0 or later on the PC.")
                }
                .orbitRow()
            } else if let status = model.status, !status.available {
                Section {
                    OrbitEmptyState(icon: "display.trianglebadge.exclamationmark", title: "Display mode unavailable",
                                    message: status.reason ?? "Windows didn't report its displays.")
                }
                .orbitRow()
            } else {
                Section {
                    ForEach(OrbitDisplayMode.allCases) { mode in modeRow(mode) }
                } header: {
                    PCSubpageHeader("Project")
                } footer: {
                    Text(projectFooter)
                }
                .orbitRow()
            }

            Section {
                actionRow("Wake display", systemImage: "display", subtitle: "Turns the PC's screens back on.", action: "restore_display")
                actionRow("Turn HDR on or off", systemImage: "sun.max", subtitle: "Like Win+Alt+B on the PC.", action: "toggle_hdr")
            } header: {
                PCSubpageHeader("Screen")
            }
            .orbitRow()

            if let displays = model.status?.displays, !displays.isEmpty, !model.olderAgent {
                Section {
                    ForEach(Array(displays.enumerated()), id: \.offset) { _, display in displayRow(display) }
                } header: {
                    PCSubpageHeader("Displays")
                }
                .orbitRow()
            }
        }
        .pcSubpageList(title: "Display")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await model.refresh(vm.companionClient) } } label: {
                    if model.isLoading || model.switching != nil { ProgressView() } else { Label("Refresh displays", systemImage: "arrow.clockwise") }
                }
                .orbitToolbarIcon()
                .disabled(model.isLoading || model.switching != nil || !canUsePC)
            }
        }
        .refreshable { if canUsePC { await model.refresh(vm.companionClient) } }
        // Another PC or demo mode turning on or off starts over. Displays change rarely (a cable,
        // a TV turned on): a slow poll keeps the list honest.
        .task(id: "\(vm.connectionID)|\(vm.isDemoMode)") {
            model.reset()
            actionMessage = nil
            actionError = nil
            while !Task.isCancelled {
                if vm.isDemoMode { model.showDemo() }
                else if scenePhase == .active, vm.metrics.isOnline { await model.refresh(vm.companionClient) }
                do { try await Task.sleep(for: .seconds(8)) } catch { break }
            }
        }
    }

    private var projectFooter: String {
        var text = "Like Win+P on the PC. Windows remembers each mode's layout, so resolutions and positions come back as you left them."
        if let status = model.status, status.available, status.currentMode == nil {
            text = "The PC uses a custom layout. " + text
        }
        return text
    }

    private func modeRow(_ mode: OrbitDisplayMode) -> some View {
        let current = model.status?.currentMode == mode
        let refusal = model.status?.refusal(for: mode)
        return Button {
            OrbitHaptics.selection()
            actionMessage = nil
            if vm.isDemoMode { model.selectDemo(mode); return }
            Task { await model.select(mode, vm.companionClient) }
        } label: {
            OrbitListRow(mode.title, systemImage: mode.symbol, subtitle: refusal ?? mode.subtitle, showsChevron: false) {
                if model.switching == mode {
                    ProgressView().controlSize(.small)
                } else if current {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(OrbitRowButtonStyle())
        .listRowInsets(EdgeInsets())
        .disabled(model.switching != nil || refusal != nil || (!canUsePC && !vm.isDemoMode) || model.status == nil)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityHint(mode.subtitle)
    }

    private func actionRow(_ title: String, systemImage: String, subtitle: String, action: String) -> some View {
        Button {
            OrbitHaptics.tap()
            actionMessage = nil
            actionError = nil
            sendingAction = action
            Task {
                await vm.sendPowerAction(action)
                sendingAction = nil
                guard !vm.isDemoMode else { return }
                // The view model reports the outcome in its status line.
                if vm.statusLog.hasPrefix("Command sent") {
                    actionError = nil
                    actionMessage = action == "toggle_hdr" ? "HDR switched on the PC." : "Sent Wake display to the PC."
                } else {
                    actionError = vm.statusLog
                }
            }
        } label: {
            OrbitListRow(title, systemImage: systemImage, subtitle: subtitle, showsChevron: false) {
                if sendingAction == action { ProgressView().controlSize(.small) }
            }
        }
        .buttonStyle(OrbitRowButtonStyle())
        .listRowInsets(EdgeInsets())
        .disabled(!vm.metrics.isOnline || sendingAction != nil)
    }

    private func displayRow(_ display: OrbitPCDisplay) -> some View {
        OrbitListRow(display.name, systemImage: display.symbol, subtitle: display.detail, showsChevron: false) {
            OrbitStatusPill(display.active ? .online : .offline, text: display.active ? "On" : "Off")
        }
        .listRowInsets(EdgeInsets())
    }
}
