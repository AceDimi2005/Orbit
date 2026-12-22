import SwiftUI
import UIKit

// Sensors from HWiNFO as rings and tiles of the PC tab: how their values are written, the row in "All sensors"
// that adds them, and the ring colours. Which ones are shown is part of the layout (`DashboardConfiguration`);
// their values come with every reading (`OrbitViewModel.sensorReadings`).

// MARK: - Values

enum PCSensorFormat {
    /// A sensor's value in the app's units and precision: "78" + "°", "1.215" + "V", "5.40" + "GHz".
    /// `compact` is for the inside of a ring.
    static func part(_ value: Double, pin: PCSensorPin, compact: Bool = false) -> PCValuePart {
        let unit = pin.unit
        let size = abs(value)
        switch pin.type {
        case "temperature":
            return PCValuePart(value: PCFormat.whole(value), unit: unit.uppercased().hasSuffix("F") ? "°F" : "°")
        case "voltage":
            return PCValuePart(value: PCFormat.number(value, digits: compact || size >= 10 ? 2 : 3), unit: unit)
        case "current":
            return PCValuePart(value: PCFormat.number(value, digits: size >= 10 ? 1 : 2), unit: unit)
        case "fan" where unit.uppercased() == "RPM":
            return PCValuePart(value: PCFormat.whole(value), unit: "rpm")
        case "clock" where unit == "MHz" && size >= 1000:
            return PCValuePart(value: PCFormat.number(value / 1000, digits: 2), unit: "GHz")
        case "clock":
            return PCValuePart(value: PCFormat.whole(value), unit: unit)
        default: break
        }
        switch unit {
        case "%": return PCValuePart(value: compact || size >= 10 || value == value.rounded() ? PCFormat.whole(value) : PCFormat.number(value), unit: "%")
        case "Yes/No": return PCValuePart(value: value == 0 ? "No" : "Yes")
        case "MB" where size >= 1000: return PCValuePart(value: PCFormat.number(value / 1024), unit: "GB")
        case "KB/s" where size >= 1000: return PCValuePart(value: PCFormat.number(value / 1024), unit: "MB/s")
        case "FPS": return PCValuePart(value: PCFormat.whole(value), unit: "fps")
        default:
            let digits = value == value.rounded() || size >= 100 ? 0 : (size >= 10 || compact ? 1 : 2)
            return PCValuePart(value: PCFormat.number(value, digits: digits), unit: unit.isEmpty ? nil : unit)
        }
    }

    static func text(_ part: PCValuePart) -> String {
        guard let unit = part.unit, !unit.isEmpty else { return part.value }
        return part.value + (unit.hasPrefix("°") || unit == "%" ? "" : " ") + unit
    }

    /// Under a ring: the highest value since HWiNFO started.
    static func caption(_ reading: OrbitSensorReading?, pin: PCSensorPin) -> String? {
        reading?.max.map { "Max \(text(part($0, pin: pin, compact: true)))" }
    }

    /// The chart's axis: gigahertz and gigabytes for values that would otherwise be long numbers.
    static func chartScale(_ pin: PCSensorPin, highest: Double?) -> (divisor: Double, unit: String) {
        let large = (highest ?? 0) >= 1000
        switch pin.unit {
        case "MHz" where large: return (1000, "GHz")
        case "MB" where large: return (1024, "GB")
        case "KB/s" where large: return (1024, "MB/s")
        case "RPM": return (1, "rpm")
        case "Yes/No": return (1, "")
        default: return (1, pin.unit)
        }
    }

    /// "NVIDIA GeForce RTX 4080" from "GPU [#0]: NVIDIA GeForce RTX 4080", for the line under a tile.
    static func shortSource(_ sensor: String) -> String {
        guard let colon = sensor.range(of: "]: ") ?? sensor.range(of: ": ") else { return sensor }
        let rest = String(sensor[colon.upperBound...])
        return rest.isEmpty ? sensor : rest
    }
}

// MARK: - Colours

extension Color {
    /// "FF5A5F" as the layout saves it.
    init?(orbitHex hex: String) {
        guard let clean = PCRingColor.cleaned(hex), let rgb = UInt32(clean, radix: 16) else { return nil }
        self.init(orbitRGB: rgb)
    }

    /// Six hexadecimal digits in sRGB, for saving a colour from the system picker.
    var orbitHex: String? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}

/// One ring's colour as a menu, for the rings' context menu: the theme's colour or one of Orbit's eight.
struct PCRingColorMenu: View {
    let title: String
    @Binding var hex: String?

    var body: some View {
        Picker(selection: $hex) {
            Text("Theme colour").tag(String?.none)
            ForEach(PCRingColor.allCases) { color in
                Label { Text(color.name) } icon: { Self.dot(color) }.tag(String?.some(color.rawValue))
            }
            if let hex, PCRingColor(rawValue: hex) == nil { Text("Custom").tag(String?.some(hex)) }
        } label: {
            Text(title)
        }
        .pickerStyle(.menu)
    }

    /// Menus draw symbols in one colour unless the image brings its own.
    private static func dot(_ color: PCRingColor) -> Image {
        let symbol = UIImage(systemName: "circle.fill") ?? UIImage()
        return Image(uiImage: symbol.withTintColor(UIColor(Color(orbitHex: color.rawValue) ?? .gray), renderingMode: .alwaysOriginal))
    }
}

/// One ring's colour as a row of swatches: the theme's colour, Orbit's eight, and the system colour picker.
struct PCRingColorRow: View {
    let ring: String
    @Binding var hex: String?
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            swatch(nil, color: palette.accent, name: "Theme colour")
            ForEach(PCRingColor.allCases) { color in
                swatch(color.rawValue, color: Color(orbitHex: color.rawValue) ?? .gray, name: color.name)
            }
            ColorPicker(selection: Binding(
                get: { hex.flatMap(Color.init(orbitHex:)) ?? palette.accent },
                set: { hex = $0.orbitHex }
            ), supportsOpacity: false) { Text("Custom colour, \(ring)") }
                .labelsHidden()
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colour, \(ring)")
    }

    private func swatch(_ value: String?, color: Color, name: String) -> some View {
        let selected = hex == value
        return Button {
            OrbitHaptics.selection()
            withAnimation(OrbitMotion.state) { hex = value }
        } label: {
            Circle()
                .fill(color)
                .frame(width: 20, height: 20)
                .overlay {
                    // The theme's own colour is marked, so it isn't taken for a ninth fixed one.
                    if value == nil {
                        Image(systemName: "paintpalette.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.bg0)
                    }
                }
                .padding(3)
                .overlay { Circle().strokeBorder(selected ? palette.text1 : .clear, lineWidth: 2) }
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Adding a sensor

extension PCSensorPin {
    init(_ reading: OrbitSensorReading, group: OrbitSensorGroup) {
        self.init(id: reading.id, label: reading.label, sensor: group.name, type: reading.type, unit: reading.unit)
    }
}

/// One sensor in "All sensors" with its live value. Tapping it shows or hides it on the PC tab: as a tile, or in one
/// of the three rings.
struct SensorPinRow: View {
    let reading: OrbitSensorReading
    let group: OrbitSensorGroup
    @Binding var layout: DashboardConfiguration
    @Environment(\.orbitPalette) private var palette

    private var pin: PCSensorPin { PCSensorPin(reading, group: group) }
    private var ring: Int? { layout.ringMetrics.firstIndex(of: .sensor(reading.id)) }
    private var hasTile: Bool { layout.orderedVisibleTiles.contains(.sensor(reading.id)) }

    var body: some View {
        Menu {
            Section("Show on the PC tab") {
                Toggle(isOn: Binding(get: { hasTile }, set: { show in
                    change { if show { $0.addTile(pin) } else { $0.removeTile(.sensor(reading.id)) } }
                })) { Label("Tile", systemImage: "square.grid.2x2") }
                ForEach(layout.ringMetrics.indices, id: \.self) { index in
                    Button { change { $0.setRing(index, to: pin) } } label: {
                        Label(PCRingMetricPicker.slotName(index), systemImage: ring == index ? "checkmark" : "circle")
                    }
                }
            }
        } label: {
            OrbitListRow(reading.label, value: reading.formatted, numericValue: true, showsChevron: false) {
                Image(systemName: hasTile || ring != nil ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 17))
                    .foregroundStyle(hasTile || ring != nil ? palette.accentText : palette.glyph)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(reading.label)
        .accessibilityValue([reading.formatted, hasTile ? "Shown as a tile" : nil, ring.map { "Shown in the \(PCRingMetricPicker.slotName($0).lowercased())" }]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Shows this sensor on the PC tab")
    }

    private func change(_ edit: (inout DashboardConfiguration) -> Void) {
        OrbitHaptics.selection()
        withAnimation(OrbitMotion.state) { edit(&layout) }
    }
}
