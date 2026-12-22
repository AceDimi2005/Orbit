import SwiftUI

// Sidebar pages that used to live inside other pages: PC › Display (Win+P, Wake display, HDR) and the Insights
// pages Electricity, Monthly summary and Hardware (Sessions keeps its own file).

// MARK: - Display

/// PC › Display: Windows' display mode (like Win+P), the displays Windows sees, Wake display and HDR.
struct MacDisplayView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette

    private var isReady: Bool { vm.metrics.isOnline || vm.isDemoMode }

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: MacLayout.section) {
                if vm.currentPC == nil && !vm.isDemoMode {
                    OrbitEmptyState(icon: "display", title: "Pair your PC", message: "Pair your PC to switch its displays from this Mac.",
                                    actionTitle: "Find my PC") { vm.showSettings(.pcs) }
                } else {
                    MacDisplayModeCard()
                    VStack(alignment: .leading, spacing: 12) {
                        OrbitSectionHeader("Screen", topPadding: 0)
                        OrbitListGroup {
                            Button { Task { await vm.sendAction("restore_display") } } label: {
                                OrbitListRow("Wake display", systemImage: "sun.max",
                                             subtitle: "Turns the PC's screens back on and restores the extended layout.", showsChevron: false)
                            }
                            .buttonStyle(OrbitRowButtonStyle())
                            OrbitListDivider()
                            Button { Task { await vm.sendAction("toggle_hdr") } } label: {
                                OrbitListRow("Switch HDR on or off", systemImage: "camera.filters",
                                             subtitle: "Like Win+Alt+B on the PC.", showsChevron: false)
                            }
                            .buttonStyle(OrbitRowButtonStyle())
                        }
                        .disabled(!isReady)
                    }
                }
            }
        }
    }
}

// MARK: - Hardware

/// Insights › Hardware: the PC's components as rows, read once from the PC Companion.
struct MacHardwareView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: MacLayout.card) {
                if let specs = vm.specs {
                    MacBalancedGrid(minTileWidth: 300) {
                        part("Processor", specs.cpu.name, specs.cpu.physicalCores.map { "\($0) cores · \(specs.cpu.logicalCores ?? $0) threads" }, icon: "cpu")
                        part("Graphics", specs.gpus.first?.name, specs.gpus.first?.vramGB.map { "\(MacFormat.decimal($0, digits: 0)) GB of video memory" }, icon: "square.stack.3d.up")
                        part("Memory", specs.memory.totalGB.map { "\(MacFormat.decimal($0, digits: 0)) GB" },
                             join([specs.memory.modules.isEmpty ? nil : "\(specs.memory.modules.count) \(specs.memory.modules.count == 1 ? "module" : "modules")",
                                   specs.memory.modules.first?.speedMHz.map { "\(Int($0)) MT/s" }]), icon: "memorychip")
                        part("Storage", specs.disks.first?.name, specs.disks.count > 1 ? "and " + specs.disks.dropFirst().prefix(3).compactMap(\.name).joined(separator: ", ") : nil, icon: "internaldrive")
                        part("Motherboard", specs.motherboard.model ?? specs.motherboard.manufacturer, specs.motherboard.model == nil ? nil : specs.motherboard.manufacturer, icon: "circle.grid.cross")
                        if let cooler = specs.coolerName, !cooler.isEmpty { part("Cooling", cooler, nil, icon: "fanblades") }
                    }
                    OrbitListGroup {
                        row("System", [specs.osName, specs.osVersion].compactMap { $0 }.joined(separator: " "), icon: "desktopcomputer", first: true)
                        if let agent = vm.metrics.agentVersion {
                            row("PC Companion", OrbitCompanionVersion.display(agent) ?? agent, icon: "app.badge")
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Read again") { Task { await vm.fetchSpecs() } }
                            .buttonStyle(OrbitTextButtonStyle())
                            .disabled(vm.isLoadingSpecs || vm.isDemoMode || !vm.metrics.isOnline)
                    }
                } else if vm.isLoadingSpecs {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Reading \(vm.selectedPCName)'s hardware…").font(.orbitSubhead).foregroundStyle(palette.text2)
                    }
                } else {
                    OrbitEmptyState(icon: "cpu", title: "Hardware",
                                    message: vm.specsError ?? (vm.currentPC == nil ? "Pair your PC to see its components." : "Connect to \(vm.selectedPCName) to read its components."),
                                    actionTitle: vm.metrics.isOnline ? "Read again" : nil) { Task { await vm.fetchSpecs() } }
                }
            }
        }
        .task { if vm.specs == nil, vm.metrics.isOnline { await vm.fetchSpecs() } }
    }

    private func join(_ parts: [String?]) -> String? {
        let values = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return values.isEmpty ? nil : values.joined(separator: " · ")
    }

    /// One component on its own card: what it is, its name, and the number that matters.
    private func part(_ title: String, _ name: String?, _ detail: String?, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 18, height: 16).accessibilityHidden(true)
                Text(title).font(.orbitSubhead.weight(.medium))
            }
            .foregroundStyle(palette.text2)
            Spacer(minLength: 16)
            Text(name.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Text(detail ?? " ")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 2)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
        .orbitCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?, icon: String, first: Bool = false) -> some View {
        if !first { OrbitListDivider() }
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.text2)
                .frame(width: OrbitSpacing.rowIconColumn)
                .accessibilityHidden(true)
            Text(title).font(.orbitBody).foregroundStyle(palette.text1)
            Spacer(minLength: 12)
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
    }
}

// MARK: - Electricity

/// Insights › Electricity: this month's report for the selected PC (`MacElectricityReport`), or how to get one.
struct MacElectricityView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: 20) {
                if vm.currentPC == nil && !vm.isDemoMode {
                    OrbitEmptyState(icon: "bolt", title: "Pair your PC", message: "Pair your PC to see what it costs to run each month.",
                                    actionTitle: "Find my PC") { vm.showSettings(.pcs) }
                } else {
                    MacElectricityReport()
                }
            }
        }
    }
}

// MARK: - Monthly summary

/// Insights › Monthly summary: the summary sheet's content as a page.
struct MacMonthlySummaryPage: View {
    @EnvironmentObject var vm: OrbitMacViewModel

    var body: some View {
        if vm.currentPC == nil && !vm.isDemoMode {
            OrbitEmptyState(icon: "calendar", title: "Pair your PC", message: "Pair your PC to see your month in games.",
                            actionTitle: "Find my PC", fillsSpace: true) { vm.showSettings(.pcs) }
        } else {
            MacMonthlySummarySheet(initial: nil, embedded: true)
                .id("\(vm.selectedPCID)|\(vm.isDemoMode)")
        }
    }
}
