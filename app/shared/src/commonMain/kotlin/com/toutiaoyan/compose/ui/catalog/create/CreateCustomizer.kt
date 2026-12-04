@file:OptIn(androidx.compose.foundation.style.ExperimentalFoundationStyleApi::class)

package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.style.MutableStyleState
import androidx.compose.foundation.style.Style
import androidx.compose.foundation.style.fillWidth
import androidx.compose.foundation.style.styleable
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.composables.icons.lucide.Check
import com.composables.icons.lucide.Lock
import com.composables.icons.lucide.LockOpen
import com.composables.icons.lucide.Lucide
import com.composables.icons.lucide.Menu
import com.composables.icons.lucide.Redo
import com.composables.icons.lucide.Undo
import com.toutiaoyan.compose.tailwind.core.TwColors
import com.toutiaoyan.compose.tailwind.core.twSpacing
import com.toutiaoyan.compose.tailwind.style.ringShadow
import com.toutiaoyan.compose.ui.catalog.docs.CopyLabel
import com.toutiaoyan.compose.ui.catalog.docs.CREATE_PROFILE_FILENAME
import com.toutiaoyan.compose.ui.catalog.docs.DocIcon
import com.toutiaoyan.compose.ui.catalog.docs.sourceInstallations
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
import com.toutiaoyan.compose.ui.components.card.Card
import com.toutiaoyan.compose.ui.components.card.CardSize
import com.toutiaoyan.compose.ui.components.checkbox.Checkbox
import com.toutiaoyan.compose.ui.components.dialog.Dialog
import com.toutiaoyan.compose.ui.components.dialog.DialogContent
import com.toutiaoyan.compose.ui.components.dialog.DialogDescription
import com.toutiaoyan.compose.ui.components.dialog.DialogFooter
import com.toutiaoyan.compose.ui.components.dialog.DialogHeader
import com.toutiaoyan.compose.ui.components.dialog.DialogSize
import com.toutiaoyan.compose.ui.components.dialog.DialogTitle
import com.toutiaoyan.compose.ui.components.field.Field
import com.toutiaoyan.compose.ui.components.field.FieldError
import com.toutiaoyan.compose.ui.components.field.FieldGroup
import com.toutiaoyan.compose.ui.components.field.FieldLabel
import com.toutiaoyan.compose.ui.components.field.FieldSeparator
import com.toutiaoyan.compose.ui.components.icon.Icon
import com.toutiaoyan.compose.ui.components.icon.IconVariant
import com.toutiaoyan.compose.ui.components.input.Input
import com.toutiaoyan.compose.ui.components.overlay.AnchoredPopup
import com.toutiaoyan.compose.ui.components.overlay.PopupAlign
import com.toutiaoyan.compose.ui.components.overlay.PopupPlacement
import com.toutiaoyan.compose.ui.components.select.rememberSelectItemStyle
import com.toutiaoyan.compose.ui.components.text.Text
import com.toutiaoyan.compose.ui.components.text.TextColors
import com.toutiaoyan.compose.ui.components.text.TextVariant
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.theme.currentTheme
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import com.toutiaoyan.compose.ui.utils.clipboard.rememberCopyToClipboard

/**
 * Customizer matching ui.shadcn.com/create. [docked] places a horizontal bottom bar
 * (narrow viewports); otherwise a vertical left rail (desktop).
 *
 * The compact and rail layouts share settings and actions but use different scrolling axes.
 */
@Suppress("LongParameterList", "LongMethod")
@Composable
internal fun CreateCustomizer(
    configuration: CreateConfiguration,
    onConfigurationChange: (CreateConfiguration) -> Unit,
    lockedFields: Set<CreateShuffleField>,
    onToggleLock: (CreateShuffleField) -> Unit,
    onShuffle: () -> Unit,
    onUndo: (() -> Unit)?,
    onRedo: (() -> Unit)?,
    dialog: CreateDialog?,
    onDialogChange: (CreateDialog?) -> Unit,
    onToggleTheme: () -> Unit,
    modifier: Modifier = Modifier,
    docked: Boolean = false,
    railWidth: Dp = 192.dp,
) {
    var presetInput by remember { mutableStateOf("") }
    var invalidPreset by remember { mutableStateOf(false) }
    var showWebExport by remember { mutableStateOf(false) }
    var webProject by remember { mutableStateOf(CreateWebProject()) }
    val presetCode = "--preset ${configuration.toPresetCode()}"
    val snippet =
        """
        Theme(
            preset = StylePreset.${configuration.style.name},
            baseColor = BaseColor.${configuration.baseColor.name},
            accent = Accent.${configuration.accent.name},
            baseRadius = Radius(${configuration.radiusDp}.dp),
        ) {
            // your content
        }
        """.trimIndent()
    val presetCopy = rememberCopyToClipboard(presetCode)
    val codeCopy = rememberCopyToClipboard(snippet)
    val requestReset = { onDialogChange(CreateDialog.Reset) }
    val settingsModifier = modifier.onKeyEvent { event ->
        // Only the settings card handles these shortcuts. Its preview and dialogs
        // are separate focus roots, so editors retain their own undo and typing.
        if (event.type != KeyEventType.KeyDown || event.isAltPressed || dialog != null) return@onKeyEvent false
        val accelerator = event.isCtrlPressed || event.isMetaPressed
        val action =
            when {
                accelerator && event.key == Key.Z -> if (event.isShiftPressed) onRedo else onUndo
                event.isCtrlPressed && event.key == Key.Y -> onRedo
                !accelerator && event.isShiftPressed && event.key == Key.R -> requestReset
                else -> null
            }
        action?.invoke()
        action != null
    }

    Theme(
        preset = configuration.style,
        baseColor = configuration.baseColor,
        accent = configuration.accent,
        isDark = true,
    ) {
        // customizer.tsx: dark Card size=sm rounded-2xl bg-card/90
        val glassCard = currentTheme.colors.card.copy(alpha = 0.9f)
        Card(
            modifier =
                if (docked) {
                    settingsModifier.fillMaxWidth()
                } else {
                    // --customizer-width: --spacing(48|56)
                    settingsModifier.width(railWidth)
                },
            size = CardSize.Sm,
            style =
                Style {
                    shape(RoundedCornerShape(16.dp))
                    background(glassCard)
                },
        ) {
            if (docked) {
                Column(
                    modifier =
                        Modifier
                            .fillMaxWidth()
                            .padding(twSpacing.md),
                    verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
                ) {
                    Row(
                        modifier =
                            Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
                    ) {
                        Button(
                            onClick = { onDialogChange(CreateDialog.Commands) },
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                        ) {
                            Text { "Actions" }
                        }
                        CreateCustomizerPickers(
                            configuration = configuration,
                            onConfigurationChange = onConfigurationChange,
                            compact = true,
                            lockedFields = lockedFields,
                            onToggleLock = onToggleLock,
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        // copy-preset / open-preset / random-button: compact outline density
                        Button(
                            onClick = presetCopy.copy,
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                            modifier = Modifier.weight(1f),
                        ) {
                            CopyLabel(presetCopy.justCopied, "Copy Preset")
                        }
                        Button(
                            onClick = { onDialogChange(CreateDialog.OpenPreset) },
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                        ) {
                            Text { "Open" }
                        }
                        Button(
                            onClick = onShuffle,
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                        ) {
                            Text { "Shuffle" }
                        }
                        Button(
                            onClick = { onDialogChange(CreateDialog.GetCode) },
                            size = ButtonSize.Sm,
                        ) {
                            Text { "Get Code" }
                        }
                    }
                }
            } else {
                Column(
                    modifier =
                        Modifier
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .padding(twSpacing.md),
                    verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
                ) {
                    // main-menu.tsx in CardHeader with border-b
                    var menuOpen by remember { mutableStateOf(false) }
                    Column {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(bottom = twSpacing.sm),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Box(Modifier.weight(1f)) {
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
                                        MainMenuItem("Undo", "Ctrl/⌘Z", enabled = onUndo != null) {
                                            menuOpen = false
                                            onUndo?.invoke()
                                        }
                                        MainMenuItem("Redo", "Ctrl/⌘⇧Z", enabled = onRedo != null) {
                                            menuOpen = false
                                            onRedo?.invoke()
                                        }
                                        FieldSeparator()
                                        MainMenuItem("Reset", "⇧R") {
                                            menuOpen = false
                                            requestReset()
                                        }
                                    }
                                }
                            }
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

                    CreateCustomizerPickers(
                        configuration = configuration,
                        onConfigurationChange = onConfigurationChange,
                        compact = false,
                        lockedFields = lockedFields,
                        onToggleLock = onToggleLock,
                    )

                    Column(
                        modifier = Modifier.padding(top = twSpacing.sm),
                        verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
                    ) {
                        // Outer fillMaxWidth grows the min-touch hit box; chrome needs
                        // Style { fillWidth() } so the painted background matches.
                        val fullWidth = Style { fillWidth() }
                        Button(
                            onClick = presetCopy.copy,
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                            modifier = Modifier.fillMaxWidth(),
                            style = fullWidth,
                        ) {
                            CopyLabel(presetCopy.justCopied, "Copy Preset")
                        }
                        Button(
                            onClick = { onDialogChange(CreateDialog.OpenPreset) },
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                            modifier = Modifier.fillMaxWidth(),
                            style = fullWidth,
                        ) {
                            Text { "Open Preset" }
                        }
                        Button(
                            onClick = onShuffle,
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                            modifier = Modifier.fillMaxWidth(),
                            style = fullWidth,
                        ) {
                            Text { "Shuffle" }
                        }
                        Button(
                            onClick = requestReset,
                            variant = ButtonVariant.Ghost,
                            size = ButtonSize.Sm,
                            modifier = Modifier.fillMaxWidth(),
                            style = fullWidth,
                        ) {
                            Text { "Reset" }
                        }
                        Button(
                            onClick = { onDialogChange(CreateDialog.Commands) },
                            variant = ButtonVariant.Outline,
                            size = ButtonSize.Sm,
                            modifier = Modifier.fillMaxWidth(),
                            style = fullWidth,
                        ) {
                            Text { "Command Palette" }
                        }
                        Button(
                            onClick = { onDialogChange(CreateDialog.GetCode) },
                            size = ButtonSize.Sm,
                            modifier = Modifier.fillMaxWidth(),
                            style = fullWidth,
                        ) {
                            Text { "Get Code" }
                        }
                    }
                }
            }
        }
    }

    AlertDialog(open = dialog == CreateDialog.Reset, onOpenChange = { if (!it) onDialogChange(null) }) {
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
                    onClick = {
                        onConfigurationChange(configuration.resetDesign())
                        webProject = webProject.copy(template = CreateWebTemplate.Next, monorepo = false)
                    },
                )
            }
            LaunchedEffect(Unit) { cancelFocus.requestFocus() }
        }
    }

    Dialog(
        open = dialog == CreateDialog.OpenPreset,
        onOpenChange = {
            if (!it) {
                presetInput = ""
                invalidPreset = false
                onDialogChange(null)
            }
        },
    ) {
        DialogContent {
            DialogHeader {
                DialogTitle("Open Preset")
                DialogDescription("Paste a preset code to load a saved configuration.")
            }
            FieldGroup(modifier = Modifier.padding(top = twSpacing.md)) {
                Field(invalid = invalidPreset) {
                    FieldLabel("Preset")
                    Input(
                        value = presetInput,
                        onValueChange = {
                            presetInput = it
                            invalidPreset = false
                        },
                        invalid = invalidPreset,
                        placeholder = "Paste a shadcn or Compose Foundation preset",
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (invalidPreset) FieldError("Enter a supported preset code.")
                }
            }
            DialogFooter(modifier = Modifier.padding(top = twSpacing.md)) {
                Button(
                    onClick = {
                        presetInput = ""
                        invalidPreset = false
                        onDialogChange(null)
                    },
                    variant = ButtonVariant.Outline,
                ) {
                    Text { "Cancel" }
                }
                Button(
                    onClick = {
                        val next = CreateConfiguration.fromPresetCode(presetInput, configuration.componentBase)
                        if (next == null) {
                            invalidPreset = true
                        } else {
                            onConfigurationChange(next)
                            onDialogChange(null)
                            presetInput = ""
                        }
                    },
                ) {
                    Text { "Open" }
                }
            }
        }
    }

    Dialog(open = dialog == CreateDialog.GetCode, onOpenChange = { if (!it) onDialogChange(null) }) {
        DialogContent {
            Column(
                modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
            ) {
                DialogHeader {
                    DialogTitle("Get Code")
                    DialogDescription("Copy the current preset or install it with the component registry.")
                }
                FlowRow(
                    modifier = Modifier.selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
                    verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
                ) {
                    Button(
                        onClick = { showWebExport = false },
                        modifier = Modifier.semantics { selected = !showWebExport },
                        variant = if (showWebExport) ButtonVariant.Outline else ButtonVariant.Default,
                    ) { Text { "Native Registry" } }
                    Button(
                        onClick = { showWebExport = true },
                        modifier = Modifier.semantics { selected = showWebExport },
                        variant = if (showWebExport) ButtonVariant.Default else ButtonVariant.Outline,
                    ) { Text { "shadcn Web" } }
                }
                if (showWebExport) {
                    CreateWebProjectExport(configuration, webProject) { webProject = it }
                } else {
                    CreateRegistryExport(configuration)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
                        verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
                    ) {
                        Button(onClick = presetCopy.copy, variant = ButtonVariant.Outline) {
                            CopyLabel(presetCopy.justCopied, "Copy Compose Preset")
                        }
                        Button(onClick = codeCopy.copy) {
                            CopyLabel(codeCopy.justCopied, "Copy Kotlin Theme")
                        }
                    }
                }
                DialogFooter(modifier = Modifier.padding(top = twSpacing.md)) {
                    Button(onClick = { onDialogChange(null) }, variant = ButtonVariant.Outline) {
                        Text { "Close" }
                    }
                }
            }
        }
    }
}

@Composable
private fun CreateWebProjectExport(
    configuration: CreateConfiguration,
    project: CreateWebProject,
    onChange: (CreateWebProject) -> Unit,
) {
    val command = project.command(configuration)
    val commandCopy = rememberCopyToClipboard(command.orEmpty())
    val preset = configuration.toOfficialPresetCode()
    val presetCopy = rememberCopyToClipboard(preset.orEmpty())
    Column(verticalArrangement = Arrangement.spacedBy(twSpacing.sm), modifier = Modifier.padding(top = twSpacing.md)) {
        PresetSelectorRow(
            label = "Template",
            value = project.template.label,
            options = CreateWebTemplate.entries,
            onValueChange = { onChange(project.changeTemplate(it)) },
            optionLabel = { it.label },
            swatch = {},
        )
        PresetSelectorRow(
            label = "Package manager",
            value = project.packageManager.label,
            options = CreatePackageManager.entries,
            onValueChange = { onChange(project.copy(packageManager = it)) },
            optionLabel = { it.label },
            swatch = {},
        )
        Checkbox(
            text = "Monorepo",
            checked = project.monorepo && project.template.supportsMonorepo,
            onCheckedChange = { onChange(project.copy(monorepo = it)) },
            enabled = project.template.supportsMonorepo,
        )
        Checkbox(text = "Right to left", checked = project.rtl, onCheckedChange = { onChange(project.copy(rtl = it)) })
        Checkbox(
            text = "Pointer cursor",
            checked = project.pointer,
            onCheckedChange = { onChange(project.copy(pointer = it)) },
        )
        if (command == null) {
            Text(variant = TextVariant.BodySmall, textStyle = TextColors.Muted) {
                "Select shadcn-compatible fonts, radius and menu accent to export a web preset."
            }
        }
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
            verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
        ) {
            Button(onClick = presetCopy.copy, enabled = preset != null, variant = ButtonVariant.Outline) {
                CopyLabel(presetCopy.justCopied, "Copy shadcn Preset")
            }
            Button(onClick = commandCopy.copy, enabled = command != null) {
                CopyLabel(commandCopy.justCopied, "Copy Init Command")
            }
        }
    }
}

@Composable
private fun CreateRegistryExport(configuration: CreateConfiguration) {
    val installs = remember { sourceInstallations("theme", includeCreateProfile = true) }
    var target by remember { mutableStateOf(RegistryProfileTarget.ComposeMultiplatform) }
    val installation = installs[target.ordinal]
    val profile =
        remember(configuration, target) {
            createRegistryProfile(
                target = target,
                style = configuration.style,
                baseColor = configuration.baseColor,
                accent = configuration.accent,
                radiusDp = configuration.radiusDp.takeUnless { configuration.effectiveRadius == "Default" },
            )
        }
    val profileCopy = rememberCopyToClipboard(profile)
    val commandCopy = rememberCopyToClipboard(installation.code)
    Column(verticalArrangement = Arrangement.spacedBy(twSpacing.sm), modifier = Modifier.padding(top = twSpacing.md)) {
        PresetSelectorRow(
            label = "Registry target",
            value = installation.title,
            options = RegistryProfileTarget.entries,
            onValueChange = { target = it },
            optionLabel = { installs[it.ordinal].title },
            swatch = {},
        )
        Text(variant = TextVariant.BodySmall) {
            "Save the registry JSON as $CREATE_PROFILE_FILENAME in your project root."
        }
        Text(variant = TextVariant.BodySmall, textStyle = TextColors.Muted) {
            if (target == RegistryProfileTarget.SwiftUI) {
                "Apply .shadcnTheme(.createPreset) for style and radius."
            } else {
                "Wrap your root content in ComposeFoundationPreset for style, colors and radius."
            }
        }
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
            verticalArrangement = Arrangement.spacedBy(twSpacing.sm),
        ) {
            Button(onClick = profileCopy.copy, variant = ButtonVariant.Outline) {
                CopyLabel(profileCopy.justCopied, "Copy Registry JSON")
            }
            Button(onClick = commandCopy.copy, variant = ButtonVariant.Outline) {
                CopyLabel(commandCopy.justCopied, "Copy Install Command")
            }
        }
    }
}

// Each section of the configuration is declared in its navigation order.
@Suppress("LongMethod", "CyclomaticComplexMethod")
@Composable
private fun CreateCustomizerPickers(
    configuration: CreateConfiguration,
    onConfigurationChange: (CreateConfiguration) -> Unit,
    compact: Boolean,
    lockedFields: Set<CreateShuffleField>,
    onToggleLock: (CreateShuffleField) -> Unit,
) {
    fun pickerLock(field: CreateShuffleField) = PickerLock(field in lockedFields) { onToggleLock(field) }

    val stylePreset = configuration.style
    val baseColor = configuration.baseColor
    val accent = configuration.accent
    val chartColor = configuration.chartColor
    val radius = configuration.effectiveRadius
    val rowModifier = if (compact) Modifier.width(144.dp) else Modifier.fillMaxWidth()
    val popupPlacement =
        when {
            compact -> PopupPlacement.Top
            LocalLayoutDirection.current == LayoutDirection.Rtl -> PopupPlacement.Start
            else -> PopupPlacement.End
        }
    val popupAlign = if (compact) PopupAlign.Center else PopupAlign.Start

    PresetSelectorRow(
        label = "Style",
        lock = pickerLock(CreateShuffleField.Style),
        value = stylePreset.label,
        options = StylePreset.entries,
        onValueChange = { onConfigurationChange(configuration.copy(style = it)) },
        optionLabel = { it.label },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            Box(
                modifier =
                    Modifier
                        .size(20.dp)
                        .background(
                            currentTheme.colors.foreground,
                            RoundedCornerShape(stylePreset.radius.sm),
                        ),
            )
        },
    )
    if (!compact) FieldSeparator()
    PresetSelectorRow(
        label = "Base Color",
        lock = pickerLock(CreateShuffleField.BaseColor),
        value = baseColor.label,
        options = BaseColor.entries,
        onValueChange = { onConfigurationChange(configuration.changeBase(it)) },
        optionLabel = { it.label },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            Box(modifier = Modifier.size(16.dp).background(baseColor.dark.mutedForeground, CircleShape))
        },
    )
    PresetSelectorRow(
        label = "Theme",
        lock = pickerLock(CreateShuffleField.Accent),
        value = if (accent == Accent.Base) baseColor.label else accent.label,
        options = Accent.entries,
        onValueChange = { onConfigurationChange(configuration.copy(accent = it)) },
        optionLabel = { if (it == Accent.Base) baseColor.label else it.label },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            val swatch = chartColorSwatch(if (accent == Accent.Base) baseColor.label else accent.label)
            Box(modifier = Modifier.size(16.dp).background(swatch, CircleShape))
        },
    )
    PresetSelectorRow(
        label = "Chart Color",
        lock = pickerLock(CreateShuffleField.ChartColor),
        value = chartColor,
        options = chartColors(baseColor),
        onValueChange = { onConfigurationChange(configuration.copy(chartColor = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            Box(modifier = Modifier.size(16.dp).background(chartColorSwatch(chartColor), CircleShape))
        },
    )
    if (!compact) FieldSeparator()
    PresetSelectorRow(
        label = "Heading",
        lock = pickerLock(CreateShuffleField.HeadingFont),
        value = configuration.headingFont,
        options = HEADING_FONTS,
        onValueChange = { onConfigurationChange(configuration.copy(headingFont = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            Text(variant = TextVariant.LabelLarge, textStyle = TextColors.Muted) { "Aa" }
        },
    )
    PresetSelectorRow(
        label = "Font",
        lock = pickerLock(CreateShuffleField.BodyFont),
        value = configuration.bodyFont,
        options = BODY_FONTS,
        onValueChange = { onConfigurationChange(configuration.copy(bodyFont = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            Text(variant = TextVariant.LabelLarge, textStyle = TextColors.Muted) { "Aa" }
        },
    )
    if (!compact) FieldSeparator()
    PresetSelectorRow(
        label = "Icon Library",
        lock = pickerLock(CreateShuffleField.IconLibrary),
        value = configuration.iconLibrary,
        options = ICON_LIBRARIES,
        onValueChange = { onConfigurationChange(configuration.copy(iconLibrary = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {},
    )
    PresetSelectorRow(
        label = "Radius",
        lock = pickerLock(CreateShuffleField.Radius),
        value = radius,
        options = RADII,
        onValueChange = { onConfigurationChange(configuration.copy(radius = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        enabled = !configuration.isRadiusFixed,
        optionEnabled = configuration::canChooseRadius,
        swatch = {
            Box(
                modifier =
                    Modifier
                        .size(20.dp)
                        .background(
                            currentTheme.colors.foreground,
                            RoundedCornerShape(
                                when (radius) {
                                    "None" -> 0.dp
                                    "Small" -> 4.dp
                                    "Medium" -> 8.dp
                                    "Large" -> 12.dp
                                    "Full" -> 999.dp
                                    else -> 8.dp // Default ≈ TwRadiusScale.md at --radius 10px
                                },
                            ),
                        ),
            )
        },
    )
    if (!compact) FieldSeparator()
    PresetSelectorRow(
        label = "Menu",
        lock = pickerLock(CreateShuffleField.MenuColor),
        value = configuration.menuColor,
        options = MENU_COLORS,
        onValueChange = { onConfigurationChange(configuration.copy(menuColor = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {},
    )
    PresetSelectorRow(
        label = "Menu Accent",
        lock = pickerLock(CreateShuffleField.MenuAccent),
        value = configuration.effectiveMenuAccent,
        options = MENU_ACCENTS,
        onValueChange = { onConfigurationChange(configuration.copy(menuAccent = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        optionEnabled = configuration::canChooseMenuAccent,
        swatch = {},
    )
    PresetSelectorRow(
        label = "Base",
        value = configuration.componentBase,
        options = COMPONENT_BASES,
        onValueChange = { onConfigurationChange(configuration.copy(componentBase = it)) },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {},
    )
}

private data class PickerLock(val locked: Boolean, val toggle: () -> Unit)

private val CreatePickerMaxHeight = 384.dp // The upstream picker uses the spacing-96 height cap.

@Suppress("LongMethod", "LongParameterList")
@Composable
private fun <T> PresetSelectorRow(
    label: String,
    value: String,
    options: List<T>,
    onValueChange: (T) -> Unit,
    optionLabel: (T) -> String,
    modifier: Modifier = Modifier,
    swatch: @Composable () -> Unit,
    optionSwatch: (@Composable (T) -> Unit)? = null,
    enabled: Boolean = true,
    optionEnabled: (T) -> Boolean = { true },
    lock: PickerLock? = null,
    placement: PopupPlacement = PopupPlacement.Bottom,
    align: PopupAlign = PopupAlign.Start,
) {
    var open by remember { mutableStateOf(false) }
    val interactionSource = remember { MutableInteractionSource() }
    // picker.tsx PickerTrigger: rounded-lg + ring-foreground/10; lock absolute (style-picker.tsx)
    val triggerShape = RoundedCornerShape(10.dp)

    Box(modifier = modifier.fillMaxWidth()) {
        Row(
            modifier =
                Modifier
                    .fillMaxWidth()
                    .border(1.dp, currentTheme.colors.foreground.copy(alpha = 0.10f), triggerShape)
                    .clickable(
                        enabled = enabled,
                        interactionSource = interactionSource,
                        indication = null,
                        role = Role.Button,
                    ) { open = true }
                    // room for lock (right-8) + swatch (right-2.5)
                    .padding(start = 10.dp, end = 36.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(variant = TextVariant.LabelSmall, textStyle = TextColors.Muted) { label }
                Text(variant = TextVariant.TitleSmall) { value }
            }
        }

        // style-picker: absolute top-1/2 right-2.5 swatch
        Box(
            modifier =
                Modifier
                    .align(Alignment.CenterEnd)
                    .padding(end = 10.dp),
        ) {
            swatch()
        }

        // lock-button.tsx: absolute top-1/2 right-8, size-4 hit target
        if (lock != null) {
            Button(
                onClick = lock.toggle,
                variant = ButtonVariant.Ghost,
                size = ButtonSize.IconXs,
                modifier =
                    Modifier
                        .align(Alignment.CenterEnd)
                        .padding(end = 32.dp),
            ) {
                Icon(
                    if (lock.locked) Lucide.Lock else Lucide.LockOpen,
                    variant = IconVariant.Small,
                    contentDescription = if (lock.locked) "Unlock $label for shuffle" else "Lock $label for shuffle",
                )
            }
        }

        AnchoredPopup(open = open && enabled, onDismissRequest = { open = false }, placement = placement, align = align) {
            CreateSettingsPanel(
                Modifier.widthIn(min = 140.dp, max = 280.dp).heightIn(max = CreatePickerMaxHeight).selectableGroup(),
            ) {
                options.forEach { option ->
                    val isSelected = optionLabel(option) == value
                    val itemInteractionSource = remember { MutableInteractionSource() }
                    val itemStyleState = remember { MutableStyleState(itemInteractionSource) }
                    Row(
                        modifier =
                            Modifier
                                .fillMaxWidth()
                                .selectable(
                                    selected = isSelected,
                                    enabled = optionEnabled(option),
                                    interactionSource = itemInteractionSource,
                                    indication = null,
                                    role = Role.RadioButton,
                                ) {
                                    onValueChange(option)
                                    open = false
                                }
                                .styleable(itemStyleState, rememberSelectItemStyle()),
                        horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (optionSwatch != null) {
                            optionSwatch(option)
                        }
                        Text(
                            modifier = Modifier.weight(1f),
                            variant = TextVariant.BodySmall,
                        ) { optionLabel(option) }
                        Box(modifier = Modifier.size(currentTheme.icons.smallSize)) {
                            if (isSelected) {
                                DocIcon(Lucide.Check)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CreateSettingsPanel(
    modifier: Modifier,
    content: @Composable () -> Unit,
) {
    val panelState = remember { MutableStyleState(MutableInteractionSource()) }
    val panelStyle =
        remember {
            Style {
                shape(RoundedCornerShape(12.dp))
                background(TwColors.neutral800.copy(alpha = 0.9f))
                dropShadow(ringShadow(TwColors.neutral700.copy(alpha = 0.5f)))
            }
        }
    Column(
        modifier =
            Modifier
                .padding(1.dp)
                .then(modifier)
                .styleable(panelState, panelStyle)
                .verticalScroll(rememberScrollState())
                .padding(6.dp),
    ) { content() }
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
