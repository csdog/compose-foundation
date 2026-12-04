package com.toutiaoyan.compose.ui.catalog

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.unit.dp
import com.toutiaoyan.compose.tailwind.core.Oklch
import com.toutiaoyan.compose.tailwind.core.TwColors
import com.toutiaoyan.compose.tailwind.core.toColor
import com.toutiaoyan.compose.ui.catalog.create.CreateContributionHistoryCard
import com.toutiaoyan.compose.ui.catalog.create.CreateAnalyticsCard
import com.toutiaoyan.compose.ui.catalog.create.CreateDividendIncomeCard
import com.toutiaoyan.compose.ui.catalog.create.LocalPreviewChartColors
import com.toutiaoyan.compose.ui.catalog.create.resolveChartColors
import com.toutiaoyan.compose.ui.catalog.create.chartColorSwatch
import com.toutiaoyan.compose.ui.components.overlay.OverlayHost
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import org.junit.Rule
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CreateChartColorTest {
    @get:Rule val rule = createComposeRule()

    @Test fun headingPickerGroupsFontsAndKeepsAnExplicitInheritanceChoice() {
        rule.setContent {
            Theme(preset = StylePreset.Nova, minTouchTarget = null) {
                OverlayHost {
                    Box(Modifier.size(1000.dp, 760.dp)) {
                        CreatePage(StylePreset.Nova, {}, BaseColor.Neutral, {}, Accent.Base, {})
                    }
                }
            }
        }
        rule.onNodeWithText("Get Started").performClick()
        val trigger = rule.onNode(hasText("Heading") and hasClickAction())
        val fontOption = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton)
        trigger.assert(hasText("Inter")).performClick()
        trigger.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Expanded"))
        rule.onNode(hasText("Inter (Body font)") and fontOption).assertIsSelected()
        for (group in listOf("Sans", "Mono", "Serif", "System fonts")) {
            rule.onNode(hasText(group) and SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading)).assertExists()
        }
        rule.onNode(hasText("Inter (Body font)") and fontOption).performKeyInput { pressKey(Key.MoveEnd) }
        rule.onNode(hasText("Serif") and fontOption).assertIsFocused().performKeyInput { pressKey(Key.MoveHome) }
        rule.onNode(hasText("Inter (Body font)") and fontOption).assertIsFocused()
        rule.onNode(hasText("Geist") and fontOption).performClick()
        trigger.assert(
            hasText("Geist"),
        ).assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Expanded"))
        rule.onNode(hasText("Geist") and fontOption).assertIsSelected()
        rule.onNode(hasText("Inter (Body font)") and fontOption).performClick()
        trigger.assert(hasText("Inter"))
    }

    @Test
    fun menuPickerIndependentlySelectsColorAndAppearance() {
        var dark by mutableStateOf(false)
        rule.setContent {
            Theme(preset = StylePreset.Nova, isDark = dark, minTouchTarget = null) {
                OverlayHost {
                    Box(Modifier.size(1000.dp, 760.dp)) {
                        CreatePage(StylePreset.Nova, {}, BaseColor.Neutral, {}, Accent.Base, {})
                    }
                }
            }
        }
        rule.onNodeWithText("Get Started").performClick()
        val menu = rule.onNode(hasText("Menu") and hasText("Default / Solid"))
        val radio = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton)
        val default = rule.onNode(hasText("Default") and radio)
        val solid = rule.onNode(hasText("Solid") and radio)
        val inverted = rule.onNode(hasText("Inverted") and radio)
        val translucent = rule.onNode(hasText("Translucent") and radio)
        menu.performClick()
        val heading = SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading)
        rule.onNode(hasText("Color") and heading).assertExists()
        rule.onNode(hasText("Appearance") and heading).assertExists()
        default.assertIsSelected()
        solid.assertIsSelected()
        translucent.performClick()
        translucent.assertIsSelected()
        default.assertIsSelected()
        inverted.performClick()
        inverted.assertIsSelected()
        translucent.assertIsSelected()
        inverted.performKeyInput { pressKey(Key.Escape) }

        rule.runOnIdle { dark = true }
        val invertedMenu = rule.onNode(hasText("Menu") and hasText("Inverted / Translucent"))
        invertedMenu.performClick()
        inverted.assertIsSelected().assertIsNotEnabled()
        translucent.assertIsSelected().performKeyInput { pressKey(Key.Escape) }
        val accent = rule.onNode(hasText("Menu Accent") and hasText("Subtle"))
        accent.performScrollTo().performClick()
        accent.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Expanded"))
        rule.onNodeWithText("Bold").assertIsNotEnabled()
    }

    @Test fun allChartChoicesMatchIndependentOfficialRoles() {
        val rows =
            checkNotNull(javaClass.getResourceAsStream("/themes/create-chart-colors.tsv"))
                .bufferedReader().use { it.readLines().drop(2) }
        assertEquals(264, rows.size)
        for (line in rows) {
            val (name, mode, index, css) = line.split('\t')
            val (l, c, h) = Regex("""oklch\(([\d.]+) ([\d.]+) ([\d.]+)\)""").matchEntire(css)!!.destructured
            val expected = Oklch(l.toFloat(), c.toFloat(), h.toFloat()).toColor()
            assertEquals(
                expected,
                if (mode == "swatch") {
                    chartColorSwatch(
                        name,
                    )
                } else {
                    resolveChartColors(name, mode == "dark")[index.toInt()]
                },
                "$name/$mode/$index",
            )
        }
    }

    @Test
    fun chartHighlightPreviewsAndRevertsWithoutCommittingThePalette() {
        rule.setContent {
            Theme(preset = StylePreset.Nova, minTouchTarget = null) {
                OverlayHost {
                    Box(Modifier.size(1000.dp, 760.dp)) {
                        CreatePage(StylePreset.Nova, {}, BaseColor.Neutral, {}, Accent.Base, {})
                    }
                }
            }
        }
        rule.onNodeWithText("Get Started").performClick()
        val chartPicker = rule.onNodeWithText("Chart Color")
        val amber = pickerOption("Amber")
        chartPicker.performClick()
        amber.requestFocus()
        rule.mainClock.advanceTimeBy(150)
        assertBar(TwColors.amber500)
        chartPicker.assert(hasText("Neutral"))
        amber.performKeyInput { pressKey(Key.Escape) }
        assertBar(TwColors.neutral500)
    }

    @Test fun chartSelectionIsIndependentAndSurvivesResponsiveBranchAndModeChanges() {
        var width by mutableStateOf(1000.dp)
        var dark by mutableStateOf(false)
        var base by mutableStateOf(BaseColor.Neutral)
        var accent by mutableStateOf(Accent.Blue)
        rule.setContent {
            Theme(preset = StylePreset.Nova, baseColor = base, accent = accent, isDark = dark, minTouchTarget = null) {
                OverlayHost {
                    Box(Modifier.size(width, 760.dp)) {
                        CreatePage(StylePreset.Nova, {}, base, { base = it }, accent, { accent = it })
                    }
                }
            }
        }
        rule.onNodeWithText("Get Started").performClick()
        assertBar(TwColors.neutral500)
        val chartPicker = rule.onNodeWithText("Chart Color")
        chartPicker.performClick()
        selectAndCloseDesktopPicker("Amber")
        assertBar(TwColors.amber500)
        rule.runOnIdle { accent = Accent.Lime }
        assertBar(TwColors.amber500)
        rule.runOnIdle { width = 390.dp }
        assertBar(TwColors.amber500)
        rule.onNode(hasText("Actions") and hasClickAction()).performClick()
        rule
            .onNode(isFocused() and hasSetTextAction())
            .performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.Z) } }
        rule.onNodeWithText("Undo").assertIsEnabled().performClick()
        assertBar(TwColors.neutral500)
        rule.onNode(hasText("Actions") and hasClickAction()).performClick()
        rule.onNodeWithText("Redo").assertIsEnabled().performClick()
        assertBar(TwColors.amber500)
        rule.runOnIdle { dark = true }
        assertBar(TwColors.amber500)
        rule.runOnIdle { width = 1000.dp }
        rule.onNodeWithText("Base Color").performClick()
        selectAndCloseDesktopPicker("Mauve")
        assertBar(TwColors.amber500)
        chartPicker.performClick()
        rule.onAllNodesWithText("Neutral").assertCountEquals(0)
        selectAndCloseDesktopPicker("Mauve")
        assertBar(TwColors.mauve500)
        rule.onNodeWithText("Base Color").performClick()
        selectAndCloseDesktopPicker("Olive")
        assertBar(TwColors.olive500)
        cancelAndConfirmReset()
        rule.runOnIdle {
            assertEquals(BaseColor.Neutral, base)
            assertEquals(Accent.Base, accent)
        }
        rule
            .onNode(hasText("Menu") and !hasText("Default / Solid"))
            .requestFocus()
            .performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.Z) } }
        assertBar(TwColors.olive500)
    }

    private fun pickerOption(label: String): SemanticsNodeInteraction =
        rule.onNode(hasText(label) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton))

    private fun selectAndCloseDesktopPicker(label: String) {
        pickerOption(label).performClick().assertIsSelected().performKeyInput { pressKey(Key.Escape) }
    }

    private fun cancelAndConfirmReset() {
        rule.onNode(hasText("Menu") and !hasText("Default / Solid")).performClick()
        rule.onNode(hasText("Reset") and hasText("⇧R")).performClick()
        rule.onNodeWithText("Reset to defaults?").assertIsDisplayed()
        rule.onNode(hasText("Cancel") and isFocused()).performClick()
        assertBar(TwColors.olive500)
        rule.onNode(hasText("Menu") and !hasText("Default / Solid")).performClick()
        rule.onNode(hasText("Reset") and hasText("⇧R")).performClick()
        rule.onNode(hasText("Reset") and hasAnySibling(hasText("Cancel") and isFocused())).performClick()
        assertBar(TwColors.neutral500)
    }

    @Test fun contributionChartUsesSixOfficialValuesAndProportionalGeometry() {
        rule.setContent {
            Theme(preset = StylePreset.Nova, minTouchTarget = null) {
                CompositionLocalProvider(LocalPreviewChartColors provides resolveChartColors("Blue", false)) {
                    CreateContributionHistoryCard(Modifier.width(320.dp))
                }
            }
        }
        val values = listOf("Dec" to 800f, "Jan" to 1100f, "Feb" to 900f, "Mar" to 1300f, "Apr" to 750f, "May" to 1400f)
        val bounds =
            values.map { (label, amount) ->
                rule.onNodeWithText(label).assertIsDisplayed()
                rule.onNodeWithContentDescription("$label: $amount").fetchSemanticsNode().boundsInRoot
            }
        val maximum = bounds.last().height
        assertEquals(162f, maximum, 1f, "200 chart - 8 top margin - 30 XAxis")
        values.forEachIndexed { i, (_, amount) ->
            assertEquals(amount / 1400f, bounds[i].height / maximum, .012f)
            assertEquals(bounds.last().bottom, bounds[i].bottom, 1f)
            assertTrue(bounds[i].width <= 40.1f)
        }
        assertBar(TwColors.blue500)
    }

    @Test fun analyticsAndDividendMiniChartsAlsoUseTheirSelectedChartRoles() {
        var analytics by mutableStateOf(true)
        var selection by mutableStateOf("Blue")
        rule.setContent {
            Theme(preset = StylePreset.Nova, accent = Accent.Lime, minTouchTarget = null) {
                CompositionLocalProvider(LocalPreviewChartColors provides resolveChartColors(selection, false)) {
                    if (analytics) {
                        CreateAnalyticsCard(Modifier.width(320.dp).testTag("chart card"))
                    } else {
                        CreateDividendIncomeCard(Modifier.width(320.dp).testTag("chart card"))
                    }
                }
            }
        }
        for (isAnalytics in listOf(true, false)) for (name in listOf("Blue", "Amber")) {
            rule.runOnIdle {
                analytics = isAnalytics
                selection = name
            }
            val expected =
                if (isAnalytics) {
                    if (name == "Blue") TwColors.blue300 else TwColors.amber300
                } else {
                    if (name == "Blue") TwColors.blue500 else TwColors.amber500
                }
            val pixels = rule.onNodeWithTag("chart card").captureToImage().toPixelMap()
            var matching = 0
            for (x in 0 until pixels.width) for (y in 0 until pixels.height) {
                val actual = pixels[x, y]
                if (abs(expected.red - actual.red) < .012f &&
                    abs(expected.green - actual.green) < .012f &&
                    abs(expected.blue - actual.blue) < .012f
                ) {
                    matching++
                }
            }
            assertTrue(
                matching > 8,
                "Selected $name chart color must reach the actual " +
                    "${if (isAnalytics) "analytics" else "mini bar"} drawing",
            )
        }
    }

    private fun barFill(): Color {
        val pixels = rule.onNodeWithContentDescription("Dec: 800.0").captureToImage().toPixelMap()
        return pixels[pixels.width / 2, pixels.height / 2]
    }

    private fun matchesBar(
        expected: Color,
        actual: Color,
    ): Boolean =
        abs(expected.red - actual.red) < .012f &&
            abs(expected.green - actual.green) < .012f &&
            abs(expected.blue - actual.blue) < .012f

    private fun assertBar(expected: Color) {
        val actual = barFill()
        assertTrue(matchesBar(expected, actual), "Expected chart fill $expected, actual $actual")
    }
}
