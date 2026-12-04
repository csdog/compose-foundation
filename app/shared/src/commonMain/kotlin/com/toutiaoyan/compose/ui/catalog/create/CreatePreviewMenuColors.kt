@file:OptIn(androidx.compose.foundation.style.ExperimentalFoundationStyleApi::class)

package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.foundation.style.Style
import androidx.compose.foundation.style.focused
import androidx.compose.foundation.style.hovered
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import com.toutiaoyan.compose.tailwind.core.LocalTwRadius
import com.toutiaoyan.compose.tailwind.core.LocalTwSpacing
import com.toutiaoyan.compose.tailwind.core.LocalUnitSpacing
import com.toutiaoyan.compose.ui.components.button.ButtonSize
import com.toutiaoyan.compose.ui.components.button.ButtonVariant
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenu
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenuContent
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenuItem
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenuLabel
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenuScope
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenuSeparator
import com.toutiaoyan.compose.ui.components.dropdownmenu.DropdownMenuTrigger
import com.toutiaoyan.compose.ui.components.text.Text
import com.toutiaoyan.compose.ui.components.text.TextVariant
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.theme.currentTheme
import com.toutiaoyan.compose.ui.tokens.Colors
import com.toutiaoyan.compose.ui.tokens.StylePreset

internal data class CreatePreviewMenuColors(
    val surface: Color,
    val text: Color,
    val highlight: Color,
    val highlightText: Color,
    val divider: Color,
)

internal fun createPreviewMenuColors(
    colors: Colors,
    configuration: CreateConfiguration,
): CreatePreviewMenuColors {
    val translucent = configuration.hasTranslucentMenu
    val accent = configuration.effectiveMenuAccent
    val bold = accent == "Bold" || accent == "Primary"
    return CreatePreviewMenuColors(
        // Match the upstream menu surface alpha; native Popup has no shared backdrop filter.
        surface = if (translucent) colors.popover.copy(alpha = 0.7f) else colors.popover,
        text = colors.popoverForeground,
        highlight =
            when {
                translucent -> colors.foreground.copy(alpha = 0.1f)
                bold -> colors.primary
                else -> colors.accent
            },
        highlightText = if (bold) colors.primaryForeground else colors.accentForeground,
        divider = if (translucent) colors.foreground.copy(alpha = 0.05f) else colors.border,
    )
}

@Composable
internal fun CreatePreviewMenu() {
    val configuration = LocalCreatePreviewConfiguration.current
    var view by remember { mutableStateOf("List") }
    DropdownMenu {
        DropdownMenuTrigger(
            text = "View: $view",
            variant = ButtonVariant.Outline,
            size = ButtonSize.Sm,
        )
        val preview = currentTheme
        val previewRadius = LocalTwRadius.current
        val previewSpacing = LocalTwSpacing.current
        Theme(
            preset = preview.activePreset,
            baseColor = preview.activeBaseColor,
            accent = preview.activeAccent,
            // Create applies a scoped dark class for either inverted menu surface.
            isDark = preview.isDark || configuration.menuColor.startsWith("Inverted"),
            baseRadius = preview.baseRadius,
            ring = preview.ring,
            unitSpacing = LocalUnitSpacing.current,
            fontFamily = preview.fontFamily,
            minTouchTarget = preview.minTouchTarget,
        ) {
            CompositionLocalProvider(LocalTwRadius provides previewRadius, LocalTwSpacing provides previewSpacing) {
                CreatePreviewMenuContent(configuration, view, onViewChange = { view = it })
            }
        }
    }
}

@Composable
private fun DropdownMenuScope.CreatePreviewMenuContent(
    configuration: CreateConfiguration,
    view: String,
    onViewChange: (String) -> Unit,
) {
    val theme = currentTheme
    val colors = createPreviewMenuColors(theme.colors, configuration)
    val textVariant = if (theme.activePreset == StylePreset.Nova) TextVariant.BodyMedium else TextVariant.BodySmall
    val panelStyle = Style { background(colors.surface) }
    val rowStyle =
        Style {
            background(Color.Transparent)
            contentColor(colors.text)
            hovered {
                background(colors.highlight)
                contentColor(colors.highlightText)
            }
            focused {
                background(colors.highlight)
                contentColor(colors.highlightText)
            }
        }
    val content: @Composable DropdownMenuScope.() -> Unit = {
        DropdownMenuLabel("Layout")
        for (option in listOf("List", "Grid", "Compact")) {
            DropdownMenuItem(option, onClick = { onViewChange(option) }, style = rowStyle) {
                Text(variant = textVariant) { option }
            }
        }
        DropdownMenuSeparator(style = Style { background(colors.divider) })
        DropdownMenuItem("Reset view", onClick = { onViewChange("List") }, enabled = view != "List", style = rowStyle) {
            Text(variant = textVariant) { "Reset view" }
        }
    }
    if (configuration.hasTranslucentMenu) {
        DropdownMenuContent(
            style = panelStyle,
            enter = EnterTransition.None,
            exit = ExitTransition.None,
            content = content,
        )
    } else {
        DropdownMenuContent(style = panelStyle, content = content)
    }
}
