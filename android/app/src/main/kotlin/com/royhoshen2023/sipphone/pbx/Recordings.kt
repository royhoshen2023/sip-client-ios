package com.royhoshen2023.sipphone.pbx

import com.royhoshen2023.sipphone.sip.AccountSettings
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Locale

/** A recorded call of this extension (Simple Sip Phone module 1.7+: GET /pbxcore/api/sipphone/recordings). */
data class Recording(
    val id: Long,
    /** Start, seconds since 1970. */
    val time: Long,
    /** in / out */
    val direction: String,
    /** The other party. */
    val number: String,
    val name: String,
    /** Seconds talked. */
    val duration: Int,
) {
    val isOutgoing get() = direction == "out"

    /** The PBX's name for the other party, else the extension list's; the number if neither has one. */
    fun title(pbxName: (String) -> String): String = name.ifEmpty { pbxName(number) }.ifEmpty { number }

    /** The number under a name, else which way the call went. */
    fun detail(title: String): String = if (title != number) number else if (isOutgoing) "Outgoing" else "Incoming"

    /** "12:30", "Yesterday 12:30", "Mon 12:30" or a date and time, as on the iPhone. */
    fun whenText(now: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault(), locale: Locale = Locale.getDefault()): String {
        val start = Instant.ofEpochSecond(time).atZone(zone)
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        val day = start.toLocalDate()
        val clock = start.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale))
        return when {
            day == today -> clock
            day == today.minusDays(1) -> "Yesterday $clock"
            day.isAfter(today.minusDays(7)) && day.isBefore(today) -> "${start.dayOfWeek.getDisplayName(TextStyle.SHORT, locale)} $clock"
            else -> start.format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT).withLocale(locale))
        }
    }
}

/** The iPhone app's RecordingsError texts, for a phone. */
object RecordingsError {
    class ModuleTooOld : PbxError(
        "Update the Simple Sip Phone module on MikoPBX to version 1.7.0 or later to listen to your call recordings.")
    class Disabled : PbxError("Call recordings are turned off on your PBX.")
    class NotFound : PbxError("This recording is no longer on the PBX.")
    class BadFile : PbxError("The PBX sent a recording this phone can't play.")
}

/** One page of the list, as the module sends it. */
data class RecordingPage(val enabled: Boolean, val data: List<Recording>, val hasMore: Boolean) {
    companion object {
        /** Null for anything but the module's answer (a module before 1.7.0 doesn't know the address). */
        fun parse(text: String): RecordingPage? = try {
            val o = JSONObject(text)
            if (!o.optBoolean("result")) null else {
                val list = o.optJSONArray("data")
                RecordingPage(
                    enabled = o.getBoolean("enabled"),
                    data = (0 until (list?.length() ?: 0)).map { i ->
                        val r = list!!.getJSONObject(i)
                        Recording(r.getLong("id"), r.getLong("time"), r.getString("direction"), r.optString("number"),
                            r.optString("name"), r.optInt("duration"))
                    },
                    hasMore = o.optBoolean("hasMore"),
                )
            }
        } catch (_: Exception) {
            null
        }

        /** What an answer to GET recordings means; throws for the ones that aren't a page. */
        fun from(answer: PbxAnswer): RecordingPage {
            when (answer.status) {
                200 -> {}
                401 -> throw PbxError.Unauthorized()
                403 -> throw RecordingsError.Disabled()
                404 -> throw RecordingsError.ModuleTooOld()
                else -> throw PbxError.Http(answer.status)
            }
            return parse(answer.text) ?: run {
                PbxClient.log("SipPhone: unexpected recordings reply: ${answer.text.take(300)}")
                throw RecordingsError.ModuleTooOld()
            }
        }
    }
}

sealed interface RecordingsLoad {
    data object Idle : RecordingsLoad
    data object Loading : RecordingsLoad
    data object Loaded : RecordingsLoad
    /** The admin hasn't turned recordings on in the module. */
    data object Disabled : RecordingsLoad
    data class Failed(val message: String) : RecordingsLoad
}

data class RecordingsState(
    val recordings: List<Recording> = emptyList(),
    val load: RecordingsLoad = RecordingsLoad.Idle,
    val hasMore: Boolean = false,
    val loadMoreError: String? = null,
)

/**
 * The Recordings tab's list: the account's recorded calls, newest first, a page at a time. As the iPhone
 * app's RecordingsStore (keep the two in step). [fetch] gets one page; tests give their own.
 */
class RecordingsList(private val fetch: suspend (settings: AccountSettings, offset: Int, limit: Int) -> PbxAnswer) {
    private val _state = MutableStateFlow(RecordingsState())
    val state: StateFlow<RecordingsState> = _state.asStateFlow()
    private var isLoadingMore = false
    /** Whose list this is. */
    private var account = ""

    /** Loads the first page again (opening the tab, pull to refresh, another account). */
    suspend fun reload(settings: AccountSettings) {
        if (!settings.isComplete) return clear()
        val owner = owner(settings)
        if (owner != account) _state.value = RecordingsState()
        account = owner
        if (_state.value.recordings.isEmpty()) _state.update { it.copy(load = RecordingsLoad.Loading) }
        try {
            val page = RecordingPage.from(fetch(settings, 0, PAGE_SIZE))
            if (account != owner) return
            _state.value = RecordingsState(page.data, if (page.enabled) RecordingsLoad.Loaded else RecordingsLoad.Disabled, page.hasMore)
        } catch (e: CancellationException) {
            throw e
        } catch (_: RecordingsError.Disabled) {
            if (account != owner) return
            _state.value = RecordingsState(load = RecordingsLoad.Disabled)
        } catch (e: Exception) {
            if (account != owner) return
            PbxClient.log("SipPhone: loading recordings failed: $e")
            // Keep a list that is already on screen; say what went wrong only if there is none.
            _state.update {
                it.copy(load = if (it.recordings.isEmpty()) RecordingsLoad.Failed(message(e)) else RecordingsLoad.Loaded)
            }
        }
    }

    /** The next page, when the end of the list comes into view. */
    suspend fun loadMore(settings: AccountSettings) {
        val now = _state.value
        if (!now.hasMore || isLoadingMore || now.load != RecordingsLoad.Loaded || owner(settings) != account) return
        isLoadingMore = true
        val owner = account
        try {
            val page = RecordingPage.from(fetch(settings, now.recordings.size, PAGE_SIZE))
            if (account != owner) return
            _state.update { s ->
                val known = s.recordings.mapTo(HashSet()) { it.id }
                s.copy(recordings = s.recordings + page.data.filter { it.id !in known }, hasMore = page.hasMore, loadMoreError = null)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (account == owner) _state.update { it.copy(loadMoreError = message(e)) }
        } finally {
            isLoadingMore = false
        }
    }

    /** Forgets the list (signed out). */
    fun clear() {
        account = ""
        _state.value = RecordingsState()
    }

    companion object {
        const val PAGE_SIZE = 50

        private fun owner(settings: AccountSettings) = "${settings.username}@${settings.domain}".lowercase()

        fun message(e: Exception): String = when (e) {
            is PbxError -> e.message!!
            is java.net.SocketTimeoutException -> "The PBX didn't answer in time."
            else -> "Couldn't reach the PBX: ${e.message ?: e}"
        }
    }
}

/** The app's list, from the PBX. */
val RecordingsStore = RecordingsList { settings, offset, limit ->
    withContext(Dispatchers.IO) {
        Pbx.client.get("recordings", settings, mapOf("offset" to "$offset", "limit" to "$limit"))
    }
}
