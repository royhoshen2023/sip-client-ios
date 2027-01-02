package com.royhoshen2023.sipphone

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** The app's tabs. */
enum class AppTab { KEYPAD, RECENTS, EXTENSIONS, RECORDINGS, ACCOUNT }

/**
 * Requests to the screens from outside them, such as a tapped missed-call notification: which tab to show,
 * and a number to put on the keypad. The screens take each request once.
 */
object AppNavigation {
    private val _tab = MutableStateFlow<AppTab?>(null)
    val tab: StateFlow<AppTab?> = _tab.asStateFlow()

    private val _keypadNumber = MutableStateFlow<String?>(null)
    val keypadNumber: StateFlow<String?> = _keypadNumber.asStateFlow()

    fun show(tab: AppTab) {
        _tab.value = tab
    }

    /** Shows the keypad with [number] on it, ready to call. */
    fun showOnKeypad(number: String) {
        _keypadNumber.value = number
        _tab.value = AppTab.KEYPAD
    }

    fun tabShown() {
        _tab.value = null
    }

    fun keypadNumberTaken() {
        _keypadNumber.value = null
    }
}
