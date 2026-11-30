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
        let skeleton = FoundationSkeleton().frame(width: 112, height: 24)

        precondition(render(kbd, theme: customNova) != render(kbd, theme: alternateNova),
                     "Nova Kbd does not use the muted surface token")
        precondition(render(skeleton, theme: customNova) != render(skeleton, theme: alternateNova),
                     "Nova Skeleton does not use the muted surface token")
        precondition(render(kbd, theme: customLegacy) == render(kbd, theme: alternateLegacy),
                     "The muted surface changed legacy Kbd")
        precondition(render(skeleton, theme: customLegacy) == render(skeleton, theme: alternateLegacy),
                     "The muted surface changed legacy Skeleton")

        let spinner = FoundationSpinner(animates: false)
        let staticReference = render(spinner, theme: nova)
        precondition(staticReference != render(EmptyView(), theme: nova), "The static Spinner ring is missing")
        precondition(staticReference == render(spinner, theme: nova), "The static Spinner ring changed")
        print("PASS: Nova Kbd typography, muted surfaces, and static Spinner")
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
