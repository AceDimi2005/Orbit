import SwiftUI

/// PC › Readings › Edit: which three rings the PC tab shows and in which colours, which tiles in which order,
/// sensors from HWiNFO, a preset to start from, and whether the volume card shows. Saved per PC in the same layout key as before
/// (`dashboardLayout.v1.…`, synced through iCloud), so older layouts arrive already migrated.
struct ReadingsEditorView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var draft: DashboardConfiguration
    @State private var showsSensors = false
    @State private var renaming: PCSensorPin?
    @State private var newName = ""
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
                    OrbitRingCluster(items: PCRingReading.items(draft, vm: vm, palette: palette), maxDiameter: 72)
                        .padding(.vertical, 8)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    ForEach(draft.ringMetrics.indices, id: \.self) { index in
                        VStack(spacing: 0) {
                            PCRingMetricRow(title: PCRingMetricPicker.slotName(index), value: draft.longTitle(draft.ringMetrics[index]), selection: Binding(
                                get: { draft.ringMetrics[index] },
                                set: { metric in
                                    OrbitHaptics.selection()
                                    withAnimation(OrbitMotion.state) { draft.setRing(index, to: metric) }
                                }
                            ), sensors: draft.pinnedSensors)
                            PCRingColorRow(ring: PCRingMetricPicker.slotName(index), hex: $draft.ringColors[index])
                        }
                    }
                } header: {
                    header("Rings")
                } footer: {
                    Text("Three rings at the top of the PC tab: usage, temperatures, power, frame rate, clock, fans or any HWiNFO sensor, each in the theme's colour or its own. Usage and temperature rings still turn orange at 85 % and red at 95 %. Power, frame rate, clock and CPU fan rings fill against the highest value this PC has reached. Tip: touch and hold the rings to change them from the PC tab.")
                }
                .orbitRow()

                Section {
                    Button { showsSensors = true } label: {
                        OrbitListRow("Add from HWiNFO", systemImage: "waveform.path.ecg",
                                     value: draft.pinnedSensors.isEmpty ? nil : "\(draft.pinnedSensors.count)", numericValue: true)
                    }
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Any sensor HWiNFO shares on the PC, as a tile or a ring: hot spot and memory temperatures, voltages, fans, drives and more.")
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
                            HStack(spacing: 8) {
                                Label {
                                    Text(verbatim: draft.title(tile)).font(.orbitBody).foregroundStyle(palette.text1)
                                } icon: {
                                    // The list lines up a label's icon only when the label is the whole row.
                                    Image(systemName: draft.symbol(tile)).foregroundStyle(palette.text2).frame(width: 28)
                                }
                                if let pin = draft.pin(tile.sensorID) {
                                    Spacer(minLength: 0)
                                    sensorMenu(pin, tile: tile)
                                }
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
            // A swipe down would throw the changes away without a word; Cancel and Done say what they do.
            .interactiveDismissDisabled(draft != vm.dashboardConfiguration)
            .navigationDestination(isPresented: $showsSensors) {
                AllSensorsView(vm: vm, layout: $draft)
                    .environment(\.editMode, .constant(.inactive))
            }
            .alert("Rename sensor", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { pin in
                TextField(pin.label, text: $newName)
                Button("Save") { draft.rename(sensor: pin.id, to: newName) }
                Button("Cancel", role: .cancel) {}
            } message: { pin in
                Text("A short name fits better under a ring. Leave it empty for HWiNFO's own name, \(pin.label).")
            }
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

    /// A preset's rings, tiles and Live Activity focus; colours, sensors and the volume switch stay as the user set them.
    private func apply(_ preset: DashboardConfiguration) {
        draft = draft.applying(preset: preset)
    }

    private func sensorMenu(_ pin: PCSensorPin, tile: PCReadingTile) -> some View {
        Menu {
            Button { newName = pin.name ?? ""; renaming = pin } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) {
                withAnimation(OrbitMotion.state) { draft.removeTile(tile) }
            } label: { Label("Remove", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17))
                .foregroundStyle(palette.text2)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Options for \(pin.title)")
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .textCase(nil)
            .padding(.leading, -4)
    }
}
