import SwiftUI

/// Settings › Widgets & Siri: what the Home Screen and Lock Screen widgets, the Control Center controls, Siri and the
/// Shortcuts actions do, and the credentials widgets use for each paired PC.
struct WidgetHelpView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var pairedPCs: [OrbitWidgetConnection] = []
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        List {
            Section {
                widgetRow("Power & quick controls", detail: "Wake, Sleep and Shut down buttons on the Home Screen.", icon: "power")
                widgetRow("PC overview", detail: "CPU, GPU, memory, video memory, FPS and temperatures, in three sizes.", icon: "desktopcomputer")
                widgetRow("Panels", detail: "Power, temperatures, cooling, storage and network.", icon: "square.grid.2x2")
                widgetRow("One reading", detail: "Any one of 18 sensors, on the Home Screen or the Lock Screen.", icon: "waveform.path.ecg")
                widgetRow("Buttons", detail: "Run 4 or 8 of your buttons from the Home Screen.", icon: "square.grid.3x2")
            } header: {
                OrbitSettingsHeader(String(localized: "Widgets"))
            } footer: {
                Text("Touch and hold an Orbit widget and tap Edit Widget to pick its PC or colour.")
            }
            .orbitRow()

            Section {
                widgetRow("Control Center", detail: "Open Control Center, tap +, then Add a Control, and search for Orbit: Power On, Sleep, Shut Down and the Orbit Button (iOS 18).", icon: "switch.2")
                widgetRow("Siri", detail: "\"Power on my PC with Orbit\", \"Lock my PC with Orbit\" or \"How is my PC doing in Orbit\".", icon: "mic")
            } header: {
                OrbitSettingsHeader(String(localized: "Control Center & Siri"))
            }
            .orbitRow()

            OrbitShortcutsHelpSections()

            Section {
                ForEach(pairedPCs) { pc in
                    Label {
                        Text(pc.name).foregroundStyle(palette.text1)
                    } icon: {
                        Image(systemName: "checkmark.shield").foregroundStyle(palette.text2)
                    }
                }
                if pairedPCs.isEmpty {
                    Text("Pair a PC and widgets reach it on their own.")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                }
                Button {
                    Task { await vm.prepareWidgetAccess(); pairedPCs = OrbitWidgetConnectionStore.connections() }
                } label: {
                    HStack {
                        Text(vm.isLoadingWidgetToken ? "Syncing…" : "Sync widget access")
                        Spacer()
                        if vm.isLoadingWidgetToken { ProgressView() }
                    }
                }
                .disabled(!vm.metrics.isOnline || vm.isDemoMode || vm.isLoadingWidgetToken)
                if let error = vm.widgetSetupError {
                    Text(error).font(.orbitFootnote).foregroundStyle(palette.danger)
                }
            } header: {
                OrbitSettingsHeader(String(localized: "PCs for widgets"))
            }
            .orbitRow()
        }
        .listStyle(.insetGrouped)
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Widgets & Siri")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { pairedPCs = OrbitWidgetConnectionStore.connections() }
    }

    private func widgetRow(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(palette.text2)
                .frame(width: OrbitSpacing.rowIconColumn)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.orbitBody)
                    .foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
