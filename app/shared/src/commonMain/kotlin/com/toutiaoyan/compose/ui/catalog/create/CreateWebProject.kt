package com.toutiaoyan.compose.ui.catalog.create

import com.toutiaoyan.compose.ui.catalog.docs.CREATE_CLI_VERSION

internal fun CreateConfiguration.openInV0Url(): String? {
    val base = shadcnBaseId
    // The shadcn v0 registry endpoint currently cannot serve this base.
    val code = base.takeUnless { it == "ui-sdk" }?.let { toOfficialPresetCode() } ?: return null
    // The nested URL uses encoded separators. Preset codes and base/style IDs are URL-safe.
    val source = "https%3A%2F%2Fui.shadcn.com%2Finit%2Fv0%3Fpreset%3D$code%26base%3D$base"
    val title = "New%20$base-${style.name.lowercase()}%20project"
    return "https://v0.dev/chat/api/open?url=$source&title=$title"
}

internal enum class CreateWebTemplate(
    val id: String,
    val label: String,
    val supportsMonorepo: Boolean = true,
) {
    Next("next", "Next.js"),
    Vite("vite", "Vite"),
    Start("start", "TanStack Start"),
    Laravel("laravel", "Laravel", supportsMonorepo = false),
    ReactRouter("react-router", "React Router"),
    Astro("astro", "Astro"),
}

internal enum class CreatePackageManager(
    val label: String,
    val runner: String,
) {
    Npm("npm", "npx"),
    Pnpm("pnpm", "pnpm dlx"),
    Yarn("Yarn", "yarn dlx"),
    Bun("Bun", "bunx --bun"),
}

internal enum class CreateWebApplyMode(val label: String, val only: String?) {
    Full("Full preset", null),
    Theme("Theme only", "theme"),
    Font("Fonts only", "font"),
}

internal enum class CreateWebExportTab(val label: String) {
    NewProject("New Project"),
    ExistingProject("Existing Project"),
    Theme("Theme"),
}

internal data class CreateWebProject(
    val template: CreateWebTemplate = CreateWebTemplate.Next,
    val packageManager: CreatePackageManager = CreatePackageManager.Npm,
    val monorepo: Boolean = false,
    val rtl: Boolean = false,
    val pointer: Boolean = false,
    val exportTab: CreateWebExportTab = CreateWebExportTab.NewProject,
    val applyMode: CreateWebApplyMode = CreateWebApplyMode.Full,
) {
    fun changeTemplate(next: CreateWebTemplate): CreateWebProject =
        copy(template = next, monorepo = monorepo && next.supportsMonorepo)

    fun applyCommand(
        configuration: CreateConfiguration,
        mode: CreateWebApplyMode,
    ): String? {
        val code = configuration.toOfficialPresetCode() ?: return null
        val only = mode.only?.let { " --only $it" }.orEmpty()
        return "${packageManager.runner} shadcn@$CREATE_CLI_VERSION apply --preset $code$only"
    }

    fun setupPrompt(configuration: CreateConfiguration): String? {
        val command = copy(packageManager = CreatePackageManager.Npm).command(configuration) ?: return null
        val target = if (monorepo && template.supportsMonorepo) "monorepo" else "app"
        return "Create a new ${template.label} $target with this shadcn/ui preset:\n\n$command"
    }

    fun command(configuration: CreateConfiguration): String? {
        val code = configuration.toOfficialPresetCode() ?: return null
        return buildString {
            append(packageManager.runner)
            append(" shadcn@$CREATE_CLI_VERSION init --preset $code --base ${configuration.shadcnBaseId}")
            append(" --template ${template.id}")
            if (monorepo && template.supportsMonorepo) append(" --monorepo")
            if (rtl) append(" --rtl")
            if (pointer) append(" --pointer")
        }
    }
}
