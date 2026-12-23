import SwiftUI
import UIKit

// SwiftUI's controls, reachable with a game controller.
//
// These types take the names of SwiftUI's own inside the iPhone and iPad app, so every screen that writes `Button`,
// `Toggle`, `Menu`, `Picker`, `Slider` or `NavigationLink` gets one of these without asking for it, and none can be
// forgotten. Each is the system's control (`SwiftUI.Button`) with a marker on it for `PadNavigator`, and the marker
// exists only while a controller is connected. Files shared with the widgets, the Mac or the Apple TV use the
// system's there.
//
// Menus and confirmations open in system windows a controller can't get into, so with a controller they open as a
// sheet of buttons instead (`PadMenuSheet`).

// MARK: - Reach

private struct PadQuickKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct PadMoreKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct PadOnFocusKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct PadPreferredKey: EnvironmentKey { static let defaultValue = false }
private struct PadCloseMenuKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct PadFocusedKey: EnvironmentKey { static let defaultValue = false }
private struct PadHasHeadingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    fileprivate var padQuick: (() -> Void)? { get { self[PadQuickKey.self] } set { self[PadQuickKey.self] = newValue } }
    fileprivate var padMore: (() -> Void)? { get { self[PadMoreKey.self] } set { self[PadMoreKey.self] = newValue } }
    fileprivate var padOnFocus: (() -> Void)? { get { self[PadOnFocusKey.self] } set { self[PadOnFocusKey.self] = newValue } }
    fileprivate var padPreferred: Bool { get { self[PadPreferredKey.self] } set { self[PadPreferredKey.self] = newValue } }
    /// Inside a menu or confirmation shown as a sheet: closes it. A button there closes it before it acts.
    fileprivate var padCloseMenu: (() -> Void)? { get { self[PadCloseMenuKey.self] } set { self[PadCloseMenuKey.self] = newValue } }
    fileprivate var padHasHeading: Bool { get { self[PadHasHeadingKey.self] } set { self[PadHasHeadingKey.self] = newValue } }
    /// For a button's label: the controller has chosen this button. For labels that show it their own way.
    var isPadFocused: Bool { get { self[PadFocusedKey.self] } set { self[PadFocusedKey.self] = newValue } }
}

extension View {
    /// Square does this while the control is chosen.
    func padQuick(_ run: @escaping () -> Void) -> some View { environment(\.padQuick, run) }
    /// Triangle does this while the control is chosen.
    func padMore(_ run: @escaping () -> Void) -> some View { environment(\.padMore, run) }
    /// Runs when a controller chooses the control.
    func onPadFocus(_ run: @escaping () -> Void) -> some View { environment(\.padOnFocus, run) }
    /// The choice starts here when the screen opens.
    func padPreferred(_ isPreferred: Bool = true) -> some View { environment(\.padPreferred, isPreferred) }

    /// For a picker in a menu's own titled section: its sheet doesn't repeat the title.
    func padHasHeading() -> some View { environment(\.padHasHeading, true) }

    /// Makes any view a control the controller can choose.
    func padTarget(press: @escaping () -> Void) -> some View {
        modifier(PadReach(press: press, target: nil))
    }
}

private struct PadReach: ViewModifier {
    let press: () -> Void
    var adjust: ((Int) -> Void)?
    /// The control's own target, when its label wants to know that it is chosen.
    let target: PadTarget?
    @State private var own = PadTarget()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.padQuick) private var quick
    @Environment(\.padMore) private var more
    @Environment(\.padOnFocus) private var onFocus
    @Environment(\.padPreferred) private var isPreferred

    func body(content: Content) -> some View {
        let target = target ?? own
        content
            .scaleEffect(target.isPressed ? OrbitMotion.pressScale : 1)
            .animation(OrbitMotion.quick, value: target.isPressed)
            .overlayPreferenceValue(OrbitFocusRingKey.self) { ring in
                if PadNavigator.shared.isOn {
                    ZStack {
                        PadMarker(target: refreshed(target), isEnabled: isEnabled)
                        if target.isFocused, PadNavigator.shared.showsRing, ring != .none { PadRing(ring: ring, row: target.row) }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }

    private func refreshed(_ target: PadTarget) -> PadTarget {
        target.press = press
        target.adjust = adjust
        target.quick = quick
        target.more = more
        target.onFocus = onFocus
        target.isPreferred = isPreferred
        return target
    }
}

/// The ring around the chosen control.
struct PadRing: View {
    let ring: OrbitFocusRing
    /// How far a list's row reaches beyond the control; the ring then goes around the row.
    var row: EdgeInsets?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func shape(for size: CGSize) -> OrbitFocusShape {
        if case .shape(let shape) = ring { return shape }
        if row != nil { return .row }
        return size.height <= 46 && size.width < 280 ? .capsule : .tile
    }

    var body: some View {
        GeometryReader { proxy in
            let shape = shape(for: proxy.size)
            let edges = row ?? EdgeInsets()
            let height = proxy.size.height + edges.top + edges.bottom + 2 * shape.outset
            let ring = RoundedRectangle(cornerRadius: min(height / 2, shape.radius ?? height / 2), style: .continuous)
            ring.fill(palette.text1.opacity(0.07))
                .overlay { ring.strokeBorder(palette.text1, lineWidth: 3) }
                .padding(EdgeInsets(top: -edges.top - shape.outset, leading: -edges.leading - shape.outset,
                                    bottom: -edges.bottom - shape.outset, trailing: -edges.trailing - shape.outset))
        }
        .transition(reduceMotion ? .opacity : .scale(scale: 1.04).combined(with: .opacity))
    }
}

// MARK: - Controls

struct Button<Label: View>: View {
    private let role: ButtonRole?
    private let action: () -> Void
    private let label: Label
    @State private var target = PadTarget()
    @Environment(\.padCloseMenu) private var closeMenu
    @Environment(\.padPreferred) private var isPreferred

    init(role: ButtonRole?, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.role = role
        self.action = action
        self.label = label()
    }

    init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) { self.init(role: nil, action: action, label: label) }

    var body: some View {
        SwiftUI.Button(role: role, action: run) { label.environment(\.isPadFocused, target.isFocused && PadNavigator.shared.showsRing) }
            .modifier(PadReach(press: run, target: target))
            // A confirmation starts on Cancel, so a second press by mistake doesn't confirm it.
            .padPreferred(isPreferred || (closeMenu != nil && role == .cancel))
    }

    private func run() {
        guard let closeMenu else { return action() }
        // A sheet the action opens can't come up while this one is still there.
        closeMenu()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            action()
        }
    }
}

extension Button where Label == Text {
    init(_ title: LocalizedStringKey, role: ButtonRole? = nil, action: @escaping () -> Void) { self.init(role: role, action: action) { Text(title) } }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, role: ButtonRole? = nil, action: @escaping () -> Void) { self.init(role: role, action: action) { Text(title) } }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    init(_ title: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, systemImage: systemImage) }
    }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, systemImage: systemImage) }
    }
}

struct Toggle<Label: View>: View {
    @Binding private var isOn: Bool
    private let label: Label

    init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        _isOn = isOn
        self.label = label()
    }

    var body: some View {
        SwiftUI.Toggle(isOn: $isOn) { label }
            .modifier(PadReach(press: { withAnimation { isOn.toggle() } }, target: nil))
    }
}

extension Toggle where Label == Text {
    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
}

/// Left and right move it by a step, or by a twentieth of its range.
struct Slider<Label: View>: View {
    private let step: Double?
    private let range: ClosedRange<Double>
    private let value: Binding<Double>
    private let slider: () -> SwiftUI.Slider<Label, EmptyView>
    private let onEditingChanged: (Bool) -> Void

    var body: some View {
        slider()
            .orbitFocusShape(.slider)
            .modifier(PadReach(press: {}, adjust: { direction in
                let size = max(step ?? 0, (range.upperBound - range.lowerBound) / 20)
                onEditingChanged(true)
                value.wrappedValue = min(range.upperBound, max(range.lowerBound, value.wrappedValue + Double(direction) * size))
                onEditingChanged(false)
            }, target: nil))
    }
}

extension Slider where Label == EmptyView {
    init<V: BinaryFloatingPoint>(value: Binding<V>, in range: ClosedRange<V>, step: V.Stride? = nil, onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where V.Stride: BinaryFloatingPoint {
        self.step = step.map { Double($0) }
        self.range = Double(range.lowerBound)...Double(range.upperBound)
        self.value = Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) })
        self.onEditingChanged = onEditingChanged
        slider = {
            if let step { SwiftUI.Slider(value: value, in: range, step: step, onEditingChanged: onEditingChanged) }
            else { SwiftUI.Slider(value: value, in: range, onEditingChanged: onEditingChanged) }
        }
    }
}

struct NavigationLink<Label: View, Destination: View>: View {
    private let destination: () -> Destination
    private let label: Label
    @State private var opens = false

    init(@ViewBuilder destination: @escaping () -> Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    var body: some View {
        SwiftUI.NavigationLink(destination: destination) { label }
            .modifier(PadReach(press: { opens = true }, target: nil))
            .background {
                if PadNavigator.shared.isOn { Color.clear.navigationDestination(isPresented: $opens, destination: destination) }
            }
    }
}

extension NavigationLink where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder destination: @escaping () -> Destination) {
        self.init(destination: destination) { Text(title) }
    }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, @ViewBuilder destination: @escaping () -> Destination) {
        self.init(destination: destination) { Text(title) }
    }
}

struct Menu<Label: View, Content: View>: View {
    private let content: () -> Content
    private let label: Label
    @State private var opens = false

    init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content
        self.label = label()
    }

    var body: some View {
        SwiftUI.Menu(content: content) { label }
            .modifier(PadReach(press: { opens = true }, target: nil))
            .modifier(PadBarMenuName(items: content))
            .background {
                if PadNavigator.shared.isOn {
                    Color.clear.sheet(isPresented: $opens) { PadMenuSheet(close: { opens = false }, content: content) }
                }
            }
    }
}

/// In a toolbar the menu's own sheet is lost, so the bar's button opens this one (`PadNavigator.placeBarMarkers`).
private struct PadBarMenuName<Items: View>: ViewModifier {
    let items: () -> Items
    @State private var menu = PadBarMenu()
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        if PadNavigator.shared.isOn { content.accessibilityIdentifier(offered().name) } else { content }
    }

    private func offered() -> PadBarMenu {
        let environment = environment, items = items
        menu.offer { close in
            // Presented by UIKit, which doesn't ask the sheet for its background.
            AnyView(PadMenuSheet(close: close, content: items)
                .contentMargins(.top, 30, for: .scrollContent)
                .background(environment.orbitPalette.bg0.ignoresSafeArea())
                .environment(\.self, environment))
        }
        return menu
    }
}

extension Menu where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) { self.init(content: content) { Text(title) } }
}

extension Menu where Label == SwiftUI.Label<Text, Image> {
    init(_ title: LocalizedStringKey, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { SwiftUI.Label(title, systemImage: systemImage) }
    }
}

struct Picker<Label: View, SelectionValue: Hashable, Content: View>: View {
    @Binding private var selection: SelectionValue
    private let content: Content
    private let label: Label
    @State private var opens = false
    @Environment(\.padCloseMenu) private var closeMenu
    @Environment(\.padHasHeading) private var hasHeading

    init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selection = selection
        self.content = content()
        self.label = label()
    }

    var body: some View {
        if let closeMenu, #available(iOS 18, *) {
            // Already in a sheet: its choices are rows of it.
            if hasHeading {
                PadPickerRows(selection: $selection, content: content, close: closeMenu)
            } else {
                Section { PadPickerRows(selection: $selection, content: content, close: closeMenu) } header: { label }
            }
        } else {
            SwiftUI.Picker(selection: $selection) { content } label: { label }
                .modifier(PadReach(press: { opens = true }, target: nil))
                .background {
                    if PadNavigator.shared.isOn, #available(iOS 18, *) {
                        Color.clear.sheet(isPresented: $opens) {
                            PadMenuSheet(close: { opens = false }) {
                                Section { PadPickerRows(selection: $selection, content: content, close: { opens = false }) } header: { label }
                            }
                        }
                    }
                }
        }
    }
}

extension Picker where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

/// A picker's choices as buttons, the chosen one ticked.
@available(iOS 18, *)
private struct PadPickerRows<SelectionValue: Hashable, Content: View>: View {
    @Binding var selection: SelectionValue
    let content: Content
    let close: () -> Void

    var body: some View {
        ForEach(subviews: content) { choice in
            let tag = choice.containerValues.tag(for: SelectionValue.self)
            SwiftUI.Button {
                choose(tag)
            } label: {
                HStack {
                    choice
                    Spacer(minLength: 12)
                    if tag != nil, tag == selection { Image(systemName: "checkmark").fontWeight(.semibold) }
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .modifier(PadReach(press: { choose(tag) }, target: nil))
            .padPreferred(tag != nil && tag == selection)
        }
    }

    private func choose(_ tag: SelectionValue?) {
        if let tag { selection = tag }
        close()
    }
}

/// What a menu or confirmation holds, as a sheet the controller can move around in.
private struct PadMenuSheet<Content: View>: View {
    var title: Text?
    var message: AnyView?
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        List {
            if title != nil || message != nil {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        title?.font(.orbitHeadline).foregroundStyle(palette.text1)
                        message?.font(.orbitFootnote).foregroundStyle(palette.text2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                .listSectionSpacing(.compact)
            }
            content()
        }
        .environment(\.padCloseMenu, close)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(palette.bg0)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Confirmations

private struct PadConfirmation<Actions: View, Message: View>: ViewModifier {
    enum Kind { case dialog(Visibility), alert }
    let kind: Kind
    let title: Text
    @Binding var isPresented: Bool
    let actions: Actions
    let message: Message

    private var usesPad: Bool { PadNavigator.shared.isOn && PadNavigator.shared.showsRing }

    func body(content: Content) -> some View {
        let system = Binding(get: { isPresented && !usesPad }, set: { if !$0, !usesPad { isPresented = false } })
        let sheet = Binding(get: { isPresented && usesPad }, set: { if !$0 { isPresented = false } })
        Group {
            switch kind {
            case .dialog(let visibility):
                content.confirmationDialog(title, isPresented: system, titleVisibility: visibility) { actions } message: { message }
            case .alert:
                content.alert(title, isPresented: system) { actions } message: { message }
            }
        }
        .sheet(isPresented: sheet) {
            PadMenuSheet(title: title, message: Message.self == EmptyView.self ? nil : AnyView(message), close: { isPresented = false }) { actions }
        }
    }
}

/// SwiftUI's confirmations for this app's own screens, with a sheet in their place while a controller is used. Swift
/// can't tell a second `confirmationDialog` from the system's, so unlike the controls above these have names of their own.
extension View {
    func orbitConfirmation<A, M>(_ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                                              @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View where A: View, M: View {
        modifier(PadConfirmation(kind: .dialog(titleVisibility), title: title, isPresented: isPresented, actions: actions(), message: message()))
    }

    func orbitConfirmation<A>(_ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                                           @ViewBuilder actions: () -> A) -> some View where A: View {
        modifier(PadConfirmation(kind: .dialog(titleVisibility), title: title, isPresented: isPresented, actions: actions(), message: EmptyView()))
    }

    func orbitConfirmation<A, M>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                                              @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View where A: View, M: View {
        modifier(PadConfirmation(kind: .dialog(titleVisibility), title: Text(titleKey), isPresented: isPresented, actions: actions(), message: message()))
    }

    func orbitConfirmation<A>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                                           @ViewBuilder actions: () -> A) -> some View where A: View {
        modifier(PadConfirmation(kind: .dialog(titleVisibility), title: Text(titleKey), isPresented: isPresented, actions: actions(), message: EmptyView()))
    }

    @_disfavoredOverload
    func orbitConfirmation<S, A, M>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                                                 @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View where S: StringProtocol, A: View, M: View {
        modifier(PadConfirmation(kind: .dialog(titleVisibility), title: Text(title), isPresented: isPresented, actions: actions(), message: message()))
    }

    @_disfavoredOverload
    func orbitConfirmation<S, A>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                                              @ViewBuilder actions: () -> A) -> some View where S: StringProtocol, A: View {
        modifier(PadConfirmation(kind: .dialog(titleVisibility), title: Text(title), isPresented: isPresented, actions: actions(), message: EmptyView()))
    }

    func orbitAlert<A, M>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A,
                                 @ViewBuilder message: () -> M) -> some View where A: View, M: View {
        modifier(PadConfirmation(kind: .alert, title: Text(titleKey), isPresented: isPresented, actions: actions(), message: message()))
    }

    @_disfavoredOverload
    func orbitAlert<S, A, M>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A,
                                    @ViewBuilder message: () -> M) -> some View where S: StringProtocol, A: View, M: View {
        modifier(PadConfirmation(kind: .alert, title: Text(title), isPresented: isPresented, actions: actions(), message: message()))
    }
}
