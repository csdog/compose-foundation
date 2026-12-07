package com.toutiaoyan.compose.ui.catalog.create

import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlin.random.Random

internal val BODY_FONTS = CREATE_FONT_FAMILIES + listOf("System", "Mono")
internal const val INHERIT_HEADING_FONT = "Inherit"
internal val HEADING_FONTS = listOf(INHERIT_HEADING_FONT) + BODY_FONTS + "Serif"
internal val ICON_LIBRARIES = listOf("Lucide", "Hugeicons", "Tabler", "Phosphor", "Remix Icon")
private const val DEFAULT_RADIUS = 10f
private const val SMALL_RADIUS = 7.2f
private const val LARGE_RADIUS = 14f
private const val LEGACY_FULL_RADIUS = "Full"
private val radiusValues =
    mapOf(
        "Default" to DEFAULT_RADIUS,
        "None" to 0f,
        "Small" to SMALL_RADIUS,
        "Medium" to DEFAULT_RADIUS,
        "Large" to LARGE_RADIUS,
    )
internal val RADII = radiusValues.keys.toList()
private const val PRESET_VERSION = "cf1"
private const val MAX_PRESET_INPUT_LENGTH = 4096
private val presetFlag = Regex("""^--preset\s+(.+)$""", RegexOption.IGNORE_CASE)
internal val MENU_COLORS =
    listOf(
        "Default / Solid",
        "Default / Translucent",
        "Inverted / Solid",
        "Inverted / Translucent",
    )
internal val MENU_ACCENTS = listOf("Subtle", "Bold", "Primary", "Muted")
private val componentBaseIds =
    mapOf(
        "Base UI" to "base",
        "Radix" to "radix",
        "React Aria" to "aria",
        "UI SDK" to "ui-sdk",
    )
internal val COMPONENT_BASES = componentBaseIds.keys.toList()
private val iconLibraryIds = ICON_LIBRARIES.associateWith { it.lowercase().replace(" ", "") }
private val menuColorIds =
    mapOf(
        "Default / Solid" to "default",
        "Default / Translucent" to "default-translucent",
        "Inverted / Solid" to "inverted",
        "Inverted / Translucent" to "inverted-translucent",
    )

internal enum class CreateShuffleField {
    Style,
    BaseColor,
    Accent,
    ChartColor,
    HeadingFont,
    BodyFont,
    IconLibrary,
    Radius,
    MenuColor,
    MenuAccent,
}

internal data class CreateConfiguration(
    val style: StylePreset = StylePreset.Nova,
    val baseColor: BaseColor = BaseColor.Neutral,
    val accent: Accent = Accent.Base,
    val chartColor: String = baseColor.label,
    val headingFont: String = HEADING_FONTS.first(),
    val bodyFont: String = "Inter",
    val iconLibrary: String = ICON_LIBRARIES.first(),
    val radius: String = RADII.first(),
    val menuColor: String = MENU_COLORS.first(),
    val menuAccent: String = MENU_ACCENTS.first(),
    val componentBase: String = COMPONENT_BASES.first(),
) {
    val isRadiusFixed: Boolean get() = style == StylePreset.Lyra || style == StylePreset.Sera
    val effectiveRadius: String
        get() {
            val selected = if (radius == LEGACY_FULL_RADIUS) "Large" else radius
            return when {
                isRadiusFixed -> "None"
                style == StylePreset.Rhea && selected == "Large" -> "Default"
                else -> selected
            }
        }
    val radiusDp: Float get() = radiusValues.getValue(effectiveRadius)
    val resolvedHeadingFont: String get() = if (headingFont == INHERIT_HEADING_FONT) bodyFont else headingFont
    val hasTranslucentMenu: Boolean get() = menuColor.endsWith(" / Translucent")
    val effectiveMenuAccent: String get() = if (hasTranslucentMenu) MENU_ACCENTS.first() else menuAccent

    val hasBoldMenuAccent: Boolean get() = effectiveMenuAccent == "Bold" || effectiveMenuAccent == "Primary"

    fun canChooseRadius(choice: String): Boolean =
        choice in RADII && !isRadiusFixed && (style != StylePreset.Rhea || choice != "Large")

    fun canChooseMenuAccent(choice: String): Boolean = !hasTranslucentMenu || choice == effectiveMenuAccent

    val shadcnBaseId: String get() = componentBaseIds.getValue(componentBase)

    fun changeBase(next: BaseColor): CreateConfiguration =
        copy(
            baseColor = next,
            chartColor = chartColor.takeUnless { it == baseColor.label } ?: next.label,
        )

    fun toPresetCode(): String =
        (listOf(PRESET_VERSION) + presetFields().map { (key, value) -> "$key=$value" }).joinToString("~")

    fun toOfficialPresetCode(): String? {
        val bodyFontId = CREATE_FONT_IDS[bodyFont]
        val headingFontId =
            if (headingFont == INHERIT_HEADING_FONT) "inherit" else CREATE_FONT_IDS[headingFont]
        if (bodyFontId == null || headingFontId == null) return null
        return CreateShadcnPreset(
            style = style.name.lowercase(),
            baseColor = baseColor.name.lowercase(),
            theme = (if (accent == Accent.Base) baseColor.name else accent.name).lowercase(),
            chartColor = chartColor.lowercase(),
            iconLibrary = iconLibraryIds.getValue(iconLibrary),
            font = bodyFontId,
            fontHeading = headingFontId,
            radius = effectiveRadius.lowercase(),
            menuAccent = effectiveMenuAccent.lowercase(),
            menuColor = menuColorIds.getValue(menuColor),
        ).normalized().encodeV2()
    }

    private fun presetFields(): Map<String, String> =
        mapOf(
            "style" to style.name,
            "baseColor" to baseColor.name,
            "accent" to accent.name,
            "chartColor" to chartColor,
            "headingFont" to headingFont,
            "bodyFont" to bodyFont,
            "iconLibrary" to iconLibrary,
            "radius" to radius,
            "menuColor" to menuColor,
            "menuAccent" to menuAccent,
            "componentBase" to componentBase,
        )

    fun shuffled(
        locks: Set<CreateShuffleField>,
        random: Random = Random.Default,
    ): CreateConfiguration {
        fun <T> pick(
            field: CreateShuffleField,
            current: T,
            options: List<T>,
        ): T = if (field in locks) current else options.randomOrNull(random) ?: current

        // Keep the displayed choice when another field changes its available options.
        val styles =
            StylePreset.entries.filter { candidate ->
                if (CreateShuffleField.Radius !in locks) {
                    true
                } else {
                    val design = copy(style = candidate)
                    design.effectiveRadius == effectiveRadius &&
                        (design.isRadiusFixed || design.canChooseRadius(design.effectiveRadius))
                }
            }
        val baseColors =
            BaseColor.entries.filter { candidate ->
                val keepsTheme = CreateShuffleField.Accent !in locks || accent != Accent.Base || candidate == baseColor
                val keepsChart = CreateShuffleField.ChartColor !in locks || chartColor in chartColors(candidate)
                keepsTheme && keepsChart
            }
        val menuColors =
            MENU_COLORS.filter { candidate ->
                CreateShuffleField.MenuAccent !in locks ||
                    copy(menuColor = candidate).effectiveMenuAccent == effectiveMenuAccent
            }

        val design =
            copy(
                style = pick(CreateShuffleField.Style, style, styles),
                baseColor = pick(CreateShuffleField.BaseColor, baseColor, baseColors),
                accent = pick(CreateShuffleField.Accent, accent, Accent.entries),
                headingFont = pick(CreateShuffleField.HeadingFont, headingFont, HEADING_FONTS),
                bodyFont = pick(CreateShuffleField.BodyFont, bodyFont, BODY_FONTS),
                iconLibrary = pick(CreateShuffleField.IconLibrary, iconLibrary, ICON_LIBRARIES),
                menuColor = pick(CreateShuffleField.MenuColor, menuColor, menuColors),
            )
        return design.copy(
            chartColor = pick(CreateShuffleField.ChartColor, chartColor, chartColors(design.baseColor)),
            radius = pick(CreateShuffleField.Radius, radius, RADII.filter(design::canChooseRadius)),
            menuAccent =
                pick(CreateShuffleField.MenuAccent, menuAccent, MENU_ACCENTS.filter(design::canChooseMenuAccent)),
        )
    }

    companion object {
        fun fromPresetCode(
            input: String,
            currentBase: String = COMPONENT_BASES.first(),
        ): CreateConfiguration? {
            if (input.length > MAX_PRESET_INPUT_LENGTH) return null
            val trimmed = input.trim()
            val code = presetFlag.matchEntire(trimmed)?.groupValues?.get(1)?.trim() ?: trimmed
            return if (code.startsWith("$PRESET_VERSION~")) {
                fromLegacyPresetCode(code)
            } else {
                CreateShadcnPreset.decode(code)?.normalized()?.toConfiguration(currentBase)
            }
        }

        private fun fromLegacyPresetCode(code: String): CreateConfiguration? =
            runCatching {
                val parts = code.split('~')
                require(parts.first() == PRESET_VERSION)
                val values = parts.drop(1).associate { it.substringBefore('=') to it.substringAfter('=', "") }
                require(values.size == parts.size - 1)
                val base = enumValueOf<BaseColor>(values.getValue("baseColor"))
                val preset =
                    CreateConfiguration(
                        style = enumValueOf(values.getValue("style")),
                        baseColor = base,
                        accent = enumValueOf(values.getValue("accent")),
                        chartColor = values.option("chartColor", chartColors(base)),
                        headingFont = values.option("headingFont", HEADING_FONTS),
                        bodyFont = values.option("bodyFont", BODY_FONTS),
                        iconLibrary = values.option("iconLibrary", ICON_LIBRARIES),
                        radius = values.option("radius", RADII + LEGACY_FULL_RADIUS),
                        menuColor = values.option("menuColor", MENU_COLORS),
                        menuAccent = values.option("menuAccent", MENU_ACCENTS),
                        componentBase = values.option("componentBase", COMPONENT_BASES),
                    )
                require(preset.presetFields().keys == values.keys)
                preset
            }.getOrNull()
    }
}

private fun CreateShadcnPreset.toConfiguration(componentBase: String): CreateConfiguration? {
    val base = BaseColor.entries.firstOrNull { it.name.equals(baseColor, ignoreCase = true) } ?: return null
    val accent =
        if (theme == baseColor) Accent.Base else Accent.entries.first { it.name.equals(theme, ignoreCase = true) }
    return CreateConfiguration(
        style = StylePreset.entries.first { it.name.equals(style, ignoreCase = true) },
        baseColor = base,
        accent = accent,
        chartColor = chartColors(base).first { it.equals(chartColor, ignoreCase = true) },
        headingFont = if (fontHeading == "inherit") INHERIT_HEADING_FONT else CREATE_FONT_IDS.labelFor(fontHeading),
        bodyFont = CREATE_FONT_IDS.labelFor(font),
        iconLibrary = iconLibraryIds.labelFor(iconLibrary),
        radius = RADII.first { it.equals(radius, ignoreCase = true) },
        menuColor = menuColorIds.labelFor(menuColor),
        menuAccent = MENU_ACCENTS.first { it.equals(menuAccent, ignoreCase = true) },
        componentBase = componentBase,
    )
}

private fun Map<String, String>.labelFor(id: String): String = entries.first { it.value == id }.key

private fun Map<String, String>.option(
    key: String,
    choices: List<String>,
): String = getValue(key).also { require(it in choices) }

internal fun chartColors(base: BaseColor): List<String> =
    listOf(base.label) + Accent.entries.filter { it != Accent.Base }.map { it.label }

internal enum class CreateDialog {
    Commands,
    OpenPreset,
    GetCode,
    Reset,
}
