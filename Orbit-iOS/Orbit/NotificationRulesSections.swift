import SwiftUI

// Settings › Notifications: the parts that only concern this device (quiet hours, which PCs it shows alerts
// from). They live in `OrbitNotificationRules` in the App Group, so the Notification Service Extension follows
// them for pushes too.

/// Quiet hours: alerts arrive silently in Notification Center between two times.
struct NotificationQuietHoursSection: View {
    @State private var rules = OrbitLocalAlerts.rules

    var body: some View {
        Section {
            Toggle(isOn: binding(\.quietHours.enabled)) { Label("Quiet hours", systemImage: "moon") }
            if rules.quietHours.enabled {
                DatePicker("From", selection: time(\.quietHours.startMinute), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: time(\.quietHours.endMinute), displayedComponents: .hourAndMinute)
                Toggle(isOn: binding(\.quietHours.allowCritical)) {
                    Label("Let urgent alerts through", systemImage: "exclamationmark.triangle")
                }
            }
        } header: {
            Text("Quiet hours")
        } footer: {
            Text(rules.quietHours.allowCritical
                 ? "Alerts still arrive, silently. Urgent ones (a PC far over its temperature limit, heat that lasts, \"sleeping in 60 s\", a PC going offline) still sound. Only on this device."
                 : "Every alert arrives silently in Notification Center. Only on this device.")
        }
        .orbitRow()
    }

    private func binding<T>(_ keyPath: WritableKeyPath<OrbitNotificationRules, T>) -> Binding<T> {
        Binding(get: { rules[keyPath: keyPath] }, set: { value in
            rules[keyPath: keyPath] = value
            OrbitHaptics.selection()
            OrbitLocalAlerts.updateRules { $0[keyPath: keyPath] = value }
        })
    }

    /// Minutes after midnight as a time of today, for the pickers.
    private func time(_ keyPath: WritableKeyPath<OrbitNotificationRules, Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: rules[keyPath: keyPath] / 60, minute: rules[keyPath: keyPath] % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            rules[keyPath: keyPath] = minutes
            OrbitLocalAlerts.updateRules { $0[keyPath: keyPath] = minutes }
        })
    }
}

/// With several PCs: which of them may show alerts on this device. Each PC keeps its own alert choices (they're
/// saved on that PC); select a PC on the PC tab to change them.
struct NotificationPCsSection: View {
    let profiles: [SavedPC]
    let selectedID: String
    let deviceWord: String
    @State private var rules = OrbitLocalAlerts.rules

    var body: some View {
        Section {
            ForEach(profiles, id: \.id) { profile in
                Toggle(isOn: Binding(get: { !rules.mutedPCs.contains(profile.id) }, set: { on in
                    OrbitHaptics.selection()
                    if on { rules.mutedPCs.remove(profile.id) } else { rules.mutedPCs.insert(profile.id) }
                    let muted = rules.mutedPCs
                    OrbitLocalAlerts.updateRules { $0.mutedPCs = muted }
                })) {
                    Label(profile.id == selectedID ? "\(profile.name) (selected)" : profile.name, systemImage: "desktopcomputer")
                }
            }
        } header: {
            Text("PCs on this \(deviceWord)")
        } footer: {
            Text("Each PC keeps its own alert choices. The ones below are for the selected PC; pick another PC on the PC tab to change its alerts.")
        }
        .orbitRow()
    }
}
