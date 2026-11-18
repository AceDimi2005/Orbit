import Foundation

/// The iPhone and iPad app's four tabs (design spec §4.1): PC · Play · Remote · Files. Settings is a sheet from the
/// PC tab's gear, not a tab.
enum OrbitTab: String, Hashable, CaseIterable {
    case pc, play, remote, files
}

/// Where an `orbit://` link lands. Widgets, the Live Activity, Siri and Shortcuts, notifications, the Watch and other
/// apps open these, so every host that ever shipped keeps landing somewhere sensible. Any app or web page can open
/// an `orbit://` link, so nothing destructive runs straight from one: power links open the Power sheet on its
/// confirmation step.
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
    /// `summary` and `energy`: opened by `OrbitNotificationRouter` (Monthly summary, Electricity).
    case insight
    /// Wake-on-LAN for the selected PC (harmless, so it runs).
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
        case "summary", "energy": self = .insight
        case "wake": self = .wake
        case "shutdown", "sleep", "restart": self = .power(host: host)
        default: self = .tab(.pc)
        }
    }
}
