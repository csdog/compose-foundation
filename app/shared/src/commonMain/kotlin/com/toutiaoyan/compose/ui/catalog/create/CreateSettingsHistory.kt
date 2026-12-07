package com.toutiaoyan.compose.ui.catalog.create

import com.toutiaoyan.compose.ui.tokens.StylePreset

internal data class CreateSettingsHistory(
    private val past: List<CreateConfiguration> = emptyList(),
    private val future: List<CreateConfiguration> = emptyList(),
) {
    val canUndo: Boolean get() = past.isNotEmpty()
    val canRedo: Boolean get() = future.isNotEmpty()

    fun record(
        current: CreateConfiguration,
        next: CreateConfiguration,
    ): CreateSettingsHistory {
        // Create's preset history excludes the selected component implementation.
        if (current == next.copy(componentBase = current.componentBase)) return this
        return CreateSettingsHistory(past = (past + current).takeLast(MAX_HISTORY_SIZE))
    }

    fun undo(current: CreateConfiguration): Change? {
        val previous = past.lastOrNull() ?: return null
        return Change(
            previous.copy(componentBase = current.componentBase),
            CreateSettingsHistory(past.dropLast(1), future + current),
        )
    }

    fun redo(current: CreateConfiguration): Change? {
        val next = future.lastOrNull() ?: return null
        return Change(
            next.copy(componentBase = current.componentBase),
            CreateSettingsHistory(past + current, future.dropLast(1)),
        )
    }

    data class Change(val configuration: CreateConfiguration, val history: CreateSettingsHistory)

    private companion object {
        const val MAX_HISTORY_SIZE = 100
    }
}

internal fun CreateConfiguration.resetDesign(): CreateConfiguration {
    // The presets for each style agree across all four bases at shadcn/ui a3ba5d44.
    val preset =
        when (style) {
            StylePreset.Vega -> "bIkeymG"
            StylePreset.Nova -> "b2fA"
            StylePreset.Maia -> "bbVKFP6"
            StylePreset.Lyra -> "buFznsW"
            StylePreset.Mira -> "b1D0eCA4"
            StylePreset.Luma -> "b1VlIttI"
            StylePreset.Sera -> "b4xFeBLg4O"
            StylePreset.Rhea -> "b27GcrRo"
        }
    return checkNotNull(CreateConfiguration.fromPresetCode(preset, currentBase = componentBase))
}
