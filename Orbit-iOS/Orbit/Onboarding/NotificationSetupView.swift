import SwiftUI
import UIKit
import UserNotifications

// The notifications explanation card: opened from the "You're set" checklist after pairing (OrbitTips.swift on the
// onboarding branch, as `NotificationSetupView()`) and from Settings › Notifications. Orbit never asks for
// notification permission at launch: only here, after the person has read what they'll get and chosen a preset.
// This file replaces the onboarding branch's placeholder of the same name and path.

struct NotificationSetupView: View {
    /// Called after the card closes (set up or "Not now").
    var onFinish: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var preset: OrbitAlertPreset = .recommended
    @State private var phase: Phase = .intro
    @State private var problem: String?

    enum Phase: Equatable { case intro, working, done, denied }

    init(onFinish: (() -> Void)? = nil) {
        self.onFinish = onFinish
    }

    private var isDemo: Bool { UserDefaults.standard.bool(forKey: "demoMode") }
    private var alreadyOn: Bool { OrbitNotificationPreferences.isEnabled }
    private var pcName: String {
        let id = UserDefaults.standard.string(forKey: "selectedPCID") ?? ""
        return isDemo ? "your PC" : OrbitPCLink.savedProfiles().first { $0.id == id }?.name ?? "your PC"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
                    switch phase {
                    case .done: doneContent
                    case .denied: deniedContent
                    default: introContent
                    }
                }
                .padding(.horizontal, OrbitSpacing.m)
                .padding(.vertical, OrbitSpacing.l)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) { footer }
            .orbitCanvas()
            .toolbar {
                if phase == .intro {
                    ToolbarItem(placement: .topBarTrailing) { Button("Not now") { close() } }
                }
            }
        }
        .orbitAppearance()
        .interactiveDismissDisabled(phase == .working)
    }

    // MARK: Intro

    @ViewBuilder
    private var introContent: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.xs) {
            Image(systemName: "bell.badge")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            Text("Know what your PC is doing")
                .font(.orbitDisplay)
                .foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            Text("Orbit tells you when \(pcName) needs you, even when the app is closed. Alerts are end-to-end encrypted: only this \(deviceWord) can read them.")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }

        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("Choose what you hear about", topPadding: 0)
            OrbitListGroup {
                ForEach(Array(OrbitAlertPreset.allCases.enumerated()), id: \.element) { index, item in
                    if index > 0 { OrbitListDivider() }
                    Button {
                        OrbitHaptics.selection()
                        preset = item
                    } label: {
                        OrbitListRow(item.title, systemImage: item.systemImage, subtitle: item.subtitle, showsChevron: false) {
                            Image(systemName: preset == item ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(preset == item ? palette.accent : palette.glyph)
                        }
                    }
                    .buttonStyle(OrbitRowButtonStyle())
                    .accessibilityAddTraits(preset == item ? .isSelected : [])
                }
            }
        }

        VStack(alignment: .leading, spacing: OrbitSpacing.s) {
            ForEach(preset.highlights, id: \.text) { line in
                Label {
                    Text(line.text).font(.orbitSubhead).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: line.icon).foregroundStyle(palette.accent).frame(width: 24)
                }
            }
        }
        .padding(OrbitSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .orbitCard()

        Text("You can change every alert, set quiet hours or snooze one for an hour later in Settings › Notifications.")
            .font(.orbitFootnote)
            .foregroundStyle(palette.text3)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Done and denied

    @ViewBuilder
    private var doneContent: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(palette.positive)
                .accessibilityHidden(true)
            Text("Notifications are on")
                .font(.orbitDisplay)
                .foregroundStyle(palette.text1)
            Text(doneMessage)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let problem {
            PCSubpageMessage(text: problem, kind: .error)
        }
    }

    private var doneMessage: String {
        if isDemo { return "Demo mode: nothing is sent to a PC. Pair your own PC to get its alerts." }
        if preset.highlights.contains(where: { $0.text.contains("first day") }) {
            return "\(preset.title) alerts are set on \(pcName). Tomorrow morning you'll get a report of your first day."
        }
        return "\(preset.title) alerts are set on \(pcName)."
    }

    @ViewBuilder
    private var deniedContent: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.xs) {
            Image(systemName: "bell.slash")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(palette.text3)
                .accessibilityHidden(true)
            Text("Notifications are off for Orbit")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
            Text("Turn on Allow Notifications for Orbit in iOS Settings, then come back to Settings › Notifications.")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: OrbitSpacing.s) {
            switch phase {
            case .intro, .working:
                Button {
                    Task { await turnOn() }
                } label: {
                    if phase == .working {
                        ProgressView()
                    } else {
                        Text(alreadyOn ? "Use \(preset.title) Alerts" : "Turn On Notifications")
                    }
                }
                .buttonStyle(OrbitPrimaryButtonStyle())
                .disabled(phase == .working)
            case .done:
                Button("Done") { close() }.buttonStyle(OrbitPrimaryButtonStyle())
            case .denied:
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(OrbitPrimaryButtonStyle())
                Button("Close") { close() }.buttonStyle(OrbitTextButtonStyle())
            }
        }
        .padding(.horizontal, OrbitSpacing.m)
        .padding(.vertical, OrbitSpacing.s)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(palette.bg0.opacity(0.96).ignoresSafeArea(edges: .bottom))
    }

    // MARK: Actions

    private func turnOn() async {
        phase = .working
        problem = nil
        if !alreadyOn, let failure = await OrbitNotificationSwitch.enable() {
            _ = failure
            phase = .denied
            OrbitHaptics.warning()
            return
        }
        OrbitLocalAlerts.updateRules { $0.preset = preset.rawValue }
        if !isDemo { problem = await Self.apply(preset, to: OrbitPCLink.selected()) }
        OrbitHaptics.success()
        withAnimation(OrbitMotion.state) { phase = .done }
    }

    /// Writes the preset into the PC's alert settings (`GET` then `PUT /api/alerts`, so keys the app doesn't
    /// know survive). Returns a sentence when the PC couldn't be reached.
    static func apply(_ preset: OrbitAlertPreset, to link: OrbitPCLink?) async -> String? {
        guard let link else { return "Your alert choices are saved on the PC the next time Orbit reaches it from Settings › Notifications." }
        do {
            let features = try await OrbitFeatureStore.shared.features(for: link)
            guard features.has("alerts") else { return "\(link.name) runs an older PC Companion: update it to choose its alerts." }
            let raw: OrbitJSON = try await link.client.get("/api/alerts")
            let settings = preset.applied(to: OrbitAlertSettings(raw: raw))
            let _: OrbitJSON = try await link.client.send("/api/alerts", method: "PUT", body: settings.raw)
            return nil
        } catch {
            return "Couldn't save the alerts on \(link.name). \(OrbitPlainError.describe(error))"
        }
    }

    private var deviceWord: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    private func close() {
        dismiss()
        onFinish?()
    }
}
