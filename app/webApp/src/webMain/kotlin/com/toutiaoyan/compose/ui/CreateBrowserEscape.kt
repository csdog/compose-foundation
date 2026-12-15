package com.toutiaoyan.compose.ui

import kotlinx.browser.document
import kotlinx.browser.window
import org.w3c.dom.events.Event
import org.w3c.dom.events.KeyboardEvent

internal class CreateBrowserEscape(private val focusCanvas: () -> Unit) {
    private class Surface(
        val restoreBrowserFocus: Boolean,
        val dismiss: () -> Unit,
    ) {
        var awaitingFirstInput = true
    }

    private val surfaces = mutableListOf<Surface>()
    private val leaveInitialState: (Event) -> Unit = { event ->
        if (event.isTrusted) surfaces.lastOrNull()?.awaitingFirstInput = false
    }
    private val keyDown: (Event) -> Unit = keyDown@{ event ->
        val current = surfaces.lastOrNull() ?: return@keyDown
        if (!current.awaitingFirstInput || !event.isTrusted) return@keyDown
        val key = event as KeyboardEvent
        current.awaitingFirstInput = false
        if (key.key == "Escape" && key.acceptsDismissal() && key.isFromUnfocusedBody()) {
            key.preventDefault()
            if (current.restoreBrowserFocus) focusCanvas()
            current.dismiss()
        }
    }

    fun register(
        restoreBrowserFocus: Boolean,
        dismiss: () -> Unit,
    ): () -> Unit {
        if (surfaces.isEmpty()) {
            window.addEventListener("focusin", leaveInitialState, true)
            window.addEventListener("pointerdown", leaveInitialState, true)
            window.addEventListener("keydown", keyDown)
        }
        // Starting a child replaces the previous surface's first-input opportunity.
        surfaces.lastOrNull()?.awaitingFirstInput = false
        val surface = Surface(restoreBrowserFocus, dismiss)
        surfaces.add(surface)
        return { unregister(surface) }
    }

    private fun unregister(surface: Surface) {
        surfaces.remove(surface)
        if (surfaces.isNotEmpty()) return
        window.removeEventListener("focusin", leaveInitialState, true)
        window.removeEventListener("pointerdown", leaveInitialState, true)
        window.removeEventListener("keydown", keyDown)
    }
}

private fun KeyboardEvent.acceptsDismissal(): Boolean = !defaultPrevented && !repeat && !isComposing && !hasModifier()

private fun KeyboardEvent.hasModifier(): Boolean = altKey || ctrlKey || metaKey || shiftKey

private fun KeyboardEvent.isFromUnfocusedBody(): Boolean =
    target === document.body && document.activeElement === document.body
