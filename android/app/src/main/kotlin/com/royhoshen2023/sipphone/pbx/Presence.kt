package com.royhoshen2023.sipphone.pbx

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import androidx.core.content.edit
import com.royhoshen2023.sipphone.sip.AppLog
import com.royhoshen2023.sipphone.sip.SipManager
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
import org.linphone.core.Account
import org.linphone.core.Content
import org.linphone.core.Core
import org.linphone.core.CoreListenerStub
import org.linphone.core.Event
import org.linphone.core.Factory
import org.linphone.core.RegistrationState
import org.linphone.core.SubscriptionState

/** What the Extensions tab, the Keypad and the car show. */
data class PresenceState(
    /** Every extension on the PBX, as its list last said (saved between launches). */
    val watched: List<WatchedExtension> = emptyList(),
    /** Live status by extension number, while subscribed. */
    val live: Map<String, ExtensionPresence> = emptyMap(),
    /** The SIP account is registered: the list can load and live status can run. */
    val isActive: Boolean = false,
    val directoryError: String? = null,
    val isLoading: Boolean = false,
)

/** Who is showing extensions' status: live status runs only while one of them does. */
enum class PresenceViewer { PHONE, CAR }

/**
 * Watches the PBX's extensions, as the iPhone app's PresenceManager (PresenceManager.swift; keep the two in
 * step). The list comes from the Simple Sip Phone module; live status from SIP SUBSCRIBE (Event: presence)
 * for each extension through the registered account. Asterisk-based PBXs such as MikoPBX answer with PIDF
 * NOTIFYs built from their extension hints, so no API key or extra PBX setup is needed.
 *
 * Unlike an iPhone app, an Android app keeps running in the background, and NOTIFYs for hundreds of
 * extensions would wake it all day: so the subscriptions run only while the app is on the screen or the car
 * shows it. Main thread only, where linphone's core lives.
 */
object Presence {
    private val _state = MutableStateFlow(PresenceState())
    val state: StateFlow<PresenceState> = _state.asStateFlow()

    private lateinit var core: Core
    private lateinit var prefs: SharedPreferences
    private var started = false
    private val subscriptions = mutableMapOf<String, Event>()
    private val viewers = mutableSetOf<PresenceViewer>()
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private const val EXPIRES = 600
    private const val MAX_WATCHED = 500
    private const val RETRY_MS = 30_000L
    private const val SAVED = "watched"

    fun start(appContext: Context, core: Core) {
        if (started) return
        started = true
        prefs = appContext.getSharedPreferences("presence", Context.MODE_PRIVATE)
        this.core = core
        _state.update { it.copy(watched = WatchedExtension.fromJson(prefs.getString(SAVED, null))) }
        core.addListener(object : CoreListenerStub() {
            override fun onAccountRegistrationStateChanged(core: Core, account: Account, state: RegistrationState, message: String) =
                registrationChanged(state)

            override fun onSubscriptionStateChanged(core: Core, linphoneEvent: Event, state: SubscriptionState) =
                subscriptionChanged(linphoneEvent, state)

            override fun onNotifyReceived(core: Core, linphoneEvent: Event, notifiedEvent: String, body: Content?) =
                notifyReceived(linphoneEvent, body?.utf8Text)
        })
    }

    /** The PBX's name for an extension number, or "" if it isn't in the list. Safe from any thread. */
    fun name(number: String): String = _state.value.watched.firstOrNull { it.number == number }?.name ?: ""

    // region The extension list from the PBX

    /** Loads all extensions from MikoPBX (needs the Simple Sip Phone module) and watches each one. */
    suspend fun refreshDirectory() {
        val settings = SipManager.settings.value
        // Only while signed in: after Unregister the saved password must not bring the list back.
        if (!started || !settings.isComplete || !_state.value.isActive || _state.value.isLoading) return
        _state.update { it.copy(isLoading = true) }
        try {
            val entries = withContext(Dispatchers.IO) { Pbx.client.fetchExtensions(settings) }
            if (!_state.value.isActive) return   // signed out while loading
            applyDirectory(entries)
            _state.update { it.copy(directoryError = null) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            _state.update { it.copy(directoryError = e.message ?: "Couldn't reach the PBX.") }
            AppLog.log("SipPhone: loading the extension list failed: $e")
        } finally {
            _state.update { it.copy(isLoading = false) }
        }
    }

    /**
     * Called when the account is removed (unregister, or before registering again). linphone doesn't always
     * report a removed account as signed out, so status subscriptions are stopped here directly; otherwise
     * they keep retrying without credentials. With [clearList], the extension list and the remembered PBX web
     * address and certificates are forgotten too.
     */
    fun accountRemoved(clearList: Boolean) {
        if (!started) return
        _state.update { it.copy(isActive = false) }
        unsubscribeAll()
        if (!clearList) return
        setWatched(emptyList())
        _state.update { it.copy(directoryError = null) }
        Pbx.forget()
    }

    private fun applyDirectory(entries: List<DirectoryEntry>) {
        val list = entries.take(MAX_WATCHED).map { WatchedExtension(it.number, it.name, it.status, it.dnd) }
        val numbers = list.map { it.number }.toSet()
        _state.value.watched.map { it.number }.filter { it !in numbers }.forEach(::unsubscribe)
        setWatched(list)
        subscribeAll()
    }

    /** The app changed this account's Do Not Disturb: show it in the list now, not at the next reload. */
    fun setDoNotDisturb(on: Boolean, number: String) {
        val list = _state.value.watched
        val index = list.indexOfFirst { it.number == number }
        if (index < 0 || list[index].dnd == on) return
        setWatched(list.toMutableList().also { it[index] = it[index].copy(dnd = on) })
    }

    private fun setWatched(list: List<WatchedExtension>) {
        _state.update { it.copy(watched = list) }
        prefs.edit { if (list.isEmpty()) remove(SAVED) else putString(SAVED, WatchedExtension.toJson(list)) }
    }

    // endregion

    // region Subscriptions

    /** The app came to the screen or went away, or the car started or stopped showing extensions. */
    fun setShown(viewer: PresenceViewer, shown: Boolean) {
        if (!started) return
        val was = viewers.isNotEmpty()
        if (shown) viewers += viewer else viewers -= viewer
        val now = viewers.isNotEmpty()
        if (was == now) return
        if (now) subscribeAll() else unsubscribeAll()
    }

    private fun registrationChanged(state: RegistrationState) {
        when (state) {
            RegistrationState.Ok -> {
                val wasActive = _state.value.isActive
                _state.update { it.copy(isActive = true) }
                subscribeAll()
                if (!wasActive) scope.launch { refreshDirectory() }
            }
            RegistrationState.Cleared, RegistrationState.Failed, RegistrationState.None -> {
                _state.update { it.copy(isActive = false) }
                unsubscribeAll()
            }
            else -> {}
        }
    }

    private fun subscribeAll() {
        if (!_state.value.isActive || viewers.isEmpty()) return
        _state.value.watched.forEach { subscribe(it.number) }
    }

    private fun unsubscribeAll() {
        subscriptions.keys.toList().forEach(::unsubscribe)
        _state.update { it.copy(live = emptyMap()) }
    }

    private fun setLive(number: String, presence: ExtensionPresence?) = _state.update {
        it.copy(live = if (presence == null) it.live - number else it.live + (number to presence))
    }

    private fun subscribe(number: String) {
        if (!_state.value.isActive || viewers.isEmpty() || number in subscriptions) return
        val domain = SipManager.settings.value.domain
        val address = Factory.instance().createAddress("sip:$number@$domain") ?: run {
            setLive(number, ExtensionPresence.Failed("Invalid address"))
            return
        }
        try {
            val event = core.createSubscribe(address, "presence", EXPIRES)
            event.addCustomHeader("Accept", "application/pidf+xml")
            if (event.sendSubscribe(null) != 0) error("not sent")
            subscriptions[number] = event
            setLive(number, ExtensionPresence.Waiting)
        } catch (e: Exception) {
            setLive(number, ExtensionPresence.Failed("Couldn't subscribe"))
            AppLog.log("SipPhone: presence subscribe to $number failed: $e")
        }
    }

    private fun unsubscribe(number: String) {
        subscriptions.remove(number)?.let {
            try {
                it.terminate()
            } catch (_: Exception) {
                // already ended
            }
        }
        setLive(number, null)
    }

    private fun number(event: Event): String? =
        subscriptions.entries.firstOrNull { it.value == event }?.key ?: event.resource.username

    private fun subscriptionChanged(event: Event, state: SubscriptionState) {
        val number = number(event) ?: return
        if (number !in subscriptions) return
        when (state) {
            SubscriptionState.Error -> {
                subscriptions.remove(number)
                val code = event.errorInfo.protocolCode
                AppLog.log("SipPhone: presence subscription for $number failed with $code")
                when {
                    code == 404 -> setLive(number, ExtensionPresence.NotFound)
                    // No credentials (signed out): not an extension problem, and retrying can't help.
                    code == 401 || code == 407 || !_state.value.isActive -> setLive(number, null)
                    else -> {
                        setLive(number, ExtensionPresence.Failed(if (code > 0) "Error $code" else "No answer"))
                        retryLater(number)
                    }
                }
            }
            SubscriptionState.Terminated -> {
                // The PBX ended the subscription (e.g. after a reload): subscribe again shortly.
                subscriptions.remove(number)
                retryLater(number)
            }
            else -> {}
        }
    }

    private fun retryLater(number: String) {
        main.postDelayed({
            if (_state.value.watched.any { it.number == number }) subscribe(number)
        }, RETRY_MS)
    }

    private fun notifyReceived(event: Event, body: String?) {
        val number = number(event) ?: return
        if (number !in subscriptions || body.isNullOrEmpty()) return
        setLive(number, parsePidf(body))
    }

    // endregion
}
