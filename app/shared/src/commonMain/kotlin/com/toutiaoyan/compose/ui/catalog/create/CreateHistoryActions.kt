package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import com.composables.icons.lucide.Lucide
import com.composables.icons.lucide.Menu
import com.composables.icons.lucide.Redo
import com.composables.icons.lucide.Undo
import com.toutiaoyan.compose.tailwind.core.twSpacing
import com.toutiaoyan.compose.ui.catalog.docs.DocIcon
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialog
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogAction
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogCancel
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogContent
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogDescription
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogFooter
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogHeader
import com.toutiaoyan.compose.ui.components.alertdialog.AlertDialogTitle
import com.toutiaoyan.compose.ui.components.button.Button
import com.toutiaoyan.compose.ui.components.button.ButtonSize
import com.toutiaoyan.compose.ui.components.button.ButtonVariant
import com.toutiaoyan.compose.ui.components.dialog.DialogSize
import com.toutiaoyan.compose.ui.components.field.FieldSeparator
import com.toutiaoyan.compose.ui.components.icon.Icon
import com.toutiaoyan.compose.ui.components.overlay.AnchoredPopup
import com.toutiaoyan.compose.ui.components.text.Text
import com.toutiaoyan.compose.ui.components.text.TextColors
import com.toutiaoyan.compose.ui.components.text.TextVariant
import com.toutiaoyan.compose.ui.theme.currentTheme

internal data class CreateHistoryActions(
    val undo: (() -> Unit)?,
    val redo: (() -> Unit)?,
)

internal fun Modifier.createSettingsShortcuts(
    dialogOpen: Boolean,
    historyActions: CreateHistoryActions,
    onReset: () -> Unit,
): Modifier =
    onKeyEvent { event ->
        // Only the settings card handles these shortcuts. Its preview and dialogs
        // are separate focus roots, so editors retain their own undo and typing.
        if (event.type != KeyEventType.KeyDown || event.isAltPressed || dialogOpen) return@onKeyEvent false
        val accelerator = event.isCtrlPressed || event.isMetaPressed
        val action =
            when {
                accelerator && event.key == Key.Z ->
                    if (event.isShiftPressed) historyActions.redo else historyActions.undo
                event.isCtrlPressed && event.key == Key.Y -> historyActions.redo
                !accelerator && event.isShiftPressed && event.key == Key.R -> onReset
                else -> null
            }
        action?.invoke()
        action != null
    }

@Composable
internal fun CreateMenuHeader(
    historyActions: CreateHistoryActions,
    onShuffle: () -> Unit,
    onToggleTheme: () -> Unit,
    onDialogChange: (CreateDialog?) -> Unit,
) {
    val (onUndo, onRedo) = historyActions
    Column {
        Row(
            modifier = Modifier.fillMaxWidth().padding(bottom = twSpacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            CreateMainMenu(historyActions, onShuffle, onToggleTheme, onDialogChange, Modifier.weight(1f))
            Button(
                onClick = { onUndo?.invoke() },
                enabled = onUndo != null,
                variant = ButtonVariant.Ghost,
                size = ButtonSize.IconSm,
            ) {
                Icon(Lucide.Undo, contentDescription = "Undo")
            }
            Button(
                onClick = { onRedo?.invoke() },
                enabled = onRedo != null,
                variant = ButtonVariant.Ghost,
                size = ButtonSize.IconSm,
            ) {
                Icon(Lucide.Redo, contentDescription = "Redo")
            }
        }
        Box(
            modifier =
                Modifier
                    .fillMaxWidth()
                    .height(1.dp)
                    .background(currentTheme.colors.border),
        )
    }
}

@Composable
private fun CreateMainMenu(
    historyActions: CreateHistoryActions,
    onShuffle: () -> Unit,
    onToggleTheme: () -> Unit,
    onDialogChange: (CreateDialog?) -> Unit,
    modifier: Modifier,
) {
    var menuOpen by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            modifier =
                Modifier
                    .fillMaxWidth()
                    .border(
                        1.dp,
                        currentTheme.colors.foreground.copy(alpha = 0.10f),
                        RoundedCornerShape(8.dp),
                    )
                    .clickable(
                        indication = null,
                        interactionSource = remember { MutableInteractionSource() },
                    ) { menuOpen = true }
                    .padding(horizontal = 7.dp, vertical = twSpacing.sm),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(variant = TextVariant.TitleSmall) { "Menu" }
            DocIcon(Lucide.Menu)
        }
        AnchoredPopup(open = menuOpen, onDismissRequest = { menuOpen = false }) {
            CreateSettingsPanel(Modifier.widthIn(min = 200.dp, max = 260.dp)) {
                MainMenuItem("Navigate...", "⌘P") {
                    menuOpen = false
                    onDialogChange(CreateDialog.Commands)
                }
                MainMenuItem("Open Preset...", "O") {
                    menuOpen = false
                    onDialogChange(CreateDialog.OpenPreset)
                }
                MainMenuItem("Shuffle", "R") {
                    menuOpen = false
                    onShuffle()
                }
                MainMenuItem("Light/Dark", "D") {
                    menuOpen = false
                    onToggleTheme()
                }
                FieldSeparator()
                MainMenuItem("Undo", "Ctrl/⌘Z", enabled = historyActions.undo != null) {
                    menuOpen = false
                    historyActions.undo?.invoke()
                }
                MainMenuItem("Redo", "Ctrl/⌘⇧Z", enabled = historyActions.redo != null) {
                    menuOpen = false
                    historyActions.redo?.invoke()
                }
                FieldSeparator()
                MainMenuItem("Reset", "⇧R") {
                    menuOpen = false
                    onDialogChange(CreateDialog.Reset)
                }
            }
        }
    }
}

@Composable
internal fun CreateResetConfirmation(
    open: Boolean,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    AlertDialog(open = open, onOpenChange = { if (!it) onDismiss() }) {
        AlertDialogContent(size = DialogSize.Sm) {
            val cancelFocus = remember { FocusRequester() }
            AlertDialogHeader {
                AlertDialogTitle("Reset to defaults?")
                AlertDialogDescription("This will reset the customization options to their default values.")
            }
            AlertDialogFooter {
                AlertDialogCancel("Cancel", modifier = Modifier.focusRequester(cancelFocus))
                AlertDialogAction(
                    "Reset",
                    onClick = onConfirm,
                )
            }
            LaunchedEffect(Unit) { cancelFocus.requestFocus() }
        }
    }
}

@Composable
private fun MainMenuItem(
    label: String,
    shortcut: String,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Row(
        modifier =
            Modifier
                .fillMaxWidth()
                .clickable(
                    enabled = enabled,
                    role = Role.Button,
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                    onClick = onClick,
                )
                .padding(horizontal = twSpacing.sm, vertical = twSpacing.xs),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val labelStyle = if (enabled) TextStyle.Default else TextColors.Muted
        Text(variant = TextVariant.BodyMedium, textStyle = labelStyle) { label }
        Text(variant = TextVariant.BodySmall, textStyle = TextColors.Muted) { shortcut }
    }
}
