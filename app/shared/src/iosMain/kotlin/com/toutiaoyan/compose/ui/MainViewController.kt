package com.toutiaoyan.compose.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.ImageComposeScene
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.use
import androidx.compose.ui.window.ComposeUIViewController
import com.toutiaoyan.compose.ui.catalog.ComponentScreenshotFixture
import com.toutiaoyan.compose.ui.components.sheet.Sheet
import com.toutiaoyan.compose.ui.components.sheet.SheetContent
import com.toutiaoyan.compose.ui.components.sheet.SheetHeader
import com.toutiaoyan.compose.ui.components.sheet.SheetSide
import com.toutiaoyan.compose.ui.components.sheet.SheetTrigger
import com.toutiaoyan.compose.ui.navigation.InboundDeepLinks
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.theme.currentTheme
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import org.jetbrains.skia.EncodedImageFormat
import org.jetbrains.skia.Image
import org.jetbrains.skia.impl.use
import platform.Foundation.NSFileManager
import platform.Foundation.NSHomeDirectory
import platform.posix.fclose
import platform.posix.fopen
import platform.posix.fwrite

private val iosInboundDeepLinks = InboundDeepLinks()
private const val SHEET_CAPTURE_SETTLE_MILLIS = 500L
private const val SHEET_CAPTURE_POLL_MILLIS = 50L
private const val SHEET_CLOCK_START_MILLIS = 1_000L
private const val SHEET_CAPTURE_WIDTH_PX = 1206
private const val SHEET_CAPTURE_HEIGHT_PX = 2622
private const val SHEET_CAPTURE_DENSITY = 3f
private const val SHEET_FRAME_NAME_DIGITS = 3
private const val SCREENSHOT_HEIGHT_PX = 1560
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

/** Captures the production Sheet in a software Compose scene on the iOS Simulator. */
@OptIn(ExperimentalComposeUiApi::class)
fun captureSheetAnimationFrames(
    outputDirectory: String,
    stepMs: Int,
    endMs: Int,
): String? =
    runCatching {
        require(stepMs > 0 && endMs > 0 && endMs % stepMs == 0)
        var triggerCenter = Offset.Unspecified
        var opened by mutableStateOf(false)
        ImageComposeScene(
            width = SHEET_CAPTURE_WIDTH_PX,
            height = SHEET_CAPTURE_HEIGHT_PX,
            density = Density(SHEET_CAPTURE_DENSITY),
            layoutDirection = LayoutDirection.Ltr,
        ) {
            Theme(preset = StylePreset.Nova, isDark = false) {
                Box(Modifier.fillMaxSize().background(currentTheme.colors.background)) {
                    Sheet(open = opened, onOpenChange = { opened = it }) {
                        Box(Modifier.padding(top = sheetCaptureTriggerInset)) {
                            SheetTrigger(
                                "Edit profile",
                                modifier =
                                    Modifier.onGloballyPositioned {
                                        triggerCenter = it.boundsInRoot().center
                                    },
                            )
                        }
                        SheetContent(side = SheetSide.End) {
                            SheetHeader("Profile", description = "Update your profile details.")
                        }
                    }
                }
            }
        }.use { scene ->
            val startMs = SHEET_CLOCK_START_MILLIS
            scene.render((startMs - stepMs).milliseconds.inWholeNanoseconds).use { image ->
                image.writePng("$outputDirectory/before.png")
            }
            check(triggerCenter != Offset.Unspecified) { "The Sheet trigger did not lay out" }
            scene.sendPointerEvent(
                PointerEventType.Press,
                triggerCenter,
                timeMillis = startMs - 1,
                type = PointerType.Touch,
            )
            scene.sendPointerEvent(
                PointerEventType.Release,
                triggerCenter,
                timeMillis = startMs,
                type = PointerType.Touch,
            )
            for (elapsed in 0..endMs step stepMs) {
                val name = elapsed.toString().padStart(SHEET_FRAME_NAME_DIGITS, '0')
                scene.render((startMs + elapsed).milliseconds.inWholeNanoseconds).use { image ->
                    image.writePng("$outputDirectory/$name.png")
                }
            }
            check(opened) { "The Sheet trigger did not open the panel" }
        }
    }.exceptionOrNull()?.let { it.message ?: it.toString() }

/** Renders a static catalog component on the iOS Simulator. */
@OptIn(ExperimentalComposeUiApi::class)
fun captureComponentScreenshot(
    component: String,
    dark: Boolean,
    output: String,
): String? =
    runCatching {
        ImageComposeScene(
            width = SHEET_CAPTURE_WIDTH_PX,
            height = SCREENSHOT_HEIGHT_PX,
            density = Density(SHEET_CAPTURE_DENSITY),
            layoutDirection = LayoutDirection.Ltr,
        ) {
            ComponentScreenshotFixture(component, dark)
        }.use { scene ->
            scene.render(SHEET_CLOCK_START_MILLIS.milliseconds.inWholeNanoseconds).use { it.writePng(output) }
        }
    }.exceptionOrNull()?.let { it.message ?: it.toString() }

@OptIn(ExperimentalForeignApi::class)
private fun Image.writePng(path: String) {
    val encoded = checkNotNull(encodeToData(EncodedImageFormat.PNG)) { "Cannot encode $path" }
    val bytes = encoded.use { it.bytes }
    val file = checkNotNull(fopen(path, "wb")) { "Cannot open $path" }
    val size = bytes.size.toULong()
    try {
        val written = bytes.usePinned { fwrite(it.addressOf(0), 1u, size, file) }
        check(written == size) { "Cannot write $path" }
    } finally {
        check(fclose(file) == 0) { "Cannot close $path" }
    }
}
