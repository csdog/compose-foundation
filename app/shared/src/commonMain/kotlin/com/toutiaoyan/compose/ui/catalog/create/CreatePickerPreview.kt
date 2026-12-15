package com.toutiaoyan.compose.ui.catalog.create

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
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

internal typealias CreatePreviewOverride = CreateConfiguration.() -> CreateConfiguration

internal fun CreateConfiguration.withPreview(
    preview: CreatePreviewOverride?,
    dialog: CreateDialog?,
): CreateConfiguration = preview.takeIf { dialog == null }?.invoke(this) ?: this

@Composable
internal fun <T> rememberCreatePickerPreview(
    open: Boolean,
    enabledOptions: List<T>,
    onChange: ((T?) -> Unit)?,
): CreatePickerPreview<T>? {
    if (!open || onChange == null) return null
    val scope = rememberCoroutineScope()
    val latestChange = rememberUpdatedState(onChange)
    val preview = remember(scope) { CreatePickerPreview<T>(scope) { latestChange.value(it) } }
    SideEffect { preview.retainEnabledOptions(enabledOptions) }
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
    private var pendingOption: T? = null
    private var shownOption: T? = null

    private fun schedule(option: T) {
        pending?.cancel()
        pendingOption = option
        pending =
            scope.launch {
                delay(PREVIEW_DEBOUNCE_MS)
                pendingOption = null
                shownOption = option
                onChange(option)
            }
    }

    fun retainEnabledOptions(options: List<T>) {
        pendingOption?.let { if (it !in options) cancelPending() }
        shownOption?.let { if (it !in options) clearShownOption() }
    }

    fun clear() {
        cancelPending()
        clearShownOption()
    }

    private fun cancelPending() {
        pending?.cancel()
        pending = null
        pendingOption = null
    }

    private fun clearShownOption() {
        shownOption = null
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
