import SwiftUI

// The PC tab's pages, defined once: the PC list and the Insights list on the PC tab, the iPad sidebar's two sections
// (§6.1) and `orbit://audio`-style links all open the same views with the same Pro gates.

extension OrbitPCPage {
    var title: String {
        switch self {
        case .audio: String(localized: "Audio")
        case .display: String(localized: "Display")
        case .runningApps: String(localized: "Running apps")
        case .clipboard: String(localized: "Clipboard")
        case .summary: String(localized: "Summary")
        case .sessions: String(localized: "Sessions")
        case .electricity: String(localized: "Electricity")
        case .monthlySummary: String(localized: "Monthly summary")
        case .hardware: String(localized: "Hardware")
        }
    }

    var systemImage: String {
        switch self {
        case .audio: "speaker.wave.2"
        case .display: "display"
        case .runningApps: "list.bullet.rectangle"
        case .clipboard: "doc.on.clipboard"
        case .summary: "chart.bar.xaxis"
        case .sessions: "chart.xyaxis.line"
        case .electricity: "bolt"
        case .monthlySummary: "calendar"
        case .hardware: "cpu"
        }
    }

    /// Sessions, Electricity and Monthly summary are part of Orbit Pro.
    var isPro: Bool {
        switch self {
        case .sessions, .electricity, .monthlySummary: true
        default: false
        }
    }
}

/// One PC page, behind its Pro gate where it has one. Push it on a navigation stack or make it a stack's root.
struct PCPageView: View {
    @ObservedObject var vm: OrbitViewModel
    let page: OrbitPCPage

    var body: some View {
        switch page {
        case .audio: AudioMixerView(vm: vm)
        case .display: DisplayModeView(vm: vm)
        case .runningApps: TaskManagerView(vm: vm)
        case .clipboard: ClipboardView(vm: vm)
        // Day and Week are free; the page itself locks Month and the electricity cost (Orbit/Insights).
        case .summary: SummaryDashboardView(vm: vm)
        case .sessions:
            OrbitProGate(title: "Session Graphs", message: "Recorded sessions with FPS, temperature and power history are part of Orbit Pro.") {
                SessionHistoryView(vm: vm)
            }
        case .electricity:
            OrbitProGate(title: "Electricity Cost", message: EnergyCostView.proMessage) { EnergyCostView(vm: vm) }
        case .monthlySummary:
            OrbitProGate(title: "Monthly Summary", message: MonthlySummaryView.proMessage) { MonthlySummaryView(vm: vm) }
        case .hardware: FullSpecsView(vm: vm)
        }
    }
}
