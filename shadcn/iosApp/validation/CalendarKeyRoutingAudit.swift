import SwiftUI
import UIKit

@main
final class CalendarKeyRoutingAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class CalendarKeyRoutingScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        if ProcessInfo.processInfo.arguments.contains("--fka-native-control") {
            window.rootViewController = CalendarNativeControlProbe()
        } else if ProcessInfo.processInfo.arguments.contains("--fka-swiftui-control") {
            let scrolls = ProcessInfo.processInfo.arguments.contains("--fka-scroll")
            window.rootViewController = UIHostingController(rootView: CalendarSwiftUIControlProbe(scrolls: scrolls))
        } else if #available(iOS 15, *),
                  CommandLine.arguments.contains("--calendar-priority-probe")
                    || CommandLine.arguments.contains("--fka-calendar-combined-routing") {
            window.rootViewController = CalendarPriorityProbeController(
                combinesRoutes: CommandLine.arguments.contains("--fka-calendar-combined-routing")
            )
        } else {
            let togglesSelection = ProcessInfo.processInfo.arguments.contains("--fka-calendar-toggle-date")
            window.rootViewController = UIHostingController(rootView: CalendarKeyRoutingFixture(
                probe: nil, togglesSelection: togglesSelection
            ))
        }
        window.makeKeyAndVisible()
    }
}

private struct CalendarSwiftUIControlProbe: View {
    let scrolls: Bool
    @State private var result = "none"

    var body: some View {
        if scrolls {
            ScrollView { controls }
        } else {
            controls
        }
    }

    private var controls: some View {
        VStack(spacing: 16) {
            Text("SwiftUI result: \(result)")
            Button("First SwiftUI control") { result = "First control" }
            Button("Second SwiftUI control") { result = "Second control" }
        }
        .padding(24)
    }
}

private final class CalendarNativeControlProbe: UIViewController {
    private let result = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        result.text = "UIKit result: none"
        let controls = ["First control", "Second control"].map { title in
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.addTarget(self, action: #selector(activate(_:)), for: .touchUpInside)
            return button
        }
        let stack = UIStackView(arrangedSubviews: [result])
        for control in controls { stack.addArrangedSubview(control) }
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 32),
        ])
    }

    @objc private func activate(_ sender: UIButton) {
        result.text = "UIKit result: \(sender.currentTitle ?? "unknown")"
    }
}

struct CalendarUIKitRoutingButton: UIViewRepresentable {
    let title: String
    let label: String
    let enabled: Bool
    let diagnostics: CalendarRoutingDiagnostics
    var activate: (@MainActor () -> Void)? = nil

    func makeUIView(context: Context) -> CalendarUIKitRoutingButtonView {
        let button = CalendarUIKitRoutingButtonView(frame: .zero)
        button.setTitleColor(.systemBlue, for: .normal)
        button.isAccessibilityElement = true
        button.addAction(UIAction { [weak button] _ in
            diagnostics.uiKitPrimaryActivated()
            button?.onPrimaryActivation?()
        }, for: .primaryActionTriggered)
        button.addAction(UIAction { _ in diagnostics.uiKitTouchActivated() }, for: .touchUpInside)
        button.onAccessibilityActivation = diagnostics.uiKitAccessibilityActivated
        return button
    }

    func updateUIView(_ button: CalendarUIKitRoutingButtonView, context: Context) {
        button.setTitle(title, for: .normal)
        button.accessibilityLabel = label
        button.isEnabled = enabled
        button.onPrimaryActivation = activate
    }
}

final class CalendarUIKitRoutingButtonView: UIButton {
    var onPrimaryActivation: (@MainActor () -> Void)?
    var onAccessibilityActivation: (@MainActor () -> Void)?

    override func accessibilityActivate() -> Bool {
        onAccessibilityActivation?()
        return super.accessibilityActivate()
    }
}

@MainActor
private final class CalendarPriorityProbeState: ObservableObject {
    @Published var pressed = "none"
}

private struct CalendarKeyRoutingFixture: View {
    let probe: CalendarPriorityProbeState?
    var togglesSelection = false
    @State private var selection: Date? = Self.date(1, 31)
    @State private var selectedDates: Set<Date> = [Self.date(1, 31)]
    @StateObject private var routingDiagnostics: CalendarRoutingDiagnostics

    init(probe: CalendarPriorityProbeState?, togglesSelection: Bool = false,
         diagnostics: CalendarRoutingDiagnostics? = nil) {
        self.probe = probe
        self.togglesSelection = togglesSelection
        _routingDiagnostics = StateObject(wrappedValue: diagnostics ?? CalendarRoutingDiagnostics(
            plainButtonDate: CommandLine.arguments.contains("--fka-calendar-roving-stock-button") ? Self.date(1, 31) : nil,
            uiKitButtonDates: CommandLine.arguments.contains("--fka-calendar-uikit-grid-button") ? [Self.date(1, 31)] : [],
            usesAccessibilityTarget: CommandLine.arguments.contains("--fka-calendar-roving-accessibility-target")
        ))
    }

    static func combinedDiagnostics() -> CalendarRoutingDiagnostics {
        CalendarRoutingDiagnostics(plainButtonDate: nil, uiKitButtonDates: [date(1, 31), date(2, 1)],
                                   usesAccessibilityTarget: false, combinesNativeAndOrdinaryRouting: true)
    }

    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private static func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2025, month: month, day: day))!
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let probe { CalendarPriorityProbeLabel(state: probe) }
                Text("Selected: \(dateLabel)")
                CalendarRoutingDiagnosticLabel(state: routingDiagnostics, selection: selectionSnapshot)
                if ProcessInfo.processInfo.arguments.contains("--fka-calendar-uikit-outside-grid") {
                    CalendarUIKitRoutingButton(title: "31", label: "UIKit control outside grid",
                                               enabled: true, diagnostics: routingDiagnostics)
                        .frame(width: 44, height: 44)
                }
                if togglesSelection {
                    FoundationCalendar(selectedDates: $selectedDates, in: Self.date(1, 20)...Self.date(2, 15))
                } else {
                    FoundationCalendar(selection: $selection, in: Self.date(1, 20)...Self.date(2, 15))
                }
            }
            .padding(12)
        }
        .environment(\.calendar, Self.calendar)
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.calendarRoutingDiagnostics, routingDiagnostics)
        .foundationTheme(FoundationTheme(preset: .nova))
    }

    private var dateLabel: String {
        Self.dateLabel(togglesSelection ? selectedDates.sorted().last : selection)
    }

    private var selectionSnapshot: String {
        if togglesSelection {
            return selectedDates.isEmpty ? "none" : selectedDates.sorted().map { Self.dateLabel($0) }.joined(separator: ",")
        }
        return dateLabel
    }

    fileprivate static func dateLabel(_ date: Date?) -> String {
        guard let date else { return "none" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

private struct CalendarRoutingDiagnosticLabel: View {
    @ObservedObject var state: CalendarRoutingDiagnostics
    let selection: String

    var body: some View {
        let status = "Calendar routing: date=\(state.dateActions) plain=\(state.plainActions) "
            + "day=\(CalendarKeyRoutingFixture.dateLabel(state.lastDate)) selection=\(selection)"
        Text(status)
            .accessibilityLabel(Text(status
                + " ax=\(state.accessibilityActions) keys=\(state.keyEvents) key=\(state.lastKey)"
                + " primary=\(state.uiKitPrimaryActions) touch=\(state.uiKitTouchActions)"
                + " uiax=\(state.uiKitAccessibilityActions)"
                + " cursor=\(CalendarKeyRoutingFixture.dateLabel(state.ordinaryCursor))"))
    }
}

private struct CalendarPriorityProbeLabel: View {
    @ObservedObject var state: CalendarPriorityProbeState

    var body: some View {
        Text("Priority probe: \(state.pressed)")
    }
}

@available(iOS 15, *)
private final class CalendarPriorityProbeController: UIHostingController<CalendarKeyRoutingFixture> {
    private let probe: CalendarPriorityProbeState
    private let routing: CalendarRoutingDiagnostics?

    init(combinesRoutes: Bool) {
        let probe = CalendarPriorityProbeState()
        self.probe = probe
        let routing = combinesRoutes ? CalendarKeyRoutingFixture.combinedDiagnostics() : nil
        self.routing = routing
        super.init(rootView: CalendarKeyRoutingFixture(probe: combinesRoutes ? nil : probe,
                                                        togglesSelection: combinesRoutes, diagnostics: routing))
    }

    @MainActor required dynamic init?(coder: NSCoder) { nil }

    override var canBecomeFirstResponder: Bool { routing != nil || super.canBecomeFirstResponder }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if routing != nil { becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let right = UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(receiveRight))
        right.wantsPriorityOverSystemBehavior = true
        let commands = (super.keyCommands ?? []) + [right]
        guard routing != nil else { return commands }
        let confirm = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(receiveReturn))
        return commands + [confirm]
    }

    @objc private func receiveRight() {
        if let routing {
            routing.receivedOrdinaryCommand(.right)
        } else {
            probe.pressed = "Right"
        }
    }

    @objc private func receiveReturn() {
        routing?.receivedOrdinaryCommand(.confirm)
    }
}
