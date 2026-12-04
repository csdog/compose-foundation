package com.toutiaoyan.compose.ui.catalog.create

import com.toutiaoyan.compose.ui.catalog.docs.CREATE_CLI_VERSION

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

internal data class CreateWebProject(
    val template: CreateWebTemplate = CreateWebTemplate.Next,
    val packageManager: CreatePackageManager = CreatePackageManager.Npm,
    val monorepo: Boolean = false,
    val rtl: Boolean = false,
    val pointer: Boolean = false,
) {
    fun changeTemplate(next: CreateWebTemplate): CreateWebProject =
        copy(template = next, monorepo = monorepo && next.supportsMonorepo)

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
