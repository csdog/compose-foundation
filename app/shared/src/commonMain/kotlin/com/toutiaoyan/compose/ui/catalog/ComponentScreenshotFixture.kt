package com.toutiaoyan.compose.ui.catalog

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.toutiaoyan.compose.ui.components.button.Button
import com.toutiaoyan.compose.ui.components.button.ButtonVariant
import com.toutiaoyan.compose.ui.components.popover.Popover
import com.toutiaoyan.compose.ui.components.popover.PopoverContent
import com.toutiaoyan.compose.ui.components.popover.PopoverHeader
import com.toutiaoyan.compose.ui.components.popover.PopoverTrigger
import com.toutiaoyan.compose.ui.components.tabs.Tabs
import com.toutiaoyan.compose.ui.components.tabs.TabsContent
import com.toutiaoyan.compose.ui.components.tabs.TabsList
import com.toutiaoyan.compose.ui.components.tabs.TabsTrigger
import com.toutiaoyan.compose.ui.components.text.Text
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
                    Column {
                        Button("Default")
                        Button("Outline", variant = ButtonVariant.Outline)
                        Button("Secondary", variant = ButtonVariant.Secondary)
                        Button("Ghost", variant = ButtonVariant.Ghost)
                        Button("Destructive", variant = ButtonVariant.Destructive)
                        Button("Link", variant = ButtonVariant.Link)
                    }
                "tabs" ->
                    Tabs(value = "account") {
                        TabsList {
                            TabsTrigger("account", label = "Account")
                            TabsTrigger("password", label = "Password", disabled = true)
                            TabsTrigger("settings", label = "Settings")
                        }
                        TabsContent("account") {
                            Text { "Manage your account settings." }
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
