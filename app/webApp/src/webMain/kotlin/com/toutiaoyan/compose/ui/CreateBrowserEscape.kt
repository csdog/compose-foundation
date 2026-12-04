package com.toutiaoyan.compose.ui

import kotlinx.browser.document
import kotlinx.browser.window
import org.w3c.dom.events.Event
import org.w3c.dom.events.KeyboardEvent

internal fun listenForInitialUnfocusedEscape(dismiss: () -> Unit): () -> Unit {
    var awaitingFirstInput = true
    val leaveInitialState: (Event) -> Unit = { event ->
        if (event.isTrusted) awaitingFirstInput = false
    }
    val keyDown: (Event) -> Unit = keyDown@{ event ->
        if (!awaitingFirstInput || !event.isTrusted) return@keyDown
        val key = event as KeyboardEvent
        awaitingFirstInput = false
        if (key.key == "Escape" && key.acceptsDismissal() && key.isFromUnfocusedBody()) {
            key.preventDefault()
            dismiss()
        }
    }
    // The popup handles subsequent keys once focus moves or a pointer enters its controls.
    window.addEventListener("focusin", leaveInitialState, true)
    window.addEventListener("pointerdown", leaveInitialState, true)
    window.addEventListener("keydown", keyDown)
    return {
        window.removeEventListener("focusin", leaveInitialState, true)
        window.removeEventListener("pointerdown", leaveInitialState, true)
        window.removeEventListener("keydown", keyDown)
    }
}

private fun KeyboardEvent.acceptsDismissal(): Boolean = !defaultPrevented && !repeat && !isComposing && !hasModifier()

private fun KeyboardEvent.hasModifier(): Boolean = altKey || ctrlKey || metaKey || shiftKey

private fun KeyboardEvent.isFromUnfocusedBody(): Boolean =
    target === document.body && document.activeElement === document.body
