package com.toutiaoyan.compose.ui.catalog

import androidx.compose.ui.graphics.toAwtImage
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import java.io.File
import javax.imageio.ImageIO
import kotlin.test.Test
import org.junit.Assume.assumeNotNull
import org.junit.Rule

class ComponentBaselineCaptureTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun buttonLight() = capture("button", "light")

    @Test
    fun buttonDark() = capture("button", "dark")

    @Test
    fun tabsLight() = capture("tabs", "light")

    @Test
    fun tabsDark() = capture("tabs", "dark")

    private fun capture(
        component: String,
        theme: String,
    ) {
        val directory = System.getenv("COMPONENT_PARITY_SCREENSHOT_DIR")
        assumeNotNull(directory)
        compose.setContent { ComponentScreenshotFixture(component, dark = theme == "dark") }
        compose.waitForIdle()
        val image = compose.onRoot().captureToImage().toAwtImage()
        val output = File(checkNotNull(directory), "${component}_$theme.png")
        check(ImageIO.write(image, "png", output))
    }
}
