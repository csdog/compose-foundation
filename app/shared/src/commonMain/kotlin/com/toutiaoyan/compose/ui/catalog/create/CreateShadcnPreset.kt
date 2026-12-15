package com.toutiaoyan.compose.ui.catalog.create

private const val PRESET_V1 = 'a'
private const val PRESET_V2 = 'b'
private const val BASE62 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
private const val BASE62_RADIX = 62
private const val MAX_CODE_LENGTH = 10

// Wire order from shadcn-ui/ui a3ba5d44947e53034ac124f728e20b3b5b20e53f.
// The option order and field widths are part of the preset format.
private val baseColors = listOf("neutral", "stone", "zinc", "gray", "mauve", "olive", "mist", "taupe")
private val themes =
    listOf(
        "neutral", "stone", "zinc", "gray", "amber", "blue", "cyan", "emerald", "fuchsia", "green", "indigo",
        "lime", "orange", "pink", "purple", "red", "rose", "sky", "teal", "violet", "yellow", "mauve", "olive",
        "mist", "taupe",
    )
private val fonts =
    listOf(
        "inter", "noto-sans", "nunito-sans", "figtree", "roboto", "raleway", "dm-sans", "public-sans", "outfit",
        "jetbrains-mono", "geist", "geist-mono", "lora", "merriweather", "playfair-display", "noto-serif",
        "roboto-slab", "oxanium", "manrope", "space-grotesk", "montserrat", "ibm-plex-sans", "source-sans-3",
        "instrument-sans", "eb-garamond", "instrument-serif",
    )
private val v1ChartColors =
    mapOf(
        "neutral" to "blue",
        "stone" to "lime",
        "zinc" to "amber",
        "mauve" to "emerald",
        "olive" to "violet",
        "mist" to "rose",
        "taupe" to "cyan",
    )

@Suppress("MagicNumber") // Field widths are fixed by the upstream wire format.
private enum class PresetField(
    val width: Int,
    val options: List<String>,
    val read: (CreateShadcnPreset) -> String?,
) {
    MenuColor(3, listOf("default", "inverted", "default-translucent", "inverted-translucent"), { it.menuColor }),
    MenuAccent(3, listOf("subtle", "bold"), { it.menuAccent }),
    Radius(4, listOf("default", "none", "small", "medium", "large"), { it.radius }),
    Font(6, fonts, { it.font }),
    IconLibrary(6, listOf("lucide", "hugeicons", "tabler", "phosphor", "remixicon"), { it.iconLibrary }),
    Theme(6, themes, { it.theme }),
    BaseColor(6, baseColors, { it.baseColor }),
    Style(6, listOf("nova", "vega", "maia", "lyra", "mira", "luma", "sera", "rhea"), { it.style }),
    ChartColor(6, themes, { it.chartColor }),
    FontHeading(5, listOf("inherit") + fonts, { it.fontHeading }),
}

/** The ten design fields encoded by shadcn. The component primitive is a separate parameter. */
internal data class CreateShadcnPreset(
    val style: String = "nova",
    val baseColor: String = "neutral",
    val theme: String = "neutral",
    val chartColor: String? = "neutral",
    val iconLibrary: String = "lucide",
    val font: String = "inter",
    val fontHeading: String = "inherit",
    val radius: String = "default",
    val menuAccent: String = "subtle",
    val menuColor: String = "default",
) {
    /** Applies the pinned Create search-parameter rules to the decoded design fields. */
    fun normalized(): CreateShadcnPreset =
        copy(
            theme = themeForBase(theme),
            chartColor = themeForBase(chartColor ?: v1ChartColors[theme] ?: theme),
            fontHeading = if (fontHeading == font) "inherit" else fontHeading,
            menuAccent = if (menuAccent == "bold" && menuColor.endsWith("-translucent")) "subtle" else menuAccent,
        )

    private fun themeForBase(candidate: String): String =
        if (candidate in themes && (candidate == baseColor || candidate !in baseColors)) candidate else baseColor

    /** Emits a current official code for supported slugs, or null for an unrecognized field. */
    fun encodeV2(): String? {
        var value = 0L
        var offset = 0
        for (field in PresetField.entries) {
            val slug = field.read(this) ?: field.options.first()
            val ordinal = field.options.indexOf(slug)
            if (ordinal < 0) return null
            value = value or (ordinal.toLong() shl offset)
            offset += field.width
        }
        return buildString {
            do {
                append(BASE62[(value % BASE62_RADIX).toInt()])
                value /= BASE62_RADIX
            } while (value > 0)
            append(PRESET_V2)
            reverse()
        }
    }

    companion object {
        fun decode(code: String): CreateShadcnPreset? {
            // The upstream URL matcher caps the payload at nine base62 digits.
            if (code.length !in 2..MAX_CODE_LENGTH) return null
            return when (code.first()) {
                PRESET_V1 -> decodeFields(code.substring(1), PresetField.entries.take(PresetField.ChartColor.ordinal))
                PRESET_V2 -> decodeFields(code.substring(1), PresetField.entries)
                else -> null
            }
        }

        private fun decodeFields(
            payload: String,
            fields: List<PresetField>,
        ): CreateShadcnPreset? {
            val width = fields.sumOf(PresetField::width)
            var value = readBase62(payload)?.takeIf { it < (1L shl width) } ?: return null

            val options = mutableMapOf<PresetField, String>()
            for (field in fields) {
                val ordinal = (value and ((1L shl field.width) - 1)).toInt()
                options[field] = field.options.getOrElse(ordinal) { field.options.first() }
                value = value shr field.width
            }
            return CreateShadcnPreset(
                style = options.getValue(PresetField.Style),
                baseColor = options.getValue(PresetField.BaseColor),
                theme = options.getValue(PresetField.Theme),
                chartColor = options[PresetField.ChartColor],
                iconLibrary = options.getValue(PresetField.IconLibrary),
                font = options.getValue(PresetField.Font),
                fontHeading = options[PresetField.FontHeading] ?: "inherit",
                radius = options.getValue(PresetField.Radius),
                menuAccent = options.getValue(PresetField.MenuAccent),
                menuColor = options.getValue(PresetField.MenuColor),
            )
        }

        private fun readBase62(payload: String): Long? {
            var value = 0L
            for (character in payload) {
                val digit = BASE62.indexOf(character)
                if (digit < 0) return null
                value = value * BASE62_RADIX + digit
            }
            return value
        }
    }
}
