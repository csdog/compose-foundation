package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.pointerInput
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal enum class CreateFontTarget { Body, Heading }

internal data class CreateFontPreview(val target: CreateFontTarget, val font: String) {
    fun applyTo(configuration: CreateConfiguration): CreateConfiguration =
        when (target) {
            CreateFontTarget.Body -> configuration.copy(bodyFont = font)
            CreateFontTarget.Heading -> configuration.copy(headingFont = font)
        }
}

internal fun CreateConfiguration.withFontPreview(
    preview: CreateFontPreview?,
    dialog: CreateDialog?,
): CreateConfiguration = preview.takeIf { dialog == null }?.applyTo(this) ?: this

@Composable
internal fun <T> rememberCreatePickerPreview(
    open: Boolean,
    onChange: ((T?) -> Unit)?,
): CreatePickerPreview<T>? {
    if (!open || onChange == null) return null
    val scope = rememberCoroutineScope()
    val latestChange = rememberUpdatedState(onChange)
    val preview = remember(scope) { CreatePickerPreview<T>(scope) { latestChange.value(it) } }
    DisposableEffect(preview) {
        onDispose { preview.clear() }
    }
    return preview
}

internal class CreatePickerPreview<T>(
    private val scope: CoroutineScope,
    private val onChange: (T?) -> Unit,
) {
    private var pending: Job? = null

    private fun schedule(option: T) {
        pending?.cancel()
        pending =
            scope.launch {
                delay(PREVIEW_DEBOUNCE_MS)
                onChange(option)
            }
    }

    fun clear() {
        pending?.cancel()
        pending = null
        onChange(null)
    }

    fun previewOnHighlight(
        option: T,
        onMouseHighlight: () -> Unit,
    ): Modifier =
        Modifier
            .onFocusChanged { if (it.isFocused) schedule(option) }
            .pointerInput(this, option) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent()
                        val hovering = event.type == PointerEventType.Enter || event.type == PointerEventType.Move
                        if (hovering && event.changes.any { it.type == PointerType.Mouse }) {
                            onMouseHighlight()
                            schedule(option)
                        }
                    }
                }
            }

    fun clearOnPointerExit(): Modifier =
        Modifier.pointerInput(this) {
            awaitPointerEventScope {
                while (true) {
                    if (awaitPointerEvent().type == PointerEventType.Exit) clear()
                }
            }
        }

    private companion object {
        const val PREVIEW_DEBOUNCE_MS = 50L
    }
}
