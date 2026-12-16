import AppKit
import SwiftUI

@available(macOS 13, *)
@main
struct MacStatusControlsAudit {
    @MainActor
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let nova = Theme(preset: .nova)
        let kbd = Kbd("Command")
        let reference = render(kbd, theme: nova)
        precondition(reference != render(Kbd("Ctrl"), theme: nova), "The Kbd label is missing")
        precondition(reference == render(kbd.font(.system(size: 36, weight: .heavy)), theme: nova),
                     "An ancestor font changed Nova Kbd typography")

        var palette = nova.light
        precondition(palette.muted == palette.secondary, "Neutral muted and secondary should match")
        palette.secondary = .blue
        precondition(palette.muted == .blue, "Existing secondary customization should remain the muted fallback")
        palette.muted = .red
        let customNova = Theme(preset: .nova, light: palette)
        let customLegacy = Theme(light: palette)
        palette.muted = .green
        let alternateNova = Theme(preset: .nova, light: palette)
        let alternateLegacy = Theme(light: palette)
        let skeleton = Skeleton(animates: false).frame(width: 112, height: 24)

        precondition(render(kbd, theme: customNova) != render(kbd, theme: alternateNova),
                     "Nova Kbd does not use the muted surface token")
        precondition(render(skeleton, theme: customNova) != render(skeleton, theme: alternateNova),
                     "Nova Skeleton does not use the muted surface token")
        precondition(render(kbd, theme: customLegacy) == render(kbd, theme: alternateLegacy),
                     "The muted surface changed legacy Kbd")
        precondition(render(skeleton, theme: customLegacy) == render(skeleton, theme: alternateLegacy),
                     "The muted surface changed legacy Skeleton")

        verifyNovaRadii()

        let spinner = Spinner(animates: false)
        let staticReference = render(spinner, theme: nova)
        precondition(staticReference != render(EmptyView(), theme: nova), "The static Spinner ring is missing")
        precondition(staticReference == render(spinner, theme: nova), "The static Spinner ring changed")
        verifyStaticSpinnerTint(spinner)
        verifyStaticSpinnerSize(spinner)
        print("PASS: Nova Kbd typography, muted surfaces and radii, and both static Spinner styles")
    }

    @MainActor
    private static func verifyStaticSpinnerTint(_ spinner: Spinner) {
        var palette = Theme().light
        palette.primary = .red
        palette.foreground = .blue
        let legacy = render(spinner, theme: Theme(light: palette))
        palette.foreground = .red
        precondition(legacy == render(spinner, theme: Theme(light: palette)),
                     "The static legacy Spinner picked up a change to foreground")
        let nova = render(spinner, theme: Theme(preset: .nova, light: palette))
        precondition(legacy != nova, "The static legacy Spinner drew the Nova ring")
        palette.primary = .green
        precondition(legacy != render(spinner, theme: Theme(light: palette)),
                     "The static legacy Spinner did not update its primary tint")
        precondition(nova == render(spinner, theme: Theme(preset: .nova, light: palette)),
                     "The static Nova Spinner picked up a change to primary")
    }

    @MainActor
    private static func verifyStaticSpinnerSize(_ spinner: Spinner) {
        for size in [ControlSize.mini, .small, .regular, .large] {
            let native = NSHostingView(rootView: ProgressView()
                .progressViewStyle(CircularProgressViewStyle())
                .controlSize(size))
            let stationary = NSHostingView(rootView: spinner
                .shadcnTheme(Theme())
                .controlSize(size))
            let expected = native.fittingSize
            let actual = stationary.fittingSize
            precondition(expected.width > 0 && expected.height > 0 &&
                         abs(actual.width - expected.width) <= 0.5 && abs(actual.height - expected.height) <= 0.5,
                         "Static Spinner should match native layout at \(size): expected \(expected), observed \(actual)")
        }
    }

    @MainActor
    private static func verifyNovaRadii() {
        let theme = Theme(preset: .nova, cornerRadius: 15)
        let kbdShape = RoundedRectangle(cornerRadius: 9)
            .fill(theme.light.muted)
            .frame(width: 20, height: 20)
        precondition(render(Kbd(""), theme: theme) == render(kbdShape, theme: theme),
                     "Nova Kbd does not use rounded-sm for a custom radius")

        let skeleton = Skeleton(animates: false).frame(width: 112, height: 40)
        let skeletonShape = Skeleton(cornerRadius: 12, animates: false).frame(width: 112, height: 40)
        precondition(render(skeleton, theme: theme) == render(skeletonShape, theme: theme),
                     "Nova Skeleton does not use rounded-md for a custom radius")
    }

    @MainActor
    private static func render<Content: View>(_ content: Content, theme: Theme) -> Data {
        let renderer = ImageRenderer(content: content
            .shadcnTheme(theme)
            .environment(\.colorScheme, .light)
            .frame(width: 160, height: 64)
            .background(theme.light.background))
        renderer.scale = 1
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            preconditionFailure("Could not render the SwiftUI status control")
        }
        return png
    }
}
