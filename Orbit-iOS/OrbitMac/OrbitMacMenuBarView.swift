import SwiftUI

/// Menu bar popover (§6.2): the PC and its status, Windows' countdown with Cancel, three 22 pt rings, volume, and
/// Lock / Preview / Power (Power opens the same panel as the window's toolbar, inline). Buttons follow.
///
/// Careful: `MenuBarExtra(isInserted:)` once hung the app in an update loop with `@AppStorage` (see OrbitMacApp).
/// This view only reads settings; menu bar preferences are written through the view model's guarded properties.
struct MacMenuBarView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.orbitPalette) private var palette
    @State private var showsPower = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if vm.powerCountdown.countdown != nil {
                MacPowerCountdownBanner(compact: true)
            }
            if showsPower {
                MacPowerPanel(showsTitle: false) { showsPower = false }
                    .transition(.opacity)
            } else {
                if vm.metrics.isOnline || vm.isDemoMode {
                    readings
                    MacMenuBarVolumeRow()
                } else if vm.currentPC != nil {
                    Text(vm.isWaking ? "Waking \(vm.selectedPCName)…" : "\(vm.selectedPCName) is offline.")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                }
                quickRow
            }
            MacMenuBarDeckRow(deck: vm.deck)
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 340)
        .background(palette.bg0)
        .animation(OrbitMotion.state, value: showsPower)
        .macDeckAutoRefresh(vm)
        .onChange(of: vm.settingsRequest) { _, _ in
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(vm.isConfigured ? vm.selectedPCName : "No PC paired")
                    .font(.orbitHeadline)
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                OrbitStatusPill(statusKind, text: statusText)
            }
            Spacer()
            if showsPower {
                Button("Done") { showsPower = false }
                    .buttonStyle(OrbitTextButtonStyle())
            } else {
                Button { Task { await vm.refreshMetrics() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(OrbitIconButtonStyle(diameter: 28))
                    .help("Refresh")
                    .accessibilityLabel("Refresh")
            }
        }
    }

    private var statusKind: OrbitStatusKind {
        if vm.isDemoMode { return .demo }
        if vm.isWaking { return .waking }
        if vm.metrics.isOnline, vm.metrics.sessionLocked == true { return .locked }
        return vm.metrics.isOnline ? .online : .offline
    }

    private var statusText: String {
        if vm.isDemoMode { return "Demo · sample data" }
        if vm.isWaking { return "Waking…" }
        if vm.currentPC == nil { return "Not paired" }
        guard vm.metrics.isOnline else { return "Offline" }
        var parts = [vm.metrics.sessionLocked == true ? "Locked" : "Online", "\(vm.pingMs) ms"]
        if vm.metrics.hasTelemetry { parts.append("up \(vm.metrics.formattedUptime)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Rings

    @ViewBuilder
    private var readings: some View {
        let m = vm.metrics
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                miniRing("CPU", m.hasTelemetry ? m.cpuUsage / 100 : nil)
                miniRing("GPU", m.hasTelemetry ? m.gpuUsage.map { $0 / 100 } : nil)
                miniRing("Memory", m.hasTelemetry && m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil)
            }
            if let game = m.activeGame, !game.isEmpty {
                Text(m.fps.flatMap { $0 > 0 ? "\(game) · \(Int($0.rounded())) fps" : nil } ?? "Playing \(game)")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
        }
    }

    private func miniRing(_ title: String, _ fraction: Double?) -> some View {
        HStack(spacing: 8) {
            OrbitRing(progress: fraction, tint: palette.loadTint(fraction), lineWidth: 3)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.orbitCaption).foregroundStyle(palette.text2)
                Text(verbatim: fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .orbitNumberFont(.row)
                    .foregroundStyle(palette.valueColor(fraction))
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(fraction.map { "\(Int(($0 * 100).rounded())) percent" } ?? "unavailable")")
    }

    // MARK: Quick row

    private var quickRow: some View {
        HStack(spacing: 0) {
            if vm.metrics.isOnline || vm.isDemoMode {
                quickButton("Lock", "lock") { Task { await vm.sendAction("lock") } }
            } else {
                quickButton(vm.isWaking ? "Waking…" : "Wake", "power") { Task { await vm.wakePC() } }
                    .disabled(vm.isWaking || vm.currentPC == nil)
            }
            quickButton("Preview", "eye") {
                vm.selectedSection = .preview
                openMain()
            }
            quickButton("Power", "power") { showsPower = true }
                .disabled(!vm.isConfigured)
        }
    }

    private func quickButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        MacMenuBarQuickButton(title: title, symbol: symbol, action: action)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Open Orbit") { openMain() }
                .buttonStyle(MacHoverButtonStyle())
            if vm.savedPCs.count > 1 {
                Menu {
                    ForEach(vm.savedPCs) { pc in
                        Button {
                            vm.selectPC(pc)
                        } label: {
                            if pc.id == vm.selectedPCID { Label(pc.name, systemImage: "checkmark") } else { Text(pc.name) }
                        }
                    }
                } label: {
                    MacMenuLabel("Switch PC")
                }
                .macCapsuleMenu()
            }
            Spacer()
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(OrbitIconButtonStyle(diameter: 28))
                .help("Settings (⌘,)")
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(MacHoverButtonStyle())
                .keyboardShortcut("q")
        }
    }

    private func openMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// A round button over its name (Lock, Preview, Power).
private struct MacMenuBarQuickButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.text1)
                    .frame(width: 40, height: 40)
                    .background(hovered && isEnabled ? palette.surface3 : palette.surface2, in: Circle())
                Text(title).font(.orbitFootnote).foregroundStyle(palette.text2).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .onHover { hovered = $0 }
        .help(title)
    }
}

/// The PC's volume in the menu bar: mute and a slider.
private struct MacMenuBarVolumeRow: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            Button {
                Task { await vm.sendAction("mute") }
            } label: {
                Image(systemName: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 28, isActive: vm.metrics.isMuted))
            .accessibilityLabel(vm.metrics.isMuted ? "Unmute" : "Mute")
            Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100) { editing in
                vm.isDraggingVolume = editing
            }
            .controlSize(.small)
            .accessibilityLabel("PC volume")
            Text(verbatim: vm.metrics.volumeAvailable == false ? "—" : (vm.metrics.isMuted ? "Muted" : "\(Int(vm.metrics.volume))%"))
                .font(.orbitFootnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(palette.text2)
                .frame(width: 48, alignment: .trailing)
        }
        .disabled(vm.metrics.volumeAvailable == false)
    }
}
