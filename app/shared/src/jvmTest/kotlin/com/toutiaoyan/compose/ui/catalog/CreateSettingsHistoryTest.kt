package com.toutiaoyan.compose.ui.catalog

import com.toutiaoyan.compose.ui.catalog.create.CreateConfiguration
import com.toutiaoyan.compose.ui.catalog.create.CreateSettingsHistory
import com.toutiaoyan.compose.ui.catalog.create.resetDesign
import com.toutiaoyan.compose.ui.tokens.Accent
import com.toutiaoyan.compose.ui.tokens.BaseColor
import com.toutiaoyan.compose.ui.tokens.StylePreset
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CreateSettingsHistoryTest {
    @Test
    fun visualChangesAreUndoableAndNewEditsClearRedo() {
        val initial = CreateConfiguration()
        val first = initial.copy(style = StylePreset.Rhea, accent = Accent.Blue)
        val second = first.copy(bodyFont = "Manrope")
        val history = CreateSettingsHistory().record(initial, first).record(first, second)
        assertTrue(history.canUndo)
        assertFalse(history.canRedo)

        val firstUndo = assertNotNull(history.undo(second))
        assertEquals(first, firstUndo.configuration)
        val secondUndo = assertNotNull(firstUndo.history.undo(firstUndo.configuration))
        assertEquals(initial, secondUndo.configuration)
        assertFalse(secondUndo.history.canUndo)
        assertNull(secondUndo.history.undo(initial))

        val firstRedo = assertNotNull(secondUndo.history.redo(initial))
        assertEquals(first, firstRedo.configuration)
        val secondRedo = assertNotNull(firstRedo.history.redo(first))
        assertEquals(second, secondRedo.configuration)
        assertFalse(secondRedo.history.canRedo)
        assertNull(secondRedo.history.redo(second))

        val edit = initial.copy(baseColor = BaseColor.Mauve)
        val branched = secondUndo.history.record(initial, edit)
        assertFalse(branched.canRedo)
        assertEquals(initial, branched.undo(edit)?.configuration)
    }

    @Test
    fun noOpAndImplementationChangesPreserveTheRedoBranch() {
        val initial = CreateConfiguration()
        val design = initial.copy(bodyFont = "Geist")
        val history = assertNotNull(CreateSettingsHistory().record(initial, design).undo(design)).history
        val switched = initial.copy(componentBase = "React Aria")

        assertEquals(history, history.record(initial, initial))
        assertEquals(history, history.record(initial, switched))
        val redo = assertNotNull(history.redo(switched))
        assertEquals(design.copy(componentBase = "React Aria"), redo.configuration)
    }

    @Test
    fun resetUsesThePinnedDefaultsForTheCurrentStyleAndBase() {
        for (style in StylePreset.entries) {
            val current =
                CreateConfiguration(
                    style = style,
                    baseColor = BaseColor.Mauve,
                    accent = Accent.Amber,
                    bodyFont = "Manrope",
                    componentBase = "UI SDK",
                )
            val reset = current.resetDesign()
            assertEquals(style, reset.style)
            assertEquals("UI SDK", reset.componentBase)
            assertFalse(reset == current)
            val undo = CreateSettingsHistory().record(current, reset).undo(reset)
            assertEquals(current, undo?.configuration)
        }
        val nova = CreateConfiguration().copy(bodyFont = "Manrope").resetDesign()
        assertEquals("Geist", nova.bodyFont)
        assertEquals(BaseColor.Neutral, nova.baseColor)
        assertEquals(Accent.Base, nova.accent)
    }
}
