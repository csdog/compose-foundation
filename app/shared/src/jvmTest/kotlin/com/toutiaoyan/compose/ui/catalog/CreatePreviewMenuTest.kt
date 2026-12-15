package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.catalog.create.createPreviewMenuColors
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import kotlin.test.Test
import kotlin.test.assertEquals

class CreatePreviewMenuTest {
    @Test
    fun solidMenuUsesTheSelectedAccentAndItsForeground() {
        val configuration = CreateConfiguration()
        val colors = Accent.Blue.applyTo(BaseColor.Zinc.light, dark = false)
        val subtle = createPreviewMenuColors(colors, configuration)
        val bold = createPreviewMenuColors(colors, configuration.copy(menuAccent = "Bold"))

        assertEquals(colors.popover, subtle.surface)
        assertEquals(colors.popoverForeground, subtle.text)
        assertEquals(colors.border, subtle.divider)
        assertEquals(colors.accent, subtle.highlight)
        assertEquals(colors.accentForeground, subtle.highlightText)
        assertEquals(subtle.copy(highlight = colors.primary, highlightText = colors.primaryForeground), bold)
    }

    @Test
    fun translucentMenuUsesSurfaceAndForegroundAlphaWithSubtleText() {
        val configuration = CreateConfiguration(menuColor = "Inverted / Translucent", menuAccent = "Bold")
        val colors = Accent.Blue.applyTo(BaseColor.Zinc.dark, dark = true)
        val menu = createPreviewMenuColors(colors, configuration)

        assertEquals(colors.popover.copy(alpha = 0.7f), menu.surface)
        assertEquals(colors.popoverForeground, menu.text)
        assertEquals(colors.foreground.copy(alpha = 0.1f), menu.highlight)
        assertEquals(colors.accentForeground, menu.highlightText)
        assertEquals(colors.foreground.copy(alpha = 0.05f), menu.divider)
    }
}
