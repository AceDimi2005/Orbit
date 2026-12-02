import SwiftUI

// PLACEHOLDER — the notifications branch replaces this whole file with the real NotificationSetupView (its own
// permission prompt and digests). It exists only so this branch builds on its own; at merge, keep the other
// branch's version and delete this one. Called from the "You're set" checklist (OrbitTips.swift) as
// `NotificationSetupView()`.

/// Placeholder: explains notifications and opens Settings › Notifications, where they are turned on today.
struct NotificationSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        NavigationStack {
            VStack(spacing: OrbitSpacing.l) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(palette.text3)
                    .accessibilityHidden(true)
                Text("Notifications from your PC")
                    .font(.orbitTitle)
                    .foregroundStyle(palette.text1)
                    .multilineTextAlignment(.center)
                Text("Turn them on in Settings › Notifications on the PC tab.")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                Button("Open Notifications settings") {
                    dismiss()
                    OrbitSettingsRouter.shared.pending = .notifications
                }
                .buttonStyle(OrbitPrimaryButtonStyle())
            }
            .padding(OrbitSpacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .orbitCanvas()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Not now") { dismiss() } }
            }
        }
        .orbitAppearance()
    }
}
