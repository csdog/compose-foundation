package com.toutiaoyan.compose.ui.catalog.create

import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset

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
            val radius = radiusDp?.let { ", cornerRadius: $it" }.orEmpty()
            source =
                """
                public extension Theme {
                    static var createPreset: Self {
                        Theme(preset: .${style.name.lowercase()}$radius)
                    }
                }
                """.trimIndent() + "\n"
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
