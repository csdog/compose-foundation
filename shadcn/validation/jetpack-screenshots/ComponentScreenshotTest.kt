package com.toutiaoyan.compose.ui.validation

import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.platform.app.InstrumentationRegistry
import com.toutiaoyan.compose.ui.catalog.ComponentScreenshotFixture
import org.junit.Rule
import org.junit.Test

class ComponentScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun captureComponent() {
        val arguments = InstrumentationRegistry.getArguments()
        val component = checkNotNull(arguments.getString("component"))
        val dark = arguments.getString("theme") == "dark"
        compose.setContent { ComponentScreenshotFixture(component, dark) }
        compose.waitForIdle()
        val screenshot = compose.onRoot().captureToImage().asAndroidBitmap()
        val directory = checkNotNull(
            InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null),
        )
        directory.resolve("component.png").outputStream().use {
            check(screenshot.compress(Bitmap.CompressFormat.PNG, 100, it))
        }
    }
}
