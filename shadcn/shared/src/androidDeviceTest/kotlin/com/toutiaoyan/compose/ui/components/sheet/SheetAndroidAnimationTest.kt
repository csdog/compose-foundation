package com.toutiaoyan.compose.ui.components.sheet

import android.graphics.Bitmap
import android.os.Build
import android.view.Choreographer
import android.view.View
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.platform.app.InstrumentationRegistry
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.theme.currentTheme
import com.toutiaoyan.compose.ui.tokens.StylePreset
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Rule
import org.junit.Test

private const val CAPTURE_END_MILLIS = 480
private const val CAPTURE_STEP_MILLIS = 16
private const val FRAME_NUMBER_DIGITS = 3
private const val FULL_IMAGE_QUALITY = 100
private const val SCREENSHOT_TIMEOUT_SECONDS = 5L
private const val WINDOW_TIMEOUT_MILLIS = 10_000L

class SheetAndroidAnimationTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun captureSheetOpening() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val storage = checkNotNull(instrumentation.targetContext.getExternalFilesDir(null))
        val output = File(storage, "sheet-animation")
        check(output.isDirectory || output.mkdirs())
        var hostView: View? = null
        var sheetView: View? = null

        compose.setContent {
            val view = LocalView.current
            DisposableEffect(view) {
                hostView = view
                onDispose { hostView = null }
            }
            Theme(preset = StylePreset.Nova, isDark = false) {
                Box(Modifier.fillMaxSize().background(currentTheme.colors.background)) {
                    Sheet {
                        SheetTrigger("Edit profile")
                        SheetContent(side = SheetSide.End) {
                            val popupView = LocalView.current
                            DisposableEffect(popupView) {
                                sheetView = popupView
                                onDispose { if (sheetView === popupView) sheetView = null }
                            }
                            SheetHeader("Profile", description = "Update your profile details.")
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        val targetPackage = instrumentation.targetContext.packageName
        compose.waitUntil(
            conditionDescription = "the Sheet fixture owns the active window for $targetPackage",
            timeoutMillis = WINDOW_TIMEOUT_MILLIS,
        ) {
            instrumentation.uiAutomation.rootInActiveWindow?.packageName?.toString() == targetPackage
        }

        fun capture(name: String) {
            compose.waitForIdle()
            // The Compose clock is frozen. Wait for the window drawing this frame,
            // then let SurfaceFlinger present the submitted buffer on display vsync.
            val presented = CountDownLatch(1)
            instrumentation.runOnMainSync {
                val scheduler = Choreographer.getInstance()
                val afterCommit = Runnable {
                    scheduler.postFrameCallback {
                        scheduler.postFrameCallback { presented.countDown() }
                    }
                }
                val captureView = sheetView?.takeIf { it.isAttachedToWindow } ?: checkNotNull(hostView)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && captureView.isHardwareAccelerated) {
                    captureView.viewTreeObserver.registerFrameCommitCallback(afterCommit)
                    captureView.invalidate()
                } else {
                    afterCommit.run()
                }
            }
            check(presented.await(SCREENSHOT_TIMEOUT_SECONDS, TimeUnit.SECONDS)) {
                "The display did not reach a capture frame"
            }
            val screenshot = checkNotNull(instrumentation.uiAutomation.takeScreenshot())
            try {
                output.resolve("$name.png").outputStream().use {
                    check(screenshot.compress(Bitmap.CompressFormat.PNG, FULL_IMAGE_QUALITY, it))
                }
            } finally {
                screenshot.recycle()
            }
        }

        val clock = compose.mainClock
        clock.autoAdvance = false
        try {
            capture("before")
            val start = clock.currentTime
            compose.onNodeWithText("Edit profile").performSemanticsAction(SemanticsActions.OnClick)
            for (time in 0..CAPTURE_END_MILLIS step CAPTURE_STEP_MILLIS) {
                clock.advanceTimeBy(start + time - clock.currentTime)
                capture(time.toString().padStart(FRAME_NUMBER_DIGITS, '0'))
            }
        } finally {
            clock.autoAdvance = true
        }
    }
}
