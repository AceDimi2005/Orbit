import SwiftUI
import UIKit

// The one bar at the bottom of every tab for something that is running on the PC right now: Windows'
// power countdown with Cancel, and later file transfers. It is attached once to the root TabView: on
// iOS 26.1+ as the tab bar's bottom accessory, before that as a glass capsule inset at the bottom of
// each tab's root (`orbitActivityInset`). A power countdown always wins over a transfer.

/// What the accessory shows, highest priority first.
enum OrbitBottomActivity: Equatable {
    /// Windows counts down to Shut Down or Restart (or has just started it).
    case power(OrbitPowerCountdown)
    /// For 2 s after a cancel: "Shutdown cancelled".
    case note(String)
    /// A file transfer the Files tab reports through `OrbitActivityCenter`.
    case transfer(OrbitActivityCenter.Transfer)

    @MainActor
    static func current(vm: OrbitViewModel, center: OrbitActivityCenter, at date: Date = Date()) -> OrbitBottomActivity? {
        if let countdown = vm.powerCountdown.visible(at: date) { return .power(countdown) }
        if let note = center.powerNote { return .note(note) }
        if let transfer = center.transfer { return .transfer(transfer) }
        return nil
    }
}

/// App-wide activities that aren't the view model's: the short note after a cancel, and file transfers.
/// Files publishes its uploads, downloads and operations here (`beginTransfer`, `updateTransfer`, `endTransfer`),
/// with a cancel handler (Orbit/Files/PCFilesStore.swift).
@MainActor
final class OrbitActivityCenter: ObservableObject {
    static let shared = OrbitActivityCenter()

    struct Transfer: Equatable, Identifiable {
        let id: UUID
        /// "Uploading Projects".
        var title: String
        /// "34 of 120".
        var detail: String?
        /// 0…1, or nil while unknown.
        var progress: Double?
    }

    @Published private(set) var powerNote: String?
    @Published private(set) var transfer: Transfer?
    private var cancelTransfer: (() -> Void)?
    private var noteTask: Task<Void, Never>?

    /// "Shutdown cancelled" for 2 seconds, then the accessory hides.
    func notePowerCancelled(_ message: String) {
        note(message)
    }

    /// A finished transfer ("Uploaded Projects") for 2 seconds, with the same check mark.
    func noteFinished(_ message: String) {
        note(message)
    }

    private func note(_ message: String) {
        noteTask?.cancel()
        powerNote = message
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.powerNote = nil
        }
    }

    func beginTransfer(_ transfer: Transfer, onCancel: (() -> Void)?) {
        self.transfer = transfer
        cancelTransfer = onCancel
    }

    func updateTransfer(_ transfer: Transfer) {
        guard self.transfer?.id == transfer.id else { return }
        self.transfer = transfer
    }

    func endTransfer(_ id: UUID) {
        guard transfer?.id == id else { return }
        transfer = nil
        cancelTransfer = nil
    }

    var canCancelTransfer: Bool { cancelTransfer != nil }

    func cancelCurrentTransfer() { cancelTransfer?() }
}

// MARK: - Attaching

extension View {
    /// On the root TabView: the tab bar's bottom accessory on iOS 26.1 and later.
    func orbitActivityAccessory(vm: OrbitViewModel) -> some View {
        modifier(OrbitActivityAccessoryModifier(vm: vm))
    }

    /// On each tab's root: the same bar as a glass capsule above the tab bar, before iOS 26.1.
    func orbitActivityInset(vm: OrbitViewModel) -> some View {
        modifier(OrbitActivityInsetModifier(vm: vm))
    }
}

/// iPad shows the bar inset in each tab (a sidebar or a top tab bar has no bottom accessory to carry it), so it is
/// always exactly one bar, in the same place, on every iPad layout.
private enum OrbitActivityPlacement {
    @MainActor static var usesInset: Bool { UIDevice.current.userInterfaceIdiom == .pad }
}

private struct OrbitActivityAccessoryModifier: ViewModifier {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var center = OrbitActivityCenter.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *), !OrbitActivityPlacement.usesInset {
            content.tabViewBottomAccessory(isEnabled: OrbitBottomActivity.current(vm: vm, center: center) != nil) {
                OrbitActivityAccessoryContent(vm: vm, inGlass: true)
            }
        } else {
            content
        }
    }
}

private struct OrbitActivityInsetModifier: ViewModifier {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var center = OrbitActivityCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *), !OrbitActivityPlacement.usesInset {
            content
        } else {
            let shown = OrbitBottomActivity.current(vm: vm, center: center) != nil
            content
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if shown {
                        OrbitActivityAccessoryContent(vm: vm, inGlass: false)
                            .frame(minHeight: 52)
                            .orbitGlass(in: Capsule(), interactive: true)
                            // A phone-width capsule, centred, on a wide iPad page.
                            .frame(maxWidth: 560)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: shown)
        }
    }
}

// MARK: - Content

/// The bar's content. `inGlass` is true inside the system accessory, which draws its own glass capsule.
struct OrbitActivityAccessoryContent: View {
    @ObservedObject var vm: OrbitViewModel
    var inGlass: Bool
    @ObservedObject private var center = OrbitActivityCenter.shared

    var body: some View {
        if #available(iOS 26, *) {
            OrbitActivityAccessoryPlacementReader(vm: vm, center: center)
        } else {
            OrbitActivityAccessoryBar(vm: vm, center: center, isInline: false)
        }
    }
}

@available(iOS 26, *)
private struct OrbitActivityAccessoryPlacementReader: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject var center: OrbitActivityCenter
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        OrbitActivityAccessoryBar(vm: vm, center: center, isInline: placement == .inline)
    }
}

/// Expanded: a 24 pt ring, "Shutting down in 0:24", and a compact white Cancel. Inline (the tab bar is
/// minimised): the ring, "0:24" and an icon-only Cancel. Tapping the text opens the Power sheet.
private struct OrbitActivityAccessoryBar: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject var center: OrbitActivityCenter
    var isInline: Bool
    @State private var total: Double = 30
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let activity = OrbitBottomActivity.current(vm: vm, center: center, at: context.date) {
                row(activity, at: context.date)
                    .padding(.leading, isInline ? 12 : 14)
                    .padding(.trailing, isInline ? 6 : 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func row(_ activity: OrbitBottomActivity, at date: Date) -> some View {
        switch activity {
        case .power(let countdown):
            powerRow(countdown, at: date)
        case .note(let message):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.positive)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        case .transfer(let transfer):
            transferRow(transfer)
        }
    }

    private func powerRow(_ countdown: OrbitPowerCountdown, at date: Date) -> some View {
        let running = countdown.isRunning(at: date)
        let left = countdown.secondsLeft(at: date)
        let failed = vm.powerCancelError != nil && running
        return HStack(spacing: 10) {
            Button { vm.powerSheet = OrbitPowerSheetRequest() } label: {
                HStack(spacing: 10) {
                    OrbitRing(progress: running ? Double(left) / max(total, 1) : 0, tint: palette.warning, lineWidth: 3.5)
                        .frame(width: 24, height: 24)
                    label(countdown, running: running, failed: failed, at: date)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(OrbitPlainPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(failed ? "Couldn't cancel. \(countdown.spokenSummary(at: date))" : countdown.spokenSummary(at: date))
            .accessibilityHint("Opens Power")

            if running {
                if isInline {
                    Button { cancel(countdown) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(OrbitPlainPressStyle())
                    .foregroundStyle(palette.text1)
                    .disabled(vm.isCancellingPower)
                    .accessibilityLabel(countdown.cancelTitle)
                } else {
                    Button { cancel(countdown) } label: {
                        if vm.isCancellingPower {
                            ProgressView().controlSize(.small).tint(palette.onPrimary)
                        } else {
                            Text("Cancel")
                        }
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle(size: .mini, fullWidth: false, haptic: true))
                    .disabled(vm.isCancellingPower)
                    .accessibilityLabel(countdown.cancelTitle)
                }
            }
        }
        .onAppear { total = max(30, Double(left)) }
        .onChange(of: countdown) { _, new in total = max(30, Double(new.secondsLeft())) }
    }

    @ViewBuilder
    private func label(_ countdown: OrbitPowerCountdown, running: Bool, failed: Bool, at date: Date) -> some View {
        let clock = Text(verbatim: countdown.clock(at: date))
            .font(.system(.subheadline, design: .rounded, weight: .semibold).monospacedDigit())
        if isInline {
            clock
                .foregroundStyle(failed ? palette.danger : palette.text1)
                .contentTransition(.numericText(countsDown: true))
        } else if !running {
            Text(countdown.isRestart ? "Restarting…" : "Shutting down…")
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.text1)
                .lineLimit(1)
        } else if failed {
            Text("Couldn't cancel · \(clock)")
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.danger)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        } else {
            Text("\(countdown.isRestart ? "Restarting in" : "Shutting down in") \(clock)")
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.numericText(countsDown: true))
        }
    }

    private func cancel(_ countdown: OrbitPowerCountdown) {
        Task {
            if await vm.cancelPowerCountdown() {
                OrbitHaptics.success()
                center.notePowerCancelled(countdown.cancelledMessage)
            } else {
                OrbitHaptics.error()
            }
        }
    }

    private func transferRow(_ transfer: OrbitActivityCenter.Transfer) -> some View {
        HStack(spacing: 10) {
            OrbitRing(progress: transfer.progress, lineWidth: 3.5)
                .frame(width: 24, height: 24)
            if isInline {
                Text(verbatim: transfer.progress.map { "\(Int(($0 * 100).rounded())) %" } ?? "…")
                    .font(.system(.subheadline, design: .rounded, weight: .semibold).monospacedDigit())
                    .foregroundStyle(palette.text1)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(transfer.title)
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.text1)
                    if let detail = transfer.detail {
                        Text(verbatim: detail)
                            .font(.orbitFootnote.monospacedDigit())
                            .foregroundStyle(palette.text2)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            if center.canCancelTransfer {
                if isInline {
                    Button { center.cancelCurrentTransfer() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(OrbitPlainPressStyle())
                    .foregroundStyle(palette.text1)
                    .accessibilityLabel("Cancel transfer")
                } else {
                    Button("Cancel") { center.cancelCurrentTransfer() }
                        .buttonStyle(OrbitSecondaryButtonStyle(size: .mini))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
