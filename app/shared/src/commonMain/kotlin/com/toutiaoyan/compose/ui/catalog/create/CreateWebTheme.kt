package com.toutiaoyan.compose.ui.catalog.create

import com.toutiaoyan.compose.ui.tokens.Accent

internal class CreateWebTheme(private val palettes: Map<String, Map<String, Map<String, String>>>) {
    fun css(configuration: CreateConfiguration): String {
        val base = configuration.baseColor.name.lowercase()
        val theme = if (configuration.accent == Accent.Base) base else configuration.accent.name.lowercase()
        val chart = configuration.chartColor.lowercase()

        fun variables(scheme: String): MutableMap<String, String> {
            val result = palettes.getValue(base).getValue(scheme).toMutableMap()
            result.putAll(palettes.getValue(theme).getValue(scheme))
            palettes[chart]?.get(scheme)?.forEach { (name, value) ->
                if (name in chartVariables) result[name] = value
            }
            if (configuration.hasBoldMenuAccent) {
                result["accent"] = result.getValue("primary")
                result["accent-foreground"] = result.getValue("primary-foreground")
            }
            return result
        }

        val light = variables("light")
        light["radius"] =
            when (val radius = configuration.effectiveRadius) {
                "Default" -> light["radius"] ?: "0.625rem"
                "Full" -> "${configuration.radiusDp.toInt()}px"
                else -> radiusValues.getValue(radius)
            }
        return cssBlock(":root", light) + "\n\n" + cssBlock(".dark", variables("dark"))
    }

    companion object {
        private val chartVariables = (1..5).map { "chart-$it" }.toSet()
        private val radiusValues =
            mapOf("None" to "0", "Small" to "0.45rem", "Medium" to "0.625rem", "Large" to "0.875rem")

        fun parse(source: String): CreateWebTheme {
            val palettes = mutableMapOf<String, MutableMap<String, MutableMap<String, String>>>()
            source.lineSequence().filter(String::isNotBlank).forEach { line ->
                val columns = line.split('\t', limit = 4)
                val (theme, scheme, name) = columns
                palettes.getOrPut(theme) { mutableMapOf() }
                    .getOrPut(scheme) { mutableMapOf() }[name] = columns.last()
            }
            return CreateWebTheme(palettes)
        }

        private fun cssBlock(
            selector: String,
            variables: Map<String, String>,
        ): String =
            variables.entries.joinToString(
                separator = "\n",
                prefix = "$selector {\n",
                postfix = "\n}",
            ) { (name, value) ->
                "  --$name: $value;"
            }
    }
}
