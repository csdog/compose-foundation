package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.catalog.create.CreateWebTheme
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.StylePreset
import compose_foundation.app.shared.generated.resources.Res
import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertContains
import kotlin.test.assertFalse

class CreateWebThemeTest {
    private val theme =
        runBlocking {
            CreateWebTheme.parse(Res.readBytes("files/themes/shadcn-create-css.tsv").decodeToString())
        }

    @Test
    fun mergesBaseThemeAndChartByScheme() {
        val config = CreateConfiguration(accent = Accent.Blue, chartColor = Accent.Amber.label, menuAccent = "Bold")
        val css = theme.css(config)
        val light = css.substringBefore(".dark")
        val dark = css.substringAfter(".dark")
        assertContains(light, "--background: oklch(1 0 0);")
        assertContains(dark, "--background: oklch(0.145 0 0);")
        assertContains(light, "--accent: ${light.value("primary")};")
        assertContains(dark, "--accent-foreground: ${dark.value("primary-foreground")};")
        val amberCss = theme.css(config.copy(accent = Accent.Amber))
        assertContains(light, "--chart-3: ${amberCss.substringBefore(".dark").value("chart-3")};")
        assertContains(dark, "--chart-3: ${amberCss.substringAfter(".dark").value("chart-3")};")
        assertFalse(light.value("chart-3") == theme.css(config.copy(chartColor = Accent.Blue.label)).value("chart-3"))
    }

    @Test
    fun exportsRadiusAndRespectsMenuRestrictions() {
        val config = CreateConfiguration(radius = "Small", menuColor = "Default / Translucent", menuAccent = "Bold")
        val css = theme.css(config)
        assertContains(css.substringBefore(".dark"), "--radius: 0.45rem;")
        assertFalse("--radius:" in css.substringAfter(".dark"))
        assertFalse(css.value("accent") == css.value("primary"))
        assertContains(theme.css(config.copy(style = StylePreset.Lyra)), "--radius: 0;")
        assertContains(theme.css(config.copy(radius = "Default")), "--radius: 0.625rem;")
        val legacy = theme.css(config.copy(radius = "Large", menuColor = "Default / Solid", menuAccent = "Primary"))
        assertContains(legacy, "--radius: 0.875rem;")
        assertContains(legacy, "--accent: ${legacy.value("primary")};")
    }

    private fun String.value(key: String): String = substringAfter("--$key: ").substringBefore(';')
}
