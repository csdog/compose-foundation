@file:OptIn(androidx.compose.foundation.style.ExperimentalFoundationStyleApi::class)

package com.toutiaoyan.compose.ui.catalog

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.composables.icons.lucide.ArrowUp
import com.composables.icons.lucide.Lucide
import com.toutiaoyan.compose.ui.components.button.Button
import com.toutiaoyan.compose.ui.components.button.ButtonSize
import com.toutiaoyan.compose.ui.components.button.ButtonVariant
import com.toutiaoyan.compose.ui.components.icon.Icon
import com.toutiaoyan.compose.ui.components.popover.Popover
import com.toutiaoyan.compose.ui.components.popover.PopoverContent
import com.toutiaoyan.compose.ui.components.popover.PopoverHeader
import com.toutiaoyan.compose.ui.components.popover.PopoverTrigger
import com.toutiaoyan.compose.ui.components.tabs.Tabs
import com.toutiaoyan.compose.ui.components.tabs.TabsList
import com.toutiaoyan.compose.ui.components.tabs.TabsTrigger
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.theme.currentTheme
import com.toutiaoyan.compose.ui.tokens.StylePreset

@Composable
internal fun ComponentScreenshotFixture(
    component: String,
    dark: Boolean,
) {
    Theme(preset = StylePreset.Nova, isDark = dark) {
        Box(Modifier.fillMaxSize().background(currentTheme.colors.background).padding(16.dp)) {
            when (component) {
                "button" ->
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Button("Button", variant = ButtonVariant.Outline)
                        Button(variant = ButtonVariant.Outline, size = ButtonSize.Icon, label = "Submit") {
                            Icon(Lucide.ArrowUp)
                        }
                    }
                "tabs" ->
                    Tabs(defaultValue = "home") {
                        TabsList {
                            TabsTrigger("home", label = "Home")
                            TabsTrigger("settings", label = "Disabled", disabled = true)
                        }
                    }
                "popover" ->
                    Popover {
                        PopoverTrigger("Open Popover", variant = ButtonVariant.Outline)
                        PopoverContent {
                            PopoverHeader("Dimensions", description = "Set the dimensions for the layer.")
                        }
                    }
                else -> error("Unsupported screenshot component: $component")
            }
        }
    }
}
