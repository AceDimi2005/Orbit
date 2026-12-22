import AppKit
import SwiftUI

/// `true` only in DEBUG captures with `ORBIT_SNAPSHOT_SAMPLES=1`: Files, Preview and Sessions then draw made-up data
/// instead of their "needs a paired PC" state. Always `false` in a release build.
var macShowsSamples: Bool {
    #if DEBUG
    MacSnapshot.showsSamples
    #else
    false
    #endif
}

#if DEBUG
// MARK: - Screenshots without a PC

/// `ORBIT_SNAPSHOT=1 [ORBIT_SNAPSHOT_SECTIONS=overview,library,…] [ORBIT_SNAPSHOT_SIZE=1280x820] [ORBIT_SNAPSHOT_QUIT=1] Orbit.app/Contents/MacOS/Orbit`
/// turns on demo mode (sample PC, games, readings; nothing is sent anywhere), walks the main window through the
/// sidebar pages and saves each one as a PNG, then renders the Power popover, the menu bar extra and every Settings
/// tab. Files land in the app container: ~/Library/Containers/<bundle id>/Data/Library/Application Support/Snapshots
/// (the path is printed). `ORBIT_SNAPSHOT_DELAY` is the wait per page in
/// seconds. `ORBIT_SNAPSHOT_SAMPLES=1` also fills Files, Preview and Sessions with made-up data. Section names are `MacSection` raw values plus `power`, `menubar` and `settings`
/// (default: all). Demo mode is switched back off afterwards when it was off before.
@MainActor
enum MacSnapshot {
    private static var started = false

    static var isRequested: Bool { ProcessInfo.processInfo.environment["ORBIT_SNAPSHOT"] == "1" }
    nonisolated static let showsSamples = ProcessInfo.processInfo.environment["ORBIT_SNAPSHOT"] == "1"
        && ProcessInfo.processInfo.environment["ORBIT_SNAPSHOT_SAMPLES"] == "1"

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
        if let size = environment["ORBIT_SNAPSHOT_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2, let window = mainWindow() {
            window.setContentSize(CGSize(width: size[0], height: size[1]))
            window.center()
            // `ORBIT_SNAPSHOT_BACKGROUND=1` keeps the window behind the ones in use (its buttons then look inactive).
            if environment["ORBIT_SNAPSHOT_BACKGROUND"] == "1" {
                window.orderBack(nil)
            } else {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }

        if showsSamples { fillSamples(vm) }

        var written: [String] = []
        let pages = MacSection.sidebarSections.filter { wants($0.rawValue) }
        for (index, section) in pages.enumerated() {
            vm.selectedSection = section
            if section == .files, let path = environment["ORBIT_SNAPSHOT_PATH"], showsSamples { openSampleFolder(path, vm: vm) }
            let settle = environment["ORBIT_SNAPSHOT_DELAY"].flatMap(Double.init) ?? (section == .library || section == .overview ? 3 : 2)
            try? await Task.sleep(for: .seconds(settle))
            if let window = mainWindow(), let data = captureWindow(window) ?? capture(window.contentView?.superview ?? window.contentView) {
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
            // Only in memory, for the PCs tab; nothing saves them.
            if showsSamples {
                vm.savedPCs = [MacSavedPC(id: "sample-1", name: "Gaming PC", address: "192.0.2.10", certificateFingerprint: String(repeating: "a1b2c3d4", count: 8),
                                          macAddress: "02:00:5E:10:00:01", lastKnownIPv4: "192.0.2.10"),
                               MacSavedPC(id: "sample-2", name: "Living room", address: "192.0.2.24", certificateFingerprint: String(repeating: "0f1e2d3c", count: 8))]
                vm.savedPCs[0].secondaryAddress = "100.64.0.10"
            }
            for tab in MacSettingsTab.allCases {
                vm.settingsTab = tab
                if let data = await render(MacSettingsView(), vm: vm, size: CGSize(width: tab == .pcs ? 760 : 600, height: 700)),
                   (try? data.write(to: folder.appendingPathComponent("settings-\(tab.rawValue).png"))) != nil {
                    written.append("settings-\(tab.rawValue).png")
                }
            }
            vm.settingsTab = .general
            if showsSamples { vm.savedPCs = [] }
        }
        print("Orbit snapshots (\(written.count)) in \(folder.path):")
        written.forEach { print("  \($0)") }
        if !wasDemo {
            vm.setDemoMode(false)
            UserDefaults.standard.set(false, forKey: "mac.demoMode")
        }
        if environment["ORBIT_SNAPSHOT_QUIT"] == "1" { NSApp.terminate(nil) }
    }

    // MARK: Made-up data

    private static func fillSamples(_ vm: OrbitMacViewModel) {
        func place(_ name: String, _ path: String, _ kind: String) -> MacFileLocation { MacFileLocation(name: name, path: path, kind: kind) }
        vm.fileRoots = MacFileRoots(
            roots: [place("Windows (C:)", "C:\\", "fixed"), place("Games (D:)", "D:\\", "fixed"), place("Backup (E:)", "E:\\", "external")],
            shortcuts: ["Desktop", "Documents", "Downloads", "Pictures", "Videos"].map { place($0, "C:\\Users\\Player\\\($0)", "shortcut") })
        vm.fileFavorites = [MacFileFavorite(name: "Clips", path: "D:\\Clips"), MacFileFavorite(name: "Mods", path: "D:\\Mods")]

        let now = Date().timeIntervalSince1970
        func session(_ id: String, _ name: String, _ game: String?, daysAgo: Double, minutes: Double, status: String = "completed", fps: Double) -> MacHistorySession {
            func stat(_ average: Double, _ peak: Double) -> MacHistoryStatistic { MacHistoryStatistic(average: average, peak: peak, count: Int(minutes * 30)) }
            return MacHistorySession(id: id, name: name, gameProcess: game, kind: game == nil ? "manual" : "auto", status: status,
                                     startedAt: now - daysAgo * 86_400, endedAt: status == "recording" ? nil : now - daysAgo * 86_400 + minutes * 60,
                                     durationSeconds: minutes * 60, sampleCount: Int(minutes * 30),
                                     statistics: ["fps": stat(fps, fps * 1.2), "cpuUsage": stat(31, 74), "gpuUsage": stat(92, 99), "cpuTemp": stat(62, 78),
                                                  "gpuTemp": stat(67, 72), "cpuPowerWatts": stat(71, 118), "gpuPowerWatts": stat(214, 262),
                                                  "ramUsedGB": stat(17.4, 19.8), "vramUsedGB": stat(8.6, 9.9), "networkDownloadMBps": stat(0.42, 6.1)])
        }
        let sessions = [
            session("s1", "Neon Drift", "NeonDrift.exe", daysAgo: 0.1, minutes: 84, fps: 118),
            session("s2", "Night race, new driver", "NeonDrift.exe", daysAgo: 1.2, minutes: 41, fps: 124),
            session("s3", "Benchmark", nil, daysAgo: 3, minutes: 12, status: "interrupted", fps: 96),
            session("s4", "Star Harbor", "StarHarbor.exe", daysAgo: 6, minutes: 156, fps: 88)
        ]
        let active = ProcessInfo.processInfo.environment["ORBIT_SNAPSHOT_RECORDING"] == "1"
            ? session("s0", "Evening run", "NeonDrift.exe", daysAgo: 0.02, minutes: 28, status: "recording", fps: 115) : nil
        vm.historyList = MacHistoryList(sessions: sessions, activeSession: active)
    }

    private static func openSampleFolder(_ path: String, vm: OrbitMacViewModel) {
        func entry(_ name: String, _ size: Int64?, hoursAgo: Double) -> MacFileEntry {
            MacFileEntry(name: name, path: path + "\\" + name, isDirectory: size == nil, sizeBytes: size,
                         modifiedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 3600)), canPreview: false)
        }
        vm.filePath = path
        vm.canGoBack = true
        vm.fileEntries = [
            entry("Clips", nil, hoursAgo: 3), entry("Saved Games", nil, hoursAgo: 30), entry("Screenshots", nil, hoursAgo: 72),
            entry("Neon Drift 2026-12-20.mp4", 1_840_000_000, hoursAgo: 40), entry("Boss fight.mp4", 612_000_000, hoursAgo: 96),
            entry("Driver-610.42.exe", 742_000_000, hoursAgo: 120), entry("Invoice.pdf", 184_000, hoursAgo: 200),
            entry("Mods.zip", 96_400_000, hoursAgo: 220), entry("Notes.txt", 2_400, hoursAgo: 260), entry("Wallpaper.png", 8_100_000, hoursAgo: 400)
        ]
        vm.fileTotal = vm.fileEntries.count
    }

    /// Ninety minutes of plausible readings for the chart.
    static func sampleDetail(_ session: MacHistorySession) -> MacHistoryDetail {
        let count = 360
        let step = max(1, session.durationSeconds) / Double(count)
        let samples = (0..<count).map { index -> MacHistorySample in
            let x = Double(index)
            func wave(_ base: Double, _ swing: Double, _ speed: Double) -> Double {
                base + swing * sin(x / speed) + swing * 0.5 * sin(x / (speed * 0.37) + 1) + swing * 0.25 * sin(x * 1.7)
            }
            let menu = index % 150 > 132
            return MacHistorySample(timestamp: session.startedAt + x * step, segment: 0, metricSegments: nil, telemetryAvailable: true,
                                    cpuUsage: menu ? 14 : wave(31, 9, 14), gpuUsage: menu ? 38 : min(99, wave(90, 5, 11)),
                                    cpuTemp: wave(62, 4, 40), gpuTemp: wave(67, 2, 50), fps: menu ? 143 : wave(session.statistics["fps"]?.average ?? 110, 9, 17),
                                    cpuPowerWatts: wave(71, 12, 14), gpuPowerWatts: menu ? 96 : wave(214, 14, 11), ramUsedGB: 16.2 + x / 160,
                                    vramUsedGB: wave(8.6, 0.3, 60), networkUploadMBps: nil, networkDownloadMBps: max(0, wave(0.4, 0.3, 9)))
        }
        return MacHistoryDetail(session: session, samples: samples, downsampled: true, sampleIntervalSeconds: 2)
    }

    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.identifier?.rawValue.hasPrefix("main") == true }
            ?? NSApp.mainWindow
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    /// The window as the screen shows it, with its toolbar and glass sidebar. An app may always read its own windows;
    /// the function is looked up at run time because the current SDK no longer declares it. `nil` when it's missing.
    private static func captureWindow(_ window: NSWindow) -> Data? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        let onlyThisWindow: UInt32 = 1 << 3, withoutFrame: UInt32 = 1 << 0
        guard let image = create(.null, onlyThisWindow, UInt32(window.windowNumber), withoutFrame)?.takeRetainedValue(), image.width > 10 else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        // With the screen locked or asleep the window server hands back an empty image: draw the views instead.
        guard let middle = rep.colorAt(x: image.width / 2, y: image.height / 2), middle.alphaComponent > 0.5 else { return nil }
        return rep.representation(using: .png, properties: [:])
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
