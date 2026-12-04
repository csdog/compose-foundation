package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.catalog.create.CreatePackageManager
import com.toutiaoyan.compose.ui.catalog.create.CreateShadcnPreset
import com.toutiaoyan.compose.ui.catalog.create.CreateWebProject
import com.toutiaoyan.compose.ui.catalog.create.CreateWebTemplate
import com.toutiaoyan.compose.ui.catalog.docs.sourceInstallations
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
        assertNull(CreateConfiguration.fromPresetCode("b2D0wqNx!"))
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
        assertEquals("Default", rhea.effectiveRadius)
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

    @Test
    fun officialPresetRoundTripsDesignWithoutChangingTheCurrentBase() {
        val code = "b2D0wqNxT"
        val design = requireNotNull(CreateConfiguration.fromPresetCode("--preset $code", currentBase = "UI SDK"))
        assertEquals(StylePreset.Luma, design.style)
        assertEquals(Accent.Blue, design.accent)
        assertEquals("Emerald", design.chartColor)
        assertEquals("Geist", design.bodyFont)
        assertEquals("Inherit", design.headingFont)
        assertEquals("UI SDK", design.componentBase)
        assertEquals(code, design.toOfficialPresetCode())
        assertEquals(design, CreateConfiguration.fromPresetCode("--PRESET\t$code", currentBase = "UI SDK"))
        assertNull(design.copy(bodyFont = "System").toOfficialPresetCode())
    }

    @Test
    fun webExportKeepsProjectFlagsSeparateFromTheDesignCode() {
        val design = requireNotNull(CreateConfiguration.fromPresetCode("b2D0wqNxT", currentBase = "UI SDK"))
        val project =
            CreateWebProject(
                CreateWebTemplate.Vite,
                CreatePackageManager.Pnpm,
                monorepo = true,
                rtl = true,
                pointer = true,
            )
        val command = "pnpm dlx shadcn@4.24.1 init --preset b2D0wqNxT --base ui-sdk --template "
        assertEquals(command + "vite --monorepo --rtl --pointer", project.command(design))
        assertEquals(
            command + "laravel --rtl --pointer",
            project.copy(template = CreateWebTemplate.Laravel).command(design),
        )
        assertFalse(project.changeTemplate(CreateWebTemplate.Laravel).changeTemplate(CreateWebTemplate.Vite).monorepo)
    }

    @Test
    fun webExportEncodesTheRadiusRenderedInThePreview() {
        val legacy = CreateConfiguration(style = StylePreset.Lyra, radius = "Full")
        val command = requireNotNull(CreateWebProject().command(legacy))
        val code = command.substringAfter("--preset ").substringBefore(' ')
        assertEquals("none", CreateShadcnPreset.decode(code)?.radius)
        assertEquals("Full", CreateConfiguration.fromPresetCode(legacy.toPresetCode())?.radius)
    }

    @Test
    fun nativeRegistryExportKeepsExistingInstallCommands() {
        assertTrue(sourceInstallations("theme").all { "npx shadcn@latest add" in it.code })
        val profiles = sourceInstallations("theme", includeCreateProfile = true)
        assertTrue(profiles.all { "npx shadcn@4.24.1 add" in it.code })
        assertTrue(profiles.all { "\"\$PWD/compose-foundation-preset.json\"" in it.code })
        assertTrue(profiles[2].code.contains("/r/swiftui/theme.json"))
    }
}
