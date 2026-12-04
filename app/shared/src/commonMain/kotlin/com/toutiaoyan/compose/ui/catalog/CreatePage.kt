@file:OptIn(androidx.compose.foundation.style.ExperimentalFoundationStyleApi::class)

package com.toutiaoyan.compose.ui.catalog

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.toutiaoyan.compose.tailwind.core.twSpacing
import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.catalog.create.CreateCustomizer
import com.toutiaoyan.compose.ui.catalog.create.CreateDialog
import com.toutiaoyan.compose.ui.catalog.create.CreatePreviewCanvas
import com.toutiaoyan.compose.ui.catalog.create.CreatePreviewOverride
import com.toutiaoyan.compose.ui.catalog.create.CreatePreviewTheme
import com.toutiaoyan.compose.ui.catalog.create.CreateHistoryActions
import com.toutiaoyan.compose.ui.catalog.create.CreateSettingsHistory
import com.toutiaoyan.compose.ui.catalog.create.CreateShuffleField
import com.toutiaoyan.compose.ui.catalog.create.withPreview
import com.toutiaoyan.compose.ui.catalog.create.CreateWelcomeDialog
import com.toutiaoyan.compose.ui.catalog.create.openInV0Url
import com.toutiaoyan.compose.ui.components.command.Command
import com.toutiaoyan.compose.ui.components.command.CommandGroup
import com.toutiaoyan.compose.ui.components.command.CommandInput
import com.toutiaoyan.compose.ui.components.command.CommandItem
import com.toutiaoyan.compose.ui.components.command.CommandList
import com.toutiaoyan.compose.ui.components.command.CommandSeparator
import com.toutiaoyan.compose.ui.components.dialog.Dialog
import com.toutiaoyan.compose.ui.components.dialog.DialogContent
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset

/** Lets the Web host handle Escape before a freshly opened Create surface receives browser focus. */
val LocalCreateUnfocusedEscape = staticCompositionLocalOf<((Boolean, () -> Unit) -> (() -> Unit))?> { null }

@Composable
internal fun CreateInitialEscape(
    isOpen: () -> Boolean,
    restoreBrowserFocus: Boolean = false,
    dismiss: () -> Unit,
) {
    val registerUnfocusedEscape = LocalCreateUnfocusedEscape.current
    val onDismiss by rememberUpdatedState({ if (isOpen()) dismiss() })
    val open = isOpen()
    DisposableEffect(open, registerUnfocusedEscape, restoreBrowserFocus) {
        val dispose = if (open) registerUnfocusedEscape?.invoke(restoreBrowserFocus) { onDismiss() } else null
        onDispose { dispose?.invoke() }
    }
}

/**
 * Full recreate of [ui.shadcn.com/create](https://ui.shadcn.com/create)
 * ([create/page.tsx](https://github.com/shadcn-ui/ui/blob/main/apps/v4/app/(app)/(create)/create/page.tsx)):
 * designer row with gap/padding tokens, preview + customizer, welcome dialog, command palette.
 *
 * Official `md:flex-row-reverse` with Preview then Customizer in DOM → visual
 * Customizer (menu rail) on the **left**, Preview on the right.
 *
 * Theme options remain hoisted to the catalog. This screen owns its preview, dialogs, and shuffle locks.
 */
@Suppress("LongParameterList")
@Composable
fun CreatePage(
    stylePreset: StylePreset,
    onStylePresetChange: (StylePreset) -> Unit,
    baseColor: BaseColor,
    onBaseColorChange: (BaseColor) -> Unit,
    accent: Accent,
    onAccentChange: (Accent) -> Unit,
    modifier: Modifier = Modifier,
    /** Bumped by header Get Code (DesignerActions). */
    getCodeRequest: Int = 0,
    onToggleTheme: () -> Unit = {},
) {
    CreatePage(
        stylePreset, onStylePresetChange, baseColor, onBaseColorChange, accent, onAccentChange,
        modifier = modifier,
        getCodeRequest = getCodeRequest,
        onToggleTheme = onToggleTheme,
        onOpenInV0Change = {},
    )
}

@Suppress("LongParameterList", "LongMethod")
@Composable
internal fun CreatePage(
    stylePreset: StylePreset,
    onStylePresetChange: (StylePreset) -> Unit,
    baseColor: BaseColor,
    onBaseColorChange: (BaseColor) -> Unit,
    accent: Accent,
    onAccentChange: (Accent) -> Unit,
    modifier: Modifier = Modifier,
    getCodeRequest: Int = 0,
    onToggleTheme: () -> Unit = {},
    onOpenInV0Change: (String?) -> Unit,
) {
    var welcomeOpen by remember { mutableStateOf(true) }
    var dialog by remember { mutableStateOf<CreateDialog?>(null) }
    var previewIndex by remember { mutableIntStateOf(0) }
    var choices by remember { mutableStateOf(CreateConfiguration(baseColor = baseColor)) }
    var lockedFields by remember { mutableStateOf(emptySet<CreateShuffleField>()) }
    var history by remember { mutableStateOf(CreateSettingsHistory()) }
    var previewOverride by remember { mutableStateOf<CreatePreviewOverride?>(null) }
    val renderedChoices = choices
    val configuration = renderedChoices.changeBase(baseColor).copy(style = stylePreset, accent = accent)
    val openInV0Url = remember(configuration) { configuration.openInV0Url() }
    val reportOpenInV0 by rememberUpdatedState(onOpenInV0Change)
    SideEffect { reportOpenInV0(openInV0Url) }
    DisposableEffect(Unit) {
        onDispose { reportOpenInV0(null) }
    }

    // Read the immediately committed state when two actions occur before the next composition.
    fun latestConfiguration(): CreateConfiguration = if (choices == renderedChoices) configuration else choices

    fun applyConfiguration(next: CreateConfiguration) {
        val previous = latestConfiguration()
        choices = next
        if (next.style != previous.style) onStylePresetChange(next.style)
        if (next.baseColor != previous.baseColor) onBaseColorChange(next.baseColor)
        if (next.accent != previous.accent) onAccentChange(next.accent)
    }
    val updateConfiguration: (CreateConfiguration) -> Unit = { next ->
        history = history.record(latestConfiguration(), next)
        applyConfiguration(next)
    }

    fun applyHistory(change: CreateSettingsHistory.Change?) {
        if (change != null) {
            history = change.history
            applyConfiguration(change.configuration)
        }
    }

    val actions =
        CreateHistoryActions(
            undo = ({ applyHistory(history.undo(latestConfiguration())) }).takeIf { history.canUndo },
            redo = ({ applyHistory(history.redo(latestConfiguration())) }).takeIf { history.canRedo },
        )
    val shuffle = { updateConfiguration(latestConfiguration().shuffled(lockedFields)) }

    val changeDialog: (CreateDialog?) -> Unit = { next ->
        previewOverride = null
        dialog = next
    }
    CreateInitialEscape(isOpen = { dialog == CreateDialog.GetCode }) { changeDialog(null) }

    LaunchedEffect(getCodeRequest) {
        if (getCodeRequest > 0) changeDialog(CreateDialog.GetCode)
    }

    val previewConfiguration by rememberUpdatedState(configuration.withPreview(previewOverride, dialog))
    val preview =
        remember {
            movableContentOf<Modifier> { placement ->
                CreatePreviewTheme(previewConfiguration) {
                    CreatePreviewCanvas(
                        chartColor = previewConfiguration.chartColor,
                        previewIndex = previewIndex,
                        onPreviewChange = { previewIndex = it },
                        modifier = placement,
                    )
                }
            }
        }
    val customizerContent by rememberUpdatedState<@Composable (Modifier, Boolean, Dp) -> Unit>(
        { placement, docked, railWidth ->
            // Keep the rail and its dialog anchors in one slot of the designer layout.
            Box {
                CreateCustomizer(
                    configuration = configuration,
                    onConfigurationChange = updateConfiguration,
                    onSettingChange = { update -> updateConfiguration(update(latestConfiguration())) },
                    onPreviewChange = { previewOverride = it },
                    lockedFields = lockedFields,
                    onToggleLock = { field ->
                        lockedFields = if (field in lockedFields) lockedFields - field else lockedFields + field
                    },
                    onShuffle = shuffle,
                    historyActions = actions,
                    dialog = dialog,
                    onDialogChange = changeDialog,
                    onToggleTheme = onToggleTheme,
                    docked = docked,
                    railWidth = railWidth,
                    modifier = placement,
                )
            }
        },
    )
    val customizer =
        remember {
            movableContentOf<Modifier, Boolean, Dp> { placement, docked, railWidth ->
                customizerContent(placement, docked, railWidth)
            }
        }

    Box(modifier = modifier.fillMaxSize()) {
        BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
            // page.tsx: [--gap:--spacing(4)] md:[--gap:--spacing(6)], p-(--gap), pt-[calc(var(--gap)*0.25)]
            val gap = if (maxWidth < 768.dp) twSpacing.scale4 else twSpacing.scale6
            val docked = maxWidth < 768.dp
            // 2xl:[--customizer-width:--spacing(56)] → 224dp
            val railWidth = if (maxWidth >= 1536.dp) 224.dp else 192.dp
            val designerModifier =
                Modifier
                    .fillMaxSize()
                    .padding(start = gap, end = gap, bottom = gap, top = gap / 4)

            if (docked) {
                Column(
                    modifier = designerModifier,
                    verticalArrangement = Arrangement.spacedBy(gap),
                ) {
                    preview(Modifier.weight(1f).fillMaxWidth())
                    customizer(Modifier.fillMaxWidth(), true, railWidth)
                }
            } else {
                Row(
                    modifier = designerModifier,
                    horizontalArrangement = Arrangement.spacedBy(gap),
                ) {
                    // Left rail = Customizer (official flex-row-reverse visual).
                    customizer(Modifier.fillMaxHeight(), false, railWidth)
                    preview(Modifier.weight(1f).fillMaxHeight())
                }
            }
        }

        CreateWelcomeDialog(
            visible = welcomeOpen,
            onDismissRequest = { welcomeOpen = false },
        )

        CreateCommands(dialog, changeDialog, { previewIndex = it }, shuffle, actions)
    }
}

@Composable
private fun CreateCommands(
    dialog: CreateDialog?,
    onDialogChange: (CreateDialog?) -> Unit,
    onPreviewChange: (Int) -> Unit,
    onShuffle: () -> Unit,
    historyActions: CreateHistoryActions,
) {
    val (undo, redo) = historyActions
    Dialog(open = dialog == CreateDialog.Commands, onOpenChange = { if (!it) onDialogChange(null) }) {
        DialogContent(showCloseButton = false) {
            Command(
                modifier =
                    Modifier
                        .fillMaxWidth()
                        .widthIn(max = 480.dp),
            ) {
                // action-menu.tsx CommandInput placeholder
                CommandInput(placeholder = "Search")
                CommandList {
                    CommandGroup(heading = "Previews") {
                        listOf("Preview 01", "Preview 02").forEachIndexed { index, label ->
                            CommandItem(
                                label,
                                onSelect = {
                                    onPreviewChange(index)
                                    onDialogChange(null)
                                },
                            )
                        }
                    }
                    CommandSeparator()
                    CommandGroup(heading = "Actions") {
                        CommandItem(
                            "Shuffle",
                            onSelect = {
                                onShuffle()
                                onDialogChange(null)
                            },
                        )
                        CommandItem(
                            "Undo",
                            enabled = undo != null,
                            onSelect = {
                                undo?.invoke()
                                onDialogChange(null)
                            },
                        )
                        CommandItem(
                            "Redo",
                            enabled = redo != null,
                            onSelect = {
                                redo?.invoke()
                                onDialogChange(null)
                            },
                        )
                        CommandItem("Reset", onSelect = { onDialogChange(CreateDialog.Reset) })
                        CommandItem("Open Preset", onSelect = { onDialogChange(CreateDialog.OpenPreset) })
                        CommandItem("Get Code", onSelect = { onDialogChange(CreateDialog.GetCode) })
                    }
                }
            }
        }
    }
}
