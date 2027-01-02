package com.royhoshen2023.sipphone.pbx

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import com.royhoshen2023.sipphone.sip.AccountSettings
import com.royhoshen2023.sipphone.sip.AppLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** What the Keypad shows of Do Not Disturb. */
data class DndState(
    /** As the PBX last said, remembered per account so the Keypad shows it at launch. */
    val isOn: Boolean = false,
    /** The PBX has the module's Do Not Disturb API (it answered once). */
    val isSupported: Boolean = false,
    val isSaving: Boolean = false,
    /** Why the last change failed, shown under the Keypad's status. */
    val error: String? = null,
)

/**
 * Do Not Disturb for the signed-in extension, as the iPhone app's DoNotDisturb.swift (keep the two in step).
 * It's kept on the PBX by the Simple Sip Phone module (1.9.0+, GET/POST /pbxcore/api/sipphone/dnd): while
 * it's on, the PBX sends no push and handles calls to the extension as busy, so they go to its "on busy"
 * forwarding (for example voicemail). The app only shows and switches it; without the module the Keypad's
 * moon button stays hidden. Main thread only.
 */
object DoNotDisturb {
    private val _state = MutableStateFlow(DndState())
    val state: StateFlow<DndState> = _state.asStateFlow()

    private lateinit var prefs: SharedPreferences
    private var account = ""
    /** The app's, not a screen's: a change finishes even if the Keypad goes away meanwhile. */
    private val scope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate) }

    fun start(context: Context) {
        prefs = context.applicationContext.getSharedPreferences("dnd", Context.MODE_PRIVATE)
    }

    /** [refresh] from code that doesn't wait for it, such as the app coming back to the screen. */
    fun refreshLater(settings: AccountSettings) {
        scope.launch { refresh(settings) }
    }

    /** The Keypad's moon button. */
    fun switch(on: Boolean, settings: AccountSettings) {
        scope.launch { setOn(on, settings) }
    }

    /**
     * Loads the state from the PBX: when the Keypad appears, after registering and when the app comes back.
     * Shows the state last known for the account at once, before the PBX answers.
     */
    suspend fun refresh(settings: AccountSettings) {
        if (!::prefs.isInitialized || !settings.isComplete) return
        select(settings)
        val key = account
        // Offline or the web interface unreachable: keep what we had.
        val answer = try {
            withContext(Dispatchers.IO) { Pbx.client.get("dnd", settings) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            return
        }
        if (key != account) return
        when (answer.status) {
            200 -> readDnd(answer.text)?.let { apply(it, supported = true) }
            404 -> apply(false, supported = false)   // no module, or one older than 1.9.0
        }
    }

    /** Turns Do Not Disturb on or off on the PBX. */
    suspend fun setOn(on: Boolean, settings: AccountSettings) {
        if (!::prefs.isInitialized || !settings.isComplete || _state.value.isSaving) return
        select(settings)
        val key = account
        _state.update { it.copy(isSaving = true, error = null) }
        try {
            val answer = withContext(Dispatchers.IO) { Pbx.client.post("dnd", JSONObject().put("on", on), settings) }
            if (key != account) return
            when (val result = changeResult(answer.status, answer.text)) {
                is DndChange.Done -> {
                    apply(result.on, supported = true)
                    Presence.setDoNotDisturb(result.on, settings.username)
                }
                is DndChange.Unsupported -> {
                    apply(false, supported = false)
                    _state.update { it.copy(error = result.message) }
                }
                is DndChange.Failed -> _state.update { it.copy(error = result.message) }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (key != account) return
            AppLog.log("SipPhone: changing Do Not Disturb failed: $e")
            _state.update { it.copy(error = if (e is PbxError) e.message else "Couldn't reach the PBX: ${e.message ?: e}") }
        } finally {
            if (key == account) _state.update { it.copy(isSaving = false) }
        }
    }

    /** Signed out: forget this account's state (the PBX keeps it; signing in again loads it). */
    fun forget() {
        if (!::prefs.isInitialized) return
        if (account.isNotEmpty()) prefs.edit { remove(account) }
        account = ""
        _state.value = DndState()
    }

    /** Another account than before: show what was last known for it. */
    private fun select(settings: AccountSettings) {
        val key = "${settings.username}@${settings.domain}".lowercase()
        if (key == account) return
        account = key
        val cached = prefs.getString(key, null)
        _state.value = DndState(isOn = cached == "on", isSupported = cached == "on" || cached == "off")
    }

    private fun apply(on: Boolean, supported: Boolean) {
        _state.update { it.copy(isOn = on, isSupported = supported) }
        prefs.edit { putString(account, if (!supported) "unsupported" else if (on) "on" else "off") }
    }

    /** The module's answer, {"dnd": true}; null for anything else. */
    fun readDnd(text: String): Boolean? = try {
        val o = JSONObject(text)
        if (o.has("dnd")) o.getBoolean("dnd") else null
    } catch (_: Exception) {
        null
    }

    sealed interface DndChange {
        data class Done(val on: Boolean) : DndChange
        data class Unsupported(val message: String) : DndChange
        data class Failed(val message: String) : DndChange
    }

    /** What the PBX's answer to a change means, in the iPhone app's words. */
    fun changeResult(status: Int, text: String): DndChange = when (status) {
        200 -> readDnd(text)?.let { DndChange.Done(it) } ?: DndChange.Failed("Unexpected answer from the PBX.")
        401 -> DndChange.Failed("The PBX rejected your extension or SIP password.")
        404 -> DndChange.Unsupported("Do Not Disturb needs the Simple Sip Phone module 1.9.0 or later on the PBX.")
        else -> DndChange.Failed("The PBX returned HTTP $status.")
    }
}
