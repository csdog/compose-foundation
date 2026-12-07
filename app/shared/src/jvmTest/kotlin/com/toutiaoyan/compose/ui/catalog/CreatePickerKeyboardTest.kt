package com.toutiaoyan.compose.ui.catalog

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.unit.dp
import com.toutiaoyan.compose.ui.catalog.create.PresetSelectorRow
import com.toutiaoyan.compose.ui.components.overlay.OverlayHost
import com.toutiaoyan.compose.ui.theme.Theme
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlin.test.Test
import kotlin.test.assertEquals
import org.junit.Rule

class CreatePickerKeyboardTest {
    @get:Rule
    val rule = createComposeRule()

    private val choices = listOf("Aardvark", "Amber", "Cedar", "Indigo", "Zinc")
    private var enabled by mutableStateOf(setOf("Amber", "Indigo"))
    private val changes = mutableListOf<String>()

    private fun showPicker(
        preset: StylePreset = StylePreset.Nova,
        previewEnabled: Boolean = false,
    ) {
        var selected by mutableStateOf("Amber")
        var preview by mutableStateOf<String?>(null)
        rule.setContent {
            Theme(preset = preset, minTouchTarget = null) {
                OverlayHost {
                    Box(Modifier.size(540.dp, 650.dp), contentAlignment = Alignment.Center) {
                        Column {
                            BasicText("Prior setting", Modifier.clickable {})
                            PresetSelectorRow(
                                label = "Color choice",
                                value = selected,
                                options = choices,
                                onValueChange = {
                                    selected = it
                                    changes += it
                                },
                                optionLabel = { it },
                                modifier = Modifier.size(180.dp, 66.dp),
                                optionEnabled = { it in enabled },
                                onPreviewChange = if (previewEnabled) ({ value -> preview = value }) else null,
                                swatch = {},
                            )
                            BasicText("Next setting", Modifier.clickable {})
                            if (previewEnabled) BasicText("Preview: ${preview ?: "none"}")
                        }
                    }
                }
            }
        }
    }

    @Test
    fun keyboardOpensOnEnabledRowsAndCanFocusDisabledRowsWithoutActivatingThem() {
        showPicker()
        val trigger = rule.onNodeWithText("Color choice")
        trigger.requestFocus().performKeyInput { pressKey(Key.DirectionDown) }
        rule.onNode(hasText("Amber") and !hasText("Color choice")).assertIsFocused().performKeyInput {
            pressKey(Key.DirectionDown)
        }
        rule.onNodeWithText("Cedar").assertIsNotEnabled().assertIsFocused().performKeyInput { pressKey(Key.Enter) }
        rule.runOnIdle { assertEquals(emptyList(), changes) }
        rule.onNodeWithText("Cedar").assertIsFocused().performKeyInput { pressKey(Key.MoveHome) }
        rule.onNodeWithText("Aardvark").assertIsNotEnabled().assertIsFocused().performKeyInput { pressKey(Key.MoveEnd) }
        rule.onNodeWithText("Zinc").assertIsNotEnabled().assertIsFocused().performKeyInput {
            pressKey(Key.DirectionDown)
        }
        rule.onNodeWithText("Aardvark").assertIsFocused().performKeyInput { pressKey(Key.I) }
        rule.onNodeWithText("Indigo").assertIsFocused().performKeyInput { pressKey(Key.Escape) }
        trigger.assertIsFocused().assert(hasText("Amber"))
        rule.onNodeWithText("Zinc").assertDoesNotExist()

        trigger.performKeyInput { pressKey(Key.DirectionUp) }
        rule.onNodeWithText("Indigo").assertIsFocused().performKeyInput { pressKey(Key.Spacebar) }
        trigger.assertIsFocused().assert(hasText("Indigo"))
        rule.runOnIdle { assertEquals(listOf("Indigo"), changes) }
    }

    @Test
    fun pointerSelectionStillCommitsAndClosesThePicker() {
        showPicker()
        rule.onNodeWithText("Color choice").performClick()
        rule.onNodeWithText("Indigo").assertIsDisplayed().performClick()
        rule.onNodeWithText("Color choice").assert(hasText("Indigo"))
        rule.onNodeWithText("Cedar").assertDoesNotExist()
        rule.runOnIdle { assertEquals(listOf("Indigo"), changes) }
    }

    @Test
    fun pointerOpenedPickerAcceptsKeyboardWithoutSelectingOnEntry() {
        showPicker(StylePreset.Vega)
        val trigger = rule.onNodeWithText("Color choice")
        trigger.performClick()
        rule.onNodeWithText("Cedar").assertIsDisplayed().performKeyInput { pressKey(Key.DirectionDown) }
        rule.onNodeWithText("Aardvark").assertIsFocused().performKeyInput { pressKey(Key.Escape) }
        trigger.assertIsFocused().performKeyInput { pressKey(Key.Enter) }
        rule.onNode(hasText("Amber") and !hasText("Color choice")).assertIsFocused()
        rule.runOnIdle { assertEquals(emptyList(), changes) }
    }

    @Test
    fun desktopHighlightPreviewsBeforeCommitAndKeepsPickerOpen() {
        showPicker(previewEnabled = true)
        val trigger = rule.onNodeWithText("Color choice")
        trigger.requestFocus().performKeyInput { pressKey(Key.DirectionUp) }
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Preview: Indigo").fetchSemanticsNodes().isNotEmpty() }
        trigger.assert(hasText("Amber"))
        rule.runOnIdle { assertEquals(emptyList(), changes) }

        rule.onNodeWithText("Indigo").assertIsFocused().performKeyInput { pressKey(Key.Enter) }
        rule.onNodeWithText("Cedar").assertIsDisplayed()
        trigger.assert(hasText("Indigo"))
        rule.onNodeWithText("Preview: none").assertExists()
        rule.runOnIdle { assertEquals(listOf("Indigo"), changes) }

        rule.onNode(hasText("Indigo") and !hasText("Color choice")).performKeyInput {
            pressKey(Key.DirectionUp)
            pressKey(Key.DirectionUp)
        }
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Preview: Amber").fetchSemanticsNodes().isNotEmpty() }
        rule.onNode(hasText("Amber") and !hasText("Color choice")).performKeyInput { pressKey(Key.Escape) }
        trigger.assertIsFocused().assert(hasText("Indigo"))
        rule.onNodeWithText("Preview: none").assertExists()
        rule.runOnIdle { assertEquals(listOf("Indigo"), changes) }
    }

    @Test
    fun desktopPointerOpensAndCommitsWithoutDismissing() {
        showPicker(previewEnabled = true)
        rule.onNodeWithText("Color choice").performClick()
        rule.onNodeWithText("Indigo").performMouseInput { moveTo(center) }
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Preview: Indigo").fetchSemanticsNodes().isNotEmpty() }
        rule.runOnIdle { assertEquals(emptyList(), changes) }
        rule.onNodeWithText("Prior setting").performMouseInput { moveTo(center) }
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Preview: none").fetchSemanticsNodes().isNotEmpty() }

        val indigo = rule.onNode(hasText("Indigo") and !hasText("Color choice"))
        indigo.performMouseInput { moveTo(center) }
        indigo.assertIsFocused().performKeyInput { pressKey(Key.Enter) }
        rule.onNodeWithText("Cedar").assertIsDisplayed()
        rule.onNodeWithText("Color choice").assert(hasText("Indigo"))

        val amber = rule.onNode(hasText("Amber") and !hasText("Color choice"))
        indigo.performKeyInput {
            pressKey(Key.DirectionUp)
            pressKey(Key.DirectionUp)
        }
        amber.assertIsFocused()
        indigo.performMouseInput { moveTo(center + Offset(1f, 0f)) }
        indigo.assertIsFocused().performKeyInput { pressKey(Key.Enter) }
        amber.performClick()
        rule.onNodeWithText("Cedar").assertIsDisplayed()
        rule.onNodeWithText("Color choice").assert(hasText("Amber"))
        rule.runOnIdle { assertEquals(listOf("Indigo", "Indigo", "Amber"), changes) }
    }

    @Test
    fun disablingAnOpenPickerOptionClearsItsActivePreview() {
        showPicker(previewEnabled = true)
        rule.onNodeWithText("Color choice").requestFocus().performKeyInput { pressKey(Key.DirectionUp) }
        val indigo = rule.onNodeWithText("Indigo")
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Preview: Indigo").fetchSemanticsNodes().isNotEmpty() }
        rule.runOnIdle { enabled = setOf("Indigo") }
        rule.onNodeWithText("Preview: Indigo").assertExists()
        rule.runOnIdle { enabled = setOf("Amber") }
        indigo.assertIsNotEnabled()
        rule.onNodeWithText("Preview: none").assertExists()
        rule.runOnIdle { assertEquals(emptyList(), changes) }
    }

    @Test
    fun tabClosesAndTraversesSettingsWithoutSelecting() {
        showPicker()
        val trigger = rule.onNodeWithText("Color choice")
        trigger.requestFocus().performKeyInput { pressKey(Key.DirectionDown) }
        rule.onNode(hasText("Amber") and !hasText("Color choice")).assertIsFocused().performKeyInput {
            pressKey(Key.DirectionDown)
        }
        rule.onNodeWithText("Cedar").assertIsNotEnabled().assertIsFocused().performKeyInput { pressKey(Key.Tab) }
        rule.onNodeWithText("Zinc").assertDoesNotExist()
        rule.onNodeWithText("Next setting").assertIsFocused()

        trigger.requestFocus().performKeyInput { pressKey(Key.DirectionUp) }
        rule.onNodeWithText("Indigo").assertIsFocused().performKeyInput {
            keyDown(Key.ShiftLeft)
            pressKey(Key.Tab)
            keyUp(Key.ShiftLeft)
        }
        rule.onNodeWithText("Zinc").assertDoesNotExist()
        rule.onNodeWithText("Prior setting").assertIsFocused()
        rule.runOnIdle { assertEquals(emptyList(), changes) }
    }
}
