package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.Colors
import com.toutiaoyan.compose.ui.tokens.StylePreset

private const val ARGB_ALPHA_SHIFT = 24
private const val ARGB_RED_SHIFT = 16
private const val ARGB_GREEN_SHIFT = 8
private const val ARGB_CHANNEL_MASK = 0xff

internal enum class RegistryProfileTarget {
    ComposeMultiplatform,
    JetpackCompose,
    SwiftUI,
}

/**
 * Builds a local registry item to install alongside the target's theme or a component.
 * A null radius uses the platform's preset defaults.
 */
internal fun createRegistryProfile(
    target: RegistryProfileTarget,
    style: StylePreset,
    baseColor: BaseColor,
    accent: Accent,
    radiusDp: Float? = null,
): String {
    require(radiusDp == null || (radiusDp.isFinite() && radiusDp >= 0f))

    val fileName: String
    val destination: String
    val source: String
    when (target) {
        RegistryProfileTarget.ComposeMultiplatform, RegistryProfileTarget.JetpackCompose -> {
            fileName = "ComposeFoundationPreset.kt"
            val sourceSet = if (target == RegistryProfileTarget.ComposeMultiplatform) "commonMain" else "main"
            destination = "src/$sourceSet/kotlin/com/toutiaoyan/compose/ui/preset/$fileName"
            source = createComposePreset(style, baseColor, accent, radiusDp)
        }
        RegistryProfileTarget.SwiftUI -> {
            fileName = "ComposeFoundationPreset.swift"
            destination = "Sources/ComposeFoundationSwiftUI/$fileName"
            source = createSwiftPreset(style, baseColor, accent, radiusDp)
        }
    }

    // Source consists of fixed templates, enum names and validated numeric literals.
    val content = source.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n")
    return """
        {
          "${'$'}schema": "https://ui.shadcn.com/schema/registry-item.json",
          "name": "compose-foundation-preset",
          "type": "registry:item",
          "title": "Compose Foundation Preset",
          "files": [
            {
              "path": "$fileName",
              "type": "registry:file",
              "target": "~/$destination",
              "content": "$content"
            }
          ]
        }
        """.trimIndent() + "\n"
}

private fun createSwiftPreset(
    style: StylePreset,
    baseColor: BaseColor,
    accent: Accent,
    radiusDp: Float?,
): String {
    val palettes =
        listOf(
            "light" to swiftPaletteOverrides(baseColor.light, accent, dark = false),
            "dark" to swiftPaletteOverrides(baseColor.dark, accent, dark = true),
        ).filter { (_, colors) -> colors.isNotEmpty() }
    val radius = radiusDp?.let { ", cornerRadius: $it" }.orEmpty()
    val paletteArguments = palettes.joinToString("") { (name, _) -> ", $name: $name" }
    val initializer = "Theme(preset: .${style.name.lowercase()}$paletteArguments$radius)"
    return buildString {
        if (palettes.isNotEmpty()) {
            appendLine("import SwiftUI")
            appendLine()
        }
        appendLine("public extension Theme {")
        appendLine("    static var createPreset: Self {")
        for ((name, colors) in palettes) {
            appendLine("        var $name = Palette.neutral${name.replaceFirstChar(Char::uppercase)}")
            for ((role, color) in colors) {
                appendLine("        $name.$role = ${color.swiftColorLiteral()}")
            }
        }
        val expression = if (palettes.isEmpty()) initializer else "return $initializer"
        appendLine("        $expression")
        appendLine("    }")
        appendLine("}")
    }
}

private fun swiftPaletteOverrides(
    base: Colors,
    accent: Accent,
    dark: Boolean,
): Map<String, Color> {
    val neutral = if (dark) BaseColor.Neutral.dark else BaseColor.Neutral.light
    val resolved = accent.applyTo(base, dark)
    val defaults = neutral.swiftPaletteRoles()
    // Shared neutral defaults, including translucent dark borders/input, remain native.
    return resolved.swiftPaletteRoles().filter { (role, color) ->
        val needsMutedOverride =
            role == "muted" && resolved.secondary != neutral.secondary && color != resolved.secondary
        color != defaults.getValue(role) || needsMutedOverride
    }
}

private fun Colors.swiftPaletteRoles(): Map<String, Color> =
    mapOf(
        "background" to background,
        "foreground" to foreground,
        "primary" to primary,
        "primaryForeground" to primaryForeground,
        "secondary" to secondary,
        "secondaryForeground" to secondaryForeground,
        "muted" to muted,
        "mutedForeground" to mutedForeground,
        "card" to card,
        "border" to border,
        "input" to input,
        "ring" to ring,
        "destructive" to destructive,
    )

private fun Color.swiftColorLiteral(): String {
    val argb = toArgb()
    val red = (argb ushr ARGB_RED_SHIFT) and ARGB_CHANNEL_MASK
    val green = (argb ushr ARGB_GREEN_SHIFT) and ARGB_CHANNEL_MASK
    val blue = argb and ARGB_CHANNEL_MASK
    val opacity = argb ushr ARGB_ALPHA_SHIFT
    return "Color(.sRGB, red: $red.0 / 255, green: $green.0 / 255, blue: $blue.0 / 255, opacity: $opacity.0 / 255)"
}

private fun createComposePreset(
    style: StylePreset,
    baseColor: BaseColor,
    accent: Accent,
    radiusDp: Float?,
): String =
    buildString {
        appendLine("package com.toutiaoyan.compose.ui.preset")
        appendLine()
        appendLine("import androidx.compose.runtime.Composable")
        if (radiusDp != null) {
            appendLine("import androidx.compose.runtime.CompositionLocalProvider")
            appendLine("import androidx.compose.ui.unit.dp")
            appendLine("import com.toutiaoyan.compose.tailwind.core.LocalTwRadius")
            appendLine("import com.toutiaoyan.compose.tailwind.core.TwRadiusScale")
        }
        appendLine("import com.toutiaoyan.compose.ui.theme.Theme")
        appendLine("import com.toutiaoyan.compose.ui.tokens.Accent")
        appendLine("import com.toutiaoyan.compose.ui.tokens.BaseColor")
        if (radiusDp != null) appendLine("import com.toutiaoyan.compose.ui.tokens.Radius")
        appendLine("import com.toutiaoyan.compose.ui.tokens.StylePreset")
        appendLine()
        appendLine("@Composable")
        appendLine("fun ComposeFoundationPreset(content: @Composable () -> Unit) {")
        appendLine("    Theme(")
        appendLine("        preset = StylePreset.${style.name},")
        appendLine("        baseColor = BaseColor.${baseColor.name},")
        appendLine("        accent = Accent.${accent.name},")
        if (radiusDp != null) {
            appendLine("        baseRadius = Radius($radiusDp.dp),")
            appendLine("    ) {")
            // Match CreatePreviewTheme even for styles with their own radius scale.
            appendLine("        CompositionLocalProvider(")
            appendLine("            LocalTwRadius provides TwRadiusScale.fromBaseRadius($radiusDp.dp),")
            appendLine("            content = content,")
            appendLine("        )")
            appendLine("    }")
        } else {
            appendLine("        content = content,")
            appendLine("    )")
        }
        appendLine("}")
    }
