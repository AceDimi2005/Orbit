import AppKit
import SwiftUI

#if DEBUG
// MARK: - Screenshots without a PC

/// `ORBIT_SNAPSHOT=1 [ORBIT_SNAPSHOT_SECTIONS=overview,library,…] [ORBIT_SNAPSHOT_QUIT=1] Orbit.app/Contents/MacOS/Orbit`
/// turns on demo mode (sample PC, games, readings; nothing is sent anywhere), walks the main window through the
/// sidebar pages and saves each one as a PNG, then renders the Power popover, the menu bar extra and every Settings
/// tab. Files land in the app container: ~/Library/Containers/<bundle id>/Data/Library/Application Support/Snapshots
/// (the path is printed). Section names are `MacSection` raw values plus `power`, `menubar` and `settings`
/// (default: all). Demo mode is switched back off afterwards when it was off before.
@MainActor
enum MacSnapshot {
    private static var started = false

    static var isRequested: Bool { ProcessInfo.processInfo.environment["ORBIT_SNAPSHOT"] == "1" }

    static func startIfRequested(vm: OrbitMacViewModel) {
        guard isRequested, !started else { return }
        started = true
        Task { await run(vm: vm) }
    }

    private static func run(vm: OrbitMacViewModel) async {
        let environment = ProcessInfo.processInfo.environment
        let requested = (environment["ORBIT_SNAPSHOT_SECTIONS"] ?? "all")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func wants(_ name: String) -> Bool { requested.contains("all") || requested.contains(name.lowercased()) }

        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let wasDemo = UserDefaults.standard.bool(forKey: "mac.demoMode")
        if !vm.isDemoMode { vm.setDemoMode(true) }
        try? await Task.sleep(for: .seconds(2))

        var written: [String] = []
        let pages = MacSection.sidebarSections.filter { wants($0.rawValue) }
        for (index, section) in pages.enumerated() {
            vm.selectedSection = section
            try? await Task.sleep(for: .seconds(section == .library || section == .overview ? 3 : 2))
            if let window = mainWindow(), let data = capture(window.contentView) {
                let name = String(format: "%02d-%@.png", index + 1, section.rawValue)
                if (try? data.write(to: folder.appendingPathComponent(name))) != nil { written.append(name) }
            }
        }
        if wants("power") {
            if let data = await render(MacPowerPanel().padding(20).frame(width: 360), vm: vm, size: CGSize(width: 360, height: 520)),
               (try? data.write(to: folder.appendingPathComponent("power.png"))) != nil { written.append("power.png") }
        }
        if wants("menubar") {
            if let data = await render(MacMenuBarView(), vm: vm, size: CGSize(width: 340, height: 520)),
               (try? data.write(to: folder.appendingPathComponent("menubar.png"))) != nil { written.append("menubar.png") }
        }
        if wants("settings") {
            for tab in MacSettingsTab.allCases {
                vm.settingsTab = tab
                if let data = await render(MacSettingsView(), vm: vm, size: CGSize(width: 760, height: 700)),
                   (try? data.write(to: folder.appendingPathComponent("settings-\(tab.rawValue).png"))) != nil {
                    written.append("settings-\(tab.rawValue).png")
                }
            }
            vm.settingsTab = .general
        }
        print("Orbit snapshots (\(written.count)) in \(folder.path):")
        written.forEach { print("  \($0)") }
        if !wasDemo {
            vm.setDemoMode(false)
            UserDefaults.standard.set(false, forKey: "mac.demoMode")
        }
        if environment["ORBIT_SNAPSHOT_QUIT"] == "1" { NSApp.terminate(nil) }
    }

    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.identifier?.rawValue.hasPrefix("main") == true }
            ?? NSApp.mainWindow
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    /// The window's content as drawn by AppKit (sliders, menus and lists included), at the screen's scale.
    private static func capture(_ view: NSView?) -> Data? {
        guard let view, view.bounds.width > 0, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// Shows `view` in a borderless window off screen for a moment, then captures it.
    private static func render<V: View>(_ view: V, vm: OrbitMacViewModel, size: CGSize) async -> Data? {
        let host = NSHostingView(rootView: view.environmentObject(vm).macAppearance().background(OrbitPalette.standard.bg0))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let fitting = host.fittingSize
        if fitting.width > 10, fitting.height > 10 { window.setContentSize(CGSize(width: max(size.width, fitting.width), height: fitting.height)) }
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1.5))
        let data = capture(window.contentView)
        window.orderOut(nil)
        return data
    }
}
#endif
