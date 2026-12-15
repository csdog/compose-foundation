package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateShadcnPreset
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class CreateShadcnPresetTest {
    @Test
    fun officialV2VectorsDecodeAndEncode() {
        // Generated and decoded with the upstream preset.ts pinned by the codec.
        val vectors =
            mapOf(
                "b0" to CreateShadcnPreset(),
                "b2D0wqNxT" to
                    CreateShadcnPreset(
                        style = "luma",
                        theme = "blue",
                        chartColor = "emerald",
                        iconLibrary = "hugeicons",
                        font = "geist",
                        menuColor = "inverted-translucent",
                    ),
                "b4rvdY0k5R" to
                    CreateShadcnPreset(
                        style = "lyra",
                        baseColor = "zinc",
                        theme = "blue",
                        chartColor = "emerald",
                        iconLibrary = "tabler",
                        font = "jetbrains-mono",
                        fontHeading = "playfair-display",
                        radius = "large",
                        menuAccent = "bold",
                        menuColor = "inverted",
                    ),
                "b8V3duo56p" to
                    CreateShadcnPreset(
                        style = "rhea",
                        baseColor = "taupe",
                        theme = "taupe",
                        chartColor = "taupe",
                        iconLibrary = "remixicon",
                        font = "instrument-serif",
                        fontHeading = "instrument-serif",
                        radius = "large",
                        menuAccent = "bold",
                        menuColor = "inverted-translucent",
                    ),
            )

        for ((code, preset) in vectors) {
            assertEquals(preset, CreateShadcnPreset.decode(code))
            assertEquals(code, preset.encodeV2())
        }
    }

    @Test
    fun v1RetainsMissingFieldsUntilNormalized() {
        val neutral = assertNotNull(CreateShadcnPreset.decode("a0"))
        assertEquals(CreateShadcnPreset(chartColor = null), neutral)
        assertEquals("blue", neutral.normalized().chartColor)

        val olive = assertNotNull(CreateShadcnPreset.decode("a1q53ZFS"))
        assertEquals("sera", olive.style)
        assertEquals("olive", olive.baseColor)
        assertEquals("olive", olive.theme)
        assertEquals("phosphor", olive.iconLibrary)
        assertEquals("geist-mono", olive.font)
        assertEquals("inherit", olive.fontHeading)
        assertEquals("none", olive.radius)
        assertNull(olive.chartColor)
        assertEquals("violet", olive.normalized().chartColor)
    }

    @Test
    fun normalizationMatchesCreateWithoutChangingRawOptions() {
        val preset = assertNotNull(CreateShadcnPreset.decode("bev43QoPK"))
        assertEquals("mist", preset.theme)
        assertEquals("gray", preset.chartColor)
        assertEquals("noto-sans", preset.fontHeading)
        assertEquals("bold", preset.menuAccent)
        assertEquals(
            preset.copy(theme = "mauve", chartColor = "mauve", fontHeading = "inherit", menuAccent = "subtle"),
            preset.normalized(),
        )
    }

    @Test
    fun malformedPayloadsAreRejectedAndReservedOrdinalsUseOfficialDefaults() {
        val invalid =
            listOf("", "a", "c0", "B0", "b0!", "b1234567890", "b" + "z".repeat(1024), "aJMAIjoW", "bAJQCIzMf2")
        for (code in invalid) {
            assertNull(CreateShadcnPreset.decode(code))
        }
        assertEquals(CreateShadcnPreset(), CreateShadcnPreset.decode("b7"))
        assertNull(CreateShadcnPreset(radius = "full").encodeV2())
    }
}
