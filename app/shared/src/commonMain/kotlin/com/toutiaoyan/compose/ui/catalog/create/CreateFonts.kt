package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.runtime.Composable
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import compose_foundation.app.shared.generated.resources.*
import org.jetbrains.compose.resources.Font
import org.jetbrains.compose.resources.FontResource

private enum class CreateFont(
    val id: String,
    val label: String,
    val regular: FontResource,
    val medium: FontResource? = null,
    val semiBold: FontResource? = null,
    val bold: FontResource? = null,
) {
    Geist(
        "geist",
        "Geist",
        Res.font.create_geist_400,
        Res.font.create_geist_500,
        Res.font.create_geist_600,
        Res.font.create_geist_700,
    ),
    Inter(
        "inter",
        "Inter",
        Res.font.create_inter_400,
        Res.font.create_inter_500,
        Res.font.create_inter_600,
        Res.font.create_inter_700,
    ),
    NotoSans(
        "noto-sans",
        "Noto Sans",
        Res.font.create_noto_sans_400,
        Res.font.create_noto_sans_500,
        Res.font.create_noto_sans_600,
        Res.font.create_noto_sans_700,
    ),
    NunitoSans(
        "nunito-sans",
        "Nunito Sans",
        Res.font.create_nunito_sans_400,
        Res.font.create_nunito_sans_500,
        Res.font.create_nunito_sans_600,
        Res.font.create_nunito_sans_700,
    ),
    Figtree(
        "figtree",
        "Figtree",
        Res.font.create_figtree_400,
        Res.font.create_figtree_500,
        Res.font.create_figtree_600,
        Res.font.create_figtree_700,
    ),
    Roboto(
        "roboto",
        "Roboto",
        Res.font.create_roboto_400,
        Res.font.create_roboto_500,
        Res.font.create_roboto_600,
        Res.font.create_roboto_700,
    ),
    Raleway(
        "raleway",
        "Raleway",
        Res.font.create_raleway_400,
        Res.font.create_raleway_500,
        Res.font.create_raleway_600,
        Res.font.create_raleway_700,
    ),
    DMSans(
        "dm-sans",
        "DM Sans",
        Res.font.create_dm_sans_400,
        Res.font.create_dm_sans_500,
        Res.font.create_dm_sans_600,
        Res.font.create_dm_sans_700,
    ),
    PublicSans(
        "public-sans",
        "Public Sans",
        Res.font.create_public_sans_400,
        Res.font.create_public_sans_500,
        Res.font.create_public_sans_600,
        Res.font.create_public_sans_700,
    ),
    Outfit(
        "outfit",
        "Outfit",
        Res.font.create_outfit_400,
        Res.font.create_outfit_500,
        Res.font.create_outfit_600,
        Res.font.create_outfit_700,
    ),
    Oxanium(
        "oxanium",
        "Oxanium",
        Res.font.create_oxanium_400,
        Res.font.create_oxanium_500,
        Res.font.create_oxanium_600,
        Res.font.create_oxanium_700,
    ),
    Manrope(
        "manrope",
        "Manrope",
        Res.font.create_manrope_400,
        Res.font.create_manrope_500,
        Res.font.create_manrope_600,
        Res.font.create_manrope_700,
    ),
    SpaceGrotesk(
        "space-grotesk",
        "Space Grotesk",
        Res.font.create_space_grotesk_400,
        Res.font.create_space_grotesk_500,
        Res.font.create_space_grotesk_600,
        Res.font.create_space_grotesk_700,
    ),
    Montserrat(
        "montserrat",
        "Montserrat",
        Res.font.create_montserrat_400,
        Res.font.create_montserrat_500,
        Res.font.create_montserrat_600,
        Res.font.create_montserrat_700,
    ),
    IBMPlexSans(
        "ibm-plex-sans",
        "IBM Plex Sans",
        Res.font.create_ibm_plex_sans_400,
        Res.font.create_ibm_plex_sans_500,
        Res.font.create_ibm_plex_sans_600,
        Res.font.create_ibm_plex_sans_700,
    ),
    SourceSans3(
        "source-sans-3",
        "Source Sans 3",
        Res.font.create_source_sans_3_400,
        Res.font.create_source_sans_3_500,
        Res.font.create_source_sans_3_600,
        Res.font.create_source_sans_3_700,
    ),
    InstrumentSans(
        "instrument-sans",
        "Instrument Sans",
        Res.font.create_instrument_sans_400,
        Res.font.create_instrument_sans_500,
        Res.font.create_instrument_sans_600,
        Res.font.create_instrument_sans_700,
    ),
    GeistMono(
        "geist-mono",
        "Geist Mono",
        Res.font.create_geist_mono_400,
        Res.font.create_geist_mono_500,
        Res.font.create_geist_mono_600,
        Res.font.create_geist_mono_700,
    ),
    JetBrainsMono(
        "jetbrains-mono",
        "JetBrains Mono",
        Res.font.create_jetbrains_mono_400,
        Res.font.create_jetbrains_mono_500,
        Res.font.create_jetbrains_mono_600,
        Res.font.create_jetbrains_mono_700,
    ),
    NotoSerif(
        "noto-serif",
        "Noto Serif",
        Res.font.create_noto_serif_400,
        Res.font.create_noto_serif_500,
        Res.font.create_noto_serif_600,
        Res.font.create_noto_serif_700,
    ),
    RobotoSlab(
        "roboto-slab",
        "Roboto Slab",
        Res.font.create_roboto_slab_400,
        Res.font.create_roboto_slab_500,
        Res.font.create_roboto_slab_600,
        Res.font.create_roboto_slab_700,
    ),
    Merriweather(
        "merriweather",
        "Merriweather",
        Res.font.create_merriweather_400,
        Res.font.create_merriweather_500,
        Res.font.create_merriweather_600,
        Res.font.create_merriweather_700,
    ),
    Lora(
        "lora",
        "Lora",
        Res.font.create_lora_400,
        Res.font.create_lora_500,
        Res.font.create_lora_600,
        Res.font.create_lora_700,
    ),
    PlayfairDisplay(
        "playfair-display",
        "Playfair Display",
        Res.font.create_playfair_display_400,
        Res.font.create_playfair_display_500,
        Res.font.create_playfair_display_600,
        Res.font.create_playfair_display_700,
    ),
    EBGaramond(
        "eb-garamond",
        "EB Garamond",
        Res.font.create_eb_garamond_400,
        Res.font.create_eb_garamond_500,
        Res.font.create_eb_garamond_600,
        Res.font.create_eb_garamond_700,
    ),
    InstrumentSerif(
        "instrument-serif",
        "Instrument Serif",
        Res.font.create_instrument_serif_400,
    ),
    ;

    val group: String
        get() =
            when (this) {
                GeistMono, JetBrainsMono -> "Mono"
                NotoSerif, RobotoSlab, Merriweather, Lora, PlayfairDisplay, EBGaramond, InstrumentSerif -> "Serif"
                else -> "Sans"
            }
}

internal val CREATE_FONT_IDS = CreateFont.entries.associate { it.label to it.id }
internal val CREATE_FONT_FAMILIES = CREATE_FONT_IDS.keys.toList()

private val createFontsByLabel = CreateFont.entries.associateBy(CreateFont::label)

internal fun createFontOptionGroup(name: String): String? =
    createFontsByLabel[name]?.group ?: when (name) {
        INHERIT_HEADING_FONT -> null
        else -> "System fonts"
    }

@Composable
internal fun createPreviewFontFamily(name: String): FontFamily? {
    val family = createFontsByLabel[name] ?: return null
    return FontFamily(
        buildList {
            add(Font(family.regular, weight = FontWeight.Normal))
            family.medium?.let { add(Font(it, weight = FontWeight.Medium)) }
            family.semiBold?.let { add(Font(it, weight = FontWeight.SemiBold)) }
            family.bold?.let { add(Font(it, weight = FontWeight.Bold)) }
        },
    )
}
