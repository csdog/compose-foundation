package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CreateConfigurationTest {
    private val customized =
        CreateConfiguration(
            style = StylePreset.Mira,
            baseColor = BaseColor.Zinc,
            accent = Accent.Blue,
            chartColor = Accent.Amber.label,
            headingFont = "Serif",
            bodyFont = "Geist Mono",
            iconLibrary = "Tabler",
            radius = "None",
            menuColor = "Inverted / Translucent",
            menuAccent = "Bold",
            componentBase = "React Aria",
        )

    @Test
    fun presetRestoresEveryChoice() {
        val code = customized.toPresetCode()
        assertEquals(customized, CreateConfiguration.fromPresetCode(code))
        assertEquals(customized, CreateConfiguration.fromPresetCode("  --preset $code  "))
    }

    @Test
    fun invalidOrIncompletePresetIsRejected() {
        assertNull(CreateConfiguration.fromPresetCode(""))
        assertNull(CreateConfiguration.fromPresetCode("b2D0wqNxT"))
        assertNull(CreateConfiguration.fromPresetCode(customized.toPresetCode().replace("Serif", "unsupported")))
        assertNull(CreateConfiguration.fromPresetCode(customized.toPresetCode().substringBeforeLast('~')))
        assertNull(CreateConfiguration.fromPresetCode(customized.toPresetCode() + "~style=Nova"))
        assertNull(CreateConfiguration.fromPresetCode(" ".repeat(4096) + customized.toPresetCode()))
    }

    @Test
    fun onlyBaseChartPaletteChangesWhenBaseChanges() {
        assertEquals(Accent.Amber.label, customized.changeBase(BaseColor.Neutral).chartColor)
        assertEquals(
            BaseColor.Neutral.label,
            customized.copy(chartColor = BaseColor.Zinc.label).changeBase(BaseColor.Neutral).chartColor,
        )
    }

    @Test
    fun inheritedHeadingTracksBodyAndExplicitLegacyHeadingRemainsFixed() {
        val inherited = CreateConfiguration(bodyFont = "Geist")
        assertEquals("Inherit", inherited.headingFont)
        assertEquals("Geist", inherited.resolvedHeadingFont)
        val decoded = requireNotNull(CreateConfiguration.fromPresetCode(inherited.toPresetCode()))
        assertEquals("Geist Mono", decoded.copy(bodyFont = "Geist Mono").resolvedHeadingFont)

        val legacyCode = inherited.toPresetCode().replace("headingFont=Inherit", "headingFont=Inter")
        val legacy = requireNotNull(CreateConfiguration.fromPresetCode(legacyCode))
        assertEquals("Inter", legacy.copy(bodyFont = "Geist Mono").resolvedHeadingFont)
    }

    @Test
    fun fixedRadiusStylesKeepTheStoredChoiceForOtherStyles() {
        val nova = CreateConfiguration(style = StylePreset.Nova, radius = "Large")
        assertTrue(nova.canChooseRadius("Large"))
        for (style in listOf(StylePreset.Lyra, StylePreset.Sera)) {
            val fixed = nova.copy(style = style)
            assertEquals("None", fixed.effectiveRadius)
            assertEquals(0f, fixed.radiusDp)
            assertFalse(fixed.canChooseRadius("Small"))
            val restored = requireNotNull(CreateConfiguration.fromPresetCode(fixed.toPresetCode()))
            assertEquals("Large", restored.copy(style = StylePreset.Nova).effectiveRadius)
        }

        val rhea = nova.copy(style = StylePreset.Rhea)
        assertFalse(rhea.canChooseRadius("Large"))
        assertTrue(rhea.canChooseRadius("Medium"))
    }

    @Test
    fun translucentMenuUsesSubtleAndRestoresStoredAccentForSolidSurface() {
        assertEquals("Subtle", customized.effectiveMenuAccent)
        assertFalse(customized.canChooseMenuAccent("Bold"))
        assertTrue(customized.canChooseMenuAccent("Subtle"))

        val solid = customized.copy(menuColor = "Inverted / Solid")
        assertEquals("Bold", solid.effectiveMenuAccent)
        assertTrue(solid.canChooseMenuAccent("Bold"))
    }
}
