import Foundation

/// The iPhone and iPad app's four tabs (design spec §4.1): PC · Play · Remote · Files. Settings is a sheet from the
/// PC tab's gear, not a tab.
enum OrbitTab: String, Hashable, CaseIterable {
    case pc, play, remote, files
}

/// The PC tab's two lists (§4.2): PC (Audio, Display, Running apps, Clipboard) and Insights (Sessions,
/// Electricity, Monthly summary, Hardware). On iPad with iOS 18 or later they are also sidebar destinations (§6.1);
/// elsewhere `orbit://audio` and friends open them on the PC tab.
enum OrbitPCPage: String, Hashable, CaseIterable, Identifiable {
    case audio, display, runningApps, clipboard, summary, sessions, electricity, monthlySummary, hardware

    var id: String { rawValue }

    static let pcSection: [OrbitPCPage] = [.audio, .display, .runningApps, .clipboard]
    static let insightsSection: [OrbitPCPage] = [.summary, .sessions, .electricity, .monthlySummary, .hardware]
}

/// What the iPad sidebar selects: one of the four tabs, or one of the PC tab's pages.
enum OrbitSidebarItem: Hashable {
    case tab(OrbitTab)
    case page(OrbitPCPage)
}

/// Where an `orbit://` link lands. Widgets, the Live Activity, Siri and Shortcuts, notifications, the Watch and other
/// apps open these, so every host that ever shipped keeps landing somewhere sensible. Any app or web page can open
/// an `orbit://` link, so nothing that changes the PC runs straight from one: power links open the Power sheet on its
/// confirmation step, and `wake` asks first.
enum OrbitLink: Equatable {
    /// `remote`, `library`/`play`, `files`; `dashboard`, `pc`, `tools` and unknown hosts land on the PC tab.
    case tab(OrbitTab)
    /// `orbit://settings` opens Settings; `orbit://settings/<page>` opens one page (`OrbitSettingsRoute`).
    case settings(page: String?)
    /// The Orbit Pro paywall.
    case pro
    /// `orbit://deck?pc=…&button=…`: the Buttons sheet, asking before it runs the button.
    case deck
    /// The presentation remote, full screen.
    case presentation
    /// iPhone as a webcam, full screen.
    case webcam
    /// Settings › Notifications.
    case notifications
    /// `audio`/`mixer`, `display`, `apps`/`tasks`/`taskmanager`, `clipboard`, `sessions`, `hardware`/`specs`:
    /// one of the PC tab's pages (a sidebar destination on iPad).
    case page(OrbitPCPage)
    /// `summary` and `energy`: opened by `OrbitNotificationRouter` (Monthly summary, Electricity).
    case insight
    /// Wake-on-LAN for the selected PC, after the user confirms (any app or web page can open the link).
    case wake
    /// `shutdown`, `sleep`, `restart`: the Power sheet on that action's confirmation step.
    case power(host: String)

    init?(url: URL) {
        guard url.scheme?.lowercased() == "orbit" else { return nil }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "pro": self = .pro
        case "deck", "buttons": self = .deck
        case "presentation", "slides": self = .presentation
        case "webcam": self = .webcam
        case "remote": self = .tab(.remote)
        case "library", "play": self = .tab(.play)
        case "files": self = .tab(.files)
        case "settings":
            let page = url.pathComponents.first { $0 != "/" }?.lowercased()
            self = .settings(page: page)
        case "notifications": self = .notifications
        case "summary", "energy", "digest": self = .insight
        case "audio", "mixer": self = .page(.audio)
        case "display": self = .page(.display)
        case "apps", "tasks", "taskmanager": self = .page(.runningApps)
        case "clipboard": self = .page(.clipboard)
        case "sessions": self = .page(.sessions)
        case "hardware", "specs": self = .page(.hardware)
        case "wake": self = .wake
        case "shutdown", "sleep", "restart": self = .power(host: host)
        default: self = .tab(.pc)
        }
    }
}
