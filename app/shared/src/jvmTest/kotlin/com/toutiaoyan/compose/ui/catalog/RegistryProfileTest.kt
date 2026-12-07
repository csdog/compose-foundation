package com.toutiaoyan.compose.ui.catalog

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import com.toutiaoyan.compose.ui.catalog.create.RegistryProfileTarget
import com.toutiaoyan.compose.ui.catalog.create.createRegistryProfile
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlin.test.Test
import kotlin.test.assertContains
import kotlin.test.assertFalse

class RegistryProfileTest {
    @Test
    fun neutralSwiftProfileRetainsTheNativePaletteDefaults() {
        val profile = swiftProfile(BaseColor.Neutral, Accent.Base)
        assertContains(profile, "Theme(preset: .nova, cornerRadius: 7.2)")
        assertFalse(profile.contains("Palette.neutral"))
        assertFalse(profile.contains("import SwiftUI"))
    }

    @Test
    fun swiftProfileExportsBaseAndAccentRolesInBothAppearances() {
        val profile = swiftProfile(BaseColor.Stone, Accent.Blue)
        val light = Accent.Blue.applyTo(BaseColor.Stone.light, dark = false)
        val dark = Accent.Blue.applyTo(BaseColor.Stone.dark, dark = true)

        assertContains(profile, "var light = Palette.neutralLight")
        assertContains(profile, "var dark = Palette.neutralDark")
        assertContains(profile, "Theme(preset: .nova, light: light, dark: dark, cornerRadius: 7.2)")
        assertRole(profile, "light.primary", light.primary)
        assertRole(profile, "dark.primary", dark.primary)
        assertRole(profile, "light.input", light.input)
        assertRole(profile, "dark.background", dark.background)
        assertRole(profile, "dark.ring", dark.ring)
        assertFalse(profile.contains("dark.border ="))
        assertFalse(profile.contains("dark.input ="))
    }

    @Test
    fun swiftAccentPreservesAnIndependentMutedSurface() {
        val profile = swiftProfile(BaseColor.Neutral, Accent.Blue)
        assertRole(profile, "light.muted", BaseColor.Neutral.light.muted)
        assertRole(profile, "dark.muted", BaseColor.Neutral.dark.muted)
    }

    private fun swiftProfile(
        baseColor: BaseColor,
        accent: Accent,
    ): String =
        createRegistryProfile(RegistryProfileTarget.SwiftUI, StylePreset.Nova, baseColor, accent, radiusDp = 7.2f)

    private fun assertRole(
        profile: String,
        role: String,
        color: Color,
    ) {
        val argb = color.toArgb()
        val channels = listOf(16, 8, 0, 24).map { (argb ushr it) and 0xff }
        assertContains(
            profile,
            "$role = Color(.sRGB, red: ${channels[0]}.0 / 255, green: ${channels[1]}.0 / 255, " +
                "blue: ${channels[2]}.0 / 255, opacity: ${channels[3]}.0 / 255)",
        )
    }
}
