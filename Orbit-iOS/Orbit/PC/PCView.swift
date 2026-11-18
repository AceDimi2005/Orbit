import SwiftUI

// The PC tab (§5.1): "is my PC OK and can I play?" in one glance, everything else one tap away.
// Header with the PC menu and status · three rings and a verdict · the stream-launch card · volume ·
// Lock, Preview, Power · readings tiles · the PC and Insights lists. Offline, not-paired and demo states.
// Power itself lives in the Power sheet (Orbit/Power), Windows' countdown in the activity accessory.

struct PCView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var pro = OrbitProStore.shared
    @State private var detail: PCMetricDetail?
    @State private var showsEditor = false
    @State private var showsDiscovery = false
    @Environment(\.orbitPalette) private var palette

    /// Demo metrics are online too; a demo Sleep or Shut down shows the offline state with a working Wake PC.
    private var isLive: Bool { vm.metrics.isOnline }
    private var isPaired: Bool { vm.isConfigured || vm.isDemoMode }
    private var pcName: String { vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let gutter = OrbitSpacing.gutter(forWidth: geometry.size.width)
                ScrollView {
                    content
                        .padding(.horizontal, gutter)
                        .padding(.top, OrbitSpacing.xxs)
                        .padding(.bottom, OrbitSpacing.xxl)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                        .animation(OrbitMotion.state, value: vm.metrics.isOnline)
                        .animation(OrbitMotion.state, value: vm.dashboardConfiguration)
                }
                .refreshable { await vm.refreshMetrics() }
            }
            .orbitCanvas()
            .navigationTitle("PC")
            .navigationBarTitleDisplayMode(.inline)
            // The PC's name is the header in the content; the bar keeps only its buttons ("PC" stays the back title).
            .modifier(PCHiddenBarTitle())
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // The Live Activity's one on/off switch: a phone with its Lock Screen platter, highlighted while on.
                    Toggle(isOn: Binding(get: { vm.isDynamicIslandActive }, set: { _ in
                        OrbitHaptics.press()
                        vm.toggleDynamicIsland()
                    })) {
                        Label("Live Activity", systemImage: "platter.filled.top.iphone")
                    }
                    .toggleStyle(.button)
                    .orbitToolbarIcon()
                    .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)
                    .accessibilityHint(vm.isDynamicIslandActive ? "Stops the Live Activity" : "Shows this PC on the Lock Screen and in the Dynamic Island")

                    Button {
                        vm.isShowingIPConfigSheet = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .orbitToolbarIcon()
                }
            }
            .sheet(item: $detail) { detail in MetricDetailSheet(vm: vm, detail: detail) }
            .sheet(isPresented: $showsEditor) { ReadingsEditorView(vm: vm) }
            .sheet(isPresented: $showsDiscovery) { PCDiscoveryView(vm: vm) }
            .alert("Live Activity unavailable", isPresented: Binding(
                get: { vm.liveActivityError != nil && !vm.isShowingIPConfigSheet },
                set: { if !$0 { vm.liveActivityError = nil } }
            )) {
                Button("OK") { vm.liveActivityError = nil }
            } message: {
                Text(vm.liveActivityError ?? "Live Activities could not be started.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            // "Manage PCs…" opens Settings, where the PCs live (§4.4).
            PCHeader(vm: vm, onAddPC: addPC, onManagePCs: { vm.isShowingIPConfigSheet = true }, onConnectDemo: addPC)

            if !isPaired {
                notPaired
                    .padding(.top, OrbitSpacing.xxxl)
            } else if isLive {
                online
            } else {
                offline
            }
        }
    }

    private func addPC() {
        if vm.isDemoMode { vm.setDemoMode(false) }
        showsDiscovery = true
    }

    // MARK: Online

    @ViewBuilder
    private var online: some View {
        PCRingCluster(vm: vm) { detail = .ring($0) }
            .padding(.top, OrbitSpacing.xl)

        StreamLaunchCard(vm: vm)
            .padding(.top, OrbitSpacing.xxl)

        if vm.dashboardConfiguration.showsVolume {
            volumeCard
                .padding(.top, OrbitSpacing.item)
        }

        quickRow
            .padding(.top, OrbitSpacing.xl)

        if vm.metrics.telemetryAvailable != false {
            readings(dimmed: false)
                .padding(.top, OrbitSpacing.xxl)
        }

        lists
    }

    private var volumeCard: some View {
        let unavailable = vm.metrics.volumeAvailable == false
        return HStack(spacing: OrbitSpacing.s) {
            Button {
                OrbitHaptics.tap()
                Task { await vm.sendPowerAction("mute") }
            } label: {
                Image(systemName: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 44, isActive: vm.metrics.isMuted))
            .accessibilityLabel(vm.metrics.isMuted ? "Unmute PC" : "Mute PC")

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("PC volume")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    Text(verbatim: unavailable ? "—" : (vm.metrics.isMuted ? "Muted" : "\(Int(vm.metrics.volume)) %"))
                        .orbitNumberFont(.row)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100, step: 1) { editing in
                    vm.isDraggingVolume = editing
                    if !editing { OrbitHaptics.tap() }
                }
                .tint(vm.metrics.isMuted ? palette.text3 : palette.accent)
                .accessibilityLabel("PC volume")
            }
        }
        .padding(.horizontal, OrbitSpacing.cardPadding)
        .padding(.vertical, OrbitSpacing.s)
        .orbitCard()
        .disabled(!vm.metrics.isOnline || unavailable)
    }

    /// Lock · Preview · Power, three 56 pt round buttons.
    private var quickRow: some View {
        HStack(alignment: .top, spacing: 0) {
            OrbitLargeIconButton(title: "Lock", systemImage: "lock.fill") {
                OrbitHaptics.tap()
                Task { if await vm.sendPowerAction("lock") { OrbitHaptics.success() } }
            }
            .frame(maxWidth: .infinity)
            .disabled(!vm.metrics.isOnline)

            OrbitLargeIconButton(title: "Preview", systemImage: "rectangle.on.rectangle") {
                vm.openDesktopPreview()
            }
            .frame(maxWidth: .infinity)
            .disabled(!vm.metrics.isOnline)

            OrbitLargeIconButton(title: "Power", systemImage: "power") {
                vm.powerSheet = OrbitPowerSheetRequest()
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Readings

    @ViewBuilder
    private func readings(dimmed: Bool) -> some View {
        let tiles = vm.dashboardConfiguration.orderedVisibleTiles
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            VStack(alignment: .leading, spacing: 2) {
                OrbitSectionHeader("Readings", topPadding: 0) {
                    Button("Edit") { showsEditor = true }
                        .buttonStyle(OrbitTextButtonStyle())
                        .accessibilityLabel("Edit readings")
                }
                if dimmed, let seen = vm.lastUpdated {
                    Text("Last seen \(seen.formatted(date: Calendar.current.isDateInToday(seen) ? .omitted : .abbreviated, time: .shortened))")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text3)
                }
            }
            if tiles.isEmpty {
                OrbitListGroup {
                    Button { showsEditor = true } label: {
                        OrbitListRow("Choose readings", systemImage: "square.grid.2x2", subtitle: "Temperatures, power draw, storage and more.")
                    }
                    .buttonStyle(OrbitRowButtonStyle())
                }
            } else {
                PCReadingsGrid(vm: vm, tiles: tiles, dimmed: dimmed) { detail = .tile($0) }
            }
        }
    }

    // MARK: Lists

    @ViewBuilder
    private var lists: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("PC", topPadding: 0)
            OrbitListGroup {
                link("Audio", systemImage: "speaker.wave.2") { AudioMixerView(vm: vm) }
                OrbitListDivider()
                link("Display", systemImage: "display") { DisplayModeView(vm: vm) }
                OrbitListDivider()
                link("Running apps", systemImage: "list.bullet.rectangle",
                     value: vm.processes.isEmpty ? nil : "\(vm.processes.count)", numeric: true) { TaskManagerView(vm: vm) }
                OrbitListDivider()
                link("Clipboard", systemImage: "doc.on.clipboard") { ClipboardView(vm: vm) }
            }
        }
        .padding(.top, OrbitSpacing.xxl)

        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("Insights", topPadding: 0)
            OrbitListGroup {
                link("Sessions", systemImage: "chart.xyaxis.line", isPro: true) {
                    OrbitProGate(title: "Session Graphs", message: "Recorded sessions with FPS, temperature and power history are part of Orbit Pro.") {
                        SessionHistoryView(vm: vm)
                    }
                }
                OrbitListDivider()
                link("Electricity", systemImage: "bolt", isPro: true) {
                    OrbitProGate(title: "Electricity Cost", message: EnergyCostView.proMessage) { EnergyCostView(vm: vm) }
                }
                OrbitListDivider()
                link("Monthly summary", systemImage: "calendar", isPro: true) {
                    OrbitProGate(title: "Monthly Summary", message: MonthlySummaryView.proMessage) { MonthlySummaryView(vm: vm) }
                }
                OrbitListDivider()
                link("Hardware", systemImage: "cpu", value: hardwareSummary) { FullSpecsView(vm: vm) }
            }
        }
        .padding(.top, OrbitSpacing.xxl)
    }

    private func link<Destination: View>(_ title: String, systemImage: String, value: String? = nil, numeric: Bool = false,
                                         isPro: Bool = false, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            OrbitListRow(title, systemImage: systemImage, value: value, numericValue: numeric) {
                if isPro && !pro.isProUnlocked { OrbitBadge(text: "PRO", isPro: true) }
            }
        }
        .buttonStyle(OrbitRowButtonStyle())
    }

    /// The graphics card without the maker's prefix ("RTX 4070"), else the processor.
    private var hardwareSummary: String? {
        let gpu = vm.specs?.gpus.first?.name ?? (vm.metrics.gpuName == "Graphics" ? nil : vm.metrics.gpuName)
        guard let name = gpu ?? (vm.metrics.cpuName == "Processor" ? nil : vm.metrics.cpuName) else { return nil }
        var short = name
        for prefix in ["NVIDIA GeForce ", "NVIDIA ", "AMD Radeon ", "AMD ", "Intel(R) ", "Intel "] where short.hasPrefix(prefix) {
            short = String(short.dropFirst(prefix.count))
            break
        }
        return short
    }

    // MARK: Offline

    @ViewBuilder
    private var offline: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .stroke(palette.track, lineWidth: 10)
                    .padding(5)
                Image(systemName: "power")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(palette.text3)
            }
            .frame(width: 160, height: 160)
            .accessibilityHidden(true)

            Text(vm.isWakingUp ? "Waking \(pcName)…" : "\(pcName) is offline")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, OrbitSpacing.xl)
            Text(offlineMessage)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, OrbitSpacing.xs)

            Group {
                if vm.pcMAC.isEmpty && !vm.isDemoMode {
                    Button {
                        OrbitHaptics.tap()
                        Task { await vm.connect() }
                    } label: { Label("Retry connection", systemImage: "arrow.clockwise") }
                        .buttonStyle(OrbitPrimaryButtonStyle())
                } else {
                    Button {
                        Task { await vm.wakePC() }
                    } label: {
                        HStack(spacing: 8) {
                            if vm.isWakingUp { ProgressView().tint(palette.onPrimary) } else { Image(systemName: "power") }
                            Text(vm.isWakingUp ? "Waking…" : "Wake PC")
                        }
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    .disabled(vm.isWakingUp)
                }
            }
            .frame(maxWidth: 360)
            .padding(.top, OrbitSpacing.xl)

            if !vm.isDemoMode {
                Button(vm.pcMAC.isEmpty ? "Find my PC" : "Retry connection") {
                    if vm.pcMAC.isEmpty {
                        showsDiscovery = true
                    } else {
                        OrbitHaptics.tap()
                        Task { await vm.connect() }
                    }
                }
                .buttonStyle(OrbitTextButtonStyle())
                .disabled(vm.isWakingUp)
                .padding(.top, OrbitSpacing.xxs)
            }

            if !vm.statusLog.isEmpty, !vm.isDemoMode {
                Text(vm.statusLog)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: 360)
                    .padding(.top, OrbitSpacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, OrbitSpacing.xxl)

        if vm.lastUpdated != nil {
            readings(dimmed: true)
                .padding(.top, OrbitSpacing.xxxl)
        }

        lists
    }

    private var offlineMessage: String {
        if vm.isWakingUp { return "Wake-on-LAN sent. This takes up to half a minute." }
        if vm.isDemoMode { return "The sample PC is asleep. Wake it to see the demo again." }
        if vm.pcMAC.isEmpty { return "Orbit can wake it once it has seen the PC on. Turn it on, then retry." }
        return "Wake it over your network."
    }

    // MARK: Not paired

    private var notPaired: some View {
        VStack(spacing: 0) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(palette.text3)
                .accessibilityHidden(true)
            Text("Pair your PC")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .padding(.top, OrbitSpacing.s)
            Text("Install Orbit PC Companion on Windows, then find the PC on your network with the 6-digit code it shows.")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, OrbitSpacing.xs)
            Button { showsDiscovery = true } label: {
                Label("Find my PC", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(OrbitPrimaryButtonStyle())
            .frame(maxWidth: 360)
            .padding(.top, OrbitSpacing.l)
            ShareLink(
                item: URL(string: "https://github.com/AceDimi2005/Orbit")!,
                subject: Text("Orbit PC Companion for Windows"),
                message: Text("Download the Orbit PC Companion for Windows here: https://github.com/AceDimi2005/Orbit")
            ) {
                Text("Get the PC Companion")
            }
            .buttonStyle(OrbitTextButtonStyle())
            .padding(.top, OrbitSpacing.xxs)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Hides the inline title without changing it, so pages pushed from the PC tab still go "back to PC".
private struct PCHiddenBarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.toolbar(removing: .title)
        } else {
            content.toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
            }
        }
    }
}
