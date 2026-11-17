import SwiftUI

/// Power › Later: sleep or shut down the PC when its downloads finish (`/api/power/after`), and the rule
/// that is set up now, with Cancel. Task Manager's "Sleep When It Finishes" creates the same kind of rule
/// for one app; it shows and cancels here too. Moved from Notifications, which keeps the downloads list.
struct PowerLaterView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject var model: OrbitPCAutomationModel
    @State private var pending: PCPowerAction?
    @Environment(\.orbitPalette) private var palette

    private var pcName: String { vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName }
    private var isOnline: Bool { vm.isDemoMode || vm.metrics.isOnline }

    var body: some View {
        List {
            if let notice = unavailableReason {
                Section {
                    Text(notice)
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                }
                .orbitRow()
            } else if !model.features.isKnown && !vm.isDemoMode {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading what \(pcName) can do…")
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                    }
                }
                .orbitRow()
            } else if let rule = model.rule {
                ruleSection(rule)
            } else {
                chooseSection
            }
            if let error = model.powerError {
                Section {
                    Text(error)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .orbitRow()
            }
            if model.features.has("downloads"), unavailableReason == nil {
                downloadsSection
            }
        }
        .listStyle(.insetGrouped)
        .orbitListChrome()
        .navigationTitle("Sleep or shut down later")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(pending.map(dialogTitle) ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { action in
            Button(action == .shutdown ? "Shut Down When Finished" : "Sleep When Finished",
                   role: action == .shutdown ? .destructive : nil) {
                pending = nil
                Task { if await model.schedulePower(action: action.rawValue) { OrbitHaptics.success() } }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { action in
            Text("A minute after the last download finishes, \(pcName) \(action == .shutdown ? "shuts down" : "goes to sleep"). Orbit tells you first, and you can cancel here or from the notification.")
        }
    }

    // MARK: Sections

    private var chooseSection: some View {
        Section {
            ForEach([PCPowerAction.sleep, .shutdown]) { action in
                Button {
                    OrbitHaptics.warning()
                    pending = action
                } label: {
                    OrbitListRow(action == .sleep ? "Sleep when downloads finish" : "Shut down when downloads finish",
                                 systemImage: action == .sleep ? "moon.zzz" : "power",
                                 showsChevron: false,
                                 titleColor: action == .shutdown ? palette.danger : nil)
                }
                .buttonStyle(OrbitRowButtonStyle())
                .listRowInsets(EdgeInsets())
                .disabled(model.isWorking || !isOnline)
            }
        } header: {
            sectionHeader("When downloads finish")
        } footer: {
            Text("Orbit waits for Steam, Epic Games and GOG downloads on \(pcName) to finish. If nothing is downloading, it waits for the next download. To sleep when an app finishes, touch and hold it in Running apps.")
        }
        .orbitRow()
    }

    private func ruleSection(_ rule: OrbitPowerRule) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: rule.action == "shutdown" ? "power" : "moon.zzz")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(rule.state == "countdown" ? palette.warning : palette.text2)
                    .frame(width: OrbitSpacing.rowIconColumn)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ruleTitle(rule))
                        .font(.orbitBody)
                        .foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                    if rule.state == "countdown", let end = rule.countdownEnd {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(verbatim: countdownText(rule, end: end, now: context.date))
                                .font(.orbitFootnote.monospacedDigit())
                                .foregroundStyle(palette.warning)
                                .contentTransition(.numericText(countsDown: true))
                        }
                    } else {
                        Text(waitingText(rule))
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            Button(role: .destructive) {
                Task { await model.cancelPower() }
            } label: {
                Text(rule.state == "countdown" ? "Cancel \(rule.action == "shutdown" ? "shutdown" : "sleep")" : "Turn off")
                    .font(.orbitBody)
                    .foregroundStyle(palette.danger)
                    .frame(maxWidth: .infinity, minHeight: OrbitSpacing.minTapTarget, alignment: .leading)
            }
            .disabled(model.isWorking || !isOnline)
        } header: {
            sectionHeader("Set up")
        } footer: {
            Text("You can also cancel from the notification \(pcName) sends before it goes down.")
        }
        .orbitRow()
    }

    private var downloadsSection: some View {
        Section {
            if let downloads = model.downloads {
                if downloads.downloads.isEmpty {
                    Text("Nothing is downloading right now.")
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text2)
                } else {
                    ForEach(downloads.downloads.prefix(4)) { item in
                        OrbitListRow(item.name, systemImage: "arrow.down.circle", subtitle: downloadDetail(item),
                                     value: item.progress.map { "\(Int((min(1, max(0, $0)) * 100).rounded())) %" },
                                     numericValue: true, showsChevron: false)
                            .listRowInsets(EdgeInsets())
                    }
                }
            } else if let error = model.downloadsError {
                Text("Couldn't read downloads. \(error)")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.danger)
            } else if isOnline {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for downloads…").font(.orbitFootnote).foregroundStyle(palette.text2)
                }
            }
        } header: {
            sectionHeader("Downloads now")
        }
        .orbitRow()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .textCase(nil)
            .padding(.leading, -4)
    }

    // MARK: Words

    /// Why the automation can't be used here, or nil when it can.
    private var unavailableReason: String? {
        if vm.isDemoMode { return nil }
        if vm.savedPCs.isEmpty || !vm.isConfigured { return "Pair a PC first. Then Orbit can put it to sleep when its downloads finish." }
        if !vm.hasSecureConnection || (model.isConfigured && model.link == nil) {
            return "Pair \(pcName) again in Settings › My PCs. Sleeping after downloads needs Orbit's encrypted connection."
        }
        if model.features == .olderAgent || (model.features.isKnown && !model.features.has("powerAfter")) {
            return "Update Orbit PC Companion on \(pcName) to sleep or shut down when downloads finish."
        }
        if let error = model.featuresError, !model.features.isKnown {
            return vm.metrics.isOnline ? "Couldn't reach \(pcName). \(error)" :
                "\(pcName) is offline. A rule you set up earlier keeps running on the PC."
        }
        return nil
    }

    private func dialogTitle(_ action: PCPowerAction) -> String {
        action == .shutdown ? "Shut down \(pcName) when downloads finish?" : "Put \(pcName) to sleep when downloads finish?"
    }

    private func ruleTitle(_ rule: OrbitPowerRule) -> String {
        let verb = rule.action == "shutdown" ? "Shut down" : "Sleep"
        if rule.trigger == "task" {
            let label = model.tasks.first { $0.id == rule.taskID }?.label ?? "the watched app"
            return "\(verb) when \(label) finishes"
        }
        return "\(verb) when downloads finish"
    }

    private func waitingText(_ rule: OrbitPowerRule) -> String {
        let delay = rule.delaySeconds ?? 60
        return "Waiting. \(pcName) \(rule.action == "shutdown" ? "shuts down" : "sleeps") \(delay) seconds after that, unless you cancel."
    }

    private func countdownText(_ rule: OrbitPowerRule, end: Date, now: Date) -> String {
        let remaining = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        let verb = rule.action == "shutdown" ? "Shutting down" : "Sleeping"
        return remaining == 0 ? "\(verb) now…" : "\(verb) in \(remaining / 60):\(String(format: "%02d", remaining % 60))"
    }

    private func downloadDetail(_ item: OrbitPCDownloads.Item) -> String {
        let store: String
        switch item.store {
        case "steam": store = "Steam"
        case "epic": store = "Epic Games"
        case "gog": store = "GOG"
        default: store = item.store.capitalized
        }
        let state: String
        switch item.state {
        case "queued": state = "Queued"
        case "downloading": state = "Downloading"
        case "staging": state = "Installing"
        case "paused": state = "Paused"
        case "finished": state = "Done"
        case "failed": state = "Failed"
        default: state = item.state.capitalized
        }
        return "\(store) · \(state)"
    }
}
