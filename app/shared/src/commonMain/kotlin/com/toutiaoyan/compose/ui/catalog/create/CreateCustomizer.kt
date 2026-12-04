@file:OptIn(androidx.compose.foundation.style.ExperimentalFoundationStyleApi::class)

package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.foundation.style.contentPadding
import androidx.compose.foundation.style.fillWidth
import androidx.compose.foundation.style.focused
import androidx.compose.foundation.style.styleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.composables.icons.lucide.Check
import com.composables.icons.lucide.Lock
import com.composables.icons.lucide.LockOpen
import com.composables.icons.lucide.Lucide
import com.toutiaoyan.compose.tailwind.core.TwColors
import com.toutiaoyan.compose.tailwind.core.TwTextSize
import com.toutiaoyan.compose.tailwind.core.twSpacing
import com.toutiaoyan.compose.tailwind.style.ringShadow
import com.toutiaoyan.compose.ui.catalog.docs.CopyLabel
import com.toutiaoyan.compose.ui.catalog.docs.CREATE_PROFILE_FILENAME
import com.toutiaoyan.compose.ui.catalog.docs.DocIcon
import com.toutiaoyan.compose.ui.catalog.docs.sourceInstallations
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
import com.toutiaoyan.compose.ui.components.text.Text
import com.toutiaoyan.compose.ui.components.text.TextColors
import com.toutiaoyan.compose.ui.components.text.TextVariant
import com.toutiaoyan.compose.ui.styles.disabledDim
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
    onSettingChange: (CreatePreviewOverride) -> Unit,
    onPreviewChange: (CreatePreviewOverride?) -> Unit,
    lockedFields: Set<CreateShuffleField>,
    onToggleLock: (CreateShuffleField) -> Unit,
    onShuffle: () -> Unit,
    historyActions: CreateHistoryActions,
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
    val settingsModifier = modifier.createSettingsShortcuts(dialog != null, historyActions, requestReset)
    val previewIsDark = currentTheme.isDark
    val pickerLock: (CreateShuffleField) -> PickerLock = { field ->
        PickerLock(field in lockedFields) { onToggleLock(field) }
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
                            onSettingChange = onSettingChange,
                            layout = CreatePickerLayout(compact = true, previewIsDark = previewIsDark),
                            onPreviewChange = null,
                            pickerLock = pickerLock,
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
                    CreateMenuHeader(historyActions, onShuffle, onToggleTheme, onDialogChange)

                    CreateCustomizerPickers(
                        configuration = configuration,
                        onSettingChange = onSettingChange,
                        layout = CreatePickerLayout(compact = false, previewIsDark = previewIsDark),
                        onPreviewChange = onPreviewChange.takeIf { dialog == null },
                        pickerLock = pickerLock,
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

    CreateResetConfirmation(open = dialog == CreateDialog.Reset, onDismiss = { onDialogChange(null) }) {
        onConfigurationChange(configuration.resetDesign())
        webProject = webProject.copy(template = CreateWebTemplate.Next, monorepo = false)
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
                "Apply .shadcnTheme(.createPreset) for style, colors and radius."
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

private data class CreatePickerLayout(val compact: Boolean, val previewIsDark: Boolean)

private enum class CreateMenuChoice(val label: String, val group: String) {
    Default("Default", "Color"),
    Inverted("Inverted", "Color"),
    Solid("Solid", "Appearance"),
    Translucent("Translucent", "Appearance"),
    ;

    fun isSelected(menu: String): Boolean =
        when (this) {
            Default, Inverted -> menu.startsWith("$label / ")
            Solid, Translucent -> menu.endsWith(" / $label")
        }

    fun applyTo(menu: String): String =
        when (this) {
            Default, Inverted -> "$label / ${menu.substringAfter(" / ")}"
            Solid, Translucent -> "${menu.substringBefore(" / ")} / $label"
        }
}

// Each section of the configuration is declared in its navigation order.
@Suppress("LongMethod", "CyclomaticComplexMethod")
@Composable
private fun CreateCustomizerPickers(
    configuration: CreateConfiguration,
    onSettingChange: (CreatePreviewOverride) -> Unit,
    onPreviewChange: ((CreatePreviewOverride?) -> Unit)?,
    layout: CreatePickerLayout,
    pickerLock: (CreateShuffleField) -> PickerLock,
) {
    val compact = layout.compact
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

    fun <T : Any> changes(update: CreateConfiguration.(T) -> CreateConfiguration): CreateOptionChanges<T> =
        CreateOptionChanges(
            commit = { option -> onSettingChange { update(option) } },
            preview =
                onPreviewChange?.let { show ->
                    { value -> show(value?.let { option -> { update(option) } }) }
                },
        )

    val styleChanges = changes<StylePreset> { copy(style = it) }
    val baseChanges = changes<BaseColor> { changeBase(it) }
    val accentChanges = changes<Accent> { copy(accent = it) }
    val chartChanges = changes<String> { copy(chartColor = it) }
    val headingChanges = changes<String> { copy(headingFont = it) }
    val bodyChanges = changes<String> { copy(bodyFont = it) }
    val iconsChanges = changes<String> { copy(iconLibrary = it) }
    val radiusChanges = changes<String> { copy(radius = it) }
    val menuChanges = changes<CreateMenuChoice> { copy(menuColor = it.applyTo(menuColor)) }
    val menuAccentChanges = changes<String> { copy(menuAccent = it) }

    PresetSelectorRow(
        label = "Style",
        lock = pickerLock(CreateShuffleField.Style),
        value = stylePreset.label,
        options = StylePreset.entries,
        onValueChange = styleChanges.commit,
        onPreviewChange = styleChanges.preview,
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
        onValueChange = baseChanges.commit,
        onPreviewChange = baseChanges.preview,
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
        onValueChange = accentChanges.commit,
        onPreviewChange = accentChanges.preview,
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
        onValueChange = chartChanges.commit,
        onPreviewChange = chartChanges.preview,
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {
            Box(modifier = Modifier.size(16.dp).background(chartColorSwatch(chartColor), CircleShape))
        },
    )
    if (!compact) FieldSeparator()

    fun headingOptionLabel(font: String): String =
        if (font == INHERIT_HEADING_FONT) "${configuration.bodyFont} (Body font)" else font

    PresetSelectorRow(
        label = "Heading",
        lock = pickerLock(CreateShuffleField.HeadingFont),
        value = headingOptionLabel(configuration.headingFont),
        displayValue = configuration.resolvedHeadingFont,
        options = HEADING_FONTS,
        onValueChange = headingChanges.commit,
        onPreviewChange = headingChanges.preview,
        optionLabel = ::headingOptionLabel,
        optionGroup = ::createFontOptionGroup,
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
        onValueChange = bodyChanges.commit,
        onPreviewChange = bodyChanges.preview,
        optionLabel = { it },
        optionGroup = ::createFontOptionGroup,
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
        onValueChange = iconsChanges.commit,
        onPreviewChange = iconsChanges.preview,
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
        onValueChange = radiusChanges.commit,
        onPreviewChange = radiusChanges.preview,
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
        options = CreateMenuChoice.entries,
        onValueChange = menuChanges.commit,
        onPreviewChange = menuChanges.preview,
        optionLabel = { it.label },
        optionGroup = { it.group },
        optionEnabled = { !layout.previewIsDark || it != CreateMenuChoice.Inverted },
        optionSelected = { it.isSelected(configuration.menuColor) },
        separateSelectionGroups = true,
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
        onValueChange = menuAccentChanges.commit,
        onPreviewChange = menuAccentChanges.preview,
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
        dismissOnSelection = compact,
        onValueChange = { base -> onSettingChange { copy(componentBase = base) } },
        optionLabel = { it },
        modifier = rowModifier,
        placement = popupPlacement,
        align = popupAlign,
        swatch = {},
    )
}

private data class CreateOptionChanges<T>(
    val commit: (T) -> Unit,
    val preview: ((T?) -> Unit)?,
)

internal data class PickerLock(val locked: Boolean, val toggle: () -> Unit)

@Suppress("LongMethod", "LongParameterList")
@Composable
internal fun <T> PresetSelectorRow(
    label: String,
    value: String,
    options: List<T>,
    onValueChange: (T) -> Unit,
    optionLabel: (T) -> String,
    modifier: Modifier = Modifier,
    swatch: @Composable () -> Unit,
    optionSwatch: (@Composable (T) -> Unit)? = null,
    displayValue: String = value,
    optionGroup: (T) -> String? = { null },
    onPreviewChange: ((T?) -> Unit)? = null,
    dismissOnSelection: Boolean = onPreviewChange == null,
    enabled: Boolean = true,
    optionEnabled: (T) -> Boolean = { true },
    optionSelected: (T) -> Boolean = { optionLabel(it) == value },
    separateSelectionGroups: Boolean = false,
    lock: PickerLock? = null,
    placement: PopupPlacement = PopupPlacement.Bottom,
    align: PopupAlign = PopupAlign.Start,
) {
    var open by remember { mutableStateOf(false) }
    val keyboard = remember { CreatePickerKeyboard() }
    val popupOpen = open && enabled
    val optionGroups = options.groupBy(optionGroup)
    val enabledOptions = optionGroups.values.flatten().filter(optionEnabled)
    val preview = rememberCreatePickerPreview<T>(popupOpen, enabledOptions, onPreviewChange)
    val close: (CreatePickerKeyboard.Exit) -> Unit = { dismissal ->
        preview?.clear()
        keyboard.close(dismissal) { open = false }
    }

    fun select(
        option: T,
        dismissal: CreatePickerKeyboard.Exit,
    ) {
        preview?.clear()
        onValueChange(option)
        if (dismissOnSelection) close(dismissal)
    }
    keyboard.Focus(popupOpen, enabledOptions.map(optionLabel))
    val interactionSource = remember { MutableInteractionSource() }
    val sideBySide = placement == PopupPlacement.Start || placement == PopupPlacement.End
    val panelWidth = if (sideBySide) Modifier.width(twSpacing.scale52) else Modifier.widthIn(min = 140.dp, max = 280.dp)
    val triggerFocused by interactionSource.collectIsFocusedAsState()
    val colors = currentTheme.colors
    val triggerBorder = if (triggerFocused && !popupOpen) colors.ring else colors.foreground.copy(alpha = 0.10f)
    // picker.tsx PickerTrigger: rounded-lg + ring-foreground/10; lock absolute (style-picker.tsx)
    val triggerShape = RoundedCornerShape(10.dp)

    Box(modifier = modifier.fillMaxWidth()) {
        Row(
            modifier =
                Modifier
                    .fillMaxWidth()
                    .border(1.dp, triggerBorder, triggerShape)
                    .then(keyboard.triggerModifier(enabled, popupOpen) { open = true })
                    .clickable(
                        enabled = enabled,
                        interactionSource = interactionSource,
                        indication = null,
                        role = Role.Button,
                    ) { keyboard.openWithPointer { open = true } }
                    .semantics { stateDescription = if (popupOpen) "Expanded" else "Collapsed" }
                    // room for lock (right-8) + swatch (right-2.5)
                    .padding(start = 10.dp, end = 36.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(variant = TextVariant.LabelSmall, textStyle = TextColors.Muted) { label }
                Text(variant = TextVariant.TitleSmall) { displayValue }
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

        AnchoredPopup(
            open = popupOpen,
            onDismissRequest = { close(CreatePickerKeyboard.Exit.Pointer) },
            focusable = popupOpen,
            placement = placement,
            align = align,
            offset = if (sideBySide) twSpacing.scale5 else twSpacing.scale1,
            alignOffset = if (sideBySide) twSpacing.scale2 else 0.dp,
        ) {
            CreatePickerPopup(
                groups = optionGroups,
                panelWidth = panelWidth,
                open = popupOpen,
                optionLabel = optionLabel,
                optionEnabled = optionEnabled,
                optionSelected = optionSelected,
                separateSelectionGroups = separateSelectionGroups,
                optionSwatch = optionSwatch,
                keyboard = keyboard,
                preview = preview,
                close = close,
                select = ::select,
            )
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun <T> CreatePickerPopup(
    groups: Map<String?, List<T>>,
    panelWidth: Modifier,
    open: Boolean,
    optionLabel: (T) -> String,
    optionEnabled: (T) -> Boolean,
    optionSelected: (T) -> Boolean,
    separateSelectionGroups: Boolean,
    optionSwatch: (@Composable (T) -> Unit)?,
    keyboard: CreatePickerKeyboard,
    preview: CreatePickerPreview<T>?,
    close: (CreatePickerKeyboard.Exit) -> Unit,
    select: (T, CreatePickerKeyboard.Exit) -> Unit,
) {
    val optionsByLabel = groups.values.flatten().associateBy(optionLabel)
    val optionStyle = createPickerOptionStyle()
    val groupModifier = if (separateSelectionGroups) Modifier else Modifier.selectableGroup()
    CreateSettingsPanel(
        modifier =
            keyboard
                .panelModifier(optionsByLabel.keys.toList(), close) { selected ->
                    optionsByLabel[selected]?.takeIf(optionEnabled)?.let {
                        select(it, CreatePickerKeyboard.Exit.ReturnToTrigger)
                    }
                }.then(preview?.clearOnPointerExit() ?: Modifier)
                .then(panelWidth)
                .heightIn(max = twSpacing.scale96)
                .then(groupModifier),
    ) {
        CreatePickerOptionGroups(groups, separateSelectionGroups) { option ->
            val itemLabel = optionLabel(option)
            val itemEnabled = optionEnabled(option)
            val isSelected = optionSelected(option)
            val interaction = remember { MutableInteractionSource() }
            val itemFocus = keyboard.optionModifier(itemLabel, itemEnabled, open, interaction)
            val styleState = remember { MutableStyleState(interaction) }
            val previewModifier =
                if (itemEnabled) {
                    preview?.previewOnHighlight(option) {
                        keyboard.highlightOption(itemLabel)
                    } ?: Modifier
                } else {
                    Modifier
                }
            Row(
                modifier =
                    Modifier
                        .fillMaxWidth()
                        .then(previewModifier)
                        .then(itemFocus)
                        .selectable(
                            selected = isSelected,
                            enabled = open && itemEnabled,
                            interactionSource = interaction,
                            indication = null,
                            role = Role.RadioButton,
                        ) {
                            select(option, CreatePickerKeyboard.Exit.Pointer)
                        }.styleable(styleState, optionStyle),
                horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CreatePickerOptionContent(itemLabel, isSelected) { optionSwatch?.invoke(option) }
            }
        }
    }
}

@Composable
private fun createPickerOptionStyle(): Style {
    val optionSpacing = twSpacing
    return Style {
        shape(RoundedCornerShape(optionSpacing.scale2))
        contentPadding(horizontal = optionSpacing.scale2, vertical = optionSpacing.scale1p5)
        contentColor(TwColors.neutral100)
        focused { background(TwColors.neutral700.copy(alpha = 0.8f)) }
        disabledDim()
    }
}

@Composable
private fun <T> CreatePickerOptionGroups(
    groups: Map<String?, List<T>>,
    separateSelectionGroups: Boolean,
    option: @Composable (T) -> Unit,
) {
    groups.entries.forEachIndexed { index, (group, members) ->
        if (index > 0) FieldSeparator()
        if (group != null) {
            Text(
                modifier =
                    Modifier
                        .padding(horizontal = twSpacing.sm, vertical = twSpacing.xs)
                        .semantics { heading() },
                variant = TextVariant.LabelSmall,
                textStyle = TextColors.Muted,
            ) { group }
        }
        if (separateSelectionGroups) {
            Column(Modifier.selectableGroup()) { members.forEach { option(it) } }
        } else {
            members.forEach { option(it) }
        }
    }
}

@Composable
private fun RowScope.CreatePickerOptionContent(
    label: String,
    selected: Boolean,
    swatch: @Composable () -> Unit,
) {
    swatch()
    Text(modifier = Modifier.weight(1f), textStyle = TwTextSize.sm.copy(fontWeight = FontWeight.Medium)) { label }
    Box(modifier = Modifier.size(currentTheme.icons.smallSize)) {
        if (selected) DocIcon(Lucide.Check)
    }
}

@Composable
internal fun CreateSettingsPanel(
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
