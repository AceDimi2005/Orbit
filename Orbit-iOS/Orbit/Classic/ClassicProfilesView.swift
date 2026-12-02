import SwiftUI

/// Classic 1.0 "My PCs" screen. Reuses the shared `PCDiscoveryView`, `OrbitProPaywallView`, and
/// `PCDetailSettingsView` flows so connection, pairing, Secondary IP, and Wake-on-LAN fixes stay shared.
struct ClassicPCProfilesView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var editingPCID: ClassicEditingPC?
    @State private var removing: SavedPC?
    @State private var showsDiscovery = false
    @State private var showsProPaywall = false
    @Environment(\.orbitTheme) private var theme

    private struct ClassicEditingPC: Identifiable {
        let id = UUID()
        let pcID: String?
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    ClassicIconBadge(systemName: "desktopcomputer.and.arrow.down", tint: theme.classicAccent, size: 40, filled: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(vm.savedPCs.count) saved PC\(vm.savedPCs.count == 1 ? "" : "s")")
                            .font(.headline.weight(.bold))
                        Text("Each PC keeps its own address, Secondary IP, token, certificate and Wake-on-LAN settings. Tap the pencil to edit them.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
                Button {
                    OrbitHaptics.tap()
                    showsDiscovery = true
                } label: {
                    Label("Find a PC nearby", systemImage: "dot.radiowaves.left.and.right")
                        .fontWeight(.semibold)
                }
                Button {
                    if vm.canAddNewPC {
                        editingPCID = ClassicEditingPC(pcID: nil)
                    } else {
                        showsProPaywall = true
                    }
                } label: {
                    Label("Add manually", systemImage: vm.canAddNewPC ? "plus" : "lock.fill")
                }
                if !vm.canAddNewPC {
                    Text("The free version keeps one PC. Orbit Pro saves as many as you like.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .classicRow(tint: theme.classicAccent)

            Section("Your computers") {
                if vm.savedPCs.isEmpty {
                    ClassicEmptyState(
                        icon: "desktopcomputer",
                        title: "No saved PCs",
                        message: "Pair a PC with the 6-digit code shown by Orbit Agent, or add one manually.",
                        tint: theme.classicAccent
                    )
                }
                ForEach(vm.savedPCs) { profile in
                    profileRow(profile)
                        .swipeActions {
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = profile }
                            Button("Edit", systemImage: "pencil") { editingPCID = ClassicEditingPC(pcID: profile.id) }
                                .tint(theme.classicAccent)
                        }
                }
            }
            .classicRow()

            Section {
                Text("Orbit Agent appears automatically on your local network. Select it and enter the temporary code shown on your PC; addresses, tokens, the certificate and Wake-on-LAN details are filled in automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("A different certificate is rejected before any token or file is sent, so compare the fingerprint with the PC if you ever set one up by hand.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Encrypted connection")
            }
            .classicRow()
        }
        .classicListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("My PCs")
        .sheet(item: $editingPCID) { target in
            NavigationStack {
                PCDetailSettingsView(vm: vm, pcID: target.pcID)
                    .toolbar {
                        if target.pcID != nil {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { editingPCID = nil }
                            }
                        }
                    }
            }
            .classicAppearance()
        }
        .sheet(isPresented: $showsDiscovery) { PCDiscoveryView(vm: vm) }
        .sheet(isPresented: $showsProPaywall) { OrbitProPaywallView() }
        .confirmationDialog("Remove \(removing?.name ?? "this PC")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            if let profile = removing {
                Button("Remove saved PC", role: .destructive) {
                    vm.removePC(profile)
                    removing = nil
                }
            }
        } message: {
            Text("This removes its saved connection from this phone. It does not change files on the PC.")
        }
    }

    private func profileRow(_ profile: SavedPC) -> some View {
        let selected = profile.id == vm.selectedPCID
        let secure = OrbitAPIClient.validFingerprint(profile.certificateFingerprint)
        let online = selected && vm.metrics.isOnline && !vm.isDemoMode
        return HStack(spacing: 12) {
            Button {
                OrbitHaptics.selection()
                vm.selectPC(profile)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        ClassicRingGauge(
                            progress: online && vm.metrics.telemetryAvailable != false ? vm.metrics.cpuUsage / 100 : nil,
                            lineWidth: 3,
                            tint: selected ? theme.classicAccent : .secondary
                        )
                        .frame(width: 42, height: 42)
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(selected ? theme.classicAccent : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(profile.name).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            if selected {
                                ClassicStatusPill(text: online ? "Online" : "Selected", tint: online ? .mint : theme.classicAccent, pulsing: online)
                            }
                        }
                        Text(profile.address + (profile.lastKnownIPv4.map { $0.isEmpty || $0 == profile.address ? "" : " · \($0)" } ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Label(secure ? "TLS pinned" : "Secure setup needed", systemImage: secure ? "lock.fill" : "lock.open")
                                .foregroundStyle(secure ? Color.mint : Color.orange)
                            if !profile.macAddress.isEmpty {
                                Label("Wake-on-LAN", systemImage: "power").foregroundStyle(.secondary)
                            }
                            if !profile.secondaryHost.isEmpty {
                                Label(selected && vm.usingSecondaryAddress ? "Remote" : "Secondary IP", systemImage: "point.3.connected.trianglepath.dotted")
                                    .foregroundStyle(selected && vm.usingSecondaryAddress ? theme.classicAccent : .secondary)
                            }
                        }
                        .font(.caption2.weight(.medium))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                editingPCID = ClassicEditingPC(pcID: profile.id)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit \(profile.name)")
        }
        .padding(.vertical, 4)
    }
}
