package com.royhoshen2023.sipphone.sip

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.edit
import com.royhoshen2023.sipphone.AppNavigation
import com.royhoshen2023.sipphone.AppTab
import com.royhoshen2023.sipphone.BuildConfig
import com.royhoshen2023.sipphone.history.CallHistory
import com.royhoshen2023.sipphone.history.CallRecord
import com.royhoshen2023.sipphone.pbx.DoNotDisturb
import com.royhoshen2023.sipphone.pbx.Pbx
import com.royhoshen2023.sipphone.pbx.RecordingPlayer
import com.royhoshen2023.sipphone.pbx.RecordingsStore
import com.royhoshen2023.sipphone.pbx.Presence
import com.royhoshen2023.sipphone.push.PushContent
import com.royhoshen2023.sipphone.push.PushRegistration
import com.royhoshen2023.sipphone.push.PushService
import com.royhoshen2023.sipphone.telecom.CallController
import com.royhoshen2023.sipphone.telecom.CallNotifications
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import org.linphone.core.Account
import org.linphone.core.Address
import org.linphone.core.AudioDevice
import org.linphone.core.Call
import org.linphone.core.Core
import org.linphone.core.CoreListenerStub
import org.linphone.core.Factory
import org.linphone.core.LogLevel
import org.linphone.core.MediaEncryption
import org.linphone.core.PayloadType
import org.linphone.core.Reason
import org.linphone.core.RegistrationState
import org.linphone.core.TransportType

enum class CallPhase { IDLE, INCOMING, OUTGOING, ACTIVE, ENDED }

/** Where the call's sound goes. */
enum class AudioRoute(val label: String) {
    PHONE("Phone"), SPEAKER("Speaker"), BLUETOOTH("Bluetooth"), HEADSET("Headset")
}

/** Whether calls can wake the app after it was closed (Firebase push), for the Account tab. */
enum class PushAvailability {
    /** Built without google-services.json: calls ring only while the app runs. */
    NOT_IN_BUILD,
    GETTING_TOKEN,
    ON,
    /** No push token from Firebase, e.g. a phone without Google Play services. */
    UNAVAILABLE,
}

/** What the screens show. */
data class SipState(
    val registrationText: String = "Not registered",
    val isRegistered: Boolean = false,
    /** Why registering failed, when the PBX's one-word answer needs explaining (shown on the Account tab). */
    val problem: RegistrationProblem? = null,
    val phase: CallPhase = CallPhase.IDLE,
    val remoteParty: String = "",
    val isMuted: Boolean = false,
    /** This phone put the call on hold (the other side hears the PBX's music on hold). */
    val isOnHold: Boolean = false,
    /** The other side put the call on hold. */
    val isHeldByRemote: Boolean = false,
    val lastCallError: String? = null,
    /** SystemClock.elapsedRealtime() when the call was answered, for the timer. */
    val connectedAt: Long? = null,
    /** Answered before the call's INVITE arrived (a call shown from a push): it's answered when it comes. */
    val isConnecting: Boolean = false,
    val push: PushAvailability = PushAvailability.NOT_IN_BUILD,
    /** Why Firebase gave no push token, in its words (with push UNAVAILABLE). */
    val pushProblem: String? = null,
    val audioRoutes: List<AudioRoute> = listOf(AudioRoute.PHONE, AudioRoute.SPEAKER),
    val audioRoute: AudioRoute = AudioRoute.PHONE,
)

/**
 * Owns the linphone SIP core: registration, placing and receiving calls, and in-call controls, as the
 * iPhone app's SipManager.swift (keep the two in step). Everything here runs on the main thread, where
 * linphone's core lives and iterates.
 */
object SipManager {
    private lateinit var context: Context
    private lateinit var store: AccountStore
    private lateinit var rejectedPassword: RejectedPassword
    lateinit var core: Core
        private set
    private lateinit var telecom: CallController
    private var started = false

    private val _state = MutableStateFlow(SipState())
    val state: StateFlow<SipState> = _state.asStateFlow()

    /** The account as edited on the Account tab; saved by register(). */
    private val _settings = MutableStateFlow(AccountSettings())
    val settings: StateFlow<AccountSettings> = _settings.asStateFlow()

    /** A setup link waiting for the user to confirm it. */
    private val _pendingSetup = MutableStateFlow<SetupLink?>(null)
    val pendingSetup: StateFlow<SetupLink?> = _pendingSetup.asStateFlow()

    private var registeredSettings: AccountSettings? = null
    private var stopWhenCallsEnd = false
    /** Call-IDs of the calls this phone ended or declined, so Android hears whose side hung up. */
    private val endedHere = mutableSetOf<String>()
    /** Call-IDs whose sound was already sent to a headset or Bluetooth device when they connected. */
    private val routedOnConnect = mutableSetOf<String>()
    /** Call-IDs of calls turned away because another call was going on: never shown, their end changes nothing. */
    private val turnedAway = mutableSetOf<String>()
    /** Call-IDs of incoming calls declined on this phone: Recents shows them as declined, not missed. */
    private val declinedHere = mutableSetOf<String>()
    /** Call-IDs not to put in Recents: the INVITE of a call declined before it came, recorded from its push. */
    private val notRecorded = mutableSetOf<String>()
    /** A number to call once the account is registered (Call back on a missed-call notification). */
    private var pendingDial: String? = null
    private val pendingDialTimeout = Runnable {
        val number = pendingDial ?: return@Runnable
        pendingDial = null
        AppLog.log("SipPhone: not registered in time to call back, leaving the number on the keypad")
        AppNavigation.showOnKeypad(number)
    }

    private val main = Handler(Looper.getMainLooper())
    /** This phone's Firebase push token, announced in the REGISTER (see PushRegistration). */
    private var pushToken: String? = null
    /** A call a push announced, whose INVITE hasn't arrived yet (see the iPhone app's CallKitManager). */
    private class PushedCall(val pushCallId: String, val caller: String, val callerName: String) {
        var answered = false
    }
    private var pushed: PushedCall? = null
    /** Declined before its INVITE arrived: until then (elapsedRealtime), the next INVITE is turned away as busy. */
    private var declineNextInviteUntil = 0L
    /** Push ids of calls whose caller already hung up, in case Firebase delivers the cancel before the call. */
    private val cancelledPushes = ArrayDeque<String>()
    private val pushTimeout = Runnable {
        if (pushed == null) return@Runnable
        AppLog.log("SipPhone: no INVITE within ${INVITE_WAIT / 1000} s of the push, ending the call screen")
        endPushed(declined = false)
    }

    fun start(appContext: Context) {
        if (started) return
        started = true
        context = appContext.applicationContext
        store = AccountStore(context)
        rejectedPassword = RejectedPassword(context)
        _settings.value = store.load()
        Pbx.start(context)
        DoNotDisturb.start(context)
        RecordingPlayer.start(context)

        val factory = Factory.instance()
        factory.enableLogcatLogs(true)
        // Debug builds include the full SIP messages, which Share log on the Account tab then contains.
        factory.loggingService.setLogLevel(if (BuildConfig.DEBUG) LogLevel.Message else LogLevel.Warning)
        factory.loggingService.addListener { _, _, level, message -> AppLog.keep("[$level] $message") }

        core = factory.createCore("", "", context)
        // "SipPhone/0.1.0 (Android)" instead of linphone's own name, so the PBX's logs and registrations
        // show which phone this is.
        core.setUserAgent("SipPhone", "${BuildConfig.VERSION_NAME} (Android)")
        core.ringDuringIncomingEarlyMedia = false
        // Use IPv4. Many PBXs only recognise IPv4 LAN subnets and treat IPv6 sources as WAN, rejecting the REGISTER.
        core.isIpv6Enabled = false
        // End a call whose other side vanished without a BYE (lost network, crashed phone).
        core.nortpTimeout = 30
        // Keep the NAT mapping to the PBX open so it can reach the app (BYE, CANCEL, re-INVITE) mid-call.
        core.isKeepAliveEnabled = true
        // CallService rings with the phone's ringtone, from the push on: linphone's ringer would only start
        // with the INVITE, and a call shown from a push would start ringing twice.
        core.isNativeRingingEnabled = false
        core.ring = null
        // Pushes are the app's own business (PushService, with the MikoPBX module), not linphone's.
        core.isPushNotificationEnabled = false
        configureAudioCodecs()

        telecom = CallController(context)
        // With Android's call system in charge, it also handles audio focus (other apps' sound pausing).
        core.config.setBool("audio", "android_disable_audio_focus_requests", telecom.isEnabled)

        core.addListener(object : CoreListenerStub() {
            override fun onCallStateChanged(core: Core, call: Call, state: Call.State, message: String) =
                handle(call, state, message)

            override fun onAccountRegistrationStateChanged(core: Core, account: Account, state: RegistrationState, message: String) =
                handleRegistration(state, message, account.error)

            override fun onAudioDevicesListUpdated(core: Core) = refreshAudioRoutes()
            override fun onAudioDeviceChanged(core: Core, audioDevice: AudioDevice) = refreshAudioRoutes()
        })
        Presence.start(context, core)   // extension status for the Extensions tab
        core.start()

        pushToken = context.getSharedPreferences("push", Context.MODE_PRIVATE).getString("token", null)
        if (PushService.project.isNotEmpty()) {
            _state.update { it.copy(push = if (pushToken != null) PushAvailability.ON else PushAvailability.GETTING_TOKEN) }
            PushService.requestToken(context) { token, problem ->
                if (token != null) setPushToken(token)
                else if (pushToken == null) _state.update { it.copy(push = PushAvailability.UNAVAILABLE, pushProblem = problem) }
            }
        }

        val s = _settings.value
        if (s.isComplete) {
            if (rejectedPassword.matches(s)) {
                // Trying again by itself would count as another failed sign-in on the PBX.
                AppLog.log("SipPhone: not registering: the PBX rejected this password last time (Save & register tries again)")
                _state.update { it.copy(registrationText = "Failed: wrong password", problem = RegistrationProblem.WRONG_PASSWORD) }
            } else {
                register()
            }
        }
    }

    /**
     * Use the codecs PBXs and desk phones speak natively: G.722 (HD voice), then G.711 (PCMA/PCMU).
     * Opus is turned off: Asterisk/MikoPBX has to convert it for every other phone, and its Opus decoder
     * rejects some of linphone's packets, which drops audio.
     */
    private fun configureAudioCodecs() {
        val preferred = listOf("G722", "PCMA", "PCMU")
        val ordered = mutableListOf<PayloadType>()
        val rest = mutableListOf<PayloadType>()
        for (pt in core.audioPayloadTypes) {
            val mime = pt.mimeType.uppercase()
            if (mime in preferred) {
                pt.enable(true)
                ordered += pt
            } else {
                // telephone-event (DTMF) is kept; everything else (Opus, Speex, iLBC, ...) is off.
                pt.enable(mime == "TELEPHONE-EVENT")
                rest += pt
            }
        }
        ordered.sortBy { preferred.indexOf(it.mimeType.uppercase()) }
        core.audioPayloadTypes = (ordered + rest).toTypedArray()
        AppLog.log("SipPhone: audio codecs: ${ordered.joinToString { it.mimeType }}")
    }

    // region Account

    fun editSettings(change: (AccountSettings) -> AccountSettings) = _settings.update(change)

    /** A link opened the app: ask the user to confirm it. Returns false for links that aren't setup links. */
    fun openSetupLink(url: String): Boolean {
        val link = SetupLink.parse(url)
        if (link == null) {
            if ("setup" in url) AppLog.log("SipPhone: a setup link was opened but its details are missing or not usable")
            return false
        }
        AppLog.log("SipPhone: setup link opened for ${link.username}@${link.server} (${link.transport.label})")
        _pendingSetup.value = link
        return true
    }

    fun dismissSetup() { _pendingSetup.value = null }

    /**
     * The user confirmed a setup link: use its account and register. Without a password in the link the
     * account is filled in but not saved, for the user to type the password and tap Save & register.
     */
    fun applySetup(link: SetupLink) {
        _settings.update {
            it.copy(username = link.username, domain = link.server, transport = link.transport, password = link.password)
        }
        _pendingSetup.value = null
        if (link.password.isEmpty()) return
        AppLog.log("SipPhone: registering ${link.username}@${link.server} from a setup link")
        saveAndRegister()
    }

    /**
     * Save & register on the Account tab, or a setup link: as [register], and the PBX's web address and
     * certificates are found again, so a PBX whose certificate was replaced works again.
     */
    fun saveAndRegister() {
        Pbx.forget()
        register()
    }

    /** Whether the PBX rejected these credentials last time (the module's calls then wait too). */
    fun passwordWasRejected(s: AccountSettings): Boolean = ::rejectedPassword.isInitialized && rejectedPassword.matches(s)

    fun register() {
        val s = _settings.value.trimmed()
        _settings.value = s
        store.save(s)
        if (!s.isComplete) return
        // Saved by the user (or a setup link): try these credentials, even if the PBX rejected them before.
        rejectedPassword.forget()
        _state.update { it.copy(problem = null) }
        stopWhenCallsEnd = false
        registeredSettings = s
        unregister(removeOnly = true)

        // Another extension or PBX: the old extension list doesn't belong to it.
        val identity = "${s.username}@${s.domain}".lowercase()
        val prefs = context.getSharedPreferences("account", Context.MODE_PRIVATE)
        val last = prefs.getString(LAST_IDENTITY, null)
        if (last != null && last != identity) {
            Presence.accountRemoved(clearList = true)
            forgetRecordings()
        }
        prefs.edit { putString(LAST_IDENTITY, identity) }

        try {
            val factory = Factory.instance()
            val auth = factory.createAuthInfo(s.username, "", s.password, "", "", s.host)
            val params = core.createAccountParams()
            params.setIdentityAddress(
                factory.createAddress("sip:${s.username}@${s.domain}")
                    ?: throw IllegalArgumentException("the user name or server isn't valid")
            )
            val server = factory.createAddress("sip:${s.domain}")
                ?: throw IllegalArgumentException("the server isn't a valid address")
            server.setTransport(if (s.transport == SipTransport.TCP) TransportType.Tcp else TransportType.Udp)
            params.setServerAddress(server)
            params.isRegisterEnabled = true
            // Send every request through the PBX, including BYE/CANCEL inside a call. Otherwise linphone
            // sends them to the address in the PBX's Contact header, which is often an external/NAT address
            // the phone can't reach, so hanging up never reaches the other side.
            params.isOutboundProxyEnabled = true
            // Pushes are the app's own business (PushService), not linphone's.
            params.pushNotificationAllowed = false
            params.remotePushNotificationAllowed = false
            applyPushParameters(params)

            val account = core.createAccount(params)
            core.addAuthInfo(auth)
            core.addAccount(account)
            core.defaultAccount = account
        } catch (e: Exception) {
            _state.update { it.copy(registrationText = "Config error: ${e.message}") }
        }
    }

    fun unregister(removeOnly: Boolean = false) {
        // Stop status subscriptions before the credentials go; Unregister also forgets the extension list.
        Presence.accountRemoved(clearList = !removeOnly)
        for (account in core.accountList) {
            if (!removeOnly) {
                account.params.clone().let {
                    it.isRegisterEnabled = false
                    account.setParams(it)
                }
            }
            core.removeAccount(account)
        }
        core.clearAllAuthInfo()
        if (!removeOnly) {
            stopWhenCallsEnd = false
            _state.update { it.copy(isRegistered = false, registrationText = "Not registered", problem = null) }
            DoNotDisturb.forget()
            forgetRecordings()
        }
    }

    /** Signed out, or another account: the call recordings downloaded for the account go too. */
    private fun forgetRecordings() {
        RecordingPlayer.stop()
        RecordingsStore.clear()
        RecordingPlayer.clearCache()
    }

    private fun handleRegistration(state: RegistrationState, message: String, reason: Reason) {
        val current = _state.value
        // The account removed after a rejected password reports "None" on its way out: keep saying why.
        if (current.problem == RegistrationProblem.WRONG_PASSWORD &&
            (state == RegistrationState.None || state == RegistrationState.Cleared)) return
        if (state == RegistrationState.Ok) {
            rejectedPassword.forget()
            stopWhenCallsEnd = false
            pendingDial?.let { number ->
                pendingDial = null
                main.removeCallbacks(pendingDialTimeout)
                AppLog.log("SipPhone: registered, calling back")
                main.post { dial(number) }
            }
        }
        if (state == RegistrationState.Failed && reason == Reason.Unauthorized) {
            _state.update { it.copy(isRegistered = false) }
            stopAfterRejectedPassword()
            return
        }
        _state.update {
            it.copy(
                isRegistered = state == RegistrationState.Ok,
                problem = if (state == RegistrationState.Progress || state == RegistrationState.Refreshing) it.problem
                    else if (state == RegistrationState.Failed && reason == Reason.Forbidden) RegistrationProblem.REFUSED_NETWORK
                    else null,
                registrationText = when (state) {
                    RegistrationState.Ok -> "Registered"
                    RegistrationState.Progress, RegistrationState.Refreshing -> "Registering…"
                    RegistrationState.Failed -> "Failed: $message"
                    else -> "Not registered"
                },
            )
        }
    }

    /**
     * The PBX rejected the extension or password: 401 again after linphone answered its challenge. linphone
     * would try again every minute, and the app each time it opens. Each try counts as a failed sign-in,
     * and a few in a row make MikoPBX's intrusion protection ban this phone's address (from then on every
     * REGISTER gets 403 Forbidden, whatever the password). So stop until the user taps Save & register.
     */
    private fun stopAfterRejectedPassword() {
        _state.update { it.copy(registrationText = "Failed: wrong password", problem = RegistrationProblem.WRONG_PASSWORD) }
        rejectedPassword.remember(registeredSettings ?: _settings.value)
        // During a call, the account carries the call's requests: stop once the calls are over.
        if (hasLiveCall()) {
            stopWhenCallsEnd = true
            return
        }
        stopWhenCallsEnd = false
        AppLog.log("SipPhone: the PBX rejected the password of ${(registeredSettings ?: _settings.value).username}, not trying again until Save & register")
        // Forget the password first: removing the account sends an unREGISTER, which would sign in with it again.
        core.clearAllAuthInfo()
        unregister(removeOnly = true)
    }

    /** Firebase gave this phone's push token, or a new one: register again, so the PBX learns it. */
    fun setPushToken(token: String) {
        if (!PushRegistration.isUsable(token, PushService.project)) {
            AppLog.log("SipPhone: Firebase gave a push token the PBX module wouldn't accept, not using it")
            if (pushToken == null) {
                _state.update { it.copy(push = PushAvailability.UNAVAILABLE, pushProblem = "its token has an unexpected format") }
            }
            return
        }
        _state.update { it.copy(push = PushAvailability.ON, pushProblem = null) }
        if (token == pushToken) return
        pushToken = token
        context.getSharedPreferences("push", Context.MODE_PRIVATE).edit().putString("token", token).apply()
        AppLog.log("SipPhone: push token ${token.take(8)}… received")
        val account = core.defaultAccount ?: return
        val params = account.params.clone()
        applyPushParameters(params)
        account.setParams(params)
    }

    /**
     * With a push token the registration carries it (pn-provider=fcm; MikoPBX's SipPhone module 1.13.0+ reads
     * it) and lasts 7 days, so the extension stays online while the app is closed; a call's push wakes it.
     */
    private fun applyPushParameters(params: org.linphone.core.AccountParams) {
        params.contactUriParameters = PushRegistration.contactParameters(pushToken, PushService.project)
        params.expires = PushRegistration.expires(pushToken, PushService.project)
    }

    /** Share log's first lines: pushes and the registration now, whatever the log still holds. */
    fun diagnostics(): String {
        val s = _state.value
        val push = when (s.push) {
            PushAvailability.ON -> "on, project ${PushService.project}, token ${pushToken?.take(8) ?: "?"}…"
            PushAvailability.GETTING_TOKEN -> "waiting for a token from Firebase"
            PushAvailability.UNAVAILABLE -> "no token from Firebase: ${s.pushProblem ?: "no reason given"}"
            PushAvailability.NOT_IN_BUILD -> "not in this build"
        }
        val params = if (started) core.defaultAccount?.params else null
        val registration = if (params == null) "no account" else
            "${s.registrationText}, ${params.transport}, expires ${params.expires} s, " +
                if (params.contactUriParameters.isNullOrEmpty()) "no push parameters" else "with push parameters"
        return "Push: $push\nRegistration: $registration"
    }

    /** The app came to the screen: register again, so the PBX has the phone's current address. */
    fun appBecameActive() {
        if (!started) return
        core.enterForeground()
        if (core.defaultAccount == null) return
        AppLog.log("SipPhone: app became active, renewing the registration")
        reconnectIfStale()
        core.refreshRegisters()
        // Do Not Disturb may have been changed elsewhere (another phone, the PBX).
        DoNotDisturb.refreshLater(_settings.value)
    }

    fun appWentToBackground() {
        if (started) core.enterBackground()
    }

    /** A push woke the app: register right away, so the PBX sees the app is awake and dials it. */
    private fun wakeForPush() {
        val account = core.defaultAccount ?: run {
            AppLog.log("SipPhone: push, but no account is set up to register")
            return
        }
        // Just started by the push: its first REGISTER is on the way.
        if (account.state == RegistrationState.Progress) return
        AppLog.log("SipPhone: push woke the app, re-registering (account state: ${account.state})")
        // Also tells linphone the network is back, which Doze may have cut off while the app slept.
        AppLog.log("SipPhone: checking the connection to the PBX")
        core.processPushNotification("")
        core.refreshRegisters()
    }

    /**
     * Over TCP, a connection to the PBX can die while the app is in the background without either side
     * noticing, and a REGISTER sent on it waits about 30 seconds to time out. linphone's push check finds a
     * dead connection at once and opens a new one (see the iPhone app's reconnectIfStale).
     */
    private fun reconnectIfStale() {
        if (core.defaultAccount?.params?.transport != TransportType.Tcp) return
        AppLog.log("SipPhone: checking the TCP connection to the PBX")
        core.processPushNotification("")
    }

    // endregion

    // region Calls

    private val currentCall: Call? get() = core.currentCall ?: core.calls.firstOrNull()

    private fun Call.isLive() = state != Call.State.End && state != Call.State.Released && state != Call.State.Error

    private fun Call.isRinging() = state == Call.State.IncomingReceived || state == Call.State.IncomingEarlyMedia

    private fun hasLiveCall() = core.calls.any { it.isLive() }

    private val Call.id: String get() = callLog.callId ?: ""

    /** Dial a number or extension through the registrar, or a full SIP address or IP address to call an IP phone directly. */
    fun dial(typed: String) {
        val uri = dialTarget(typed, _settings.value) ?: return
        context.getSharedPreferences("calls", Context.MODE_PRIVATE).edit().putString("lastDialed", typed.trim()).apply()
        val address = Factory.instance().createAddress(uri) ?: run {
            _state.update { it.copy(lastCallError = "Not a valid number or address") }
            return
        }
        val params = core.createCallParams(null) ?: return
        params.mediaEncryption = MediaEncryption.None
        if (core.inviteAddressWithParams(address, params) == null) {
            _state.update { it.copy(lastCallError = "Call failed") }
        }
    }

    /**
     * Call back from a missed-call notification: now if registered, else as soon as the account registers
     * (the app may have just been started for it), or the number waits on the keypad after 15 seconds.
     */
    fun dialWhenRegistered(number: String) {
        if (!started) return
        main.removeCallbacks(pendingDialTimeout)
        if (_state.value.isRegistered) {
            pendingDial = null
            dial(number)
            return
        }
        AppLog.log("SipPhone: calling back once registered")
        pendingDial = number
        AppNavigation.show(AppTab.KEYPAD)
        main.postDelayed(pendingDialTimeout, 15_000)
    }

    /** The number called last, for Redial. */
    fun lastDialed(): String = context.getSharedPreferences("calls", Context.MODE_PRIVATE).getString("lastDialed", "") ?: ""

    fun answer() {
        if (pushed != null) {
            answerPushed()
            return
        }
        val call = core.calls.firstOrNull { it.isRinging() } ?: return
        AppLog.log("SipPhone: answering")
        call.accept()
    }

    /** Ends the call, or declines the ringing one. */
    fun hangUp() {
        if (pushed != null) {
            declinePushed()
            return
        }
        val call = core.calls.firstOrNull { it.isRinging() } ?: currentCall ?: return
        end(call)
    }

    /**
     * Hangs up, or turns a ringing call away as busy (486 Busy Here), as desk phones do: MikoPBX then
     * treats it like a busy phone, with the extension's "on busy" forwarding (voicemail, a mobile) or a
     * busy caller. A 603 Decline reaches the caller as 403 Forbidden, since Asterisk maps it to "call
     * rejected" (see the iPhone app's CallKitManager.endSipCall).
     */
    private fun end(call: Call) {
        endedHere += call.id
        if (call.isRinging()) {
            declinedHere += call.id
            AppLog.log("SipPhone: declining the call as busy (486)")
            if (call.decline(Reason.Busy) != 0) call.terminate()
        } else {
            call.terminate()
        }
    }

    /** Asked by Android (a watch, a car or a Bluetooth headset): answer this call. False if it isn't ringing. */
    fun answerFromSystem(call: Call): Boolean {
        if (!call.isRinging()) return false
        AppLog.log("SipPhone: answering (asked by Android)")
        return call.accept() == 0
    }

    /** Asked by Android (a watch, a car, a Bluetooth headset, or the call screen): end this call. */
    fun endFromSystem(call: Call) {
        if (!call.isLive()) return
        end(call)
    }

    fun wasEndedHere(call: Call) = call.id in endedHere

    fun setMuted(muted: Boolean) {
        core.isMicEnabled = !muted
        _state.update { it.copy(isMuted = muted) }
    }

    /** Hold or resume. Returns false if the call can't be held or resumed in its state. */
    fun setOnHold(onHold: Boolean, call: Call? = currentCall): Boolean {
        call ?: return false
        val state = call.state
        when {
            onHold && (state == Call.State.Paused || state == Call.State.Pausing) -> return true
            !onHold && (state == Call.State.StreamsRunning || state == Call.State.PausedByRemote) -> return true
            onHold && (state == Call.State.StreamsRunning || state == Call.State.PausedByRemote) -> {}
            !onHold && state == Call.State.Paused -> {}
            else -> {
                AppLog.log("SipPhone: can't ${if (onHold) "hold" else "resume"} the call while it is $state")
                return false
            }
        }
        val result = if (onHold) call.pause() else call.resume()
        AppLog.log("SipPhone: call ${if (onHold) "put on hold" else "resumed"}${if (result != 0) " failed ($result)" else ""}")
        return result == 0
    }

    /** Send DTMF, e.g. the door-open code on an intercom or door station. */
    fun sendDtmf(digit: Char) {
        currentCall?.sendDtmf(digit)
    }

    private fun AudioDevice.route(): AudioRoute? = when (type) {
        AudioDevice.Type.Earpiece -> AudioRoute.PHONE
        AudioDevice.Type.Speaker -> AudioRoute.SPEAKER
        AudioDevice.Type.Bluetooth, AudioDevice.Type.HearingAid -> AudioRoute.BLUETOOTH
        AudioDevice.Type.Headset, AudioDevice.Type.Headphones, AudioDevice.Type.GenericUsb -> AudioRoute.HEADSET
        else -> null
    }

    private fun refreshAudioRoutes() {
        val outputs = core.audioDevices.filter { it.hasCapability(AudioDevice.Capabilities.CapabilityPlay) }
        val routes = outputs.mapNotNull { it.route() }.distinct().sortedBy { it.ordinal }
        val current = (currentCall?.outputAudioDevice ?: core.outputAudioDevice)?.route() ?: AudioRoute.PHONE
        _state.update { it.copy(audioRoutes = routes.ifEmpty { listOf(AudioRoute.PHONE, AudioRoute.SPEAKER) }, audioRoute = current) }
    }

    fun selectAudio(route: AudioRoute) {
        val call = currentCall ?: return
        val devices = core.audioDevices
        val output = devices.firstOrNull { it.route() == route && it.hasCapability(AudioDevice.Capabilities.CapabilityPlay) } ?: return
        call.outputAudioDevice = output
        // A headset or Bluetooth device's own microphone with it; the phone's otherwise.
        val input = when (route) {
            AudioRoute.BLUETOOTH, AudioRoute.HEADSET ->
                devices.firstOrNull { it.route() == route && it.hasCapability(AudioDevice.Capabilities.CapabilityRecord) }
            else -> devices.firstOrNull { it.type == AudioDevice.Type.Microphone }
        }
        input?.let { call.inputAudioDevice = it }
        AppLog.log("SipPhone: sound to ${route.label} (${output.deviceName})")
        refreshAudioRoutes()
    }

    /** A call that connects while a Bluetooth device or headset is there uses it, as phone calls do. */
    private fun routeOnConnect(call: Call) {
        if (!routedOnConnect.add(call.id)) return
        val routes = core.audioDevices.filter { it.hasCapability(AudioDevice.Capabilities.CapabilityPlay) }.mapNotNull { it.route() }
        when {
            AudioRoute.BLUETOOTH in routes -> selectAudio(AudioRoute.BLUETOOTH)
            AudioRoute.HEADSET in routes -> selectAudio(AudioRoute.HEADSET)
            else -> refreshAudioRoutes()
        }
    }

    private fun describe(code: Int): String = when (code) {
        403 -> "Forbidden"
        404 -> "Not found (user isn't signed in)"
        408 -> "Timed out"
        480 -> "Unavailable (user offline)"
        486 -> "Busy"
        487 -> "Cancelled"
        488 -> "Incompatible audio settings"
        603 -> "Declined"
        else -> "Call failed"
    }

    /** Back to the keypad once no call is still going (calls that have ended don't count). */
    private fun returnToIdleIfNoCalls() {
        val live = hasLiveCall() || pushed != null
        if (!live && stopWhenCallsEnd) stopAfterRejectedPassword()
        val phase = _state.value.phase
        if (live || phase == CallPhase.IDLE) return
        _state.update {
            it.copy(phase = CallPhase.IDLE, isMuted = false, isOnHold = false, isHeldByRemote = false, connectedAt = null)
        }
        core.isMicEnabled = true
        CallNotifications.cancel(context)   // if it was shown without the call service
        endedHere.clear()
        routedOnConnect.clear()
    }

    // region Pushes

    /** A push from PushService: a call is coming (or its caller hung up before the phone could take it). */
    fun handlePush(data: Map<String, String>) {
        if (!started) return
        val push = when (val result = PushContent.read(data, store.load().password, System.currentTimeMillis() / 1000)) {
            is PushContent.Read -> result.push
            is PushContent.Dropped -> {
                AppLog.log("SipPhone: dropped a push because ${result.why}")
                return
            }
        }
        if (push.type == "cancel") {
            cancelledPushes.addLast(push.callId)
            while (cancelledPushes.size > 20) cancelledPushes.removeFirst()
            if (pushed?.pushCallId == push.callId) {
                AppLog.log("SipPhone: the caller hung up before the INVITE arrived, ending the call screen")
                endPushed(declined = false)
            }
            // Otherwise its INVITE already came, and the PBX's CANCEL ends it.
            return
        }
        when {
            push.callId in cancelledPushes -> AppLog.log("SipPhone: push for a call its caller already hung up, ignoring it")
            pushed?.pushCallId == push.callId -> AppLog.log("SipPhone: the same call pushed again, ignoring it")
            // Already on a call (or its INVITE came first): the PBX's INVITE is turned away as busy, or is this call.
            pushed != null || hasLiveCall() -> AppLog.log("SipPhone: push for a call while another is going on")
            else -> showPushedCall(push)
        }
        wakeForPush()
    }

    private fun showPushedCall(push: PushContent) {
        AppLog.log("SipPhone: push for a call from ${push.caller}, ringing and waiting for the INVITE")
        pushed = PushedCall(push.callId, push.caller, push.callerName)
        declineNextInviteUntil = 0
        _state.update {
            it.copy(lastCallError = null, phase = CallPhase.INCOMING, remoteParty = push.callerName, isConnecting = false)
        }
        main.postDelayed(pushTimeout, INVITE_WAIT)
        telecom.addPushed(push.callerName, push.caller)
    }

    /** Answer on the call screen, a watch or in the car before the INVITE: answer it when it comes. */
    fun answerPushed(): Boolean {
        val waiting = pushed ?: return false
        if (!waiting.answered) {
            AppLog.log("SipPhone: answered before the INVITE arrived, answering it when it comes")
            waiting.answered = true
            _state.update { it.copy(isConnecting = true) }
        }
        return true
    }

    /** Declined before the INVITE: it's turned away as busy (486) when it comes, as a ringing call is. */
    fun declinePushed() {
        pushed ?: return
        AppLog.log("SipPhone: declined before the INVITE arrived, it'll be turned away as busy (486)")
        declineNextInviteUntil = SystemClock.elapsedRealtime() + INVITE_WAIT
        endPushed(declined = true)
    }

    private fun endPushed(declined: Boolean) {
        main.removeCallbacks(pushTimeout)
        pushed?.let {
            CallHistory.add(
                CallRecord(callId = "", number = it.caller, name = it.callerName, direction = CallRecord.Direction.INCOMING,
                    outcome = if (declined) CallRecord.Outcome.DECLINED else CallRecord.Outcome.MISSED,
                    date = System.currentTimeMillis(), duration = 0)
            )
        }
        pushed = null
        telecom.endPushed(declined)
        _state.update { it.copy(phase = CallPhase.ENDED, isConnecting = false) }
        main.postDelayed({ returnToIdleIfNoCalls() }, 1500)
    }

    /**
     * The INVITE of a call a push showed: it joins that call, and is answered if Answer was tapped already.
     * One call at a time: the first INVITE while a pushed call waits is its call, as on the iPhone.
     */
    private fun attachToPushedCall(call: Call, remote: String, waiting: PushedCall) {
        AppLog.log("SipPhone: INVITE matched to the pushed call")
        main.removeCallbacks(pushTimeout)
        pushed = null
        _state.update { it.copy(phase = CallPhase.INCOMING, remoteParty = remote) }
        telecom.add(call, remote)
        if (waiting.answered) {
            // Not from inside linphone's state callback.
            main.post {
                if (call.isRinging()) {
                    AppLog.log("SipPhone: answering the INVITE (Answer was tapped before it came)")
                    call.accept()
                }
            }
        }
    }

    // endregion

    private fun handle(call: Call, state: Call.State, message: String) {
        val address = call.remoteAddress
        val remote = address.displayName?.takeIf { it.isNotEmpty() } ?: pbxName(address)
            ?: address.username?.takeIf { it.isNotEmpty() } ?: address.asStringUriOnly() ?: "Unknown"
        AppLog.log("SipPhone: call state -> $state ($message) dir=${call.dir} reason=${call.reason} id=${call.id}")
        if (call.id in turnedAway) {
            if (state == Call.State.Released) {
                turnedAway -= call.id
                record(call)
            }
            return
        }

        when (state) {
            Call.State.IncomingReceived, Call.State.PushIncomingReceived -> {
                pushed?.let {
                    attachToPushedCall(call, remote, it)
                    return
                }
                if (SystemClock.elapsedRealtime() < declineNextInviteUntil) {
                    AppLog.log("SipPhone: INVITE for a call declined before it arrived, declining it as busy (486)")
                    declineNextInviteUntil = 0
                    turnedAway += call.id
                    notRecorded += call.id
                    call.decline(Reason.Busy)
                    return
                }
                if (core.calls.any { it.id != call.id && it.isLive() }) {
                    // One call at a time, as on the iPhone: turn the new caller away without touching the current call.
                    AppLog.log("SipPhone: second incoming call while busy, declining it as busy (486)")
                    turnedAway += call.id
                    call.decline(Reason.Busy)
                    return
                }
                _state.update {
                    it.copy(
                        lastCallError = if (it.phase != CallPhase.INCOMING) null else it.lastCallError,
                        phase = CallPhase.INCOMING, remoteParty = remote,
                    )
                }
                if (state == Call.State.IncomingReceived) callStarted(call, remote)
            }
            Call.State.OutgoingInit -> {
                _state.update { it.copy(lastCallError = null, phase = CallPhase.OUTGOING, remoteParty = remote) }
                callStarted(call, remote)
            }
            Call.State.OutgoingProgress, Call.State.OutgoingRinging, Call.State.OutgoingEarlyMedia ->
                _state.update { it.copy(phase = CallPhase.OUTGOING, remoteParty = remote) }
            Call.State.Connected, Call.State.StreamsRunning -> {
                _state.update {
                    it.copy(
                        phase = CallPhase.ACTIVE, isOnHold = false, isHeldByRemote = false, isConnecting = false,
                        connectedAt = it.connectedAt ?: SystemClock.elapsedRealtime(),
                    )
                }
                if (state == Call.State.StreamsRunning) routeOnConnect(call)
            }
            Call.State.Pausing, Call.State.Paused -> _state.update { it.copy(isOnHold = true) }
            Call.State.PausedByRemote -> _state.update { it.copy(isHeldByRemote = true) }
            Call.State.End, Call.State.Error -> {
                val info = call.errorInfo
                val error = when {
                    info != null && info.protocolCode >= 300 ->
                        "${info.protocolCode} ${info.phrase?.takeIf { it.isNotEmpty() } ?: describe(info.protocolCode)}"
                    state == Call.State.Error -> message.ifEmpty { "Call failed" }
                    else -> null
                }
                _state.update { it.copy(phase = CallPhase.ENDED, isConnecting = false, lastCallError = error ?: it.lastCallError) }
                AppLog.log("SipPhone call ended: state=$state message=$message error=${error ?: "-"}")
                // Close the call screen shortly after, even if linphone's Released event comes late or never.
                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ returnToIdleIfNoCalls() }, 1500)
            }
            Call.State.Released -> {
                record(call)
                returnToIdleIfNoCalls()
            }
            else -> {}
        }
    }

    /**
     * For calls through the PBX without a name (those this phone makes), the extension's name from the PBX's
     * list, as on the iPhone. Direct calls to an IP phone keep their address.
     */
    private fun pbxName(address: Address): String? {
        val number = address.username?.takeIf { it.isNotEmpty() } ?: return null
        if (!address.domain.equals(_settings.value.host, ignoreCase = true)) return null
        return Presence.name(number).takeIf { it.isNotEmpty() }
    }

    /** Puts a finished call in Recents, with the outcome the iPhone app would show (see CallRecord.outcome). */
    private fun record(call: Call) {
        val log = call.callLog
        val callId = log.callId ?: ""
        val here = declinedHere.remove(callId)
        if (notRecorded.remove(callId)) return
        val incoming = log.dir == Call.Dir.Incoming
        val status = when (log.status) {
            Call.Status.Success -> CallRecord.EndStatus.SUCCESS
            Call.Status.Declined, Call.Status.DeclinedElsewhere -> CallRecord.EndStatus.DECLINED
            Call.Status.Missed -> CallRecord.EndStatus.MISSED
            Call.Status.Aborted, Call.Status.EarlyAborted -> CallRecord.EndStatus.ABORTED
            Call.Status.AcceptedElsewhere -> CallRecord.EndStatus.ACCEPTED_ELSEWHERE
            else -> CallRecord.EndStatus.OTHER
        }
        val outcome = CallRecord.outcome(status, incoming, call.reason == Reason.Busy, here)
        val address = if (incoming) log.fromAddress else log.toAddress
        val number = address.username?.takeIf { it.isNotEmpty() } ?: address.asStringUriOnly() ?: "Unknown"
        CallHistory.add(
            CallRecord(
                callId = callId, number = number, name = address.displayName ?: "",
                direction = if (incoming) CallRecord.Direction.INCOMING else CallRecord.Direction.OUTGOING,
                outcome = outcome,
                date = if (log.startDate > 0) log.startDate * 1000 else System.currentTimeMillis(),
                duration = if (outcome == CallRecord.Outcome.ANSWERED) log.duration else 0,
            )
        )
    }

    /**
     * A call to show: Android's call system, then the call notification and the service that keeps the app
     * running for it. CallController starts the service once the call system has the call: from the
     * background, Android allows it only in that order.
     */
    private fun callStarted(call: Call, remote: String) {
        telecom.add(call, remote)
    }

    // endregion

    /** How long a call shown from a push waits for its INVITE, in ms, as on the iPhone. */
    private const val INVITE_WAIT = 25_000L

    /** The account last registered, to tell when it's another one (the iPhone app's sip.lastRegisteredIdentity). */
    private const val LAST_IDENTITY = "lastRegisteredIdentity"
}
