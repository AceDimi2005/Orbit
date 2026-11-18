import SwiftUI

/// Settings › Apple Watch: whether the Watch is paired and reachable, a manual sync, and what Orbit does on the wrist
/// (Air Mouse, power and shortcuts, the presentation remote, Smart Stack and complications).
struct AppleWatchCompanionHelpView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var watchBridge = OrbitWatchBridge.shared
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @Environment(\.orbitPalette) private var palette

    private struct Feature: Identifiable {
        let title: String
        let icon: String
        let points: [String]
        var id: String { title }
    }

    private var features: [Feature] {
        [
            Feature(title: String(localized: "Air Mouse"), icon: "gyroscope", points: [
                String(localized: "Open Orbit on Apple Watch and swipe to the Mouse page."),
                String(localized: "Tap Start motion and tilt or turn your wrist to move the Windows cursor."),
                String(localized: "Switch between Gyro Glide (speed) and Laser Pointer (pointing at the screen)."),
                String(localized: "Turn the Digital Crown to scroll, and tap Left click, Right click, Double click or Hold to drag.")
            ]),
            Feature(title: String(localized: "Power and shortcuts"), icon: "power", points: [
                String(localized: "Power On (Wake-on-LAN) works over the Watch's Wi-Fi and through your iPhone."),
                String(localized: "Lock and Power sit on the PC page. Sleep, Restart and Shut down each ask first, and Windows' countdown can be cancelled from your wrist."),
                String(localized: "Further down the PC page: Show desktop, Switch app, Task View, Take screenshot and Toggle HDR.")
            ]),
            Feature(title: String(localized: "Presentation remote"), icon: "rectangle.inset.filled.and.person.filled", points: [
                String(localized: "The Slides page appears while a slide show runs: tap for the next slide, or turn the Digital Crown one step forward or back."),
                String(localized: "See slide x of y and your talk time. Under More, turn on a tap on your wrist every few minutes (with Silent Mode on, it makes no sound)."),
                String(localized: "It works through your iPhone, or straight to the PC over the Watch's Wi-Fi.")
            ]),
            Feature(title: String(localized: "Smart Stack and complications"), icon: "applewatch.watchface", points: [
                String(localized: "A Live Activity started on iPhone shows in the Watch's Smart Stack with live readings and Power On / Shut Down."),
                String(localized: "Add Orbit complications to any watch face to see a reading or wake your PC with one tap."),
                String(localized: "The Watch follows your iPhone's theme (\(theme.title)).")
            ])
        ]
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    OrbitSettingsGlyph(systemImage: "applewatch")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Orbit for Apple Watch")
                            .font(.orbitHeadline)
                            .foregroundStyle(palette.text1)
                            .fixedSize(horizontal: false, vertical: true)
                        OrbitStatusPill(watchBridge.isWatchReachable ? .online : .offline, text: watchStatusTitle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Sync") {
                        OrbitHaptics.tap()
                        watchBridge.pushStateToWatch(force: true)
                    }
                    .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))
                    .disabled(!watchBridge.isWatchPaired)
                }
                .padding(.vertical, 6)
                Text(watchStatusText)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if let lastSync = watchBridge.lastWatchSync {
                    Text("Last synced \(lastSync.formatted(date: .omitted, time: .shortened))")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text3)
                }
            }
            .orbitRow()

            ForEach(features) { feature in
                Section {
                    ForEach(Array(feature.points.enumerated()), id: \.offset) { index, point in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: "\(index + 1)")
                                .font(.orbitFootnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.text2)
                                .frame(width: OrbitSpacing.rowIconColumn)
                            Text(point)
                                .font(.orbitSubhead)
                                .foregroundStyle(palette.text1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    OrbitSettingsHeader(feature.title)
                }
                .orbitRow()
            }
        }
        .listStyle(.insetGrouped)
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var watchStatusTitle: String {
        if watchBridge.isWatchReachable { return String(localized: "Connected") }
        if watchBridge.isWatchPaired { return watchBridge.isWatchAppInstalled ? String(localized: "Paired · app installed") : String(localized: "Paired") }
        return String(localized: "Not paired")
    }

    private var watchStatusText: String {
        if !watchBridge.isWatchSupported {
            return String(localized: "This device can't pair with an Apple Watch.")
        }
        if watchBridge.isWatchReachable {
            return String(localized: "Readings, games and PCs reach the Watch live.")
        }
        if watchBridge.isWatchPaired {
            return String(localized: "Your PCs and settings are on the Watch. Open Orbit there for live readings.")
        }
        return String(localized: "Pair an Apple Watch with this iPhone to use Air Mouse, power controls and complications.")
    }
}
