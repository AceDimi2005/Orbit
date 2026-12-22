#if !os(tvOS)
import MoonlightCore
import SwiftUI

// Stream quality › Game controller › DualSense on the PC (iPhone, iPad and Mac): whether the selected PC can show its
// games a wired DualSense, with buttons that install and remove the driver this needs. The model and the PC's answers
// are in Shared/OrbitDualSenseSetup.swift; the rows are shared with the Fill Screen setup.

/// The line in Stream quality that opens the page.
struct OrbitDualSenseStatusRow: View {
    @ObservedObject var model: OrbitDualSenseSetupModel

    private var look: (icon: String, tint: Color, detail: String?, spinning: Bool) {
        let pc = model.pcName
        if let work = model.work { return ("", .secondary, work.title, true) }
        switch model.availability {
        case .unknown, .checking: return ("", .secondary, "Checking \(pc)…", true)
        case .offline: return ("wifi.slash", .secondary, "\(pc) is offline", false)
        case .olderAgent: return ("arrow.down.circle", .secondary, "Update Orbit PC Companion on \(pc) first", false)
        case .failed(let problem): return ("exclamationmark.triangle.fill", .orange, problem.message, false)
        case .available, .demo:
            guard let status = model.status else { return ("", .secondary, "Checking \(pc)…", true) }
            if status.ready { return ("checkmark.seal.fill", .mint, "Ready on \(pc)", false) }
            if status.needsRestart { return ("arrow.clockwise.circle.fill", .orange, "Restart \(pc) to finish", false) }
            if !status.supported { return ("xmark.circle", .secondary, "Not available on \(pc)", false) }
            return ("exclamationmark.circle.fill", .orange, "Needs a driver on \(pc)", false)
        }
    }

    var body: some View {
        let look = look
        HStack(alignment: look.spinning ? .center : .firstTextBaseline, spacing: 10) {
            if look.spinning {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: look.icon).foregroundStyle(look.tint).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("DualSense on the PC").font(.callout.weight(.semibold))
                if let detail = look.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct OrbitDualSenseSetupView: View {
    @ObservedObject var model: OrbitDualSenseSetupModel
    let accent: Color
    @State private var confirmsInstall = false
    @State private var confirmsRemoval = false

    private var pcName: String { model.pcName }

    var body: some View {
        Form {
            Section {
                Text("While you stream, Orbit plugs a software DualSense into \(pcName). Games see a wired controller and use adaptive triggers and haptics, and Orbit plays them on the DualSense in your hands.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch model.availability {
            case .unknown, .checking:
                Section { HStack(spacing: 10) { ProgressView(); Text("Checking \(pcName)…").foregroundStyle(.secondary) } }
            case .offline:
                Section { OrbitDisplayOutcomeRow(title: "\(pcName) is offline", message: "Wake it or connect to it, then come back here.", isError: true) }
            case .olderAgent:
                Section {
                    OrbitDisplayOutcomeRow(title: "Update Orbit PC Companion", message: "The one on \(pcName) can't do this yet. \(OrbitStreamDisplayErrors.updateHint)", isError: true)
                    checkAgain
                }
            case .failed(let problem):
                Section {
                    OrbitDisplayOutcomeRow(title: problem.title, message: problem.message, isError: true)
                    checkAgain
                }
            case .available, .demo:
                if let status = model.status { driverSection(status) }
            }

            Section {
                #if os(macOS)
                feature("USB cable", "Adaptive triggers, the game's exact haptics and the controller's own speaker. Choose Controller (USB) as the controller speaker.", "cable.connector")
                #endif
                feature("Bluetooth", "Adaptive triggers, and haptics close to the game's own. Speaker sounds play on this device.", "antenna.radiowaves.left.and.right")
                feature("In Steam", "Turn Steam Input off for the game, or it sees a different controller.", "gamecontroller")
            } header: {
                Text("What you get")
            }

            Section {
                Link(destination: Self.driverPage) { Label("usbip-win2 on GitHub", systemImage: "arrow.up.right.square") }
            } header: {
                Text("The driver")
            } footer: {
                Text("Windows accepts a software USB device only through a driver. Orbit uses usbip-win2 by Vadym Hrynchyshyn, free and open source (BSD-2-Clause). It isn't part of Orbit: your PC downloads version 0.9.8.1 from the author's GitHub page and checks it before Windows installs it.")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("DualSense on the PC")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load(force: true) }
        #endif
        .tint(accent)
        .task { await model.load() }
        .confirmationDialog("Install the DualSense driver on \(pcName)?", isPresented: $confirmsInstall, titleVisibility: .visible) {
            Button("Install") { Task { await model.install() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Windows asks for permission on \(pcName): somebody has to press Yes there. USB devices on the PC, such as its keyboard and mouse, stop for a few seconds.")
        }
        .confirmationDialog("Remove the DualSense driver from \(pcName)?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await model.remove() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Windows asks for permission on \(pcName). Afterwards games get no adaptive triggers or haptics for your DualSense. Other programs that use usbip-win2 lose it too.")
        }
    }

    static let driverPage = URL(string: "https://github.com/vadimgrn/usbip-win2")!

    @ViewBuilder
    private func driverSection(_ status: OrbitDualSensePCStatus) -> some View {
        let canInstall = status.supported && (!status.installed || status.needsUpdate)
        Section {
            OrbitDisplayOutcomeRow(title: title(status), message: detail(status), isError: !status.ready)
            if let warning = status.warning {
                OrbitDisplayOutcomeRow(title: "Anti-cheat on this PC", message: warning, isError: true)
            }
            if let work = model.work {
                HStack(alignment: .top, spacing: 12) {
                    ProgressView().padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(work.title).font(.callout.weight(.semibold))
                        if work.waitsForPrompt {
                            Text("Press Yes on the Windows PowerShell prompt on \(pcName).")
                                .font(.callout.weight(.bold)).foregroundStyle(.yellow)
                            Text("If you decline or nobody answers, nothing changes.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            } else if canInstall {
                Button { confirmsInstall = true } label: {
                    Label(status.needsUpdate ? "Update Driver" : "Install Driver", systemImage: "arrow.down.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.headline)
                        .foregroundStyle(model.canChange ? Color.black.opacity(0.85) : Color.secondary)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canChange)
                .padding(.vertical, 4)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            if let outcome = model.outcome {
                OrbitDisplayOutcomeRow(title: outcome.title, message: outcome.message, isError: outcome.isError)
            }
            if model.work == nil {
                if status.installed {
                    Button("Remove Driver…", role: .destructive) { confirmsRemoval = true }
                        .disabled(!model.canChange || status.active)
                }
                checkAgain
            }
        } header: {
            HStack {
                Text(pcName)
                Spacer()
                if model.isRefreshing { ProgressView().controlSize(.mini) }
            }
        } footer: {
            if model.availability == .demo { Text("Demo mode: sample PC. Nothing is sent anywhere.") }
        }
    }

    private var checkAgain: some View {
        Button("Check Again") { Task { await model.load(force: true) } }.disabled(model.isRefreshing)
    }

    private func title(_ status: OrbitDualSensePCStatus) -> String {
        if status.active { return "A DualSense is plugged in now" }
        if status.ready { return "Ready" }
        if status.needsRestart { return "Restart \(pcName)" }
        if !status.supported { return "Not available on this PC" }
        if status.needsUpdate { return "The driver is out of date" }
        return status.installed ? "The driver isn't running" : "The driver isn't installed"
    }

    private func detail(_ status: OrbitDualSensePCStatus) -> String {
        if status.active { return "Games on \(pcName) see a wired DualSense." }
        if status.ready { return "Connect your DualSense to this device and start a stream." }
        if status.supported, !status.installed { return "Install it once; it then works for every stream." }
        return status.reason ?? "Check again in a moment."
    }

    private func feature(_ title: String, _ text: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(accent).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
