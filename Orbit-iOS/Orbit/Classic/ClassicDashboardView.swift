import SwiftUI

// MARK: - Classic Overview

struct ClassicDashboardView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var pendingAction: ClassicPowerConfirmation?
    @State private var isShowingCustomization = false
    @State private var isShowingPCs = false
    @State private var isShowingDiscovery = false
    @State private var wakePulse = false
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func adaptiveColumns(for availableWidth: CGFloat) -> [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 12)]
        }
        let targetCount: Int
        if availableWidth >= 980 {
            targetCount = 4
        } else if availableWidth >= 640 {
            targetCount = 3
        } else {
            targetCount = vm.dashboardConfiguration.columnCount
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, targetCount))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let isWideScreen = geo.size.width >= 700 || horizontalSizeClass == .regular
                ZStack {
                    ClassicAmbientBackground(isOnline: vm.metrics.isOnline)
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            overviewColumn(width: min(geo.size.width - 36, 1400), isWide: isWideScreen)
                                .frame(maxWidth: 1400)
                                .padding(.horizontal, 18)
                                .padding(.top, 8)
                                .padding(.bottom, 28)
                                .frame(maxWidth: .infinity)
                                .animation(.snappy(duration: 0.35), value: vm.metrics.isOnline)
                                .animation(.snappy(duration: 0.35), value: vm.metrics.activeGame)
                        }
                        .refreshable { await vm.refreshMetrics() }
                        .onChange(of: vm.powerCountdown.countdown) { old, new in
                            guard old == nil, new != nil else { return }
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) {
                                proxy.scrollTo(OrbitPowerCountdown.scrollID, anchor: .top)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Overview")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        OrbitHaptics.press()
                        vm.toggleDynamicIsland()
                    } label: {
                        Image(systemName: vm.isDynamicIslandActive ? "capsule.portrait.tophalf.filled" : "waveform.path.ecg")
                            .foregroundStyle(vm.isDynamicIslandActive ? .mint : .primary)
                            .symbolEffect(.pulse, isActive: vm.isDynamicIslandActive)
                    }
                    .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)
                    .accessibilityLabel(vm.isDynamicIslandActive ? "Stop Live Activity" : "Start Live Activity")

                    Menu {
                        Section("PC Connection") {
                            ForEach(vm.savedPCs) { pc in
                                Button {
                                    vm.selectPC(pc)
                                } label: {
                                    Label(pc.name, systemImage: vm.selectedPCID == pc.id ? "checkmark.circle.fill" : "desktopcomputer")
                                }
                            }
                            Button { isShowingDiscovery = true } label: {
                                Label("Pair New PC…", systemImage: "dot.radiowaves.left.and.right")
                            }
                            Button { isShowingPCs = true } label: {
                                Label("Manage PCs…", systemImage: "list.bullet")
                            }
                        }

                        Section("Dashboard Layout") {
                            Menu("Presets") {
                                Button("Balanced") { vm.dashboardConfiguration = .balanced }
                                Button("Gaming") { vm.dashboardConfiguration = .gaming }
                                Button("Workstation") { vm.dashboardConfiguration = .workstation }
                                Button("Cooling") { vm.dashboardConfiguration = .cooling }
                                Button("All Metrics") { vm.dashboardConfiguration = .allMetrics }
                            }
                            Button { isShowingCustomization = true } label: {
                                Label("Customize Cards…", systemImage: "slider.horizontal.3")
                            }
                        }

                        Section("Quick Actions") {
                            Button {
                                vm.toggleDynamicIsland()
                            } label: {
                                Label(vm.isDynamicIslandActive ? "Stop Live Activity" : "Start Live Activity", systemImage: "capsule.portrait.tophalf.filled")
                            }
                            .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)

                            Button { vm.openDesktopPreview() } label: {
                                Label("Desktop Preview", systemImage: "display")
                            }
                            .disabled(!vm.metrics.isOnline)

                            Menu("Power") {
                                Button("Lock PC", systemImage: "lock") { Task { await vm.sendPowerAction("lock") } }
                                Button("Wake Display", systemImage: "display") { Task { await vm.sendPowerAction("restore_display") } }
                                Divider()
                                Button("Sleep", systemImage: "moon") { pendingAction = .sleep }
                                Button("Restart", systemImage: "arrow.clockwise") { pendingAction = .restart }
                                Button("Shut Down", systemImage: "power", role: .destructive) { pendingAction = .shutdown }
                            }
                            .disabled(!vm.metrics.isOnline)
                        }

                        Divider()
                        Button { vm.isShowingIPConfigSheet = true } label: {
                            Label("Settings…", systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Dashboard Menu")
                }
            }
            .sheet(isPresented: $isShowingCustomization) {
                ClassicDashboardCustomizationView(vm: vm)
            }
            .sheet(isPresented: $isShowingPCs) {
                NavigationStack {
                    ClassicPCProfilesView(vm: vm)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { isShowingPCs = false }
                            }
                        }
                }
                .classicAppearance()
            }
            .sheet(isPresented: $isShowingDiscovery) { PCDiscoveryView(vm: vm) }
            .confirmationDialog(pendingAction?.title ?? "Confirm action", isPresented: Binding(
                get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }
            ), titleVisibility: .visible) {
                if let action = pendingAction {
                    Button(action.button, role: .destructive) {
                        pendingAction = nil
                        OrbitHaptics.warning()
                        Task { await vm.sendPowerAction(action.rawValue) }
                    }
                }
                Button("Cancel", role: .cancel) { pendingAction = nil }
            } message: {
                Text(pendingAction?.message ?? "")
            }
        }
    }

    @ViewBuilder
    private func overviewColumn(width: CGFloat, isWide: Bool) -> some View {
        VStack(spacing: 16) {
            if vm.isDemoMode { previewNotice }
            heroCard
            if vm.metrics.isOnline {
                if vm.powerCountdown.visible() != nil {
                    ClassicPowerCountdownCard(vm: vm).id(OrbitPowerCountdown.scrollID)
                }
                if vm.dashboardConfiguration.showsGame, let game = vm.metrics.activeGame {
                    activeGameCard(game)
                }
                if vm.metrics.telemetryAvailable == false {
                    ClassicNotice(
                        title: "Syncing sensors…",
                        message: "Collecting the first readings from your PC. Cards appear as soon as the agent reports them.",
                        icon: "waveform.path.ecg",
                        tint: theme.classicAccent
                    )
                } else {
                    metricsGrid(width: width)
                }
                if isWide && vm.dashboardConfiguration.showsVolume && vm.dashboardConfiguration.showsQuickControls {
                    HStack(spacing: 14) {
                        volumeCard.frame(maxWidth: .infinity, maxHeight: .infinity)
                        powerCard.frame(maxWidth: .infinity)
                    }
                } else {
                    if vm.dashboardConfiguration.showsVolume { volumeCard }
                    if vm.dashboardConfiguration.showsQuickControls { powerCard }
                }
                if vm.dashboardConfiguration.showsSpecifications { specsLink }
            } else {
                offlineCard
                if vm.dashboardConfiguration.showsSpecifications { specsLink }
            }
        }
    }

    private var previewNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.orange)
            Text("Demo Mode · Sample data")
                .font(.caption.weight(.semibold))
            Spacer()
            Button("Connect PC") {
                vm.setDemoMode(false)
                isShowingDiscovery = true
            }
            .buttonStyle(ClassicGlassButtonStyle(tint: .orange, cornerRadius: 20))
            .font(.caption.weight(.bold))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .classicLiquidGlass(cornerRadius: 16, tint: .orange)
    }

    // MARK: Hero

    private var statusTint: Color {
        if vm.isDemoMode { return .orange }
        return vm.metrics.isOnline ? .mint : .orange
    }

    private var statusText: String {
        if vm.isDemoMode { return "Demo" }
        if vm.isWakingUp { return "Waking…" }
        if vm.metrics.isOnline, vm.metrics.sessionLocked == true { return "Locked" }
        return vm.metrics.isOnline ? "Online" : "Offline"
    }

    private var heroCard: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    ClassicRingGauge(
                        progress: vm.metrics.isOnline && vm.metrics.telemetryAvailable != false ? vm.metrics.cpuUsage / 100 : nil,
                        lineWidth: 5,
                        tint: theme.classicAccent
                    )
                    .frame(width: 58, height: 58)
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(vm.metrics.isOnline ? AnyShapeStyle(theme.classicHeroGradient) : AnyShapeStyle(Color.secondary))
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    Menu {
                        ForEach(vm.savedPCs) { pc in
                            Button {
                                vm.selectPC(pc)
                            } label: {
                                Label(pc.name, systemImage: vm.selectedPCID == pc.id ? "checkmark.circle.fill" : "desktopcomputer")
                            }
                        }
                        Divider()
                        Button { isShowingDiscovery = true } label: {
                            Label("Pair New PC…", systemImage: "plus.circle")
                        }
                        Button { isShowingPCs = true } label: {
                            Label("Manage PCs…", systemImage: "list.bullet")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(vm.isConfigured || vm.isDemoMode ? vm.metrics.hostname : "Select PC")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .accessibilityLabel(vm.isConfigured || vm.isDemoMode ? vm.metrics.hostname : "Select PC")
                    .accessibilityHint("Switches the connected PC")

                    ClassicStatusPill(text: statusText, tint: statusTint, pulsing: vm.metrics.isOnline && !vm.isDemoMode)
                }

                Spacer(minLength: 4)

                VStack(spacing: 8) {
                    heroIconButton(
                        icon: vm.isDynamicIslandActive ? "capsule.portrait.tophalf.filled" : "capsule.portrait",
                        tint: vm.isDynamicIslandActive ? .mint : theme.classicAccent,
                        active: vm.isDynamicIslandActive,
                        label: vm.isDynamicIslandActive ? "Stop Live Activity" : "Start Live Activity"
                    ) {
                        OrbitHaptics.press()
                        vm.toggleDynamicIsland()
                    }
                    .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)
                    .opacity(!vm.isDynamicIslandActive && !vm.metrics.isOnline ? 0.4 : 1)

                    heroIconButton(icon: "slider.horizontal.3", tint: theme.classicAccent, active: false, label: "Customize cards") {
                        isShowingCustomization = true
                    }
                }
            }

            if vm.metrics.isOnline && !vm.isDemoMode {
                heroStatsStrip
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 24, tint: theme.classicAccent, elevated: true)
    }

    private var heroStatsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                heroStat("Ping", value: pingText)
                heroStatDivider
                heroStat("Uptime", value: vm.metrics.telemetryAvailable != false ? vm.metrics.formattedUptime : "—")
                heroStatDivider
                heroStat(
                    "Link",
                    value: vm.usingSecondaryAddress ? "Remote" : (vm.hasSecureConnection ? "Secure" : "HTTP"),
                    icon: vm.usingSecondaryAddress ? "point.3.connected.trianglepath.dotted" : (vm.hasSecureConnection ? "lock.fill" : "lock.open.fill")
                )
                heroStatDivider
                heroStat("Agent", value: OrbitCompanionVersion.compact(vm.metrics.agentVersion) ?? "—")
            }
            .padding(.vertical, 9)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 1))

            if let source = vm.metrics.sensorSource, !source.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.classicAccent.opacity(0.8))
                    Text("Sensors")
                        .foregroundStyle(.white.opacity(0.45))
                    Text(source)
                        .foregroundStyle(.white.opacity(0.75))
                        .truncationMode(.middle)
                }
                .font(.system(.caption2, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 4)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var pingText: String {
        let ms = vm.pingMs
        guard ms > 0 else { return "—" }
        return ms >= 1000 ? String(format: "%.1f s", Double(ms) / 1000) : "\(ms) ms"
    }

    private func heroStat(_ label: String, value: String, icon: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 3) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.classicAccent.opacity(0.9))
                }
                Text(value)
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.92))
                    .contentTransition(.numericText())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private var heroStatDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .frame(width: 1, height: 22)
    }

    private func heroIconButton(icon: String, tint: Color, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(active ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.white.opacity(0.07)), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(active ? 0.25 : 0.08), lineWidth: 1))
                .foregroundStyle(active ? Color.black.opacity(0.85) : tint)
        }
        .buttonStyle(.classicPressable)
        .accessibilityLabel(label)
    }

    // MARK: Metrics

    @ViewBuilder
    private func metricsGrid(width: CGFloat) -> some View {
        if vm.dashboardConfiguration.orderedVisibleMetrics.isEmpty {
            Button { isShowingCustomization = true } label: {
                ClassicNotice(title: "No cards selected", message: "Tap to choose which hardware metrics appear here.", icon: "slider.horizontal.3", tint: theme.classicAccent)
            }
            .buttonStyle(.classicPressable)
        } else {
            LazyVGrid(columns: adaptiveColumns(for: width), spacing: 12) {
                ForEach(vm.dashboardConfiguration.orderedVisibleMetrics) { metric in
                    metricCard(metric)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.3), value: vm.dashboardConfiguration.orderedVisibleMetrics)
        }
    }

    @ViewBuilder
    private func metricCard(_ metric: DashboardMetric) -> some View {
        let series = vm.history.series(for: metric)
        switch metric {
        case .cpuLoad:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.componentName("cpu", detected: vm.metrics.cpuName),
                valueText: classicPercent(vm.metrics.cpuUsage), progress: vm.metrics.cpuUsage / 100,
                icon: metric.symbol, accent: metric.classicAccent,
                detail: cpuDetail, history: series, showsRing: true
            )
        case .gpuLoad:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.componentName("gpu", detected: vm.metrics.gpuName),
                valueText: vm.metrics.gpuUsage.map(classicPercent) ?? "—", progress: vm.metrics.gpuUsage.map { $0 / 100 },
                icon: metric.symbol, accent: metric.classicAccent, detail: gpuDetail, history: series, showsRing: true
            )
        case .memory:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.componentName("memory", detected: "System RAM"),
                valueText: vm.metrics.ramTotalGB > 0 ? "\(classicDecimal(vm.metrics.ramUsedGB)) GB" : "—",
                progress: vm.metrics.ramTotalGB > 0 ? vm.metrics.ramUsedGB / vm.metrics.ramTotalGB : nil,
                icon: metric.symbol, accent: metric.classicAccent,
                detail: vm.metrics.ramTotalGB > 0 ? "of \(classicDecimal(vm.metrics.ramTotalGB, digits: 0)) GB · \(classicPercent(vm.metrics.ramUsedGB / vm.metrics.ramTotalGB * 100))" : nil,
                history: series, showsRing: true
            )
        case .storage:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.componentName("storage", detected: vm.specs?.disks.first?.name ?? "System Drive"),
                valueText: vm.metrics.ssdTotalTB > 0 ? "\(classicDecimal(vm.metrics.ssdUsedTB, digits: 2)) TB" : "—",
                progress: vm.metrics.ssdTotalTB > 0 ? vm.metrics.ssdUsedTB / vm.metrics.ssdTotalTB : nil,
                icon: metric.symbol, accent: metric.classicAccent,
                detail: vm.metrics.ssdTotalTB > 0 ? "of \(classicDecimal(vm.metrics.ssdTotalTB, digits: 2)) TB · \(classicDecimal(max(0, vm.metrics.ssdTotalTB - vm.metrics.ssdUsedTB), digits: 2)) TB free" : nil,
                showsRing: true
            )
        case .vram:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.componentName("gpu", detected: vm.metrics.gpuName),
                valueText: vm.metrics.vramUsedGB.map { "\(classicDecimal($0)) GB" } ?? "—",
                progress: vramProgress, icon: metric.symbol, accent: metric.classicAccent,
                detail: vramDetail, history: series, showsRing: true
            )
        case .cpuPower:
            sensorCard(metric, value: vm.metrics.cpuPowerWatts, unit: "W",
                       subtitle: vm.componentName("cpu", detected: vm.metrics.cpuName),
                       detail: "Package power",
                       progress: vm.metrics.cpuPowerWatts.map { min(max($0 / 200.0, 0.04), 1) }, history: series)
        case .gpuPower:
            sensorCard(metric, value: vm.metrics.gpuPowerWatts, unit: "W",
                       subtitle: vm.componentName("gpu", detected: vm.metrics.gpuName),
                       detail: "Board power",
                       progress: vm.metrics.gpuPowerWatts.map { min(max($0 / 400.0, 0.04), 1) }, history: series)
        case .cpuTemperature:
            sensorCard(metric, value: vm.metrics.cpuTemp, unit: "°C",
                       subtitle: vm.componentName("cpu", detected: vm.metrics.cpuName),
                       detail: vm.metrics.sensorSource ?? "Core sensor",
                       progress: vm.metrics.cpuTemp.map { min(max(($0 - 25.0) / 70.0, 0.05), 1) }, history: series)
        case .gpuTemperature:
            sensorCard(metric, value: vm.metrics.gpuTemp, unit: "°C",
                       subtitle: vm.componentName("gpu", detected: vm.metrics.gpuName),
                       detail: vm.metrics.gpuSource ?? "GPU thermal",
                       progress: vm.metrics.gpuTemp.map { min(max(($0 - 25.0) / 70.0, 0.05), 1) }, history: series)
        case .coolantTemperature:
            sensorCard(metric, value: vm.metrics.liquidTemp, unit: "°C",
                       subtitle: vm.componentName("cooler", detected: vm.metrics.coolerName),
                       detail: "Coolant loop",
                       progress: vm.metrics.liquidTemp.map { min(max(($0 - 20.0) / 30.0, 0.05), 1) })
        case .cpuClock:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.componentName("cpu", detected: vm.metrics.cpuName),
                valueText: vm.metrics.cpuClockMHz.map { "\(classicDecimal($0 / 1000, digits: 2)) GHz" } ?? "—",
                progress: vm.metrics.cpuClockMHz.map { min(max($0 / 5800.0, 0.1), 1) },
                icon: metric.symbol, accent: metric.classicAccent,
                detail: vm.metrics.cpuClockSource, history: series
            )
        case .network:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.metrics.networkInterface ?? "Network",
                valueText: transferRate(vm.metrics.networkDownloadMBps), progress: nil,
                icon: metric.symbol, accent: metric.classicAccent,
                detail: vm.metrics.networkUploadMBps.map { "↑ \(transferRate($0))" }, history: series
            )
        case .diskActivity:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: "Disk Throughput",
                valueText: transferRate(vm.metrics.diskReadMBps), progress: nil,
                icon: metric.symbol, accent: metric.classicAccent,
                detail: vm.metrics.diskWriteMBps.map { "Write \(transferRate($0))" }, history: series
            )
        case .uptime:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: "Active session",
                valueText: vm.metrics.formattedUptime, progress: nil,
                icon: metric.symbol, accent: metric.classicAccent,
                detail: vm.lastUpdated.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" }
            )
        case .fps:
            ClassicHardwareMetricCard(
                title: metric.title, subtitle: vm.metrics.activeGame ?? "No active game",
                valueText: vm.metrics.fps.map { "\(Int($0.rounded())) FPS" } ?? "—",
                progress: vm.metrics.fps.map { min(max($0 / 165.0, 0.05), 1) },
                icon: metric.symbol, accent: metric.classicAccent,
                detail: fpsDetail, history: series
            )
        case .cpuFan:
            sensorCard(metric, value: vm.metrics.cpuFanRPM, unit: "RPM", subtitle: "CPU Cooler", detail: nil,
                       progress: vm.metrics.cpuFanRPM.map { min(max($0 / 2400.0, 0.05), 1) })
        case .gpuFan:
            sensorCard(metric, value: vm.metrics.gpuFanPercent, unit: "%", subtitle: vm.componentName("gpu", detected: vm.metrics.gpuName), detail: nil,
                       progress: vm.metrics.gpuFanPercent.map { min(max($0 / 100.0, 0), 1) })
        }
    }

    private func sensorCard(_ metric: DashboardMetric, value: Double?, unit: String, subtitle: String, detail: String?, progress: Double? = nil, history: [Double] = []) -> some View {
        ClassicHardwareMetricCard(
            title: metric.title,
            subtitle: subtitle,
            valueText: value.map { "\(Int($0.rounded()))\(unit == "°C" || unit == "%" ? "" : " ")\(unit)" } ?? "—",
            progress: progress,
            icon: metric.symbol,
            accent: metric.classicAccent,
            detail: value == nil ? nil : detail,
            history: history
        )
    }

    private var vramProgress: Double? {
        guard let used = vm.metrics.vramUsedGB, let total = vm.metrics.vramTotalGB, total > 0 else { return nil }
        return used / total
    }

    private var vramDetail: String? {
        guard let used = vm.metrics.vramUsedGB else { return nil }
        if let total = vm.metrics.vramTotalGB, total > 0 { return "of \(classicDecimal(total)) GB · \(classicPercent(used / total * 100))" }
        return nil
    }

    private func transferRate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        if value >= 1 { return "\(classicDecimal(value)) MB/s" }
        if value >= 0.001 { return "\(classicDecimal(value * 1000, digits: 1)) KB/s" }
        return "\(classicDecimal(value * 1_000_000, digits: 0)) B/s"
    }

    private var cpuDetail: String? {
        var parts: [String] = []
        if let temperature = vm.metrics.cpuTemp { parts.append("\(Int(temperature))°C") }
        if let clock = vm.metrics.cpuClockMHz { parts.append("\(classicDecimal(clock / 1000, digits: 2)) GHz") }
        if let watts = vm.metrics.cpuPowerWatts { parts.append("\(Int(watts)) W") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var gpuDetail: String? {
        var parts: [String] = []
        if let temperature = vm.metrics.gpuTemp { parts.append("\(Int(temperature))°C") }
        if let watts = vm.metrics.gpuPowerWatts { parts.append("\(Int(watts)) W") }
        if let fan = vm.metrics.gpuFanPercent { parts.append("Fan \(Int(fan))%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var fpsDetail: String? {
        guard let fps = vm.metrics.fps, fps > 0 else { return vm.metrics.fpsSource }
        let frametime = classicDecimal(1000 / fps, digits: 1)
        if let source = vm.metrics.fpsSource { return "\(frametime) ms · \(source)" }
        return "\(frametime) ms frametime"
    }

    private var gameTint: Color { theme.classicIsFlat ? theme.classicAccent : .mint }

    private func activeGameCard(_ title: String) -> some View {
        HStack(spacing: 12) {
            ClassicIconBadge(systemName: "gamecontroller.fill", tint: gameTint, size: 40, filled: true)
            VStack(alignment: .leading, spacing: 3) {
                Text("PLAYING NOW")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(gameTint)
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                if let fps = vm.metrics.fps, fps > 0 {
                    Text("\(classicDecimal(1000 / fps, digits: 1)) ms frametime\(vm.metrics.fpsSource.map { " · \($0)" } ?? "")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            ZStack(alignment: .trailing) {
                if vm.history.fps.count >= 3 {
                    ClassicSparkline(values: vm.history.fps, tint: gameTint, lineWidth: 1.5)
                        .frame(width: 92, height: 30)
                        .opacity(0.6)
                }
                if let fps = vm.metrics.fps {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(fps.rounded()))")
                            .font(.system(size: 28, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(gameTint)
                            .contentTransition(.numericText())
                            .shadow(color: reduceGlow || theme.classicIsFlat ? .clear : gameTint.opacity(0.45), radius: 10)
                        Text("FPS")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("FPS —")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(15)
        .classicLiquidGlass(cornerRadius: 20, tint: gameTint)
    }

    private var specsLink: some View {
        NavigationLink { ClassicFullSpecsView(vm: vm) } label: {
            HStack(spacing: 12) {
                ClassicIconBadge(systemName: "cpu", tint: theme.classicAccent, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hardware Specifications")
                        .font(.subheadline.weight(.semibold))
                    Text(specsSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(14)
            .classicLiquidGlass(cornerRadius: 18)
        }
        .buttonStyle(.classicPressable)
    }

    private var specsSummary: String {
        if let specs = vm.specs {
            let parts = [specs.cpu.name, specs.gpus.first?.name].compactMap { $0 }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        }
        return vm.metrics.isOnline ? "CPU, GPU, memory, board, storage & network" : "Last detected hardware"
    }

    private var volumeCard: some View {
        HStack(spacing: 12) {
            Button {
                OrbitHaptics.tap()
                Task { await vm.sendPowerAction("mute") }
            } label: {
                ClassicIconBadge(
                    systemName: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    tint: vm.metrics.isMuted ? .orange : theme.classicAccent,
                    size: 38
                )
            }
            .buttonStyle(.classicPressable)
            .accessibilityLabel(vm.metrics.isMuted ? "Unmute PC" : "Mute PC")

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("PC Volume")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Text(vm.metrics.volumeAvailable == false ? "—" : (vm.metrics.isMuted ? "Muted" : "\(Int(vm.metrics.volume))%"))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(vm.metrics.isMuted ? .orange : .white)
                        .contentTransition(.numericText())
                }
                Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100, step: 1) { editing in
                    vm.isDraggingVolume = editing
                    if !editing { OrbitHaptics.tap() }
                }
                .tint(vm.metrics.isMuted ? .orange : theme.classicAccent)
                .accessibilityLabel("PC volume")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .classicLiquidGlass(cornerRadius: 20)
        .disabled(!vm.metrics.isOnline || vm.metrics.volumeAvailable == false)
    }

    private var powerCard: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 2 : 3), spacing: 10) {
            ClassicActionTile(title: "Lock", icon: "lock.fill", tint: theme.classicAccent) { Task { await vm.sendPowerAction("lock") } }
            ClassicActionTile(title: "Display", icon: "display", tint: theme.classicAccent) { Task { await vm.sendPowerAction("restore_display") } }
            ClassicActionTile(title: "Preview", icon: "rectangle.on.rectangle", tint: theme.classicAccent) { vm.openDesktopPreview() }
            ClassicActionTile(title: "Sleep", icon: "moon.fill", tint: theme.classicAccent) { pendingAction = .sleep }
            ClassicActionTile(title: "Restart", icon: "arrow.clockwise", tint: .orange) { pendingAction = .restart }
            ClassicActionTile(title: "Shut Down", icon: "power", tint: .orange) { pendingAction = .shutdown }
        }
        .padding(12)
        .classicLiquidGlass(cornerRadius: 20)
        .disabled(!vm.metrics.isOnline)
    }

    private var offlineCard: some View {
        VStack(spacing: 20) {
            Button {
                OrbitHaptics.press()
                Task { await vm.wakePC() }
            } label: {
                ZStack {
                    if !reduceMotion && !reduceGlow {
                        Circle()
                            .strokeBorder(theme.classicAccent.opacity(0.35), lineWidth: 1.5)
                            .frame(width: 104, height: 104)
                            .scaleEffect(wakePulse ? 1.35 : 1)
                            .opacity(wakePulse ? 0 : 0.8)
                    }
                    Circle()
                        .fill(theme.classicAccent.opacity(0.10))
                        .frame(width: 104, height: 104)
                    Circle()
                        .strokeBorder(theme.classicHeroGradient, lineWidth: 1.5)
                        .frame(width: 104, height: 104)
                    if vm.isWakingUp {
                        ProgressView().controlSize(.large).tint(theme.classicAccent)
                    } else {
                        Image(systemName: "power")
                            .font(.system(size: 36, weight: .medium))
                            .foregroundStyle(theme.classicHeroGradient)
                            .shadow(color: reduceGlow ? .clear : theme.classicAccent.opacity(0.6), radius: 14)
                    }
                }
            }
            .buttonStyle(.classicPressable)
            .disabled(vm.isWakingUp || !vm.isConfigured || vm.pcMAC.isEmpty)
            .accessibilityLabel("Wake PC")
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) { wakePulse = true }
            }

            VStack(spacing: 5) {
                Text(vm.isWakingUp ? "Waking PC…" : (vm.isConfigured ? "PC Offline" : "Pair Your PC"))
                    .font(.title3.weight(.bold))
                Text(
                    vm.isConfigured
                        ? (vm.pcMAC.isEmpty ? "Connect once while the PC is on to save its MAC address for Wake-on-LAN." : "Tap the power ring to send Wake-on-LAN, or retry the connection.")
                        : "Pair over your local network with the 6-digit code shown on Windows."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            }

            HStack(spacing: 10) {
                Button {
                    isShowingDiscovery = true
                } label: {
                    Label(vm.isConfigured ? "Find PC" : "Find my PC", systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(ClassicProminentButtonStyle(colors: theme.classicHeroGradientColors))
                .frame(maxWidth: 220)

                if vm.isConfigured {
                    Button {
                        OrbitHaptics.tap()
                        Task { await vm.connect() }
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 16))
                } else {
                    ShareLink(
                        item: URL(string: "https://github.com/AceDimi2005/Orbit")!,
                        subject: Text("Orbit PC Companion for Windows"),
                        message: Text("Download the Orbit PC Companion for Windows here: https://github.com/AceDimi2005/Orbit")
                    ) {
                        Label("Get PC App", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 16))
                }
            }

            if !vm.statusLog.isEmpty && vm.isConfigured {
                Text(vm.statusLog)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: 420)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .classicLiquidGlass(cornerRadius: 24, tint: theme.classicAccent, elevated: true)
    }
}

// MARK: - Classic Dashboard Customization

struct ClassicDashboardCustomizationView: View {
    @ObservedObject var vm: OrbitViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitTheme) private var theme
    @State private var draft: DashboardConfiguration

    init(vm: OrbitViewModel) {
        self.vm = vm
        _draft = State(initialValue: vm.dashboardConfiguration)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            presetButton("Balanced", icon: "square.grid.2x2", configuration: .balanced)
                            presetButton("Gaming", icon: "gamecontroller", configuration: .gaming)
                            presetButton("Work", icon: "hammer", configuration: .workstation)
                            presetButton("Cooling", icon: "fanblades", configuration: .cooling)
                            presetButton("All", icon: "rectangle.grid.3x2", configuration: .allMetrics)
                        }
                        .padding(.horizontal, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))

                    Picker("Grid Layout", selection: $draft.columnCount) {
                        Text("1 Column").tag(1)
                        Text("2 Columns").tag(2)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Presets")
                }
                .classicRow()

                Section {
                    ForEach(draft.metricOrder) { metric in
                        let visible = draft.visibleMetrics.contains(metric)
                        HStack(spacing: 12) {
                            ClassicIconBadge(systemName: metric.symbol, tint: metric.classicAccent, size: 30)
                                .opacity(visible ? 1 : 0.5)
                            Text(metric.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(visible ? .white : .secondary)
                            Spacer(minLength: 4)
                            Button {
                                OrbitHaptics.selection()
                                withAnimation(.snappy) { draft.setVisible(metric, !visible) }
                            } label: {
                                Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(visible ? theme.classicAccent : .secondary)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(visible ? "Hide \(metric.title)" : "Show \(metric.title)")
                        }
                    }
                    .onMove { source, destination in draft.metricOrder.move(fromOffsets: source, toOffset: destination) }
                } header: {
                    HStack {
                        Text("Cards")
                        Spacer()
                        Text("\(draft.orderedVisibleMetrics.count) active")
                    }
                } footer: {
                    Text("Drag to reorder. Cards for sensors your PC does not report show “—” instead of estimated values.")
                }
                .classicRow()

                Section("Sections") {
                    Toggle("Active Game Banner", isOn: $draft.showsGame)
                    Toggle("Volume Slider", isOn: $draft.showsVolume)
                    Toggle("Quick Power Bar", isOn: $draft.showsQuickControls)
                    Toggle("Hardware Specs Link", isOn: $draft.showsSpecifications)
                }
                .classicRow()
            }
            .classicListChrome()
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Overview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        OrbitHaptics.success()
                        vm.dashboardConfiguration = draft
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .classicAppearance()
        .preferredColorScheme(.dark)
    }

    private func presetButton(_ title: String, icon: String, configuration: DashboardConfiguration) -> some View {
        let selected = draft.orderedVisibleMetrics == configuration.orderedVisibleMetrics
            && draft.columnCount == configuration.columnCount
        return Button {
            OrbitHaptics.selection()
            withAnimation(.snappy) { draft = configuration }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.caption2.weight(.bold))
            }
            .frame(width: 78, height: 64)
            .foregroundStyle(selected ? Color.black.opacity(0.85) : .white)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? AnyShapeStyle(theme.classicHeroGradient) : AnyShapeStyle(Color.white.opacity(0.05)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? theme.classicAccent.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.borderless)
    }
}

extension DashboardMetric {
    var classicAccent: Color {
        switch self {
        case .cpuLoad, .cpuTemperature, .cpuClock, .cpuFan: return .cyan
        case .gpuLoad, .gpuTemperature, .gpuFan, .fps: return .mint
        case .memory, .vram: return Color(red: 0.68, green: 0.65, blue: 0.98)
        case .storage, .diskActivity, .cpuPower, .gpuPower: return Color(red: 0.97, green: 0.73, blue: 0.44)
        case .coolantTemperature, .network, .uptime: return Color(red: 0.48, green: 0.72, blue: 1)
        }
    }
}

/// Windows' 30-second warning after Shut Down or Restart, counting down, with Cancel while it runs.
private struct ClassicPowerCountdownCard: View {
    @ObservedObject var vm: OrbitViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let countdown = vm.powerCountdown.visible(at: context.date) {
                let running = countdown.isRunning(at: context.date)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        ClassicIconBadge(systemName: countdown.symbol, tint: .orange, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(countdown.summary(at: context.date))
                                .font(.headline.monospacedDigit())
                                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                            Text(countdown.detail(at: context.date))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(countdown.spokenSummary(at: context.date))
                        .accessibilityHint(countdown.detail(at: context.date))
                        Spacer(minLength: 8)
                        if running {
                            Button {
                                OrbitHaptics.press()
                                Task {
                                    if await vm.cancelPowerCountdown() {
                                        OrbitHaptics.success()
                                    } else {
                                        OrbitHaptics.warning()
                                    }
                                }
                            } label: {
                                if vm.isCancellingPower {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Cancel")
                                }
                            }
                            .buttonStyle(ClassicGlassButtonStyle(tint: .orange, cornerRadius: 14))
                            .disabled(vm.isCancellingPower)
                            .accessibilityLabel(countdown.cancelTitle)
                        }
                    }
                    if let error = vm.powerCancelError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .classicLiquidGlass(cornerRadius: 18, tint: .orange)
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: running)
            }
        }
    }
}

private enum ClassicPowerConfirmation: String {
    case sleep, restart, shutdown
    var title: String {
        switch self {
        case .sleep: return "Put your PC to sleep?"
        case .restart: return "Restart your PC?"
        case .shutdown: return "Shut down your PC?"
        }
    }
    var button: String {
        switch self {
        case .sleep: return "Sleep PC"
        case .restart: return "Restart PC"
        case .shutdown: return "Shut down PC"
        }
    }
    var message: String {
        self == .sleep ? "Wake-on-LAN must be enabled to wake the PC remotely." : "Save your open work on the PC before continuing."
    }
}
