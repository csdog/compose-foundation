package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.catalog.create.CreatePackageManager
import com.toutiaoyan.compose.ui.catalog.create.CreateShadcnPreset
import com.toutiaoyan.compose.ui.catalog.create.CreateShuffleField
import com.toutiaoyan.compose.ui.catalog.create.CreateWebApplyMode
import com.toutiaoyan.compose.ui.catalog.create.CreateWebProject
import com.toutiaoyan.compose.ui.catalog.create.CreateWebTemplate
import com.toutiaoyan.compose.ui.catalog.create.chartColors
import com.toutiaoyan.compose.ui.catalog.create.openInV0Url
import com.toutiaoyan.compose.ui.catalog.docs.sourceInstallations
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import java.net.URI
import java.net.URLDecoder
import kotlin.random.Random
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
    fun shuffleRetainsEachLockedValueAndKeepsTheArchitecturalBase() {
        val allLocks = CreateShuffleField.entries.toSet()
        val random = Random(12)
        assertEquals(customized, customized.shuffled(allLocks, random))

        val next = customized.copy(style = StylePreset.Nova)
        assertEquals(next, next.shuffled(allLocks, random))

        repeat(64) {
            assertEquals(customized.style, customized.shuffled(setOf(CreateShuffleField.Style), random).style)
            assertEquals(
                customized.baseColor,
                customized.shuffled(setOf(CreateShuffleField.BaseColor), random).baseColor,
            )
            assertEquals(customized.accent, customized.shuffled(setOf(CreateShuffleField.Accent), random).accent)
            assertEquals(
                customized.chartColor,
                customized.shuffled(setOf(CreateShuffleField.ChartColor), random).chartColor,
            )
            assertEquals(
                customized.headingFont,
                customized.shuffled(setOf(CreateShuffleField.HeadingFont), random).headingFont,
            )
            assertEquals(customized.bodyFont, customized.shuffled(setOf(CreateShuffleField.BodyFont), random).bodyFont)
            assertEquals(
                customized.iconLibrary,
                customized.shuffled(setOf(CreateShuffleField.IconLibrary), random).iconLibrary,
            )
            assertEquals(customized.radius, customized.shuffled(setOf(CreateShuffleField.Radius), random).radius)
            assertEquals(
                customized.menuColor,
                customized.shuffled(setOf(CreateShuffleField.MenuColor), random).menuColor,
            )
            assertEquals(
                customized.menuAccent,
                customized.shuffled(setOf(CreateShuffleField.MenuAccent), random).menuAccent,
            )
            assertEquals(customized.componentBase, customized.shuffled(emptySet(), random).componentBase)
        }
    }

    @Test
    fun shuffleKeepsBaseLinkedChartAndThemeChoicesValid() {
        val design = customized.copy(chartColor = BaseColor.Zinc.label, accent = Accent.Base)
        val random = Random(19)
        repeat(64) {
            val chartLocked = design.shuffled(setOf(CreateShuffleField.ChartColor), random)
            assertEquals(BaseColor.Zinc, chartLocked.baseColor)
            assertEquals(BaseColor.Zinc.label, chartLocked.chartColor)

            val accentLocked = design.shuffled(setOf(CreateShuffleField.Accent), random)
            assertEquals(BaseColor.Zinc, accentLocked.baseColor)
            assertEquals(Accent.Base, accentLocked.accent)

            val unlocked = design.shuffled(emptySet(), random)
            assertTrue(unlocked.chartColor in chartColors(unlocked.baseColor))
        }
    }

    @Test
    fun shuffleKeepsRadiusAndTranslucentMenuCompatibleWithLocks() {
        val design = customized.copy(style = StylePreset.Nova, radius = "Large", menuColor = "Default / Solid")
        val fixed = design.copy(style = StylePreset.Lyra)
        val translucent = design.copy(menuColor = "Default / Translucent")
        val random = Random(31)
        repeat(64) {
            val radiusLocked = design.shuffled(setOf(CreateShuffleField.Radius), random)
            assertEquals("Large", radiusLocked.effectiveRadius)
            assertTrue(radiusLocked.canChooseRadius(radiusLocked.effectiveRadius))

            val accentLocked = design.shuffled(setOf(CreateShuffleField.MenuAccent), random)
            assertEquals("Bold", accentLocked.effectiveMenuAccent)
            assertFalse(accentLocked.hasTranslucentMenu)

            val fixedRadiusLocked = fixed.shuffled(setOf(CreateShuffleField.Radius), random)
            assertEquals("None", fixedRadiusLocked.effectiveRadius)
            assertEquals("Large", fixedRadiusLocked.radius)

            val translucentAccentLocked = translucent.shuffled(setOf(CreateShuffleField.MenuAccent), random)
            assertEquals("Subtle", translucentAccentLocked.effectiveMenuAccent)
            assertEquals("Bold", translucentAccentLocked.menuAccent)

            val unlocked = design.shuffled(emptySet(), random)
            if (unlocked.isRadiusFixed) {
                assertEquals("None", unlocked.effectiveRadius)
            } else {
                assertTrue(unlocked.canChooseRadius(unlocked.effectiveRadius))
            }
            assertTrue(unlocked.canChooseMenuAccent(unlocked.menuAccent))
        }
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
    fun v0ReceivesTheSelectedBaseAndPresetInOneNestedUrl() {
        val compatibleBases = mapOf("Base UI" to "base", "Radix" to "radix", "React Aria" to "aria")
        for ((label, base) in compatibleBases) {
            val design = requireNotNull(CreateConfiguration.fromPresetCode("b2D0wqNxT", currentBase = label))
            val link = URI(requireNotNull(design.openInV0Url()))
            val parameters =
                link.rawQuery.split('&').associate {
                    val (key, value) = it.split('=', limit = 2)
                    key to URLDecoder.decode(value, Charsets.UTF_8)
                }

            assertEquals("https://v0.dev/chat/api/open", "${link.scheme}://${link.host}${link.path}")
            assertEquals("https://ui.shadcn.com/init/v0?preset=b2D0wqNxT&base=$base", parameters["url"])
            assertEquals("New $base-${design.style.name.lowercase()} project", parameters["title"])
        }
        assertNull(CreateConfiguration(componentBase = "UI SDK").openInV0Url())
        assertNull(CreateConfiguration(bodyFont = "System").openInV0Url())
    }

    @Test
    fun existingWebProjectExportsEachSupportedApplyModeWithoutNewProjectFlags() {
        val design = requireNotNull(CreateConfiguration.fromPresetCode("b2D0wqNxT", currentBase = "UI SDK"))
        val project = CreateWebProject(CreateWebTemplate.Vite, CreatePackageManager.Bun, monorepo = true, rtl = true)
        val command = "bunx --bun shadcn@4.24.1 apply --preset b2D0wqNxT"
        assertEquals(command, project.applyCommand(design, CreateWebApplyMode.Full))
        assertEquals("$command --only theme", project.applyCommand(design, CreateWebApplyMode.Theme))
        assertEquals("$command --only font", project.applyCommand(design, CreateWebApplyMode.Font))
        assertNull(project.applyCommand(design.copy(bodyFont = "System"), CreateWebApplyMode.Full))
        assertTrue(
            project.setupPrompt(
                design,
            ).orEmpty().endsWith("init --preset b2D0wqNxT --base ui-sdk --template vite --monorepo --rtl"),
        )
    }

    @Test
    fun webExportEncodesTheRadiusRenderedInThePreview() {
        for (style in StylePreset.entries) {
            val legacy = CreateConfiguration(style = style, radius = "Full")
            val restored = requireNotNull(CreateConfiguration.fromPresetCode(legacy.toPresetCode()))
            val supported = restored.copy(radius = "Large")

            assertEquals("Full", restored.radius)
            assertFalse(restored.canChooseRadius("Full"))
            assertEquals(supported.effectiveRadius, restored.effectiveRadius)
            assertEquals(supported.radiusDp, restored.radiusDp)
            val command = requireNotNull(CreateWebProject().command(restored))
            val code = command.substringAfter("--preset ").substringBefore(' ')
            assertEquals(restored.effectiveRadius.lowercase(), CreateShadcnPreset.decode(code)?.radius)
        }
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
