import SwiftUI

struct TaskManagerView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var search = ""
    /// Process IDs are details for people who want them; rows show the status only unless this is on.
    @AppStorage("orbit.tasks.showsPIDs") private var showsPIDs = false
    @State private var sortOrder: ProcessSortOrder = .memory
    @State private var selectedProcess: PCProcess?
    @ObservedObject private var featureStore = OrbitFeatureStore.shared
    /// The last watch request's result. Kept here, not in `vm.processesError`, which every 3 s refresh clears.
    @State private var watchResult: OrbitTaskWatch.Outcome?
    @State private var sleepConfirmation: SleepConfirmation?
    @Environment(\.scenePhase) private var scenePhase

    private var sortedProcesses: [PCProcess] {
        let filtered = vm.processes.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || String($0.pid).contains(search) }
        return filtered.sorted { left, right in
            switch sortOrder {
            case .memory:
                if left.memoryMB != right.memoryMB { return (left.memoryMB ?? -1) > (right.memoryMB ?? -1) }
            case .cpu:
                if left.cpuPercent != right.cpuPercent { return (left.cpuPercent ?? -1) > (right.cpuPercent ?? -1) }
            case .gpu:
                if left.gpuPercent != right.gpuPercent { return (left.gpuPercent ?? -1) > (right.gpuPercent ?? -1) }
            case .vram:
                if left.vramMB != right.vramMB { return (left.vramMB ?? -1) > (right.vramMB ?? -1) }
            case .name:
                if left.name != right.name { return left.name.localizedStandardCompare(right.name) == .orderedAscending }
            }
            return left.pid < right.pid
        }
    }

    @Environment(\.orbitPalette) private var palette

    private var topConsumer: PCProcess? {
        vm.processes.max { ($0.cpuPercent ?? -1) < ($1.cpuPercent ?? -1) }
    }

    var body: some View {
        List {
            Section {
                Picker("Sort processes", selection: $sortOrder) {
                    ForEach(ProcessSortOrder.allCases) { order in Text(order.title).tag(order) }
                }
                .pickerStyle(.segmented)
                .onChange(of: sortOrder) { _, _ in OrbitHaptics.selection() }
                Toggle("Show process IDs", isOn: $showsPIDs)
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text1)
            } header: {
                PCSubpageHeader("Sort by")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if vm.isDemoMode { Text("Demo · sample processes. Nothing is sent to a PC.") }
                    if let top = topConsumer, let cpu = top.cpuPercent, cpu.isFinite {
                        Text("Busiest: \(top.name) · \(String(format: "%.0f %% CPU", cpu))")
                    }
                    if let status = vm.processGpuStatus { Text(status) }
                }
            }
            .orbitRow()
            if let error = vm.processesError {
                Section { PCSubpageMessage(text: error, kind: .error) }.orbitRow()
            }
            if let status = vm.processActionStatus {
                Section { PCSubpageMessage(text: status, kind: .success) }.orbitRow()
            }
            if let watchResult { watchResultSection(watchResult) }
            Section {
                if vm.isLoadingProcesses && vm.processes.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Reading running processes…").font(.orbitSubhead).foregroundStyle(palette.text2)
                    }
                } else if sortedProcesses.isEmpty {
                    OrbitEmptyState(icon: search.isEmpty ? "list.bullet.rectangle" : "magnifyingglass",
                                    title: search.isEmpty ? "No processes yet" : "No matching processes",
                                    message: search.isEmpty
                                        ? (vm.metrics.isOnline ? "Keep the PC Companion running on your PC." : "Connect to your PC to see what runs on it.")
                                        : "Try another name or PID.")
                } else {
                    ForEach(sortedProcesses) { process in
                        processRow(process).contextMenu {
                            watchMenu(for: process)
                            if process.canTerminate && !vm.isDemoMode {
                                Button("End Task…", systemImage: "xmark.circle", role: .destructive) { selectedProcess = process }
                            }
                        }
                    }
                }
            } header: {
                PCSubpageHeader(vm.lastProcessesUpdated == nil ? "Processes" : "\(vm.processes.count) processes")
            } footer: {
                if let updated = vm.lastProcessesUpdated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .standard))")
                }
            }
            .orbitRow()
        }
        .pcSubpageList(title: "Running apps")
        .searchable(text: $search, prompt: "App name or PID")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await vm.fetchProcesses() } } label: {
                    if vm.isLoadingProcesses { ProgressView() } else { Label("Refresh processes", systemImage: "arrow.clockwise") }
                }
                .orbitToolbarIcon()
                .disabled(!vm.metrics.isOnline || vm.isLoadingProcesses)
            }
        }
        .refreshable { await vm.fetchProcesses() }
        .task(id: vm.connectionID) {
            vm.prepareAppIcons()
            if let link = OrbitPCLink.current(vm) { _ = try? await featureStore.features(for: link) }
            while !Task.isCancelled {
                if scenePhase == .active { await vm.fetchProcesses() }
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
            }
        }
        .onChange(of: vm.connectionID) { _, _ in selectedProcess = nil; watchResult = nil; sleepConfirmation = nil }
        .confirmationDialog("End \(selectedProcess?.name ?? "this application")?", isPresented: Binding(
            get: { selectedProcess != nil }, set: { if !$0 { selectedProcess = nil } }
        ), titleVisibility: .visible) {
            if let process = selectedProcess {
                Button("End task", role: .destructive) {
                    selectedProcess = nil
                    Task { await vm.endProcess(process) }
                }
            }
            Button("Cancel", role: .cancel) { selectedProcess = nil }
        } message: {
            Text("Stops the selected process on your PC. Unsaved work may be lost.")
        }
        .confirmationDialog(sleepConfirmation?.title ?? "", isPresented: Binding(
            get: { sleepConfirmation != nil }, set: { if !$0 { sleepConfirmation = nil } }
        ), titleVisibility: .visible, presenting: sleepConfirmation) { pending in
            Button("Sleep When It Finishes") {
                sleepConfirmation = nil
                runWatch(pending.process, mode: pending.mode, sleepAfter: true)
            }
            Button("Cancel", role: .cancel) { sleepConfirmation = nil }
        } message: { pending in
            Text(pending.message)
        }
    }

    /// "Sleep When It Finishes", waiting for its confirmation.
    private struct SleepConfirmation {
        var process: PCProcess
        var mode: String
        var pcName: String
        var existing: OrbitTaskWatch.ExistingRule

        private var label: String { OrbitTaskWatch.displayName(process.name) }
        private var finishing: String { mode == "idle" ? "goes idle" : "closes" }
        var title: String { "Put \(pcName) to sleep when \(label) \(finishing)?" }
        var message: String {
            var text = "A minute after \(label) \(finishing), \(pcName) goes to sleep. Orbit tells you first, and you can cancel from the notification or from Power › Later on the PC tab."
            switch existing {
            case .nothing: break
            case .rule(let rule): text += " This replaces what's set up now: \(rule)."
            case .unknown: text += " If another automatic sleep or shutdown is set up, this replaces it."
            }
            return text
        }
    }

    private func watchResultSection(_ result: OrbitTaskWatch.Outcome) -> some View {
        Section {
            HStack(alignment: .top, spacing: 8) {
                PCSubpageMessage(text: result.message, kind: result.ok ? .success : .error,
                                 systemImage: result.ok ? "bell.badge" : "exclamationmark.circle")
                Button { watchResult = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.glyph)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
        }
        .orbitRow()
    }

    /// "Notify Me When It Finishes" / "Sleep When It Finishes" (PC alerts, agents with `tasks`).
    @ViewBuilder
    private func watchMenu(for process: PCProcess) -> some View {
        let features = featureStore.cached(vm.selectedPCID)
        if vm.isDemoMode || features.has("tasks") {
            Menu {
                Button("When It Closes", systemImage: "xmark.app") { watch(process, mode: "exit", sleepAfter: false) }
                Button("When It Goes Idle", systemImage: "hourglass") { watch(process, mode: "idle", sleepAfter: false) }
            } label: {
                Label("Notify Me When It Finishes", systemImage: "bell.badge")
            }
            if vm.isDemoMode || features.has("powerAfter") {
                Menu {
                    Button("When It Closes", systemImage: "xmark.app") { watch(process, mode: "exit", sleepAfter: true) }
                    Button("When It Goes Idle", systemImage: "hourglass") { watch(process, mode: "idle", sleepAfter: true) }
                } label: {
                    Label("Sleep When It Finishes", systemImage: "moon.zzz")
                }
            }
        }
    }

    private func watch(_ process: PCProcess, mode: String, sleepAfter: Bool) {
        OrbitHaptics.press()
        guard sleepAfter else { runWatch(process, mode: mode, sleepAfter: false); return }
        // Sleeping the PC replaces any rule already set up (even a running countdown): confirm first.
        Task {
            let existing = await OrbitTaskWatch.existingRule(vm: vm)
            sleepConfirmation = SleepConfirmation(process: process, mode: mode, pcName: vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName, existing: existing)
        }
    }

    private func runWatch(_ process: PCProcess, mode: String, sleepAfter: Bool) {
        Task {
            let result = await OrbitTaskWatch.watch(process, mode: mode, sleepAfter: sleepAfter, vm: vm)
            // One result row: an older "Ended …" line would read as part of this answer.
            vm.processActionStatus = nil
            watchResult = result
            if result.ok { OrbitHaptics.success() } else { OrbitHaptics.error() }
        }
    }

    private func processRow(_ process: PCProcess) -> some View {
        HStack(alignment: .center, spacing: 12) {
            OrbitAppIconView(store: vm.appIcons, iconID: process.iconID, size: 32) {
                OrbitIconBadge(systemName: process.canTerminate ? "app" : "lock.shield", tint: palette.text2, size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(process.name)
                    .font(.orbitBody)
                    .foregroundStyle(palette.text1)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(usageLine(process))
                    .font(.orbitFootnote.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: showsPIDs ? "PID \(process.pid) · \(process.status)" : process.status)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if vm.endingProcessID == process.pid {
                ProgressView()
            } else if process.canTerminate {
                // Inline destructive actions are text in `danger`; the dialog confirms.
                Button("End task") { selectedProcess = process }
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.danger)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: OrbitSpacing.minTapTarget)
                    .contentShape(Rectangle())
                    .buttonStyle(.borderless)
                    .disabled(vm.endingProcessID != nil || !vm.metrics.isOnline || vm.isDemoMode)
                    .accessibilityLabel("End task: \(process.name), PID \(process.pid)")
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.glyph)
                    .accessibilityLabel("Protected")
            }
        }
        .padding(.vertical, 4)
    }

    /// "CPU 12 % · GPU 3 % · RAM 1,234 MB · VRAM 512 MB": every reading once, as text.
    private func usageLine(_ process: PCProcess) -> String {
        func value(_ number: Double?, _ unit: String, digits: Int) -> String {
            guard let number, number.isFinite else { return "—" }
            return number.formatted(.number.precision(.fractionLength(digits))) + unit
        }
        var parts = [
            "CPU " + value(process.cpuPercent, " %", digits: 1),
            "GPU " + value(process.gpuPercent, " %", digits: 1),
            "RAM " + value(process.memoryMB, " MB", digits: 0)
        ]
        if let vram = process.vramMB, vram.isFinite, vram > 0 { parts.append("VRAM " + value(vram, " MB", digits: 0)) }
        return parts.joined(separator: " · ")
    }
}

private enum ProcessSortOrder: String, CaseIterable, Identifiable {
    case memory, cpu, gpu, vram, name
    var id: String { rawValue }
    var title: String { switch self { case .memory: return "RAM"; case .cpu: return "CPU"; case .gpu: return "GPU"; case .vram: return "VRAM"; case .name: return "Name" } }
}

struct FPSSetupView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var copiedCommand: String?

    private var processName: String {
        let name = vm.metrics.activeGameProcess ?? "game.exe"
        return String(name.filter { !$0.isNewline && !$0.isASCIIControl }.prefix(120))
    }
    private var quotedProcessName: String { "'" + processName.replacingOccurrences(of: "'", with: "''") + "'" }
    private var captureCommand: String {
        "New-Item -ItemType Directory -Force 'C:\\Orbit' | Out-Null\n.\\PresentMon.exe --process_name \(quotedProcessName) --output_file 'C:\\Orbit\\presentmon.csv' --v1_metrics --no_console_stats"
    }
    private var agentCommand: String {
        "$env:ORBIT_PRESENTMON_CSV = 'C:\\Orbit\\presentmon.csv'\n$env:ORBIT_GAME_PROCESSES = \(quotedProcessName)\n.\\start_agent.bat"
    }

    var body: some View {
        List {
            Section("MSI Afterburner + RTSS (Recommended)") {
                HStack(spacing: 12) {
                    OrbitIconBadge(systemName: "speedometer", tint: .mint, size: 36, filled: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatic FPS & Sensor Reading").font(.subheadline.weight(.semibold))
                        Text(vm.metrics.fps.map { String(format: "Live: %.0f FPS", $0) } ?? "No FPS reading yet")
                            .font(.caption).foregroundStyle(vm.metrics.fps == nil ? Color.secondary : Color.mint)
                    }
                }
                Text("Install MSI Afterburner with RivaTuner Statistics Server (RTSS) included, and keep both open on your PC.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Download MSI Afterburner", destination: URL(string: "https://www.msi.com/Landing/afterburner/graphics-cards")!)
                    .font(.subheadline)
            }
            .orbitRow(tint: .mint)
            Section("Quick Checklist") {
                Label("1. In Afterburner → Settings → Monitoring, enable CPU/GPU Temp & Framerate.", systemImage: "1.circle.fill")
                    .font(.caption)
                Label("2. Keep RTSS running in the Windows system tray with Application detection level set to Low.", systemImage: "2.circle.fill")
                    .font(.caption)
                Label("3. Enable Game frame rate in Customize Dashboard.", systemImage: "3.circle.fill")
                    .font(.caption)
            }
            .orbitRow()
            Section {
                DisclosureGroup("Advanced: PresentMon CSV fallback") {
                    Text("Use PresentMon if RTSS is blocked by anti-cheat.")
                        .font(.caption).foregroundStyle(.secondary)
                    Link("PresentMon Releases", destination: URL(string: "https://github.com/GameTechDev/PresentMon/releases")!)
                    command(captureCommand, id: "capture")
                    command(agentCommand, id: "agent")
                }
            }
            .orbitRow()
        }
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Set up FPS")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func command(_ text: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.caption.monospaced()).textSelection(.enabled)
            Button {
                UIPasteboard.general.string = text
                copiedCommand = id
            } label: {
                Label(copiedCommand == id ? "Copied" : "Copy PowerShell commands", systemImage: copiedCommand == id ? "checkmark" : "doc.on.doc")
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.vertical, 4)
    }
}

private extension Character {
    var isASCIIControl: Bool { unicodeScalars.contains { $0.value < 32 || $0.value == 127 } }
}

struct MonitoringSourcesView: View {
    @ObservedObject var vm: OrbitViewModel

    var body: some View {
        List {
            Section("Windows Companion") {
                HStack {
                    Text("Connection")
                    Spacer()
                    OrbitStatusPill(
                        text: vm.isDemoMode ? "Simulated preview" : (vm.metrics.isOnline ? "Connected" : "Unavailable"),
                        tint: vm.metrics.isOnline && !vm.isDemoMode ? .mint : .orange,
                        pulsing: vm.metrics.isOnline && !vm.isDemoMode
                    )
                }
                if vm.metrics.telemetryAvailable == false {
                    Text("Agent reachable, waiting for telemetry sample.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Button("Refresh connection", systemImage: "arrow.clockwise") { Task { await vm.refreshMetrics() } }
            }
            .orbitRow()
            Section("Temperatures & Sensors") {
                LabeledContent("CPU sensor", value: vm.metrics.sensorSource ?? "Not connected")
                LabeledContent("GPU sensor", value: vm.metrics.gpuSource ?? "Not connected")
                LabeledContent("CPU temp", value: vm.metrics.cpuTemp.map { String(format: "%.1f°C", $0) } ?? "Unavailable")
                LabeledContent("GPU temp", value: vm.metrics.gpuTemp.map { String(format: "%.1f°C", $0) } ?? "Unavailable")
                if let status = vm.metrics.sensorStatus { Text(status).font(.caption).foregroundStyle(.secondary) }
                NavigationLink { FPSSetupView(vm: vm) } label: { Label("Set up Afterburner & RTSS", systemImage: "slider.horizontal.3") }
            }
            .orbitRow()
            SensorSourceSection(vm: vm)
            Section("Network & Game FPS") {
                LabeledContent("Adapter", value: vm.metrics.networkInterface ?? "Auto")
                LabeledContent("Download", value: traffic(vm.metrics.networkDownloadMBps))
                LabeledContent("Upload", value: traffic(vm.metrics.networkUploadMBps))
                LabeledContent("Detected game", value: vm.metrics.activeGameProcess ?? "None")
                LabeledContent("FPS", value: vm.metrics.fps.map { String(format: "%.1f", $0) } ?? "Unavailable")
                if let source = vm.metrics.fpsSource { LabeledContent("FPS source", value: source) }
            }
            .orbitRow()
        }
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Sensors & FPS")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func traffic(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "Unavailable" }
        if value >= 1 { return String(format: "%.2f MB/s", value) }
        if value >= 0.001 { return String(format: "%.1f KB/s", value * 1000) }
        return String(format: "%.0f B/s", value * 1_000_000)
    }
}
