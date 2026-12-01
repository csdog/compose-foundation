package com.toutiaoyan.compose.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.ComposeUIViewController
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import com.toutiaoyan.compose.ui.components.sheet.Sheet
import com.toutiaoyan.compose.ui.components.sheet.SheetContent
import com.toutiaoyan.compose.ui.components.sheet.SheetHeader
import com.toutiaoyan.compose.ui.components.sheet.SheetSide
import com.toutiaoyan.compose.ui.components.sheet.SheetTrigger
import com.toutiaoyan.compose.ui.navigation.InboundDeepLinks
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import platform.Foundation.NSFileManager
import platform.Foundation.NSHomeDirectory

private val iosInboundDeepLinks = InboundDeepLinks()
private const val SHEET_CAPTURE_SETTLE_MILLIS = 500L
private const val SHEET_CAPTURE_POLL_MILLIS = 50L
private val sheetCaptureTriggerInset = 104.dp

/** Called from Swift `onOpenURL` to hand the URI to [App]. */
fun offerIosInboundDeepLink(uri: String) {
    iosInboundDeepLinks.offer(uri)
}

@Suppress("ktlint:standard:function-naming")
fun MainViewController() =
    ComposeUIViewController {
        App(inboundDeepLinks = iosInboundDeepLinks.events)
    }

@OptIn(ExperimentalForeignApi::class, ExperimentalComposeUiApi::class)
fun sheetAnimationViewController(
    markReady: () -> Unit,
    markTrigger: () -> Unit,
) = ComposeUIViewController(configure = { parallelRendering = false }) {
    var opened by remember { mutableStateOf(false) }
    var triggerLaidOut by remember { mutableStateOf(false) }
    var warmPanelLaidOut by remember { mutableStateOf(false) }
    val changeOpen: (Boolean) -> Unit = { next ->
        if (next && !opened) markTrigger()
        opened = next
    }
    LaunchedEffect(triggerLaidOut) {
        if (!triggerLaidOut) return@LaunchedEffect

        // The first native Popup can finish animating before the simulator presents it.
        // Warm the same Sheet once, then arm the recorder with the panel closed.
        opened = true
        snapshotFlow { warmPanelLaidOut }.first { it }
        delay(SHEET_CAPTURE_SETTLE_MILLIS)
        opened = false
        delay(SHEET_CAPTURE_SETTLE_MILLIS)
        markReady()
        val captureCommand = "${NSHomeDirectory()}/Documents/open-sheet"
        while (!NSFileManager.defaultManager.fileExistsAtPath(captureCommand)) {
            delay(SHEET_CAPTURE_POLL_MILLIS)
        }
        changeOpen(true)
    }
    Theme(preset = StylePreset.Nova, isDark = false) {
        Box(Modifier.fillMaxSize()) {
            // Keep the simulator's overlay renderer attached while the real Sheet is closed.
            Popup(
                properties =
                    PopupProperties(
                        focusable = false,
                        dismissOnBackPress = false,
                        dismissOnClickOutside = false,
                    ),
            ) {
                Box(Modifier.size(1.dp))
            }
            Sheet(open = opened, onOpenChange = changeOpen) {
                SheetTrigger(
                    "Edit profile",
                    modifier =
                        Modifier.padding(top = sheetCaptureTriggerInset).onGloballyPositioned {
                            triggerLaidOut = true
                        },
                )
                SheetContent(
                    modifier = Modifier.onGloballyPositioned { warmPanelLaidOut = true },
                    side = SheetSide.End,
                ) {
                    SheetHeader("Profile", description = "Update your profile details.")
                }
            }
        }
    }
}
