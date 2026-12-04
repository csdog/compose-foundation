@file:OptIn(androidx.compose.foundation.style.ExperimentalFoundationStyleApi::class)

package com.toutiaoyan.compose.ui.catalog

import com.composables.icons.lucide.Lucide
import com.composables.icons.lucide.Code
import com.composables.icons.lucide.ExternalLink
import com.composables.icons.lucide.Github
import com.composables.icons.lucide.Plus
import com.composables.icons.lucide.Menu
import com.composables.icons.lucide.Search
import androidx.compose.foundation.style.Style
import androidx.compose.foundation.style.fillWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import com.toutiaoyan.compose.ui.catalog.docs.DocIcon
import com.toutiaoyan.compose.ui.components.button.Button
import com.toutiaoyan.compose.ui.components.button.ButtonSize
import com.toutiaoyan.compose.ui.components.button.ButtonVariant
import com.toutiaoyan.compose.ui.components.text.Text
import com.toutiaoyan.compose.ui.components.text.TextColors
import com.toutiaoyan.compose.ui.components.text.TextVariant
import com.toutiaoyan.compose.ui.theme.currentTheme
import com.toutiaoyan.compose.tailwind.core.twSpacing

private const val GITHUB_URL = "https://github.com/ronjunevaldoz/shadcn-compose"

/**
 * App chrome matching [site-header.tsx](https://github.com/shadcn-ui/ui/blob/main/apps/v4/components/site-header.tsx).
 *
 * Leading: Home · ghost MainNav (Components / Create).
 * Trailing: GitHub · ModeSwitcher · Create-route Open in / Get Code, else New.
 */
@Composable
fun CatalogTopBar(
    isDarkMode: Boolean,
    onToggleDarkMode: (Boolean) -> Unit,
    isOnCreateRoute: Boolean = false,
    onNavigateHome: () -> Unit = {},
    onNavigateToComponents: () -> Unit = {},
    onNavigateToCreate: () -> Unit = {},
    onGetCode: () -> Unit = {},
    isCompact: Boolean = false,
    onOpenNavigation: () -> Unit = {},
    onSearch: () -> Unit = {},
    searchButtonModifier: Modifier = Modifier,
    onOpenInV0: (() -> Unit)? = null,
) {
    val uriHandler = LocalUriHandler.current
    val compactCreate = isCompact && isOnCreateRoute

    Row(
        modifier =
            Modifier
                .fillMaxWidth()
                .height(64.dp)
                .background(currentTheme.colors.background)
                .padding(horizontal = if (compactCreate) twSpacing.sm else twSpacing.lg),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(twSpacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (isCompact && !isOnCreateRoute) {
                Button(
                    onClick = onOpenNavigation,
                    variant = ButtonVariant.Ghost,
                    size = ButtonSize.IconSm,
                    label = "Open navigation",
                ) {
                    DocIcon(Lucide.Menu)
                }
            }
            Button(
                onClick = onNavigateHome,
                variant = ButtonVariant.Ghost,
                size = ButtonSize.Sm,
            ) {
                Text { "Home" }
            }
            if (!isCompact) {
                Button(
                    onClick = onNavigateToComponents,
                    variant = ButtonVariant.Ghost,
                    size = ButtonSize.Sm,
                ) {
                    Text { "Components" }
                }
                Button(
                    onClick = onNavigateToCreate,
                    variant = ButtonVariant.Ghost,
                    size = ButtonSize.Sm,
                ) {
                    Text { "Create" }
                }
            }
        }

        Row(
            modifier = Modifier.horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(if (compactCreate) 0.dp else twSpacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Button(
                onClick = onSearch,
                modifier = searchButtonModifier.then(if (isCompact) Modifier else Modifier.width(160.dp)),
                variant = if (isCompact) ButtonVariant.Ghost else ButtonVariant.Secondary,
                size = if (isCompact) ButtonSize.IconSm else ButtonSize.Md,
                label = "Search documentation",
                style =
                    Style {
                        shape(RoundedCornerShape(8.dp))
                        if (!isCompact) fillWidth()
                    },
            ) {
                if (isCompact) DocIcon(Lucide.Search) else Text { "Search..." }
            }
            // Link to the actual project; do not invent a star count.
            Button(
                onClick = { uriHandler.openUri(GITHUB_URL) },
                variant = ButtonVariant.Ghost,
                size = if (compactCreate) ButtonSize.IconSm else ButtonSize.Sm,
                label = if (compactCreate) "GitHub" else null,
            ) {
                DocIcon(Lucide.Github)
                if (!isCompact) {
                    Text(
                        variant = TextVariant.BodySmall,
                        textStyle = TextColors.Muted,
                    ) { "GitHub" }
                }
            }

            if (!compactCreate) HeaderSeparator()

            // ModeSwitcher: half-circle glyph (mode-switcher.tsx), not Sun/Moon swap.
            Button(
                onClick = { onToggleDarkMode(!isDarkMode) },
                variant = ButtonVariant.Ghost,
                size = ButtonSize.IconSm,
                label = "Toggle theme",
            ) {
                ModeSwitcherIcon()
            }

            if (!compactCreate) HeaderSeparator()

            if (isOnCreateRoute) {
                // DesignerActions: V0 outline + Get Code default (site-header + v0-button.tsx).
                Button(
                    onClick = { onOpenInV0?.invoke() },
                    enabled = onOpenInV0 != null,
                    variant = ButtonVariant.Outline,
                    size = if (compactCreate) ButtonSize.IconSm else ButtonSize.Sm,
                    label = if (onOpenInV0 == null) "Open in v0 unavailable for this preset" else "Open in v0",
                ) {
                    if (compactCreate) DocIcon(Lucide.ExternalLink) else Text { "Open in" }
                }
                Button(
                    onClick = onGetCode,
                    variant = ButtonVariant.Default,
                    size = if (compactCreate) ButtonSize.IconSm else ButtonSize.Sm,
                    label = if (compactCreate) "Get Code" else null,
                ) {
                    if (compactCreate) {
                        DocIcon(Lucide.Code, tint = currentTheme.colors.primaryForeground)
                    } else {
                        Text { "Get Code" }
                    }
                }
            } else {
                // Non-designer: New → /create (site-header).
                Button(
                    onClick = onNavigateToCreate,
                    variant = ButtonVariant.Default,
                    size = ButtonSize.Sm,
                ) {
                    DocIcon(Lucide.Plus, tint = currentTheme.colors.primaryForeground)
                    Text { "New" }
                }
            }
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

@Composable
private fun HeaderSeparator() {
    Box(
        modifier =
            Modifier
                .padding(horizontal = twSpacing.xs2)
                .width(1.dp)
                .height(16.dp)
                .background(currentTheme.colors.border),
    )
}
