package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.toutiaoyan.compose.tailwind.core.twSpacing
import com.toutiaoyan.compose.ui.catalog.docs.CopyLabel
import com.toutiaoyan.compose.ui.components.button.Button
import com.toutiaoyan.compose.ui.components.button.ButtonVariant
import com.toutiaoyan.compose.ui.components.checkbox.Checkbox
import com.toutiaoyan.compose.ui.components.tabs.Tabs
import com.toutiaoyan.compose.ui.components.tabs.TabsActivationMode
import com.toutiaoyan.compose.ui.components.tabs.TabsContent
import com.toutiaoyan.compose.ui.components.tabs.TabsList
import com.toutiaoyan.compose.ui.components.tabs.TabsOrientation
import com.toutiaoyan.compose.ui.components.tabs.TabsTrigger
import com.toutiaoyan.compose.ui.components.text.Text
import com.toutiaoyan.compose.ui.components.text.TextColors
import com.toutiaoyan.compose.ui.components.text.TextVariant
import com.toutiaoyan.compose.ui.utils.clipboard.rememberCopyToClipboard
import compose_foundation.app.shared.generated.resources.Res
import kotlinx.coroutines.CancellationException

private val WebExportTabRowMinWidth = 280.dp

@Composable
internal fun CreateWebProjectExport(
    configuration: CreateConfiguration,
    project: CreateWebProject,
    onChange: (CreateWebProject) -> Unit,
) {
    BoxWithConstraints {
        val stacked = maxWidth < WebExportTabRowMinWidth * LocalDensity.current.fontScale
        Tabs(
            value = project.exportTab.name,
            onValueChange = { onChange(project.copy(exportTab = CreateWebExportTab.valueOf(it))) },
            orientation = if (stacked) TabsOrientation.Vertical else TabsOrientation.Horizontal,
            activationMode = TabsActivationMode.Manual,
        ) {
            Column {
                TabsList(contentDescription = "Project type") {
                    CreateWebExportTab.entries.forEach { option ->
                        TabsTrigger(value = option.name, label = option.label)
                    }
                }
                TabsContent(CreateWebExportTab.NewProject.name) {
                    CreateNewWebProjectExport(configuration, project, onChange)
                }
                TabsContent(CreateWebExportTab.ExistingProject.name) {
                    CreateExistingWebProjectExport(configuration, project, onChange)
                }
                TabsContent(CreateWebExportTab.Theme.name) {
                    CreateWebThemeExport(configuration)
                }
            }
        }
    }
}

// Compose resource readers can fail with different exception types across hosts.
@Suppress("TooGenericExceptionCaught")
@Composable
private fun CreateWebThemeExport(configuration: CreateConfiguration) {
    val theme by produceState<Result<CreateWebTheme>?>(null) {
        value =
            try {
                val bytes = Res.readBytes("files/themes/shadcn-create-css.tsv")
                Result.success(CreateWebTheme.parse(bytes.decodeToString()))
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Result.failure(error)
            }
    }
    Column(verticalArrangement = Arrangement.spacedBy(twSpacing.sm), modifier = Modifier.padding(top = twSpacing.md)) {
        Text(variant = TextVariant.BodySmall) { "globals.css" }
        val css = remember(theme, configuration) { theme?.getOrNull()?.css(configuration) }
        val copy = rememberCopyToClipboard(css.orEmpty())
        if (css != null) {
            Box(Modifier.heightIn(max = 240.dp).verticalScroll(rememberScrollState())) {
                Text(variant = TextVariant.BodySmall, textStyle = TextStyle(fontFamily = FontFamily.Monospace)) { css }
            }
        } else {
            Text(variant = TextVariant.BodySmall, textStyle = TextColors.Muted) {
                if (theme == null) "Loading theme…" else "Unable to load theme CSS."
            }
        }
        Button(onClick = copy.copy, enabled = css != null) { CopyLabel(copy.justCopied, "Copy Theme") }
    }
}

@Composable
private fun CreateExistingWebProjectExport(
    configuration: CreateConfiguration,
    project: CreateWebProject,
    onProjectChange: (CreateWebProject) -> Unit,
) {
    val command = project.applyCommand(configuration, project.applyMode)
    val commandCopy = rememberCopyToClipboard(command.orEmpty())
    Column(verticalArrangement = Arrangement.spacedBy(twSpacing.sm), modifier = Modifier.padding(top = twSpacing.md)) {
        PresetSelectorRow(
            label = "Apply Preset",
            value = project.applyMode.label,
            options = CreateWebApplyMode.entries,
            onValueChange = { onProjectChange(project.copy(applyMode = it)) },
            optionLabel = { it.label },
            swatch = {},
        )
        PresetSelectorRow(
            label = "Package manager",
            value = project.packageManager.label,
            options = CreatePackageManager.entries,
            onValueChange = { onProjectChange(project.copy(packageManager = it)) },
            optionLabel = { it.label },
            swatch = {},
        )
        if (command == null) {
            Text(variant = TextVariant.BodySmall, textStyle = TextColors.Muted) {
                "Select shadcn-compatible fonts, radius and menu accent to apply this preset."
            }
        } else {
            Text(variant = TextVariant.BodySmall) { command }
        }
        Button(onClick = commandCopy.copy, enabled = command != null) {
            CopyLabel(commandCopy.justCopied, "Copy Apply Command")
        }
    }
}

@Composable
private fun CreateNewWebProjectExport(
    configuration: CreateConfiguration,
    project: CreateWebProject,
    onChange: (CreateWebProject) -> Unit,
) {
    val command = project.command(configuration)
    val commandCopy = rememberCopyToClipboard(command.orEmpty())
    val preset = configuration.toOfficialPresetCode()
    val presetCopy = rememberCopyToClipboard(preset.orEmpty())
    val prompt = project.setupPrompt(configuration)
    val promptCopy = rememberCopyToClipboard(prompt.orEmpty())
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
            Button(onClick = promptCopy.copy, enabled = prompt != null, variant = ButtonVariant.Outline) {
                CopyLabel(promptCopy.justCopied, "Copy Setup Prompt")
            }
            Button(onClick = commandCopy.copy, enabled = command != null) {
                CopyLabel(commandCopy.justCopied, "Copy Init Command")
            }
        }
    }
}
