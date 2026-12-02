import SwiftUI

/// The top of the PC tab: the PC's name as a menu (switch PC ✓, Add a PC…, Manage PCs…) and one status
/// line under it ("● Online · 3 ms · up 4 h 12 min"). In demo mode the status line is the demo row with
/// "Connect your PC".
struct PCHeader: View {
    @ObservedObject var vm: OrbitViewModel
    var onAddPC: () -> Void
    var onManagePCs: () -> Void
    var onConnectDemo: () -> Void
    @Environment(\.orbitPalette) private var palette

    private var name: String {
        if vm.isDemoMode { return vm.metrics.hostname }
        return vm.isConfigured ? vm.selectedPCName : "No PC yet"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                if !vm.savedPCs.isEmpty {
                    Picker("PC", selection: Binding(
                        get: { vm.isDemoMode ? "" : vm.selectedPCID },
                        set: { id in
                            guard let pc = vm.savedPCs.first(where: { $0.id == id }) else { return }
                            OrbitHaptics.selection()
                            vm.selectPC(pc)
                        }
                    )) {
                        ForEach(vm.savedPCs) { pc in Text(pc.name).tag(pc.id) }
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button("Add a PC…", systemImage: "plus", action: onAddPC)
                    if !vm.savedPCs.isEmpty {
                        Button("Manage PCs…", systemImage: "list.bullet", action: onManagePCs)
                    }
                }
                if vm.isDemoMode {
                    Section {
                        Button("Exit demo", systemImage: "xmark.circle") {
                            OrbitHaptics.selection()
                            vm.setDemoMode(false)
                        }
                    }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name)
                        .font(.orbitDisplay)
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down")
                        .font(.system(.title3, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(OrbitPlainPressStyle())
            .accessibilityLabel(name)
            .accessibilityHint("Switches PC, adds one or manages your PCs")
            .accessibilityAddTraits(.isHeader)

            status
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        if vm.isDemoMode {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    OrbitStatusPill(.demo, text: "Demo · sample data")
                    Spacer(minLength: 8)
                    Button("Connect your PC", action: onConnectDemo)
                        .buttonStyle(OrbitTextButtonStyle())
                }
                VStack(alignment: .leading, spacing: 0) {
                    OrbitStatusPill(.demo, text: "Demo · sample data")
                    Button("Connect your PC", action: onConnectDemo)
                        .buttonStyle(OrbitTextButtonStyle())
                }
            }
        } else if vm.isConfigured {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(statusTexts.enumerated()), id: \.offset) { _, text in
                    OrbitStatusPill(statusKind, text: text).fixedSize()
                }
            }
        }
    }

    private var statusKind: OrbitStatusKind {
        if vm.isWakingUp { return .waking }
        if vm.metrics.isOnline, vm.metrics.sessionLocked == true { return .locked }
        return vm.metrics.isOnline ? .online : .offline
    }

    /// The full status line first, then shorter ones for narrow screens and large text.
    private var statusTexts: [String] {
        if vm.isWakingUp { return ["Waking…"] }
        guard vm.metrics.isOnline else {
            guard let seen = vm.lastUpdated else { return ["Offline"] }
            let time = Calendar.current.isDateInToday(seen) ? seen.formatted(date: .omitted, time: .shortened)
                : seen.formatted(.dateTime.day().month(.abbreviated).hour().minute())
            return ["Offline · last seen \(time)", "Offline"]
        }
        let word = vm.metrics.sessionLocked == true ? "Locked" : "Online"
        var parts = [word]
        if let ping = pingText { parts.append(ping) }
        if vm.metrics.telemetryAvailable != false, vm.metrics.uptimeSeconds > 0 { parts.append("up " + PCFormat.uptimeShort(vm.metrics.uptimeSeconds)) }
        if vm.usingSecondaryAddress { parts.append("remote") }
        var options = [parts.joined(separator: " · ")]
        if parts.count > 2 { options.append(parts.prefix(2).joined(separator: " · ")) }
        options.append(word)
        return options
    }

    private var pingText: String? {
        let ms = vm.pingMs
        guard ms > 0 else { return nil }
        return ms >= 1000 ? "\(PCFormat.number(Double(ms) / 1000)) s" : "\(ms) ms"
    }
}
