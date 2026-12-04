import SwiftUI

@MainActor
enum SwiftUIAuditFixtures {
    private struct ShimmerTextFixture: View {
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Text("Generating response…")
                .font(theme.font(.subheadline))
                .foregroundColor(theme.palette(for: scheme).mutedForeground)
                .modifier(Shimmer(active: false))
        }
    }

    private struct ScrollFadeInitialFixture: View {
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let palette = theme.palette(for: scheme)
            let rows = 12
            let rowHeight: CGFloat = 40
            let gap: CGFloat = 6
            let viewportHeight: CGFloat = 288
            let contentHeight = CGFloat(rows) * rowHeight + CGFloat(rows + 1) * gap
            let outline = RoundedRectangle(cornerRadius: theme.cardCornerRadius)

            ScrollView(showsIndicators: false) {
                VStack(spacing: gap) {
                    ForEach(1...rows, id: \.self) { row in
                        Text("Item \(row)")
                            .font(theme.font(.subheadline))
                            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                            .padding(.horizontal, 12)
                            .background(RoundedRectangle(cornerRadius: theme.cornerRadius).fill(palette.secondary))
                    }
                }
                .padding(gap)
            }
            .frame(maxWidth: 320)
            .frame(height: viewportHeight)
            .modifier(ScrollFade(axis: .vertical, offset: 0, maximumOffset: contentHeight - viewportHeight))
            .overlay(outline.strokeBorder(palette.border).allowsHitTesting(false))
            .clipShape(outline)
        }
    }

    private struct Row: Identifiable {
        let id: Int
        let name: String
    }

    private static let options = [
        Choice("General", value: "general"),
        Choice("Advanced", value: "advanced"),
        Choice("Disabled", value: "disabled", isEnabled: false)
    ]
    private static let date = Date(timeIntervalSince1970: 1_750_000_000)

    private struct StepperFixture: View {
        let options: [Choice<String>]
        @State private var current = "advanced"

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Horizontal").font(.headline)
                    Shadcn.Stepper(options, current: current, orientation: .horizontal) { current = $0 }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Vertical").font(.headline)
                    Shadcn.Stepper(options, current: current, orientation: .vertical)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Default layout").font(.headline)
                    Shadcn.Stepper(options, current: current)
                }
            }
            .shadcnTheme(Theme(preset: .nova))
        }
    }

    static let questionnaireQuestions: [Questionnaire.Question] = [
        .init(
            id: "direction", title: "What should the agent build next?",
            description: "Choose a direction or describe another task.",
            choices: [
                Choice("Tool call timeline", value: "tool-calls"),
                Choice("Approval checkpoints", value: "approvals"),
                Choice("Sub-agent handoffs", value: "handoffs"),
            ],
            alternativeInputLabel: "Another agent feature",
            alternativeInputPlaceholder: "Describe another feature…"
        ),
        .init(
            id: "signals", title: "What should every progress update include?",
            description: "Select all that apply, or skip this question.",
            kind: .multiple([
                Choice("Progress", value: "progress"), Choice("Decisions", value: "decisions"),
                Choice("Risks", value: "risks"), Choice("Next step", value: "next-step"),
            ]),
            isRequired: false
        ),
        .init(
            id: "timing", title: "When should work begin?",
            description: "Choose when the agent should begin the work.",
            kind: .single([
                Choice("Start now", value: "now"), Choice("Next development cycle", value: "next-cycle"),
                Choice("Add it to the backlog", value: "backlog"),
            ])
        ),
    ]

    struct RheaMarkerSeparatorFixture: View {
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let theme = Theme(preset: .rhea)
            VStack(spacing: 32) {
                Shadcn.Marker("Today", variant: .separator)
                Shadcn.Marker.content(variant: .separator) {
                    MarkerContent("Worked for 42s")
                }
                Shadcn.Marker.content(variant: .separator) {
                    MarkerLabel { Text("Conversation compacted") }
                }
            }
            .frame(maxWidth: 384)
            // The 402-point iPhone viewport corresponds to the reference cropped at x=6.
            .padding(.leading, 18)
            .padding(.top, 72)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .shadcnTheme(theme)
            .ignoresSafeArea()
        }
    }

    private struct MessageScrollerInitialFixture: View {
        var body: some View {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Scroll State").font(.headline)
                    MessageScroller(revision: 0, followsLatest: .constant(false)) {
                        ForEach(1...12, id: \.self) { row in
                            let isOutgoing = row % 2 == 1
                            Message(alignment: isOutgoing ? .outgoing : .incoming) {
                                Bubble(isOutgoing ? .outgoing : .muted) {
                                    if isOutgoing {
                                        Text("Check section \(row) of the transcript.")
                                    } else {
                                        Text("Section \(row) is ready. Scroll state updates without rerendering the rows.")
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: 416)
            }
            .shadcnTheme(Theme(preset: .rhea))
        }
    }

    static var cases: [String: () -> AnyView] {
        [
            "accordion": { AnyView(Accordion(options, expanded: .constant(["general"])) { Text($0) }) },
            "alert": { AnyView(Shadcn.Alert("Error", message: "Check the settings.", variant: .destructive)) },
            "alert-dialog": { AnyView(Button("Delete") {}.modifier(AlertDialog(
                isPresented: .constant(false), title: "Delete", message: "Confirm deletion", destructive: true
            ) {})) },
            "aspect-ratio": { AnyView(AspectRatio(16 / 9) { Text("16:9").padding() }.border(.gray)) },
            "attachment": { AnyView(RheaAttachmentStatesFixture()) },
            "avatar": { AnyView(Avatar("Ada Lovelace")) },
            "badge": { AnyView(HStack {
                Badge { Text("Default") }
                Badge(.secondary) { Text("Secondary") }
                Badge(.outline) { Text("Outline") }
                Badge(.destructive) { Text("Error") }
            }) },
            "breadcrumb": { AnyView(Breadcrumb([
                .init(id: "home", title: "Home") {}, .init(id: "docs", title: "Docs")
            ])) },
            "bubble": { AnyView(RheaConversationFixture(.bubbles)) },
            "button": { AnyView(VStack {
                Button("Primary") {}.buttonStyle(Shadcn.ButtonStyle())
                Button("Secondary") {}.buttonStyle(Shadcn.ButtonStyle(.secondary))
                Button("Outline") {}.buttonStyle(Shadcn.ButtonStyle(.outline))
                Button("Ghost") {}.buttonStyle(Shadcn.ButtonStyle(.ghost))
                Button("Delete") {}.buttonStyle(Shadcn.ButtonStyle(.destructive)).disabled(true)
                Button("Link") {}.buttonStyle(Shadcn.ButtonStyle(.link))
            }) },
            "button-group": { AnyView(ButtonGroup {
                Button("Back") {}
                Button("Next") {}
            }) },
            "calendar": { AnyView(Shadcn.Calendar(
                range: .constant(CalendarRange(start: date, end: date.addingTimeInterval(86400 * 4))),
                in: date...date.addingTimeInterval(86400 * 12)
            )) },
            "card": { AnyView(Card { Text("Project details") }) },
            "carousel": { AnyView(Carousel(pageCount: 3, selection: .constant(1)) { Text("Page \($0 + 1)") }) },
            "chart": { AnyView(Shadcn.Chart(labels: ["A", "B", "C"], series: [
                .init("Series", values: [1, -0.5, 2])
            ], variant: .area, selection: .constant(1)).frame(height: 160)) },
            "checkbox": { AnyView(VStack(alignment: .leading) {
                Toggle("Verified", isOn: .constant(true)).toggleStyle(CheckboxStyle())
                TriStateCheckbox(state: .constant(.mixed)) { Text("Some options verified") }
                TriStateCheckbox(state: .constant(.unchecked)) { Text("Verification pending") }
                    .disabled(true)
            }) },
            "chip": { AnyView(VStack(alignment: .leading) {
                Chip("Default", isSelected: .constant(false), variant: .default)
                Chip("Selected", isSelected: .constant(true), variant: .selected)
                Chip("Outline", isSelected: .constant(true), variant: .outline)
                Chip("Disabled", isSelected: .constant(false), variant: .outline).disabled(true)
            }) },
            "code-block": {
                AnyView(CodeBlock("""
                    {
                      "name": "chat",
                      "private": true,
                      "scripts": {
                        "dev": "next dev",
                        "build": "next build"
                      }
                    }
                    """, showLineNumbers: true)
                    .shadcnTheme(Theme(preset: .rhea)))
            },
            "collapsible": { AnyView(Collapsible("Details", isExpanded: .constant(true)) { Text("Expanded") }) },
            "combobox": { AnyView(Combobox("Choose a section", choices: options, selection: .constant("advanced"))) },
            "command": { AnyView(Command(sections: [.init(id: "settings", title: "Settings", actions: options)]) { _ in }) },
            "context-menu": { AnyView(Text("Long press here").modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                Button("Copy") {}
                Button("Forward") {}.disabled(true)
            })) },
            "dialog": { AnyView(Button("Open dialog") {}.modifier(Dialog(
                isPresented: .constant(false), title: "Edit"
            ) { Text("Dialog content") })) },
            "drawer": { AnyView(Text("Background").frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(Drawer(isPresented: .constant(true), title: "Edit") { Text("Drawer content") })) },
            "dropdown-menu": { AnyView(DropdownMenu { Button("Edit") {} } trigger: { Text("Actions") }) },
            "emoji-text": { AnyView(VStack(alignment: .leading, spacing: 8) {
                EmojiText("Hello 👋")
                EmojiText("Developer 👩‍💻")
                EmojiText("Approved 👍🏽", font: .caption)
            }.shadcnTheme(Theme(preset: .nova))) },
            "empty": { AnyView(Shadcn.Empty("No files", message: "Upload a file.", symbol: "tray")) },
            "field": { AnyView(Field("Email", description: "Work address", error: "Required") {
                TextField("Email", text: .constant(""))
            }) },
            "hover-card": { AnyView(Text("Hover here").modifier(HoverCard { Text("Card") })) },
            "icon": { AnyView(HStack(spacing: 16) {
                Icon(systemName: "folder", accessibilityLabel: "Folder")
                Icon(systemName: "sparkles")
            }.shadcnTheme(Theme(preset: .nova))) },
            "input": { AnyView(Input("Name", text: .constant("Ada"), invalid: true)) },
            "input-group": { AnyView(InputGroup { TextField("Search", text: .constant("Query")) }
                leading: { Image(systemName: "magnifyingglass") } trailing: { Text("⌘K") }) },
            "input-otp": { AnyView(InputOTP(code: .constant("123"))) },
            "item": { AnyView(Item("Report", description: "Ready for review") { Image(systemName: "doc") }
                actions: { Button("Open") {} }) },
            "kbd": {
                AnyView(KbdGroup {
                    Kbd("⌘")
                    Kbd("K")
                })
            },
            "label": { AnyView(Shadcn.Label("Name")) },
            "marker": { AnyView(RheaMarkerSeparatorFixture()) },
            "menubar": { AnyView(Menubar { Menu("File") { Button("New") {} } }) },
            "message": { AnyView(RheaConversationFixture(.messages)) },
            "message-scroller": { AnyView(MessageScrollerInitialFixture()) },
            "navigation-menu": { AnyView(NavigationMenu {
                Button("Home") {}
                Button("Docs") {}
            }) },
            "pagination": { AnyView(Pagination(pageCount: 100, page: .constant(50))) },
            "popover": { AnyView(Button("Open popover") {}.modifier(Popover(isPresented: .constant(false)) {
                Text("Popover body")
            })) },
            "progress": { AnyView(Shadcn.Progress(value: 0.45)) },
            "questionnaire": { AnyView(Questionnaire(
                questionnaireQuestions, index: .constant(0), answers: .constant([:])
            ) { _ in }.shadcnTheme(Theme(preset: .nova))) },
            "radio-group": { AnyView(RadioGroup(options, selection: .constant("general"))) },
            "resizable": { AnyView(ResizablePanelGroup(fraction: .constant(0.4)) { Text("First") }
                second: { Text("Second") }.frame(height: 150)) },
            "scroll-area": { AnyView(ScrollArea { ForEach(0..<20) { Text("Item \($0 + 1)") } }.frame(height: 130)) },
            "scroll-fade": { AnyView(ScrollFadeInitialFixture()) },
            "select": { AnyView(Select("Choose a section", choices: options, selection: .constant("advanced"))) },
            "separator": { AnyView(Separator()) },
            "sheet": { AnyView(Button("Show sheet") {}.modifier(Sheet(isPresented: .constant(false), title: "Edit") {
                Text("Sheet content")
            })) },
            "shimmer": { AnyView(ShimmerTextFixture()) },
            "sidebar": { AnyView(Sidebar(isOpen: .constant(true)) { Text("Navigation") }
                content: { Text("Main") }.frame(height: 200)) },
            "skeleton": { AnyView(Skeleton().frame(height: 28)) },
            "slider": { AnyView(Shadcn.Slider("Level", value: .constant(25), in: 0...100)) },
            "spinner": { AnyView(Spinner()) },
            "stepper": { AnyView(StepperFixture(options: options)) },
            "switch": { AnyView(Toggle("Preferences", isOn: .constant(true)).toggleStyle(SwitchStyle())) },
            "table": { AnyView(Shadcn.Table(columns: [.init(id: "name", title: "Name", value: \.name)],
                rows: [Row(id: 1, name: "Ada")])) },
            "tabs": { AnyView(Tabs(options, selection: .constant("advanced")) { Text($0) }) },
            "text": { AnyView(VStack(alignment: .leading, spacing: 8) {
                Shadcn.Text("Native typography", variant: .title)
                Shadcn.Text("Headline", variant: .headline)
                Shadcn.Text("Body text")
                Shadcn.Text("Caption", variant: .caption)
                Shadcn.Text("Muted caption", variant: .muted)
            }.shadcnTheme(Theme(preset: .nova))) },
            "textarea": { AnyView(Textarea("Notes", text: .constant("A note"), invalid: true).frame(height: 130)) },
            "theme": { AnyView(Card { Shadcn.Text("Neutral palette", variant: .headline) }
                .shadcnTheme(Theme(cornerRadius: 18))) },
            "toast": { AnyView(Color.clear.frame(height: 150).modifier(Toast(
                isPresented: .constant(true), title: "Saved", message: "Changes are ready.", autoDismiss: false
            ))) },
            "toggle": { AnyView(Shadcn.Toggle(isOn: .constant(true)) { Text("Bold") }) },
            "toggle-group": { AnyView(ToggleGroup(options, selection: .constant(["advanced"]))) },
            "tooltip": { AnyView(Text("Tooltip target").modifier(Tooltip("A hint"))) },
            "trace": {
                AnyView(Trace {
                    TraceLine {
                        TraceIcon { Image(systemName: "checkmark.circle") }
                        TraceTitle("Ran pnpm install")
                    }
                    TraceLine(status: .error) {
                        TraceIcon { Image(systemName: "exclamationmark.circle") }
                        TraceTitle("Failed to run pnpm lint")
                    }
                    TraceLine(status: .running) {
                        TraceIcon { Image(systemName: "arrow.clockwise") }
                        TraceTitle("Running pnpm build")
                    }
                    TraceLine(status: .pending) {
                        TraceIcon { Image(systemName: "circle") }
                        TraceTitle("Run pnpm test")
                    }
                }.shadcnTheme(Theme(preset: .rhea)))
            }
        ]
    }

    struct Registry: Decodable {
        struct Item: Decodable { let name: String }
        let items: [Item]
    }

}

struct MenuGroupsInteractionFixture: View {
    enum Scope { case both, menubar, navigation }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var result = "No action"
    @State private var openedLinks = 0
    #if os(iOS) && MENU_COMPACT_TRACE
    @State private var navigationWidth: CGFloat?
    #endif
    var rightToLeft = false
    var scope: Scope = .both
    var includesOutsideInput = false
    var usesEmptyPanels = false
    var constrainsEmptyNavigation = false

    private let docsURL = URL(string: "https://ui.shadcn.com/docs")!

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if scope != .navigation {
                if usesEmptyPanels { Menubar(groups: emptyPanelGroups) } else { menubar }
            }
            if scope != .menubar {
                if usesEmptyPanels && constrainsEmptyNavigation {
                    NavigationMenu(groups: emptyPanelGroups)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .frame(width: 290, alignment: .leading)
                        .clipped()
                } else if usesEmptyPanels {
                    NavigationMenu(groups: emptyPanelGroups)
                } else {
                    navigationMenu
                }
            }
            if #available(iOS 15, macOS 12, *), includesOutsideInput {
                MenuOutsideInputFixture()
            }
            Text("Result: \(result)")
            #if os(iOS)
            switch horizontalSizeClass {
            case .compact: Text("Layout: compact")
            case .regular: Text("Layout: regular")
            default: Text("Layout: unknown")
            }
            #endif
            Spacer()
        }
        .padding()
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }

    private var menubar: some View {
        Menubar(groups: [
            .init(id: "file", title: "File", actions: [
                .init(id: "new", title: "New file") { result = "New file" },
                .init(id: "locked", title: "Locked file", isEnabled: false) { result = "Locked file" },
                .init(id: "save", title: "Save file") { result = "Save file" },
            ]),
            .init(id: "disabled", title: "Restricted menu", isEnabled: false, actions: []),
            .init(id: "edit", title: "Edit", actions: [
                .init(id: "copy", title: "Copy") { result = "Copy" },
                .init(id: "paste", title: "Paste") { result = "Paste" },
            ]),
        ])
    }

    private var emptyPanelGroups: [MenuGroup] {
        [
            .init(id: "empty", title: "Empty", actions: []),
            .init(id: "skip", title: "Restricted", isEnabled: false, actions: []),
            .init(id: "locked", title: "Locked", actions: [
                .init(id: "blocked", title: "Locked action", isEnabled: false) { result = "Locked action" },
            ]),
            .init(id: "edit", title: "Edit", actions: [
                .init(id: "copy", title: "Copy") { result = "Copy" },
            ]),
        ]
    }

    @ViewBuilder private var navigationMenu: some View {
        let menu = NavigationMenu(items: [
            .group(.init(id: "project", title: "Project", actions: [
                .init(id: "overview", title: "Overview") { result = "Overview" },
                .init(id: "settings", title: "Settings") { result = "Settings" },
            ])),
            .link(id: "restricted", title: restrictedNavigationLabel,
                  destination: docsURL.appendingPathComponent("restricted"), isEnabled: false),
            .link(id: "docs", title: "Docs", destination: docsURL),
            .group(.init(id: "resources", title: "Resources", actions: [
                .init(id: "guide", title: "User guide") { result = "User guide" },
            ])),
        ])
        #if os(iOS) && MENU_COMPACT_TRACE
        let row = Group {
            if #available(iOS 17, *), CompactMenuKeyTrace.isEnabled, scope == .navigation,
               ProcessInfo.processInfo.arguments.contains("--menus-navigation-resize") {
                // Measure the fixture's exact enclosing viewport independently of the menu's intrinsic row.
                menu.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .frame(width: navigationWidth, alignment: .leading)
                    .clipped()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        CompactMenuKeyTrace.record("navigation fixture viewport width=\(width)")
                    }
                    .task { await readNavigationWidths() }
            } else {
                menu
            }
        }
        #else
        let row = menu
        #endif
        if #available(iOS 15, macOS 12, *) {
            row.environment(\.openURL, OpenURLAction { destination in
                guard destination == docsURL else { return .discarded }
                openedLinks += 1
                result = "Docs \(openedLinks)"
                return .handled
            })
        } else {
            row
        }
    }

    #if os(iOS) && MENU_COMPACT_TRACE
    private func readNavigationWidths() async {
        struct Request: Decodable {
            let sequence: Int
            let width: Double?
        }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let command = documents.appendingPathComponent("navigation-width.json")
        var lastSequence = 0
        let decoder = JSONDecoder()
        while !Task.isCancelled {
            if let data = try? Data(contentsOf: command),
               let request = try? decoder.decode(Request.self, from: data),
               request.sequence > lastSequence,
               request.width.map({ (200...380).contains($0) }) ?? true {
                lastSequence = request.sequence
                CompactMenuKeyTrace.record("navigation resize applied sequence=\(request.sequence)")
                navigationWidth = request.width.map { CGFloat($0) }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
    #endif

    private var restrictedNavigationLabel: String {
        #if os(iOS) && MENU_COMPACT_TRACE
        if CompactMenuKeyTrace.isEnabled, scope == .navigation, horizontalSizeClass == .compact,
           ProcessInfo.processInfo.arguments.contains("--menus-navigation-fit") {
            return "Locked"
        }
        #endif
        return "Restricted link"
    }
}

#if os(iOS)
@available(iOS 17, *)
struct MenuStockKeyboardControl: View {
    @FocusState private var isFocused: Bool
    @State private var activations = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Button("Stock button") { activations += 1 }
                .focusable()
                .focused($isFocused)
            Text(isFocused ? "Stock focus: active" : "Stock focus: inactive")
            Text("Stock activations: \(activations)")
            Spacer()
        }
        .padding()
    }
}
#endif

@available(iOS 15, macOS 12, *)
private struct MenuOutsideInputFixture: View {
    @State private var value = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Outside input", text: $value)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Outside input")
            .focused($isFocused)
        Text(isFocused ? "Outside focus: active" : "Outside focus: inactive")
        Text("Outside value: \(value)")
    }
}

struct PopoverInteractionFixture: View {
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            Button("Open popover") { expanded.toggle() }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .modifier(Popover(isPresented: $expanded, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Popover content").font(.headline)
                        Text("Anchored to the button above.").font(.subheadline)
                        Button("Close popover") { expanded = false }
                    }
                    .frame(width: 190, alignment: .leading)
                })
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 70)
    }
}

@available(iOS 17, macOS 14, *)
struct PopoverFocusInteractionFixture: View {
    @FocusState private var triggerFocused: Bool
    @State private var expanded = false
    @State private var dismissals = 0

    var body: some View {
        VStack(spacing: 16) {
            Button("Open popover") { expanded = true }
                .focusable(interactions: .activate)
                .focused($triggerFocused)
                .onKeyPress(keys: ["p"], phases: .down) { _ in
                    expanded = true
                    return .handled
                }
                .padding(10)
                .modifier(Popover(isPresented: $expanded, onDismiss: {
                    dismissals += 1
                    triggerFocused = true
                }) {
                    Panel(expanded: $expanded)
                })
            Text("Popover dismissals: \(dismissals)")
            Text(triggerFocused ? "Trigger focused" : "Trigger unfocused")
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    private struct Panel: View {
        @Binding var expanded: Bool
        @FocusState private var closeFocused: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Popover content").accessibilityAddTraits(.isHeader)
                Button("Close popover") { expanded = false }
                    .focusable(interactions: .activate)
                    .focused($closeFocused)
                    .onKeyPress(keys: [.return], phases: .down) { _ in
                        expanded = false
                        return .handled
                    }
                Text(closeFocused ? "Panel focused" : "Panel unfocused")
            }
            .frame(width: 195, alignment: .leading)
            .defaultFocus($closeFocused, true)
            .task {
                await Task.yield()
                closeFocused = true
            }
        }
    }
}

struct ThemePresetSample: View {
    @Environment(\.shadcnTheme) private var theme
    @State private var name = "Taylor"
    @State private var saves = 0

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Account")
                    .font(theme.font(.title2, weight: .semibold, heading: true))
                    .textCase(theme.preset == .sera ? .uppercase : nil)
                Shadcn.Label("Display name")
                Input("Display name", text: $name)
                HStack {
                    Button("Save changes") { saves += 1 }.buttonStyle(Shadcn.ButtonStyle())
                    Button("Reset name") { name = "Taylor" }.buttonStyle(Shadcn.ButtonStyle(.outline))
                }
                Text("Saves: \(saves)").font(theme.font(.caption))
            }
        }
    }
}

struct ThemePresetsInteractionFixture: View {
    @State private var preset: StylePreset = .nova
    @State private var dark = false

    var body: some View {
        let scheme: ColorScheme = dark ? .dark : .light
        let theme = Theme(preset: preset)

        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Menu {
                    ForEach(StylePreset.allCases, id: \.self) { style in
                        Button(style.rawValue.capitalized) { preset = style }
                    }
                } label: {
                    Label(preset.rawValue.capitalized, systemImage: "chevron.down")
                }
                .accessibilityLabel(Text("Style preset"))
                .accessibilityValue(Text(preset.rawValue.capitalized))
                Spacer()
                Button(dark ? "Use light appearance" : "Use dark appearance") { dark.toggle() }
            }
            ThemePresetSample()
            Spacer(minLength: 0)
        }
        .padding(20)
        .foregroundColor(theme.palette(for: scheme).foreground)
        .background(theme.palette(for: scheme).background.ignoresSafeArea())
        .environment(\.colorScheme, scheme)
        .shadcnTheme(theme)
    }
}

struct CarouselInteractionFixture: View {
    let rightToLeft: Bool
    let nova: Bool
    let disabled: Bool

    @Environment(\.shadcnTheme) private var theme
    @State private var selection = 0
    @State private var activated = 0

    private let heights: [CGFloat] = [132, 184, 154]
    private let colors: [Color] = [
        Color(red: 0.66, green: 0.12, blue: 0.24),
        Color(red: 0.14, green: 0.30, blue: 0.82),
        Color(red: 0.11, green: 0.39, blue: 0.30),
    ]

    init(rightToLeft: Bool, nova: Bool = false, disabled: Bool = false) {
        self.rightToLeft = rightToLeft
        self.nova = nova
        self.disabled = disabled
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("Bound selection: \(selection + 1)")
                Carousel(pageCount: heights.count, selection: $selection) { index in
                    ZStack {
                        colors[index].accessibilityHidden(true)
                        VStack(spacing: 8) {
                            Text("Slide \(index + 1)").font(.headline)
                            Button("Activate slide \(index + 1)") { activated = index + 1 }
                        }
                        .foregroundColor(.white)
                    }
                    .frame(height: heights[index])
                }
                .shadcnTheme(nova ? Theme(preset: .nova) : theme)
                .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
                .disabled(disabled)
                Text("Activated slide: \(activated)")
                Button("Jump to last slide") { selection = heights.count - 1 }
                Color.clear.frame(height: 700).accessibilityHidden(true)
            }
            .padding(24)
        }
    }
}

struct CalendarNavigationFixture: View {
    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.firstWeekday = 1
        return value
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @State private var range: CalendarRange? = .init(
        start: Self.date(2025, 1, 20), end: Self.date(2025, 1, 20)
    )

    var body: some View {
        VStack(spacing: 8) {
            Text("Range: \(dayLabel(range?.start)) to \(dayLabel(range?.end))")
            Shadcn.Calendar(
                range: $range, in: Self.date(2025, 1, 20)...Self.date(2026, 3, 10),
                numberOfMonths: 2, captionLayout: .dropdown
            )
        }
        .padding(12)
        .environment(\.calendar, Self.calendar)
        .environment(\.locale, Locale(identifier: "en_US"))
    }

    private func dayLabel(_ date: Date?) -> String {
        guard let date else { return "none" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Self.calendar
        formatter.timeZone = Self.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

struct ChoiceGroupsInteractionFixture: View {
    @State private var combo: String?
    @State private var multi: Set<String> = []
    @State private var selected: String?
    private let usesNativeSelect: Bool

    private let groups = [
        ChoiceGroup("Fruit", choices: [
            Choice("Apple", value: "Apple"),
            Choice("Apricot", value: "Apricot", isEnabled: false),
        ]),
        ChoiceGroup("Empty group", choices: []),
        ChoiceGroup("Vegetables", choices: [
            Choice("Carrot", value: "Carrot"),
            Choice("Celery", value: "Celery"),
        ]),
    ]

    init(usesNativeSelect: Bool = false) {
        self.usesNativeSelect = usesNativeSelect
    }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 14) {
            singleChoice
            Combobox("Grouped multi-select", groups: groups, selection: $multi)
            if usesNativeSelect {
                nativeSelect
            } else {
                Select("Grouped Select", groups: groups, selection: $selected)
            }
            Text("Combobox: \(combo ?? "none")")
            Text("Select: \(selected ?? "none")")
            Spacer()
        }
        .frame(maxWidth: 320)
        .padding()
        #if os(iOS) && CHOICE_KEY_TRACE
        content.onChange(of: combo) { value in
            ChoiceKeyTrace.record("fixture single choice=\(value ?? "none")")
        }
        #else
        content
        #endif
    }

    private var nativeSelect: some View {
        Menu {
            ForEach(groups.indices.filter { !groups[$0].choices.isEmpty }, id: \.self) { index in
                let group = groups[index]
                Section(header: Text(group.title ?? "")) {
                    ForEach(group.choices) { choice in
                        Button {
                            selected = choice.value
                        } label: {
                            if selected == choice.value {
                                SwiftUI.Label(choice.title, systemImage: "checkmark")
                            } else {
                                Text(choice.title)
                            }
                        }
                        .disabled(!choice.isEnabled)
                        .accessibilityAddTraits(selected == choice.value ? .isSelected : [])
                    }
                }
            }
        } label: {
            Text(selected ?? "Grouped Select")
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        }
        .accessibilityLabel(Text("Grouped Select"))
        .accessibilityValue(Text(selected ?? ""))
    }

    private var singleChoice: some View {
        let picker = Combobox("Grouped Combobox", groups: groups, selection: $combo)
        #if os(iOS) && CHOICE_KEY_TRACE
        return picker.background(GeometryReader { geometry in
            Color.clear.onAppear {
                let frame = geometry.frame(in: .global)
                ChoiceKeyTrace.record("fixture trigger center=\(frame.midX),\(frame.midY)")
            }
        }.allowsHitTesting(false).accessibilityHidden(true))
        #else
        return picker
        #endif
    }
}

struct ToastInteractionFixture: View {
    @StateObject private var toasts = ToastState()
    @State private var undoCount = 0

    var body: some View {
        VStack(spacing: 16) {
            Button("Add four notifications") {
                toasts.show("First notice", durationMilliseconds: 0)
                toasts.show("Second notice", variant: .info, durationMilliseconds: 0)
                toasts.show("Third notice", variant: .warning, durationMilliseconds: 0)
                toasts.show(
                    "Saved", variant: .success, durationMilliseconds: 0,
                    action: ToastAction("Undo") { undoCount += 1 }
                )
            }
            Button("Add timed notification") {
                toasts.show("Timed notice", durationMilliseconds: 1800)
            }
            Button("Clear notifications") { toasts.dismissAll() }
            Text("Undo count: \(undoCount)")
            Spacer()
        }
        .padding(.top, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Toaster(state: toasts))
    }
}

#if os(iOS)
@available(iOS 17, *)
struct SheetTriggerFKAFixture: View {
    private enum Control: Hashable { case target, neighbor }

    private struct PanelLayoutProbe: View {
        @Environment(\.horizontalSizeClass) private var sizeClass

        var body: some View {
            Text(sizeClass == .regular ? "Panel layout: regular" : "Panel layout: nonregular")
        }
    }

    let usesSheetTrigger: Bool
    var usesEdgeSheet = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var focused: Control?
    @State private var presented = false
    @State private var targetActions = 0
    @State private var neighborActions = 0
    @State private var dismissals = 0

    var body: some View {
        if usesSheetTrigger && usesEdgeSheet {
            controls
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .modifier(Sheet(isPresented: $presented, title: "Sheet focus audit", side: .trailing, onDismiss: {
                    dismissals += 1
                }) {
                    Text("Sheet audit content")
                    PanelLayoutProbe()
                })
        } else if usesSheetTrigger {
            controls.modifier(Sheet(isPresented: $presented, title: "Sheet focus audit", onDismiss: {
                dismissals += 1
            }) {
                Text("Sheet audit content")
            })
        } else {
            controls
        }
    }

    private var layout: String {
        switch horizontalSizeClass {
        case .compact: return "compact"
        case .regular: return "regular"
        default: return "unknown"
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 22) {
            if usesSheetTrigger {
                buttons
                Text("Sheet dismissals: \(dismissals)")
            } else {
                buttons.defaultFocus($focused, Control.target, priority: .userInitiated)
                Text("Target actions: \(targetActions)")
            }
            Text("Neighbor actions: \(neighborActions)")
            Text("Layout: \(layout)")
            Spacer()
        }
        .padding()
        .environment(\.layoutDirection, .leftToRight)
    }

    private var buttons: some View {
        HStack(spacing: 16) {
            if usesSheetTrigger {
                SheetTrigger("Target", isPresented: $presented)
            } else {
                nativeButton("Target", control: .target) { targetActions += 1 }
            }
            nativeButton("Neighbor", control: .neighbor) { neighborActions += 1 }
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 8)
        .frame(width: 320, height: 44, alignment: .leading)
    }

    private func nativeButton(_ title: String, control: Control, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 10)
                .frame(width: 112, height: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .focusable()
        .focused($focused, equals: control)
    }
}
#endif

@available(iOS 17, macOS 14, *)
struct OverlayFocusInteractionFixture: View {
    private enum Trigger: Hashable { case dialog, sheet }

    @FocusState private var focused: Trigger?
    @State private var dialog = false
    @State private var sheet = false
    @State private var dialogDismissals = 0
    @State private var sheetDismissals = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button("Open dialog") { dialog = true }
                .focusable()
                .focused($focused, equals: .dialog)
                .modifier(Dialog(isPresented: $dialog, title: "Audit dialog", onDismiss: {
                    dialogDismissals += 1
                    focused = .dialog
                }) {
                    Text("Dialog content")
                })
            Button("Open sheet") { sheet = true }
                .focusable()
                .focused($focused, equals: .sheet)
                .modifier(Sheet(isPresented: $sheet, title: "Audit sheet", onDismiss: {
                    sheetDismissals += 1
                    focused = .sheet
                }) {
                    Text("Sheet content")
                })
            Text("Dialog dismissals: \(dialogDismissals)")
            Text("Sheet dismissals: \(sheetDismissals)")
            Text(focusDescription)
            SheetTrigger("Open sheet by touch", isPresented: $sheet)
            Spacer()
        }
        .padding()
    }

    private var focusDescription: String {
        switch focused {
        case .dialog: "Trigger focus: Dialog"
        case .sheet: "Trigger focus: Sheet"
        case nil: "Trigger focus: None"
        }
    }
}

@available(iOS 17, macOS 14, *)
struct OverlaySlotInteractionFixture: View {
    let centeredDialog: Bool

    @State private var dialog = false
    @State private var dialogRequests = 0
    @State private var dialogDismissals = 0
    @State private var popover = false
    @State private var popoverDismissals = 0

    private var controlledDialog: Binding<Bool> {
        Binding(get: { dialog }, set: { presented in
            if presented {
                dialog = true
            } else if dialog {
                dialogRequests += 1
                if dialogRequests > 1 { dialog = false }
            }
        })
    }

    var body: some View {
        VStack(spacing: 18) {
            DialogTrigger("Open dialog slots", isPresented: controlledDialog)
            PopoverTrigger("Open popover slots", isPresented: $popover)
                .modifier(Popover(isPresented: $popover, onDismiss: { popoverDismissals += 1 }) {
                    VStack(spacing: 12) {
                        Text("Popover slot content").accessibilityAddTraits(.isHeader)
                        Button("Close popover slots") { popover = false }
                    }
                })
            Text("Dialog slot dismissals: \(dialogDismissals)")
            Text("Popover slot dismissals: \(popoverDismissals)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Dialog(isPresented: controlledDialog, title: "Dialog slot content",
                         presentation: centeredDialog ? .centered : .sheet,
                         onDismiss: { dialogDismissals += 1 }) {
            VStack(spacing: 12) {
                Text("Dialog slot close requests: \(dialogRequests)")
                DialogClose("Done with dialog slots")
            }
        }.showCloseButton(false))
    }
}

struct StandalonePopoverSlotInteractionFixture: View {
    @State private var isPresented = false
    @State private var dismissals = 0

    var body: some View {
        VStack(spacing: 18) {
            PopoverTrigger("Open popover slots", isPresented: $isPresented)
                .modifier(Popover(isPresented: $isPresented, onDismiss: { dismissals += 1 }) {
                    VStack(spacing: 12) {
                        Text("Popover slot content").accessibilityAddTraits(.isHeader)
                        Button("Close popover slots") { isPresented = false }
                    }
                })
            Text("Popover slot dismissals: \(dismissals)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@available(iOS 17, macOS 14, *)
struct DrawerFocusInteractionFixture: View {
    @FocusState private var triggerFocused: Bool
    @State private var drawer = false
    @State private var dismissals = 0
    @State private var backgroundActivations = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button("Open drawer") { drawer = true }
                .focusable(interactions: .activate)
                .focused($triggerFocused)
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    drawer = true
                    return .handled
                }
            Button("Background action") { backgroundActivations += 1 }
            Text("Drawer dismissals: \(dismissals)")
            Text("Background activations: \(backgroundActivations)")
            Text(triggerFocused ? "Trigger focused" : "Trigger unfocused")
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(Drawer(isPresented: $drawer, title: "Audit drawer", onDismiss: {
            dismissals += 1
            triggerFocused = true
        }) {
            Text("Drawer content")
        })
    }
}

struct ComboboxInteractionFixture: View {
    @State private var single: String?
    @State private var multiple: Set<String> = ["general"]

    private let choices = [
        Choice("General", value: "general"),
        Choice("Restricted", value: "restricted", isEnabled: false),
        Choice("Advanced", value: "advanced"),
        Choice("Network", value: "network"),
    ]

    var body: some View {
        VStack(spacing: 24) {
            Combobox("Single section", choices: choices, selection: $single)
            Combobox("Multiple sections", choices: choices, selection: $multiple)
            Spacer()
        }
        .padding()
    }
}

struct TabsInteractionFixture: View {
    @State private var automatic = "Overview"
    @State private var manual = "Overview"
    var showAutomatic = true

    private var choices: [Choice<String>] {
        var choices = [
            Choice("Overview", value: "Overview"),
            Choice("Restricted", value: "Restricted", isEnabled: false),
            Choice("Activity", value: "Activity"),
            Choice("Settings", value: "Settings"),
        ]
        if ProcessInfo.processInfo.arguments.contains("--tabs-overflow") {
            choices += (1...8).map { Choice("Extra section \($0)", value: "Extra \($0)") }
        }
        return choices
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if showAutomatic {
                Tabs(choices, selection: $automatic) { value in
                    Text("Automatic panel: \(value)")
                }
            }
            Tabs(choices, selection: $manual, activationMode: .manual) { value in
                Text("Manual panel: \(value)")
            }
            Spacer()
        }
        .disabled(ProcessInfo.processInfo.arguments.contains("--tabs-disabled"))
        .padding()
        .environment(
            \.layoutDirection,
            ProcessInfo.processInfo.arguments.contains("--tabs-rtl") ? .rightToLeft : .leftToRight
        )
    }
}

struct RheaAttachmentStatesFixture: View {
    private struct Sample: Identifiable {
        var id: String { title }
        let title: String
        let detail: String?
        let state: Attachment<Image>.State
        let symbol: String
    }

    @Environment(\.colorScheme) private var scheme
    @State private var samples = [
        Sample(title: "selected-file.pdf", detail: "Ready to upload", state: .ready, symbol: "clock"),
        Sample(title: "design-system.zip", detail: nil, state: .uploading(0.64), symbol: "doc.zipper"),
        Sample(title: "market-research.pdf", detail: "Processing document", state: .processing, symbol: "doc.text"),
        Sample(title: "financial-model.xlsx", detail: nil, state: .failed("Upload failed. Try again."),
               symbol: "exclamationmark.triangle"),
        Sample(title: "uploaded-report.pdf", detail: "Uploaded · 1.8 MB", state: .complete, symbol: "checkmark"),
    ]
    @State private var removed: String?
    private let grouped: Bool

    init(grouped: Bool = false) {
        self.grouped = grouped
    }

    var body: some View {
        let theme = Theme(preset: .rhea)
        Group {
            if grouped {
                VStack(alignment: .leading, spacing: 8) {
                    AttachmentGroup {
                        ForEach(samples) { sample in
                            card(sample).frame(width: 256)
                        }
                    }
                    if let removed { Text("Removed: \(removed)") }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(samples) { sample in card(sample) }
                }
            }
        }
        .frame(maxWidth: 384)
        // The hosted Rhea states sample places its card list 72 points from the top.
        .padding(.top, 72)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette(for: scheme).background)
        .shadcnTheme(theme)
        .ignoresSafeArea()
    }

    private func card(_ sample: Sample) -> some View {
        Attachment(sample.title, detail: sample.detail, state: sample.state, onRemove: {
            samples.removeAll { $0.id == sample.id }
            removed = sample.title
        }) { Image(systemName: sample.symbol) }
    }
}

struct RheaConversationFixture: View {
    enum Sample { case bubbles, messages }

    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .caption) private var avatarWidth: CGFloat = 32
    private let sample: Sample

    init(_ sample: Sample) {
        self.sample = sample
    }

    var body: some View {
        let theme = Theme(preset: .rhea)
        Group {
            switch sample {
            case .bubbles: bubbles
            case .messages: messages
            }
        }
        .frame(maxWidth: 384, alignment: .leading)
        // The reference is left-aligned; its 24 pt inset becomes 12 pt after a 12 pt crop.
        .padding(.leading, 12)
        .padding(.top, 72)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .shadcnTheme(theme)
        .ignoresSafeArea()
    }

    private var bubbles: some View {
        VStack(alignment: .leading, spacing: 32) {
            Bubble(.muted) { Text("Can you tell me what's the issue?") }
            BubbleGroup(alignment: .trailing) {
                Bubble(.outgoing) { Text("You tell me!") }
                Bubble(.outgoing) { Text("It worked yesterday. You broke it!") }
                Bubble(.outgoing) { Text("Find the bug and fix it.") }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            Bubble(.muted) {
                Text("Want me to diff yesterday's you against today's you? It's a bit embarrassing.")
            }
            .frame(maxWidth: 307, alignment: .leading)
        }
    }

    private var messages: some View {
        MessageGroup {
            message("I checked the registry addresses.", showsAvatar: false)
            message("The component and example JSON now live under the UI registry.", showsAvatar: true)
        }
    }

    private func message(_ text: String, showsAvatar: Bool) -> some View {
        Message {
            HStack(alignment: .bottom, spacing: 8) {
                Group {
                    if showsAvatar { Avatar("C N") }
                    else { Color.clear.frame(width: avatarWidth, height: 0) }
                }
                .accessibilityHidden(true)
                Bubble(.muted) { Text(text) }
                    .frame(maxWidth: 275, alignment: .leading)
            }
        }
    }
}

struct QuestionnaireResetAuditFixture: View {
    @State private var index = 0
    @State private var answers: [String: Questionnaire.Answer] = [:]

    var body: some View {
        VStack(spacing: 16) {
            Questionnaire(SwiftUIAuditFixtures.questionnaireQuestions, index: $index, answers: $answers) { _ in }
            Button("Reset questionnaire") {
                answers = [:]
                index = 0
            }
            Text("Answers: \(answers.count)").accessibilityIdentifier("questionnaire-answer-count")
        }
        .padding()
        .shadcnTheme(Theme(preset: .nova))
    }
}

struct StepperOverflowAuditFixture: View {
    @State private var current = 1
    @State private var activations = 0
    private let steps = (1...10).map { Choice("Step \($0)", value: $0, isEnabled: $0 != 5) }

    var body: some View {
        VStack(spacing: 16) {
            Shadcn.Stepper(steps, current: current, orientation: .horizontal) {
                current = $0
                activations += 1
            }
            Text("Selected step: \(current), activations: \(activations)")
                .accessibilityIdentifier("stepper-overflow-selection")
        }
        .frame(width: 300)
        .shadcnTheme(Theme(preset: .nova))
    }
}
