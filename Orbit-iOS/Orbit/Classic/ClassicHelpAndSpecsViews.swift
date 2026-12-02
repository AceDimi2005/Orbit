import SwiftUI

// MARK: - Classic Apple Watch Help

struct ClassicAppleWatchHelpView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var watchBridge = OrbitWatchBridge.shared
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir

    var body: some View {
        ZStack {
            ClassicAmbientBackground(isOnline: vm.metrics.isOnline)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard

                    featureCard(
                        title: "Wrist Motion Air Mouse (Gyro Cursor)",
                        subtitle: "Move the PC cursor with your wrist",
                        icon: "gyroscope",
                        tint: .cyan,
                        points: [
                            "Open Orbit on Apple Watch and swipe to the Air Mouse page.",
                            "Tap Start Gyro and tilt or rotate your wrist to move the Windows cursor in real time.",
                            "Switch between Gyro Glide (velocity) and Laser Pointer (calibrated screen mapping) modes.",
                            "Turn the Digital Crown to scroll, and tap Left, Right, Double, or Drag Hold."
                        ]
                    )

                    featureCard(
                        title: "Power On, Shut Down & Quick Actions",
                        subtitle: "Full PC power & desktop shortcuts on your wrist",
                        icon: "power.circle.fill",
                        tint: .green,
                        points: [
                            "Power On (Wake-on-LAN) works both directly over Watch Wi-Fi and through your iPhone.",
                            "Trigger Shut Down, Sleep, Restart, or Lock Workstation with confirmation and wrist haptics.",
                            "Use Desktop Shortcuts on your wrist: Show Desktop, Task View, Alt+Tab, Screenshot, and Toggle HDR."
                        ]
                    )

                    featureCard(
                        title: "Presentation Remote",
                        subtitle: "Change slides from your wrist",
                        icon: "rectangle.inset.filled.and.person.filled",
                        tint: .yellow,
                        points: [
                            "Swipe to the Present page: tap for the next slide, or turn the Digital Crown one step forward or back.",
                            "See slide x of y and your talk time. Under More, turn on a tap on your wrist every few minutes (with Silent Mode on, it makes no sound).",
                            "It works through your iPhone, or straight to the PC over the Watch's Wi-Fi."
                        ]
                    )

                    featureCard(
                        title: "Live Activities & Watch Face Complications",
                        subtitle: "Smart Stack & Watch Face gauges",
                        icon: "applewatch.watchface",
                        tint: .purple,
                        points: [
                            "When you start an Orbit Live Activity on iPhone, it automatically appears in your Apple Watch Smart Stack with live CPU/GPU/FPS metrics and Power On / Shut Down buttons.",
                            "Add Orbit Complications (Circular, Corner, Rectangular, Inline) to any Watch Face to see live telemetry or wake your PC with one tap.",
                            "The Watch follows your iPhone theme (\(theme.classicTitle)) automatically."
                        ]
                    )
                }
                .frame(maxWidth: 900)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Apple Watch")
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ClassicIconBadge(systemName: "applewatch.radiowaves.left.and.right", tint: .green, size: 46, filled: watchBridge.isWatchReachable)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Orbit for Apple Watch")
                        .font(.headline.weight(.bold))
                    HStack(spacing: 6) {
                        ClassicStatusPill(
                            text: watchStatusTitle,
                            tint: watchBridge.isWatchReachable ? .mint : (watchBridge.isWatchPaired ? .green : .secondary),
                            pulsing: watchBridge.isWatchReachable
                        )
                        if watchBridge.isWatchAppInstalled {
                            ClassicStatChip(label: "App", value: "Installed")
                        }
                    }
                }
                Spacer()
                Button {
                    OrbitHaptics.tap()
                    watchBridge.pushStateToWatch(force: true)
                } label: {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 20))
            }
            Text(watchStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let lastSync = watchBridge.lastWatchSync {
                Text("Last synced \(lastSync.formatted(date: .omitted, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 20, tint: .green, elevated: true)
    }

    private var watchStatusTitle: String {
        if watchBridge.isWatchReachable { return "Reachable" }
        if watchBridge.isWatchPaired { return "Paired" }
        return "Not paired"
    }

    private var watchStatusText: String {
        if !watchBridge.isWatchSupported {
            return "WatchConnectivity ready · automatic LAN & Bluetooth sync"
        }
        if watchBridge.isWatchReachable {
            return "Connected & reachable · telemetry, games and PC profiles are relayed live."
        }
        if watchBridge.isWatchPaired {
            return "Apple Watch paired · background context synced; open Orbit on the Watch for live relay."
        }
        return "Pair an Apple Watch with this iPhone to use Air Mouse, power controls and complications."
    }

    private func featureCard(title: String, subtitle: String, icon: String, tint: Color, points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ClassicIconBadge(systemName: icon, tint: tint, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(tint)
                            .frame(width: 18, height: 18)
                            .background(tint.opacity(0.14), in: Circle())
                        Text(point)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.86))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .classicLiquidGlass(cornerRadius: 20, tint: tint)
    }
}

// MARK: - Classic Widgets & Siri Help

struct ClassicWidgetHelpView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var pairedPCs: [OrbitWidgetConnection] = []
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        List {
            Section("Home & Lock Screen Widgets") {
                widgetRow("Power & Quick Controls", detail: "Interactive Power On (Wake), Sleep & Shut Down buttons directly on Home Screen", icon: "power.circle.fill", tint: .green)
                widgetRow("PC Overview & Gaming", detail: "CPU, GPU, RAM, VRAM, FPS & temps with On/Off buttons (Small, Medium, Large)", icon: "desktopcomputer", tint: theme.classicAccent)
                widgetRow("Specialty Panels", detail: "Dedicated Power, Temperatures, Cooling, Storage & Network widgets", icon: "bolt.fill", tint: .orange)
                widgetRow("Single PC Metric", detail: "Pick any 1 of 18 sensors for Home or Lock Screen", icon: "waveform.path.ecg", tint: .purple)
                widgetRow("Buttons", detail: "Run 4 or 8 of your Orbit buttons from the Home Screen; on iOS 18 add the Orbit Button control to Control Center", icon: "square.grid.3x2.fill", tint: .pink)
            }
            .classicRow()

            Section("Control Center & Siri (iOS 18+)") {
                widgetRow("Control Center Buttons", detail: "Swipe down Control Center → tap + → Add a Control → search Orbit to add Power On, Sleep, or Shut Down buttons", icon: "switch.2", tint: .mint)
                widgetRow("Siri & Shortcuts", detail: "Say \"Hey Siri, power on my PC with Orbit\", \"Lock my PC with Orbit\" or \"How is my PC doing in Orbit\"", icon: "mic.fill", tint: .pink)
            }
            .classicRow()

            OrbitShortcutsHelpSections()

            Section("Paired PCs for Widgets") {
                ForEach(pairedPCs) { pc in
                    Label(pc.name, systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.mint)
                }
                if pairedPCs.isEmpty {
                    Text("Pair a PC to enable automatic widget access.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task {
                        await vm.prepareWidgetAccess()
                        pairedPCs = OrbitWidgetConnectionStore.connections()
                    }
                } label: {
                    HStack {
                        Label(vm.isLoadingWidgetToken ? "Syncing…" : "Sync Widget Credentials", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if vm.isLoadingWidgetToken { ProgressView() }
                    }
                }
                .disabled(!vm.metrics.isOnline || vm.isDemoMode || vm.isLoadingWidgetToken)
                if let error = vm.widgetSetupError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
            .classicRow()

            Section("Quick Tip") {
                Text("Long-press any Orbit widget and tap Edit Widget to switch between paired PCs or change its colour theme.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .classicRow()
        }
        .classicListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Widgets & Siri")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { pairedPCs = OrbitWidgetConnectionStore.connections() }
        .classicAppearance()
    }

    private func widgetRow(_ title: String, detail: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            ClassicIconBadge(systemName: icon, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Classic Hardware Specifications

struct ClassicFullSpecsView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var showNames = false
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    ClassicIconBadge(systemName: vm.metrics.isOnline ? "checkmark.seal.fill" : "clock", tint: vm.metrics.isOnline ? .mint : .secondary, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.isDemoMode ? "Demo Hardware" : (vm.metrics.isOnline ? "Detected Hardware" : "Cached Hardware"))
                            .font(.subheadline.weight(.semibold))
                        if let source = vm.specs?.source {
                            Text(source).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Rename") { showNames = true }
                        .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 20))
                        .font(.caption.weight(.bold))
                }
            }
            .classicRow(tint: theme.classicAccent)

            if let specs = vm.specs {
                inventory(specs)
            } else if vm.isLoadingSpecs {
                Section { HStack { ProgressView(); Text("Reading hardware…").padding(.leading, 8) } }
                    .classicRow()
            } else {
                Section {
                    ClassicEmptyState(
                        icon: "cpu",
                        title: "No Specs Loaded",
                        message: vm.specsError ?? "Connect to your PC to read hardware specifications.",
                        tint: theme.classicAccent
                    )
                }
                .classicRow()
            }
        }
        .classicListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Specifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await vm.fetchSpecs() } } label: {
                    if vm.isLoadingSpecs { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(vm.isLoadingSpecs || !vm.metrics.isOnline)
                .accessibilityLabel("Refresh PC specifications")
            }
        }
        .sheet(isPresented: $showNames) { ComponentNamesView(vm: vm) }
        .task { if vm.specs == nil && vm.metrics.isOnline { await vm.fetchSpecs() } }
        .refreshable { if vm.metrics.isOnline { await vm.fetchSpecs() } }
    }

    @ViewBuilder
    private func inventory(_ specs: PCSpecs) -> some View {
        Section {
            specRow("Computer", specs.hostname)
            specRow("OS", specs.osName)
            specRow("Version", specs.osVersion)
            specRow("Architecture", specs.architecture)
        } header: { sectionHeader("System", icon: "desktopcomputer", tint: theme.classicAccent) }
        .classicRow()

        Section {
            displayName("cpu")
            specRow("Model", specs.cpu.name)
            specRow("Cores / Threads", specs.cpu.physicalCores.map { "\($0)C / \(specs.cpu.logicalCores ?? $0)T" })
            specRow("Max Clock", specs.cpu.maxClockMHz.map { "\(classicDecimal($0 / 1000, digits: 2)) GHz" })
            specRow("Temperature", vm.metrics.cpuTemp.map { "\(classicDecimal($0))°C" })
        } header: { sectionHeader("Processor", icon: "cpu", tint: .cyan) }
        .classicRow()

        Section {
            displayName("gpu")
            if specs.gpus.isEmpty { specRow("GPU", nil) }
            ForEach(Array(specs.gpus.enumerated()), id: \.offset) { index, gpu in
                if index > 0 { Divider() }
                specRow("Model", gpu.name)
                specRow("VRAM", gpu.vramGB.map { "\(classicDecimal($0)) GB" })
                specRow("Driver", gpu.driverVersion)
            }
        } header: { sectionHeader("Graphics", icon: "square.stack.3d.up", tint: .mint) }
        .classicRow()

        Section {
            displayName("memory")
            specRow("Installed", specs.memory.totalGB.map { "\(classicDecimal($0)) GB" })
            ForEach(Array(specs.memory.modules.enumerated()), id: \.offset) { index, module in
                DisclosureGroup(module.slot ?? "Slot \(index + 1)") {
                    specRow("Part", module.partNumber)
                    specRow("Capacity", module.capacityGB.map { "\(classicDecimal($0)) GB" })
                    specRow("Speed", module.speedMHz.map { "\(classicDecimal($0, digits: 0)) MHz" })
                }
            }
        } header: { sectionHeader("Memory", icon: "memorychip", tint: Color(red: 0.68, green: 0.65, blue: 0.98)) }
        .classicRow()

        Section {
            displayName("motherboard")
            specRow("Board", [specs.motherboard.manufacturer, specs.motherboard.model].compactMap { $0 }.joined(separator: " "))
            specRow("BIOS", specs.motherboard.biosVersion)
            displayName("cooler")
            specRow("Cooler", specs.coolerName)
        } header: { sectionHeader("Motherboard & Cooling", icon: "fanblades", tint: .blue) }
        .classicRow()

        Section {
            displayName("storage")
            ForEach(Array(specs.disks.enumerated()), id: \.offset) { index, disk in
                DisclosureGroup(disk.name ?? "Drive \(index + 1)") {
                    specRow("Capacity", disk.sizeGB.map { "\(classicDecimal($0)) GB" })
                    specRow("Type", [disk.interfaceType, disk.mediaType].compactMap { $0 }.joined(separator: " · "))
                }
            }
            ForEach(Array(specs.volumes.enumerated()), id: \.offset) { _, volume in
                if let mount = volume.mountpoint {
                    specRow(mount, volumeDescription(volume))
                }
            }
        } header: { sectionHeader("Storage", icon: "internaldrive", tint: .orange) }
        .classicRow()

        if !specs.networkAdapters.isEmpty {
            Section {
                ForEach(Array(specs.networkAdapters.enumerated()), id: \.offset) { index, adapter in
                    DisclosureGroup(adapter.name ?? "Adapter \(index + 1)") {
                        specRow("MAC", adapter.macAddress)
                        specRow("IPv4", adapter.ipv4Addresses.isEmpty ? nil : adapter.ipv4Addresses.joined(separator: ", "))
                    }
                }
            } header: { sectionHeader("Network", icon: "network", tint: .teal) }
            .classicRow()
        }
    }

    private func volumeDescription(_ volume: PCSpecs.Volume) -> String? {
        var parts: [String] = []
        if let used = volume.usedGB, let total = volume.totalGB, total > 0 {
            parts.append("\(classicDecimal(used, digits: 0)) / \(classicDecimal(total, digits: 0)) GB")
        } else if let total = volume.totalGB {
            parts.append("\(classicDecimal(total, digits: 0)) GB")
        }
        if let fs = volume.fileSystem { parts.append(fs) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func sectionHeader(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(tint)
            Text(title)
        }
    }

    @ViewBuilder
    private func displayName(_ key: String) -> some View {
        if let name = vm.componentOverrides[key], !name.isEmpty {
            specRow("Custom Label", name)
        }
    }

    private func specRow(_ label: String, _ value: String?) -> some View {
        LabeledContent(label) {
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                .font(.subheadline)
                .foregroundStyle(value == nil || value?.isEmpty == true ? .secondary : .primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
