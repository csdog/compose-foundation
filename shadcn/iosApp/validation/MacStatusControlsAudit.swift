import AppKit
import SwiftUI

@available(macOS 13, *)
@main
struct MacStatusControlsAudit {
    @MainActor
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let nova = FoundationTheme(preset: .nova)
        let kbd = FoundationKbd("Command")
        let reference = render(kbd, theme: nova)
        precondition(reference != render(FoundationKbd("Ctrl"), theme: nova), "The Kbd label is missing")
        precondition(reference == render(kbd.font(.system(size: 36, weight: .heavy)), theme: nova),
                     "An ancestor font changed Nova Kbd typography")

        var palette = nova.light
        precondition(palette.muted == palette.secondary, "Neutral muted and secondary should match")
        palette.secondary = .blue
        precondition(palette.muted == .blue, "Existing secondary customization should remain the muted fallback")
        palette.muted = .red
        let customNova = FoundationTheme(preset: .nova, light: palette)
        let customLegacy = FoundationTheme(light: palette)
        palette.muted = .green
        let alternateNova = FoundationTheme(preset: .nova, light: palette)
        let alternateLegacy = FoundationTheme(light: palette)
        let skeleton = FoundationSkeleton(animates: false).frame(width: 112, height: 24)

        precondition(render(kbd, theme: customNova) != render(kbd, theme: alternateNova),
                     "Nova Kbd does not use the muted surface token")
        precondition(render(skeleton, theme: customNova) != render(skeleton, theme: alternateNova),
                     "Nova Skeleton does not use the muted surface token")
        precondition(render(kbd, theme: customLegacy) == render(kbd, theme: alternateLegacy),
                     "The muted surface changed legacy Kbd")
        precondition(render(skeleton, theme: customLegacy) == render(skeleton, theme: alternateLegacy),
                     "The muted surface changed legacy Skeleton")

        verifyNovaRadii()

        let spinner = FoundationSpinner(animates: false)
        let staticReference = render(spinner, theme: nova)
        precondition(staticReference != render(EmptyView(), theme: nova), "The static Spinner ring is missing")
        precondition(staticReference == render(spinner, theme: nova), "The static Spinner ring changed")
        verifyStaticSpinnerTint(spinner)
        print("PASS: Nova Kbd typography, muted surfaces and radii, and both static Spinner styles")
    }

    @MainActor
    private static func verifyStaticSpinnerTint(_ spinner: FoundationSpinner) {
        var palette = FoundationTheme().light
        palette.primary = .red
        palette.foreground = .blue
        let legacy = render(spinner, theme: FoundationTheme(light: palette))
        palette.foreground = .red
        precondition(legacy == render(spinner, theme: FoundationTheme(light: palette)),
                     "The static legacy Spinner picked up a change to foreground")
        let nova = render(spinner, theme: FoundationTheme(preset: .nova, light: palette))
        precondition(legacy != nova, "The static legacy Spinner drew the Nova ring")
        palette.primary = .green
        precondition(legacy != render(spinner, theme: FoundationTheme(light: palette)),
                     "The static legacy Spinner did not update its primary tint")
        precondition(nova == render(spinner, theme: FoundationTheme(preset: .nova, light: palette)),
                     "The static Nova Spinner picked up a change to primary")
    }

    @MainActor
    private static func verifyNovaRadii() {
        let theme = FoundationTheme(preset: .nova, cornerRadius: 15)
        let kbdShape = RoundedRectangle(cornerRadius: 9)
            .fill(theme.light.muted)
            .frame(width: 20, height: 20)
        precondition(render(FoundationKbd(""), theme: theme) == render(kbdShape, theme: theme),
                     "Nova Kbd does not use rounded-sm for a custom radius")

        let skeleton = FoundationSkeleton(animates: false).frame(width: 112, height: 40)
        let skeletonShape = FoundationSkeleton(cornerRadius: 12, animates: false).frame(width: 112, height: 40)
        precondition(render(skeleton, theme: theme) == render(skeletonShape, theme: theme),
                     "Nova Skeleton does not use rounded-md for a custom radius")
    }

    @MainActor
    private static func render<Content: View>(_ content: Content, theme: FoundationTheme) -> Data {
        let renderer = ImageRenderer(content: content
            .foundationTheme(theme)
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
