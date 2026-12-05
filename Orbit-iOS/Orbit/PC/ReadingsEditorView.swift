import SwiftUI

/// PC › Readings › Edit: which three rings the PC tab shows, which tiles in which order, a preset to start
/// from, and whether the volume card shows. Saved per PC in the same layout key as before
/// (`dashboardLayout.v1.…`, synced through iCloud), so older layouts arrive already migrated.
struct ReadingsEditorView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var draft: DashboardConfiguration
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette

    init(vm: OrbitViewModel) {
        self.vm = vm
        _draft = State(initialValue: vm.dashboardConfiguration)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Menu {
                        ForEach(DashboardConfiguration.presets, id: \.name) { preset in
                            Button {
                                OrbitHaptics.selection()
                                withAnimation(OrbitMotion.state) { apply(preset.configuration) }
                            } label: {
                                if draft.showsSameReadings(as: preset.configuration) {
                                    Label(preset.name, systemImage: "checkmark")
                                } else {
                                    Text(preset.name)
                                }
                            }
                        }
                    } label: {
                        OrbitListRow("Preset", systemImage: "square.grid.2x2", value: currentPresetName ?? "Custom", showsChevron: false) {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.glyph)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("A preset sets the rings and tiles together. You can change them after.")
                }
                .orbitRow()

                Section {
                    ForEach(draft.ringMetrics.indices, id: \.self) { index in
                        PCRingMetricPicker(title: PCRingMetricPicker.slotName(index), selection: Binding(
                            get: { draft.ringMetrics[index] },
                            set: { metric in
                                OrbitHaptics.selection()
                                withAnimation(OrbitMotion.state) { draft.setRing(index, to: metric) }
                            }
                        ))
                        .tint(palette.text2)
                    }
                } header: {
                    header("Rings")
                } footer: {
                    Text("Three rings at the top of the PC tab: usage, temperatures, power, frame rate, clock or fans. Usage and temperature rings turn orange at 85 % and red at 95 %. Power, frame rate, clock and CPU fan rings fill against the highest value this PC has reached. Tip: touch and hold the rings to change them from the PC tab.")
                }
                .orbitRow()

                Section {
                    ForEach(draft.tileOrder) { tile in
                        Toggle(isOn: Binding(
                            get: { draft.visibleTiles.contains(tile) },
                            set: { visible in
                                OrbitHaptics.selection()
                                withAnimation(OrbitMotion.state) { draft.setTileVisible(tile, visible) }
                            }
                        )) {
                            Label {
                                Text(tile.title).font(.orbitBody).foregroundStyle(palette.text1)
                            } icon: {
                                Image(systemName: tile.symbol).foregroundStyle(palette.text2)
                            }
                        }
                    }
                    .onMove { source, destination in draft.tileOrder.move(fromOffsets: source, toOffset: destination) }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        header("Tiles")
                        Spacer(minLength: 8)
                        Text(verbatim: "\(draft.orderedVisibleTiles.count) shown")
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                            .textCase(nil)
                    }
                } footer: {
                    Text("Drag to reorder. A tile for a sensor your PC doesn't report shows “—”.")
                }
                .orbitRow()

                Section {
                    Toggle(isOn: $draft.showsVolume) {
                        Label {
                            Text("Show volume").font(.orbitBody).foregroundStyle(palette.text1)
                        } icon: {
                            Image(systemName: "speaker.wave.2").foregroundStyle(palette.text2)
                        }
                    }
                } footer: {
                    Text("The PC volume card under the stream card. Remote › Media has the same control.")
                }
                .orbitRow()
            }
            .listStyle(.insetGrouped)
            .orbitListChrome()
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Readings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        OrbitHaptics.success()
                        vm.dashboardConfiguration = draft
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .orbitAppearance()
    }

    private var currentPresetName: String? {
        DashboardConfiguration.presets.first { draft.showsSameReadings(as: $0.configuration) }?.name
    }

    /// A preset's rings, tiles and Live Activity focus; the volume switch stays as the user set it.
    private func apply(_ preset: DashboardConfiguration) {
        let showsVolume = draft.showsVolume
        draft = preset
        draft.showsVolume = showsVolume
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .textCase(nil)
            .padding(.leading, -4)
    }
}
