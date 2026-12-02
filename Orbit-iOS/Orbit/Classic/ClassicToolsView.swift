import MoonlightCore
import SwiftUI

/// Classic 1.0 Tools tab: PC switcher card and grouped tile grids for PC Control, Diagnostics & History,
/// Automation, and Apple Ecosystem. Links directly into current shared feature screens where available.
struct ClassicToolsView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var proStore = OrbitProStore.shared
    @ObservedObject private var watchBridge = OrbitWatchBridge.shared
    @ObservedObject private var secondScreen = OrbitSecondScreenSession.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @State private var showsSettings = false
    @State private var showsDiscovery = false
    @State private var showsProPaywall = false
    @State private var showsStreamSettings = false
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage(OrbitNotificationPreferences.enabledKey) private var notificationsEnabled = false

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 165, maximum: 340), spacing: 12)]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ClassicAmbientBackground(isOnline: vm.metrics.isOnline)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        pcSwitcherCard

                        ClassicSectionHeader("PC Control", icon: "slider.horizontal.3")
                        LazyVGrid(columns: columns, spacing: 12) {
                            NavigationLink { DeckView(vm: vm) } label: {
                                toolTile("Buttons", subtitle: "One-tap shortcuts, OBS & media", icon: "square.grid.3x2.fill", tint: .pink)
                            }
                            NavigationLink { PresentationView(vm: vm) } label: {
                                toolTile("Presentation", subtitle: "Slides, notes & timer", icon: "rectangle.inset.filled.and.person.filled", tint: .yellow)
                            }
                            NavigationLink { ClipboardView(vm: vm) } label: {
                                toolTile("Clipboard", subtitle: "Sync text & links", icon: "doc.on.clipboard.fill", tint: .cyan)
                            }
                            NavigationLink { AudioMixerView(vm: vm) } label: {
                                toolTile("Audio Mixer", subtitle: "Per-app volume & devices", icon: "slider.vertical.3", tint: .purple)
                            }
                            NavigationLink { DisplayModeView(vm: vm) } label: {
                                toolTile("Display Mode", subtitle: "Duplicate or extend", icon: "display.2", tint: .teal)
                            }
                            NavigationLink { TaskManagerView(vm: vm) } label: {
                                toolTile("Task Manager", subtitle: "Processes & end task", icon: "list.bullet.rectangle.portrait.fill", tint: .orange)
                            }
                            Button {
                                showsStreamSettings = true
                            } label: {
                                toolTile("Stream Settings", subtitle: "Resolution, bitrate, codec & HDR", icon: "play.rectangle.fill", tint: theme.classicAccent)
                            }
                            NavigationLink { WebcamScreen(vm: vm) } label: {
                                toolTile("Webcam", subtitle: "Your \(OrbitWebcamDevice.word) as a webcam", icon: "web.camera.fill", tint: .green, badge: "LABS")
                            }
                            NavigationLink {
                                OrbitProGate(title: "Second Screen", message: "Using this iPhone or iPad as an extra display for your PC is part of Orbit Pro.") {
                                    SecondScreenView(vm: vm)
                                }
                            } label: {
                                toolTile(
                                    "Second Screen",
                                    subtitle: "Extra display for your PC",
                                    icon: "rectangle.on.rectangle",
                                    tint: .blue,
                                    badge: secondScreen.isStreaming || secondScreen.isActiveOnPC(vm.streamDisplayContext.pcID) ? "ON" : "LABS"
                                )
                            }
                        }

                        ClassicSectionHeader("Diagnostics & History", icon: "waveform.path.ecg")
                        LazyVGrid(columns: columns, spacing: 12) {
                            NavigationLink {
                                OrbitProGate(title: "Session Graphs", message: "Recorded sessions with FPS, temperature and power history are part of Orbit Pro.") {
                                    SessionHistoryView(vm: vm)
                                }
                            } label: {
                                toolTile("Session Graphs", subtitle: "History, averages & peaks", icon: "chart.xyaxis.line", tint: .mint)
                            }
                            NavigationLink {
                                OrbitProGate(title: "Electricity Cost", message: EnergyCostView.proMessage) {
                                    EnergyCostView(vm: vm)
                                }
                            } label: {
                                toolTile("Electricity Cost", subtitle: "Monthly estimate & price", icon: "bolt.fill", tint: .yellow)
                            }
                            NavigationLink {
                                OrbitProGate(title: "Monthly Summary", message: MonthlySummaryView.proMessage) {
                                    MonthlySummaryView(vm: vm)
                                }
                            } label: {
                                toolTile("Monthly Summary", subtitle: "Your month in games", icon: "calendar", tint: .orange)
                            }
                            NavigationLink { ClassicFullSpecsView(vm: vm) } label: {
                                toolTile("Hardware Specs", subtitle: "Detected components", icon: "cpu.fill", tint: .indigo)
                            }
                            NavigationLink { MonitoringSourcesView(vm: vm) } label: {
                                toolTile("Sensor Status", subtitle: sensorSubtitle, icon: "sensor.tag.radiowaves.forward.fill", tint: .teal)
                            }
                            NavigationLink { ClassicPCProfilesView(vm: vm) } label: {
                                toolTile("My PCs", subtitle: "\(vm.savedPCs.count) saved connection\(vm.savedPCs.count == 1 ? "" : "s")", icon: "desktopcomputer", tint: theme.classicAccent)
                            }
                        }

                        ClassicSectionHeader("Automation", icon: "bolt.badge.clock.fill")
                        LazyVGrid(columns: columns, spacing: 12) {
                            NavigationLink { NotificationsSettingsView(vm: vm) } label: {
                                toolTile(
                                    "Notifications",
                                    subtitle: "Downloads, heat & sleep",
                                    icon: "bell.badge.fill",
                                    tint: .red,
                                    badge: notificationsEnabled ? "ON" : nil
                                )
                            }
                        }

                        ClassicSectionHeader("Apple Ecosystem", icon: "sparkles")
                        LazyVGrid(columns: columns, spacing: 12) {
                            NavigationLink { ClassicAppleWatchHelpView(vm: vm) } label: {
                                toolTile("Apple Watch", subtitle: watchSubtitle, icon: "applewatch.radiowaves.left.and.right", tint: .green)
                            }
                            NavigationLink { LiveActivitySettingsView(vm: vm) } label: {
                                toolTile(
                                    "Live Activity",
                                    subtitle: vm.isDynamicIslandActive ? "Running on Island" : "Island & Lock Screen",
                                    icon: "capsule.portrait.tophalf.filled",
                                    tint: vm.isDynamicIslandActive ? .mint : .pink,
                                    badge: vm.isDynamicIslandActive ? "LIVE" : nil
                                )
                            }
                            NavigationLink { ClassicWidgetHelpView(vm: vm) } label: {
                                toolTile("Widgets & Siri", subtitle: "Home & Control Center", icon: "square.grid.2x2.fill", tint: .yellow)
                            }
                            NavigationLink { ClassicAppearanceSettingsView() } label: {
                                toolTile("Themes & Icons", subtitle: "\(theme.classicTitle) · App Icons", icon: "paintpalette.fill", tint: theme.classicAccent)
                            }
                            Button {
                                showsSettings = true
                            } label: {
                                toolTile("Settings", subtitle: "Network, Wake-on-LAN & updates", icon: "gearshape.fill", tint: .gray)
                            }
                        }
                    }
                    .frame(maxWidth: 1380)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.classicPressable)
            .navigationTitle("Tools")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            vm.toggleDynamicIsland()
                        } label: {
                            Label(
                                vm.isDynamicIslandActive ? "Stop Live Activity" : "Start Live Activity",
                                systemImage: vm.isDynamicIslandActive ? "stop.circle" : "capsule.portrait.tophalf.filled"
                            )
                        }
                        .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)

                        Button {
                            showsDiscovery = true
                        } label: {
                            Label("Pair New PC…", systemImage: "dot.radiowaves.left.and.right")
                        }

                        if !vm.savedPCs.isEmpty {
                            Menu("Switch PC") {
                                ForEach(vm.savedPCs) { pc in
                                    Button {
                                        vm.selectPC(pc)
                                    } label: {
                                        Label(pc.name, systemImage: vm.selectedPCID == pc.id ? "checkmark.circle.fill" : "desktopcomputer")
                                    }
                                }
                            }
                        }

                        Divider()

                        Button {
                            showsProPaywall = true
                        } label: {
                            Label("Orbit Pro", systemImage: "crown.fill")
                        }

                        Button {
                            showsSettings = true
                        } label: {
                            Label("Settings…", systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Quick Actions Menu")
                }
            }
            .sheet(isPresented: $showsSettings) { ClassicSettingsView(vm: vm, isPresentedAsSheet: true) }
            .sheet(isPresented: $showsDiscovery) { PCDiscoveryView(vm: vm) }
            .sheet(isPresented: $showsProPaywall) { OrbitProPaywallView() }
            .task(id: vm.streamDisplayContext.identity) { await secondScreen.checkIfLeftOn(context: vm.streamDisplayContext) }
            .sheet(isPresented: $showsStreamSettings) {
                MoonlightStreamSettingsView(
                    store: streamSettings,
                    accent: theme.classicAccent,
                    hostSupportsHEVC: MoonlightHostStore.record(for: vm.selectedPCID)?.supportsHEVC,
                    displaySetup: vm.streamDisplayContext
                ) { showsStreamSettings = false }
                    .presentationBackground(theme.classicBackground)
            }
        }
        .classicAppearance()
    }

    private var sensorSubtitle: String {
        if vm.isDemoMode { return "Simulated preview" }
        guard vm.metrics.isOnline else { return "Telemetry sources" }
        return vm.metrics.sensorSource ?? "Telemetry sources"
    }

    private var watchSubtitle: String {
        if watchBridge.isWatchReachable { return "Connected · live relay" }
        if watchBridge.isWatchPaired { return "Paired · Air Mouse & Smart Stack" }
        return "Air Mouse & Smart Stack"
    }

    private var switcherStatus: some View {
        ClassicStatusPill(
            // Demo Mode's sample data is never "Connected": say Demo, in the same orange as the Overview pill.
            text: vm.isDemoMode ? "Demo" : (vm.metrics.isOnline ? (vm.hasSecureConnection ? "Encrypted" : "Connected") : "Offline"),
            tint: vm.metrics.isOnline && !vm.isDemoMode ? .mint : .orange,
            pulsing: vm.metrics.isOnline && !vm.isDemoMode,
            icon: vm.metrics.isOnline && !vm.isDemoMode && vm.hasSecureConnection ? "lock.fill" : nil
        )
        .fixedSize()
    }

    private var pcSwitcherCard: some View {
        HStack(spacing: 14) {
            ZStack {
                ClassicRingGauge(
                    progress: vm.metrics.isOnline && vm.metrics.telemetryAvailable != false ? vm.metrics.cpuUsage / 100 : nil,
                    lineWidth: 4,
                    tint: theme.classicAccent
                )
                .frame(width: 48, height: 48)
                ClassicMark(size: 30)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(vm.isDemoMode ? "Demo Mode" : vm.selectedPCName)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        switcherStatus
                        if vm.metrics.isOnline && !vm.isDemoMode {
                            ClassicStatChip(label: "Ping", value: vm.pingMs >= 1000 ? String(format: "%.1f s", Double(vm.pingMs) / 1000) : "\(vm.pingMs) ms")
                                .fixedSize()
                        }
                    }
                    switcherStatus
                }
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(vm.savedPCs) { pc in
                    Button {
                        vm.selectPC(pc)
                    } label: {
                        Label(pc.name, systemImage: vm.selectedPCID == pc.id ? "checkmark.circle.fill" : "desktopcomputer")
                    }
                }
                Divider()
                Button {
                    showsDiscovery = true
                } label: {
                    Label("Find a PC…", systemImage: "plus.circle")
                }
            } label: {
                HStack(spacing: 5) {
                    Text("Switch")
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(theme.classicAccent.opacity(0.16), in: Capsule())
                .overlay(Capsule().strokeBorder(theme.classicAccent.opacity(0.25), lineWidth: 1))
                .foregroundStyle(theme.classicAccent)
            }
        }
        .padding(15)
        .classicLiquidGlass(cornerRadius: 20, tint: theme.classicAccent, elevated: true)
    }

    private func toolTile(_ title: String, subtitle: String, icon: String, tint: Color, badge: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ClassicIconBadge(systemName: icon, tint: tint, size: 38)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.8)
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(tint, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.28))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .classicLiquidGlass(cornerRadius: 20, tint: tint)
    }
}
