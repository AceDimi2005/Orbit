import Combine
import GameController
import MoonlightCore
import SwiftUI
import UIKit

/// One control a game controller can choose. `PadReach` makes one for every button, switch, menu and picker.
@MainActor @Observable
final class PadTarget {
    fileprivate(set) var isFocused = false
    /// True for a moment while Cross presses it, for the same feedback a finger gets.
    fileprivate(set) var isPressed = false
    /// How far its row of a system list reaches beyond it, when it is all the row has. Known once it is chosen.
    fileprivate(set) var row: EdgeInsets?
    @ObservationIgnored fileprivate(set) weak var view: PadMarkerView?
    @ObservationIgnored var press: () -> Void = {}
    /// Left and right change its value (a slider) instead of moving on.
    @ObservationIgnored var adjust: ((Int) -> Void)?
    /// Square's shortcut on it.
    @ObservationIgnored var quick: (() -> Void)?
    /// Triangle's shortcut on it.
    @ObservationIgnored var more: (() -> Void)?
    /// Where the choice starts on its screen.
    @ObservationIgnored var isPreferred = false
    /// Runs when it is chosen.
    @ObservationIgnored var onFocus: (() -> Void)?

    nonisolated init() {}
}

/// Lets a game controller move around Orbit: iOS has no controller navigation for apps, so Orbit brings its own.
///
/// The D-pad or left stick moves a ring from control to control, Cross presses, Circle goes back, L1 and R1 change
/// the tab and the right stick scrolls. During a stream the controller belongs to the PC and all of this rests.
///
/// The controls find their way here on their own (`PadControls.swift`): each keeps an invisible marker view on the
/// screen, so what is reachable, where it is and what covers it are read from UIKit at the moment of a press.
@MainActor @Observable
final class PadNavigator {
    static let shared = PadNavigator()
    static let settingKey = "orbit.controllerNavigation"

    /// A controller is connected and may move around Orbit: the controls put their markers up only then.
    private(set) var isOn = false
    /// The ring shows. It goes away after a while without the controller, and comes back with the next press.
    private(set) var showsRing = false
    /// The names of the buttons on this controller, for hints.
    private(set) var glyphs = PadGlyphs()

    @ObservationIgnored private let markers = NSHashTable<PadMarkerView>.weakObjects()
    @ObservationIgnored private let barMarkers = NSMapTable<UIBarButtonItem, PadBarMarkerView>.weakToStrongObjects()
    @ObservationIgnored private let menus = NSHashTable<PadBarMenu>.weakObjects()
    @ObservationIgnored private weak var focused: PadTarget?
    /// What was chosen on the screens under this one, to come back to.
    @ObservationIgnored private var trail: [() -> PadTarget?] = []
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var reader = PadPressReader()
    @ObservationIgnored private var stick = PadStick()
    @ObservationIgnored private var lastInput: TimeInterval = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var keepsScreenOn = false
    @ObservationIgnored private var handlers: [(id: UUID, press: PadPress, run: () -> Void)] = []
    @ObservationIgnored private var isForced = false

    /// Without a press for this long the ring goes away and the screen may turn off again.
    private static let patience: TimeInterval = 45

    private init() {}

    // MARK: Lifecycle

    /// Starts watching for controllers. Safe to call again.
    func start() {
        guard observers.isEmpty else { return update() }
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect, .GCControllerDidBecomeCurrent,
                     UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification,
                     UserDefaults.didChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            })
        }
        #if DEBUG && targetEnvironment(simulator)
        isForced = true
        PadDebugInput.listen { [weak self] in self?.handle($0) }
        #endif
        update()
    }

    private static var isAllowed: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    private func update() {
        let controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        let on = (isForced || !controllers.isEmpty) && Self.isAllowed
        if let controller = GCController.current ?? controllers.first, controller.extendedGamepad != nil {
            let names = PadGlyphs(controller)
            if names != glyphs { glyphs = names }
        }
        if on != isOn {
            isOn = on
            if !on { rest() }
        }
        if on, UIApplication.shared.applicationState == .active { run() } else { pause() }
    }

    private func run() {
        guard link == nil else { return }
        reader.reset()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = .init(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func pause() {
        link?.invalidate()
        link = nil
        letScreenSleep()
    }

    /// No choice, no ring.
    private func rest() {
        focused?.isFocused = false
        focused = nil
        if showsRing { showsRing = false }
        letScreenSleep()
    }

    private func letScreenSleep() {
        guard keepsScreenOn else { return }
        keepsScreenOn = false
        MoonlightIdleTimer.letGo()
    }

    // MARK: Input

    /// The PC has the controller: a stream connects or runs. Its error screen is Orbit's again.
    private var isStreaming: Bool {
        let stream = MoonlightStreamController.shared
        return stream.isPresented && stream.session?.isActive == true
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        guard !isStreaming else {
            reader.reset()
            if showsRing || focused != nil { rest() }
            return
        }
        var down: Set<PadPress> = []
        var scroll: (x: Float, y: Float) = (0, 0)
        for pad in GCController.controllers().compactMap(\.extendedGamepad) {
            let held: [(Bool, PadPress)] = [
                (pad.dpad.up.isPressed, .up), (pad.dpad.down.isPressed, .down), (pad.dpad.left.isPressed, .left), (pad.dpad.right.isPressed, .right),
                (pad.buttonA.isPressed, .confirm), (pad.buttonB.isPressed, .back), (pad.buttonX.isPressed, .quick), (pad.buttonY.isPressed, .more),
                (pad.leftShoulder.isPressed, .previousTab), (pad.rightShoulder.isPressed, .nextTab),
                (pad.leftTrigger.value > 0.5, .previousFilter), (pad.rightTrigger.value > 0.5, .nextFilter), (pad.buttonMenu.isPressed, .menu)
            ]
            for case (true, let press) in held { down.insert(press) }
            if let direction = stick.read(x: pad.leftThumbstick.xAxis.value, y: pad.leftThumbstick.yAxis.value) { down.insert(direction) }
            if abs(pad.rightThumbstick.yAxis.value) > 0.12 { scroll.y = pad.rightThumbstick.yAxis.value }
            if abs(pad.rightThumbstick.xAxis.value) > 0.12 { scroll.x = pad.rightThumbstick.xAxis.value }
        }
        for press in reader.read(down, at: now) { handle(press) }
        if scroll.y != 0 {
            lastInput = now
            self.scroll(by: CGFloat(scroll.y), for: link.targetTimestamp - link.timestamp)
        }
        if !down.isEmpty { lastInput = now }
        if showsRing {
            if now - lastInput > Self.patience { rest() } else { followScreen() }
        }
    }

    /// One press, whoever it comes from.
    func handle(_ press: PadPress) {
        lastInput = CACurrentMediaTime()
        placeBarMarkers()
        if !keepsScreenOn {
            keepsScreenOn = true
            MoonlightIdleTimer.hold()
        }
        // The first direction only shows where the choice is.
        if press.isDirection, !showsRing || focused == nil {
            showsRing = true
            focus(starting())
            return
        }
        switch press {
        case .up, .down, .left, .right: move(press)
        case .confirm:
            guard showsRing, let focused, isReachable(focused) else { showsRing = true; focus(starting()); return }
            self.press(focused)
        case .back: if !runHandler(for: .back) { goBack() }
        case .quick:
            if showsRing, let quick = focused?.quick { OrbitHaptics.press(); quick() } else { _ = runHandler(for: .quick) }
        case .more:
            if showsRing, let more = focused?.more { OrbitHaptics.press(); more() } else { _ = runHandler(for: .more) }
        case .previousTab, .nextTab, .previousFilter, .nextFilter, .menu: _ = runHandler(for: press)
        }
    }

    private func press(_ target: PadTarget) {
        OrbitHaptics.press()
        target.isPressed = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(110))
            target.isPressed = false
        }
        target.press()
    }

    // MARK: Moving

    private func move(_ direction: PadPress) {
        guard let current = focused, let from = current.view.map(frame(of:)) else { return }
        if direction == .left || direction == .right, let adjust = current.adjust {
            adjust(direction == .right ? 1 : -1)
            return
        }
        let others = reachable().filter { $0 !== current }
        if let index = PadFocusMap.next(direction, from: from, among: others.map { frame(of: $0.view!) }) {
            focus(others[index])
            return
        }
        // Nothing that way yet: a list builds its rows as it scrolls, and a page of text has none.
        guard direction == .up || direction == .down, let scroller = mainScrollView(near: current.view),
              page(scroller, direction == .down ? 0.5 : -0.5) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard self.focused === current || self.focused == nil else { return }
            let others = self.reachable().filter { $0 !== current }
            let from = current.view?.window != nil ? current.view.map(self.frame(of:)) ?? from : from
            if let index = PadFocusMap.next(direction, from: from, among: others.map { self.frame(of: $0.view!) }) { self.focus(others[index]) }
        }
    }

    private func focus(_ target: PadTarget?) {
        if let old = focused, old !== target { old.isFocused = false }
        focused = target
        guard let target else { return }
        if !target.isFocused {
            let row = target.view.flatMap(rowAround)
            if row != target.row { target.row = row }
            target.isFocused = true
            OrbitHaptics.selection()
            target.onFocus?()
        }
        if let view = target.view { reveal(view) }
    }

    /// The chosen control left the screen (a sheet opened, a page was pushed, the tab changed): choose anew.
    private func followScreen() {
        if let focused, focused.view is PadBarMarkerView { placeBarMarkers() }
        if let focused, isReachable(focused) { return }
        guard !isChangingScreens else { return }
        placeBarMarkers()
        if let index = trail.lastIndex(where: { $0().map(isReachable) ?? false }), let earlier = trail[index]() {
            trail.removeSubrange(index...)
            focus(earlier)
        } else if let start = starting() {
            if let focused { trail = trail.suffix(11) + [{ [weak focused] in focused }] }
            focus(start)
        }
    }

    private var isChangingScreens: Bool {
        guard let top = topController else { return true }
        return top.isBeingPresented || top.isBeingDismissed || top.transitionCoordinator != nil
    }

    /// Where the choice starts on this screen.
    private func starting() -> PadTarget? {
        let targets = reachable()
        let visible = targets.filter { target in
            guard let view = target.view, !isInBar(view), let window = view.window else { return false }
            let frame = frame(of: view)
            return frame.intersection(window.bounds.inset(by: window.safeAreaInsets)).height > frame.height * 0.6
        }
        let choices = visible.isEmpty ? targets : visible
        if let preferred = choices.first(where: \.isPreferred) { return preferred }
        return PadFocusMap.first(among: choices.map { frame(of: $0.view!) }).map { choices[$0] }
    }

    // MARK: What is on the screen

    fileprivate func add(_ marker: PadMarkerView) { markers.add(marker) }
    fileprivate func remove(_ marker: PadMarkerView) { markers.remove(marker) }

    private var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene?.windows.first { !$0.isHidden }
    }

    /// The screen in front: the last sheet or cover that is up.
    private var topController: UIViewController? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    private func reachable() -> [PadTarget] {
        guard let root = topController?.view else { return [] }
        return markers.allObjects.filter { isReachable($0, in: root) }.map(\.target)
    }

    private func isReachable(_ target: PadTarget) -> Bool {
        guard let view = target.view, let root = topController?.view else { return false }
        return isReachable(view, in: root)
    }

    private func isReachable(_ marker: PadMarkerView, in root: UIView) -> Bool {
        guard marker.isEnabled, marker.window != nil, marker.bounds.width > 4, marker.bounds.height > 4, marker.isDescendant(of: root) else { return false }
        var view: UIView? = marker
        while let current = view, current !== root {
            if current.isHidden || current.alpha < 0.05 { return false }
            view = current.superview
        }
        return true
    }

    private func isInBar(_ view: UIView) -> Bool { view is PadBarMarkerView || ancestor(of: view, UINavigationBar.self, UIToolbar.self, UITabBar.self) != nil }

    /// SwiftUI turns the buttons of a toolbar into the system's bar buttons, which no marker survives: they get theirs
    /// here, over the bar.
    private func placeBarMarkers() {
        let navigation = topController.flatMap(visibleNavigationController)
        var items: [UIBarButtonItem] = []
        if let navigation, let page = navigation.topViewController {
            if !navigation.isNavigationBarHidden {
                items = (page.navigationItem.leadingItemGroups + page.navigationItem.trailingItemGroups).flatMap(\.barButtonItems)
            }
            if !navigation.isToolbarHidden { items += page.toolbarItems ?? [] }
        }
        var shown: Set<ObjectIdentifier> = []
        for item in items where item.customView == nil && item.isEnabled && !item.isHidden && (item.action != nil || menu(of: item) != nil) {
            guard let navigation, let frame = item.frame(in: navigation.view), frame.width > 4 else { continue }
            let marker = barMarkers.object(forKey: item) ?? {
                let new = PadBarMarkerView(target: PadTarget())
                new.target.view = new
                barMarkers.setObject(new, forKey: item)
                return new
            }()
            marker.target.press = { [weak self, weak item] in
                guard let self, let item else { return }
                if let menu = self.menu(of: item) { self.open(menu) } else if let action = item.action {
                    UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil)
                }
            }
            if marker.superview !== navigation.view { navigation.view.addSubview(marker) } else { navigation.view.bringSubviewToFront(marker) }
            if marker.frame != frame { marker.frame = frame }
            shown.insert(ObjectIdentifier(marker))
        }
        for marker in markers.allObjects where marker is PadBarMarkerView && !shown.contains(ObjectIdentifier(marker)) { marker.removeFromSuperview() }
    }

    fileprivate func add(_ menu: PadBarMenu) { menus.add(menu) }

    private func menu(of item: UIBarButtonItem) -> PadBarMenu? {
        guard let name = item.accessibilityIdentifier, name.hasPrefix(PadBarMenu.prefix) else { return nil }
        return menus.allObjects.first { $0.name == name }
    }

    private func open(_ menu: PadBarMenu) {
        guard let top = topController, let sheet = menu.sheet else { return }
        var close: () -> Void = {}
        let host = UIHostingController(rootView: sheet { close() })
        close = { [weak host] in host?.dismiss(animated: true) }
        host.sheetPresentationController?.detents = [.medium(), .large()]
        host.sheetPresentationController?.prefersGrabberVisible = true
        top.present(host, animated: true)
    }

    private func ancestor(of view: UIView, _ kinds: UIView.Type...) -> UIView? {
        var next = view.superview
        while let current = next {
            if kinds.contains(where: { current.isKind(of: $0) }) { return current }
            next = current.superview
        }
        return nil
    }

    private func rowAround(_ view: UIView) -> EdgeInsets? {
        guard let cell = ancestor(of: view, UICollectionViewCell.self, UITableViewCell.self),
              markers.allObjects.filter({ $0.isDescendant(of: cell) }).count == 1 else { return nil }
        let frame = view.convert(view.bounds, to: cell)
        return EdgeInsets(top: frame.minY, leading: frame.minX, bottom: cell.bounds.height - frame.maxY, trailing: cell.bounds.width - frame.maxX)
    }

    private func frame(of view: UIView) -> CGRect { view.convert(view.bounds, to: nil) }

    // MARK: Scrolling

    private func scrollViews(around view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        var next = view.superview
        while let current = next {
            if let scroller = current as? UIScrollView, scroller.isScrollEnabled { found.append(scroller) }
            next = current.superview
        }
        return found
    }

    /// Scrolls every scroll view around `view` until all of it can be seen.
    private func reveal(_ view: UIView) {
        for scroller in scrollViews(around: view) {
            let rect = view.convert(view.bounds, to: scroller)
            let inset = scroller.adjustedContentInset
            let visible = scroller.bounds.inset(by: inset)
            var offset = scroller.contentOffset
            if scroller.contentSize.height > visible.height + 1 {
                offset.y += PadFocusMap.scroll(toShow: rect.minY, rect.maxY, in: visible.minY, visible.maxY, margin: 28)
            }
            if scroller.contentSize.width > visible.width + 1 {
                offset.x += PadFocusMap.scroll(toShow: rect.minX, rect.maxX, in: visible.minX, visible.maxX, margin: 28)
            }
            set(offset, on: scroller, animated: true)
        }
    }

    private func clamped(_ offset: CGPoint, in scroller: UIScrollView) -> CGPoint {
        let inset = scroller.adjustedContentInset
        let maxX = max(-inset.left, scroller.contentSize.width - scroller.bounds.width + inset.right)
        let maxY = max(-inset.top, scroller.contentSize.height - scroller.bounds.height + inset.bottom)
        return CGPoint(x: min(max(offset.x, -inset.left), maxX), y: min(max(offset.y, -inset.top), maxY))
    }

    @discardableResult
    private func set(_ offset: CGPoint, on scroller: UIScrollView, animated: Bool) -> Bool {
        let target = clamped(offset, in: scroller)
        guard abs(target.x - scroller.contentOffset.x) > 0.5 || abs(target.y - scroller.contentOffset.y) > 0.5 else { return false }
        scroller.setContentOffset(target, animated: animated && !UIAccessibility.isReduceMotionEnabled)
        return true
    }

    private func page(_ scroller: UIScrollView, _ part: CGFloat) -> Bool {
        set(CGPoint(x: scroller.contentOffset.x, y: scroller.contentOffset.y + scroller.bounds.height * part), on: scroller, animated: true)
    }

    /// The scroll view that moves the screen: the outermost one around the choice that goes up and down, else the largest.
    private func mainScrollView(near view: UIView?) -> UIScrollView? {
        if let view, let around = scrollViews(around: view).last(where: { $0.contentSize.height > $0.bounds.height }) { return around }
        guard let root = topController?.view else { return nil }
        var best: UIScrollView?
        var queue: [UIView] = [root]
        while let next = queue.popLast() {
            guard !next.isHidden, next.alpha > 0.05 else { continue }
            if let scroller = next as? UIScrollView, scroller.contentSize.height > scroller.bounds.height,
               scroller.bounds.height * scroller.bounds.width > (best.map { $0.bounds.height * $0.bounds.width } ?? 0) { best = scroller }
            queue.append(contentsOf: next.subviews)
        }
        return best
    }

    /// The right stick: slow near the middle, a screen and a half a second at the edge.
    private func scroll(by push: CGFloat, for duration: TimeInterval) {
        guard let scroller = mainScrollView(near: focused?.view) else { return }
        let speed = 1500 * push * abs(push)
        set(CGPoint(x: scroller.contentOffset.x, y: scroller.contentOffset.y - speed * duration), on: scroller, animated: false)
    }

    // MARK: Buttons with a meaning of their own on a screen

    fileprivate func setHandler(_ id: UUID, for press: PadPress, _ run: (() -> Void)?) {
        handlers.removeAll { $0.id == id }
        if let run { handlers.append((id, press, run)) }
    }

    /// The newest one wins: the screen in front was put up last.
    private func runHandler(for press: PadPress) -> Bool {
        guard let handler = handlers.last(where: { $0.press == press }) else { return false }
        // The tabs and the launcher chips sit under a sheet and stay put while one is up.
        if press != .back, window?.rootViewController?.presentedViewController != nil { return false }
        handler.run()
        return true
    }

    /// Circle: closes the sheet or cover in front, or leaves the page.
    private func goBack() {
        guard let top = topController, !isChangingScreens else { return }
        if let navigation = visibleNavigationController(in: top), navigation.viewControllers.count > 1 {
            OrbitHaptics.tap()
            navigation.popViewController(animated: true)
        } else if top.presentingViewController != nil, !top.isModalInPresentation, !(top is UIAlertController) {
            OrbitHaptics.tap()
            top.dismiss(animated: true)
        }
    }

    private func visibleNavigationController(in controller: UIViewController) -> UINavigationController? {
        for child in controller.children.reversed() where child.viewIfLoaded?.window != nil {
            if let found = visibleNavigationController(in: child) { return found }
        }
        return controller as? UINavigationController
    }
}

// MARK: - Hints

/// The buttons' own symbols on the connected controller ("xmark.circle" on a DualSense, "a.circle" on an Xbox one).
struct PadGlyphs: Equatable {
    var confirm = "xmark.circle.fill"
    var back = "circle.circle.fill"
    var quick = "square.circle.fill"
    var more = "triangle.circle.fill"
    var previousTab = "l1.button.roundedbottom.horizontal.fill"
    var nextTab = "r1.button.roundedbottom.horizontal.fill"
    var previousFilter = "l2.button.roundedtop.horizontal.fill"
    var nextFilter = "r2.button.roundedtop.horizontal.fill"

    init() {}

    @MainActor init(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        func name(_ element: GCControllerElement, _ fallback: String) -> String {
            guard let name = element.sfSymbolsName else { return fallback }
            return UIImage(systemName: name + ".fill") != nil ? name + ".fill" : name
        }
        confirm = name(pad.buttonA, confirm)
        back = name(pad.buttonB, back)
        quick = name(pad.buttonX, quick)
        more = name(pad.buttonY, more)
        previousTab = name(pad.leftShoulder, previousTab)
        nextTab = name(pad.rightShoulder, nextTab)
        previousFilter = name(pad.leftTrigger, previousFilter)
        nextFilter = name(pad.rightTrigger, nextFilter)
    }
}

// MARK: - Markers

/// Marks a control's place on the screen, invisible and never in the way of a finger.
class PadMarkerView: UIView {
    let target: PadTarget
    var isEnabled = true

    init(target: PadTarget) {
        self.target = target
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { PadNavigator.shared.remove(self) } else { PadNavigator.shared.add(self) }
    }
}

/// A button of a navigation bar or toolbar. It draws its own ring: the button isn't SwiftUI's any more.
private final class PadBarMarkerView: PadMarkerView {
    private let ring = CAShapeLayer()

    override init(target: PadTarget) {
        super.init(target: target)
        ring.lineWidth = 3
        layer.addSublayer(ring)
        watch()
    }

    private func watch() {
        let isChosen = withObservationTracking { target.isFocused && PadNavigator.shared.showsRing } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
        ring.isHidden = !isChosen
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // As tall as a bar's own round buttons, whatever the symbol's size.
        let height = max(44, bounds.height), width = max(height, bounds.width)
        let box = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        ring.path = UIBezierPath(roundedRect: box, cornerRadius: height / 2).cgPath
        ring.strokeColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
        ring.fillColor = UIColor.label.withAlphaComponent(0.07).resolvedColor(with: traitCollection).cgColor
    }
}

/// A menu in a toolbar. Only its name reaches the bar's button, so the button finds what it holds through that.
@MainActor
final class PadBarMenu {
    nonisolated static let prefix = "orbit.menu."
    nonisolated let name = prefix + UUID().uuidString
    fileprivate(set) var sheet: ((_ close: @escaping () -> Void) -> AnyView)?

    nonisolated init() {}

    func offer(_ sheet: @escaping (_ close: @escaping () -> Void) -> AnyView) {
        self.sheet = sheet
        PadNavigator.shared.add(self)
    }
}

struct PadMarker: UIViewRepresentable {
    let target: PadTarget
    let isEnabled: Bool

    func makeUIView(context: Context) -> PadMarkerView {
        let view = PadMarkerView(target: target)
        target.view = view
        return view
    }

    func updateUIView(_ view: PadMarkerView, context: Context) {
        view.isEnabled = isEnabled
    }
}

private struct PadHandler: ViewModifier {
    let press: PadPress
    let isActive: Bool
    let run: () -> Void
    @State private var id = UUID()
    @State private var isOnScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear { isOnScreen = true; PadNavigator.shared.setHandler(id, for: press, isActive ? run : nil) }
            .onDisappear { isOnScreen = false; PadNavigator.shared.setHandler(id, for: press, nil) }
            .onChange(of: isActive) { _, active in if isOnScreen { PadNavigator.shared.setHandler(id, for: press, active ? run : nil) } }
    }
}

extension View {
    /// Gives a controller button a meaning on this screen, in place of its usual one. `run` must read its values
    /// when it runs: it is kept from the moment the screen appears.
    func onPadPress(_ press: PadPress, isActive: Bool = true, perform run: @escaping () -> Void) -> some View {
        modifier(PadHandler(press: press, isActive: isActive, run: run))
    }
}

// MARK: - Debug

#if DEBUG && targetEnvironment(simulator)
/// Presses from the Mac, for the simulator, which has no controller of its own:
/// `xcrun simctl spawn booted notifyutil -p com.dimitrie.orbit.pad.down` (any `PadPress`).
enum PadDebugInput {
    nonisolated(unsafe) private static var receive: ((PadPress) -> Void)?

    @MainActor static func listen(_ receive: @escaping (PadPress) -> Void) {
        self.receive = receive
        for press in PadPress.allCases {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
                guard let raw = name?.rawValue as String?, let press = PadPress(rawValue: raw.components(separatedBy: ".").last ?? "") else { return }
                DispatchQueue.main.async { PadDebugInput.receive?(press) }
            }, "com.dimitrie.orbit.pad.\(press.rawValue)" as CFString, nil, .deliverImmediately)
        }
    }
}
#endif
