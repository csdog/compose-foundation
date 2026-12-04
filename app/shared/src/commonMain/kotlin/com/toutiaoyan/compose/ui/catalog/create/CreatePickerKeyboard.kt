package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.key.utf16CodePoint
import kotlin.time.TimeSource

internal class CreatePickerKeyboard {
    private enum class Entry { Pointer, First, Last }

    private val trigger = FocusRequester()
    private val panel = FocusRequester()
    private val rows = mutableMapOf<String, FocusRequester>()
    private var entry = Entry.Pointer
    private var active: String? = null
    private var restoreOnClose = false
    private var search = ""
    private var lastType = TimeSource.Monotonic.markNow()

    fun triggerModifier(
        enabled: Boolean,
        open: Boolean,
        onOpen: () -> Unit,
    ): Modifier =
        Modifier.focusRequester(trigger).onPreviewKeyEvent { event ->
            if (!enabled || open || event.hasAccelerator()) return@onPreviewKeyEvent false
            when (event.key) {
                Key.Enter, Key.Spacebar -> {
                    if (event.type == KeyEventType.KeyUp) begin(Entry.First, onOpen)
                    true
                }
                Key.DirectionDown, Key.DirectionUp -> {
                    if (event.type == KeyEventType.KeyDown) {
                        begin(if (event.key == Key.DirectionUp) Entry.Last else Entry.First, onOpen)
                    }
                    true
                }
                else -> false
            }
        }

    fun openWithPointer(onOpen: () -> Unit) = begin(Entry.Pointer, onOpen)

    private fun begin(
        entry: Entry,
        onOpen: () -> Unit,
    ) {
        this.entry = entry
        active = null
        restoreOnClose = false
        search = ""
        onOpen()
    }

    @Composable
    fun Focus(
        open: Boolean,
        enabledOptions: List<String>,
    ) {
        LaunchedEffect(open) {
            if (!open && !restoreOnClose) return@LaunchedEffect
            withFrameNanos { }
            if (open) {
                val item =
                    when (entry) {
                        Entry.First -> enabledOptions.firstOrNull()
                        Entry.Last -> enabledOptions.lastOrNull()
                        Entry.Pointer -> null
                    }
                (rows[item] ?: panel).requestFocus()
            } else if (restoreOnClose) {
                restoreOnClose = false
                trigger.requestFocus()
            }
        }
    }

    fun panelModifier(
        options: List<String>,
        onDismiss: (Boolean) -> Unit,
        onActivate: (String) -> Unit,
    ): Modifier =
        Modifier.focusRequester(panel).focusTarget().onPreviewKeyEvent { event ->
            if (event.hasAccelerator()) return@onPreviewKeyEvent false
            when (event.key) {
                Key.Escape -> {
                    if (event.type == KeyEventType.KeyDown) onDismiss(true)
                    true
                }
                Key.Enter, Key.Spacebar -> {
                    if (event.type == KeyEventType.KeyUp) active?.let(onActivate)
                    true
                }
                else -> navigate(event, options)
            }
        }

    fun close(
        restore: Boolean,
        onClose: () -> Unit,
    ) {
        restoreOnClose = restore
        onClose()
    }

    private fun navigate(
        event: KeyEvent,
        options: List<String>,
    ): Boolean {
        if (event.type != KeyEventType.KeyDown || options.isEmpty()) return false
        val index = options.indexOf(active)
        val next =
            when (event.key) {
                Key.DirectionDown -> options[(index + 1).mod(options.size)]
                Key.DirectionUp -> options[if (index < 0) options.lastIndex else (index - 1).mod(options.size)]
                Key.MoveHome -> options.first()
                Key.MoveEnd -> options.last()
                else -> typeAhead(event.utf16CodePoint.toChar(), options, index)
            }
        rows[next]?.requestFocus()
        return next != null
    }

    private fun typeAhead(
        character: Char,
        options: List<String>,
        index: Int,
    ): String? {
        if (!character.isLetterOrDigit()) return null
        if (lastType.elapsedNow().inWholeMilliseconds > TYPEAHEAD_MILLIS) search = ""
        lastType = TimeSource.Monotonic.markNow()
        // Keep one extra character to represent a search longer than every label.
        search = (search + character).take(options.maxOf(String::length) + 1)
        val prefix = if (search.all { it.equals(character, ignoreCase = true) }) character.toString() else search
        return (options.drop(index + 1) + options.take(index + 1))
            .firstOrNull { it.startsWith(prefix, ignoreCase = true) }
    }

    @Composable
    fun optionModifier(
        label: String,
        enabled: Boolean,
        open: Boolean,
        interactionSource: MutableInteractionSource,
    ): Modifier {
        val requester = remember(label) { FocusRequester() }
        DisposableEffect(label, requester) {
            rows[label] = requester
            onDispose {
                if (rows[label] === requester) rows.remove(label)
                if (active == label) active = null
            }
        }
        return Modifier.focusRequester(requester).onFocusChanged { state ->
            if (state.isFocused) active = label
        }.then(
            // Base UI allows navigation to disabled rows after entering the menu.
            if (enabled) Modifier else Modifier.focusable(enabled = open, interactionSource = interactionSource),
        )
    }

    private fun KeyEvent.hasAccelerator() = isCtrlPressed || isMetaPressed || isAltPressed

    private companion object {
        const val TYPEAHEAD_MILLIS = 500L
    }
}
