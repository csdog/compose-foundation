# Compose Foundation for SwiftUI

Native SwiftUI implementations for all 69 Compose Foundation registry entries,
including the theme, utilities, and chat and AI components. The package
supports iOS 14+ and macOS 11+ and builds with Swift 6.

Add the local `shadcn/iosApp` package in Xcode and select the
`ComposeFoundationSwiftUI` product. To copy component source into your own
package, point shadcn at an empty directory and add the resulting local package
to your app.

```sh
mkdir -p Packages/ComposeFoundationSwiftUI
npx shadcn@latest add \
  https://compose-foundation.devops.cn.toutiaoyan.com/r/swiftui/button.json \
  --cwd Packages/ComposeFoundationSwiftUI
```

The registry adds the package manifest, theme and component source. Add other
components from `/r/swiftui/registry.json` to the same directory. To preview the
registry locally, follow the [local server instructions](../registry/README.md)
and use `http://127.0.0.1:8765/r/swiftui/button.json`.

```swift
import ComposeFoundationSwiftUI
import SwiftUI

struct SaveButton: View {
    let save: () -> Void

    var body: some View {
        Shadcn.Button(action: save) {
            Text("Save")
        }
    }
}
```

Use the Compose component names in new SwiftUI code, including `Tabs`,
`Popover`, `Select`, and `InputOTP`. Names shared with Apple frameworks
use the `Shadcn` namespace, for example `Shadcn.Button`, `Shadcn.Calendar`,
and `Shadcn.Text`.

### Migrating from the Foundation-prefixed API

The SwiftUI naming change is a breaking API change. Update component and
style names and rename the theme modifier when migrating.

| Previous API | Current API |
| --- | --- |
| `FoundationSheet` | `Sheet` |
| `FoundationInputOtp` | `InputOTP` |
| `FoundationCalendar` | `Shadcn.Calendar` |
| `FoundationButtonStyle` | `Shadcn.ButtonStyle` |
| `FoundationCheckbox` | `CheckboxStyle` |
| `.foundationTheme(FoundationTheme(...))` | `.shadcnTheme(Theme(...))` |

```swift
struct EditProfile: View {
    @State private var isPresented = false

    var body: some View {
        SheetTrigger("Edit profile", isPresented: $isPresented)
            .modifier(Sheet(isPresented: $isPresented, title: "Profile") {
                Text("Update your profile details.")
            })
    }
}
```

Set `.shadcnTheme(Theme(...))` on an ancestor view to customize
the light and dark palettes and corner radius. Components use the system's
color scheme to select the palette.

Place `CodeBlockCopyButton` in the actions you provide for a code example.
Pass the original text so copying preserves indentation and trailing newlines.
Use `.disabled(...)` to disable copying and supply your translated button
labels when needed.

```swift
struct CodeExample: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Example")
                Spacer()
                CodeBlockCopyButton(value: source)
            }
            CodeBlock(source, language: "Swift", showLineNumbers: true)
        }
    }
}
```

Opt in to a shadcn style with `.shadcnTheme(Theme(preset: .nova))`.
The preset choices are Vega, Nova, Maia, Lyra, Mira, Luma, Sera, and Rhea.
Presets use the same palette API and accept an optional `cornerRadius`
override. Use the initializer without a preset for the original styling.

Use `Shadcn.Button`, `Switch`, and `Checkbox` as controls. To style an existing
SwiftUI button or toggle, use `Shadcn.ButtonStyle`, `SwitchStyle`,
or `CheckboxStyle`. Apply overlays such as `Dialog`, `Popover`, and `Toast`
with `.modifier(...)`.
Selection components such as Tabs, Select, and Combobox accept
`Choice` values. Native menus and presentations follow the platform's
keyboard, pointer, and adaptive presentation behavior.

Combobox accepts `Binding<Value?>` for single selection and
`Binding<Set<Value>>` for multiple selection. Multiple selections appear as
removable chips. Combobox uses UIKit key commands on iOS and SwiftUI key events
on macOS 14+ for Up, Down, Return, and Escape.

Select and Combobox also accept `groups: [ChoiceGroup<Value>]`.
Combobox searches across the choices and hides groups with no matches. Use
a distinct choice value for each item in the control.

```swift
let groups = [
    ChoiceGroup("Fruit", choices: [
        Choice("Apple", value: "apple"),
    ]),
    ChoiceGroup("Vegetables", choices: [
        Choice("Carrot", value: "carrot"),
    ]),
]

Select("Produce", groups: groups, selection: $selectedProduce)
```

Tabs use automatic keyboard activation by default on iOS 17+ and macOS 14+.
Pass `activationMode: .manual` to move focus with Left, Right, Home, or End and
activate the focused tab with Return or Space.

Use `Menubar(groups:)` or `NavigationMenu(groups:)` to
provide named `MenuGroup` values and their
`MenuAction` buttons. The grouped overloads handle horizontal
navigation between triggers and vertical navigation within their panels
on iOS 17+ and macOS 14+. The view-builder initializers continue to accept
custom content.

Use `Toaster` with a `@StateObject` to show multiple notifications.
Apply the modifier at the root of your content. It shows the three newest
notifications by default. Set `durationMilliseconds: 0` to keep a toast visible
until it is dismissed.

```swift
struct SavePanel: View {
    @StateObject private var toasts = ToastState()

    var body: some View {
        Button("Save") {
            toasts.show("Changes saved", variant: .success)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Toaster(state: toasts))
    }
}
```

Dialog, Sheet, Drawer, and Popover accept an `onDismiss` closure for restoring
focus to the presenting control. Dialog, Sheet, and Drawer move initial
keyboard focus to their close action on iOS 17+ and macOS 14+, and prefer the
title with VoiceOver. Popover content can use its own `FocusState`.

Calendar accepts single-date, range, and multiple-date bindings. Use
`Shadcn.Calendar(range: $range)` with `CalendarRange?` for a
two-step selection, or `Shadcn.Calendar(selectedDates: $dates)` with
`Set<Date>` for independent days. Both initializers accept an optional
inclusive `in:` bound.

Pass `numberOfMonths: 2` to display consecutive months and
`captionLayout: .dropdown` to add month and year menus. Use
`.dropdownMonths` or `.dropdownYears` for just one menu. The date bounds
also constrain the visible months and the available menu choices.

Set the width of `Carousel` with a frame or its parent layout.
The viewport takes the height of the selected page. Drag horizontally to
reveal the adjacent page, or use Previous and Next. The selection binding
updates when the carousel commits to a page.

Use `TriStateCheckbox(state: $state) { Text("Select all") }` with
`CheckboxState` to display `.mixed`. Activating a mixed checkbox
checks it. The `CheckboxStyle` toggle style can also render the
mixed state supplied by SwiftUI on iOS 16+ and macOS 13+.

See the [component audit](../../docs/swiftui-parity-audit.md) for the verified
coverage, platform differences, and rendering commands.
