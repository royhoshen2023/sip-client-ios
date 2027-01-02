package com.royhoshen2023.sipphone.pbx

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.royhoshen2023.sipphone.sip.AccountSettings
import com.royhoshen2023.sipphone.sip.AppLog
import com.royhoshen2023.sipphone.sip.CallPhase
import com.royhoshen2023.sipphone.sip.SipManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.net.SocketTimeoutException

data class PlayerState(
    val current: Recording? = null,
    val isLoading: Boolean = false,
    val isPlaying: Boolean = false,
    /** Milliseconds. */
    val length: Long = 0,
    /** Where playback is, in milliseconds; the slider sets it while dragging. */
    val position: Long = 0,
    val error: String? = null,
)

/**
 * Plays one recording at a time, as the iPhone app's RecordingPlayer (keep the two in step). The file is
 * downloaded from the PBX first (a few seconds at most: a 5-minute call is about 1.2 MB as MP3) and kept
 * in the app's cache, so playing it again is instant. Main thread only.
 */
@SuppressLint("StaticFieldLeak")   // it holds the application's context, which lives as long as the app
object RecordingPlayer {
    private val _state = MutableStateFlow(PlayerState())
    val state: StateFlow<PlayerState> = _state.asStateFlow()

    private lateinit var context: Context
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var player: MediaPlayer? = null
    private var loadJob: Job? = null
    private var ticker: Job? = null
    private var focus: AudioFocusRequest? = null
    private var isScrubbing = false

    fun start(appContext: Context) {
        context = appContext.applicationContext
        // A call starting stops playback (the call screen takes over, as on the iPhone).
        scope.launch {
            SipManager.state.map { it.phase != CallPhase.IDLE }.distinctUntilChanged().filter { it }.collect { stop() }
        }
    }

    /** Tap on a recording: plays it, or pauses / resumes it if it is the current one. */
    fun toggle(recording: Recording, settings: AccountSettings) {
        if (_state.value.current?.id == recording.id) {
            val player = player ?: return   // still downloading: nothing to do
            if (player.isPlaying) pause() else resume()
            return
        }
        stop()
        _state.value = PlayerState(current = recording, isLoading = true)
        loadJob = scope.launch {
            // A job that was cancelled or overtaken by another recording leaves everything alone.
            try {
                val file = withContext(Dispatchers.IO) { file(recording, settings) }
                if (_state.value.current?.id != recording.id) return@launch
                _state.update { it.copy(isLoading = false) }
                play(file)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (_state.value.current?.id != recording.id) return@launch
                AppLog.log("SipPhone: playing recording ${recording.id} failed: $e")
                _state.value = PlayerState(error = when (e) {
                    is SocketTimeoutException -> "The PBX took too long to prepare the recording. Try again."
                    else -> RecordingsList.message(e)
                })
            }
        }
    }

    fun pause() {
        player?.takeIf { it.isPlaying }?.pause()
        _state.update { it.copy(isPlaying = false) }
    }

    fun resume() {
        val player = player ?: return
        if (!takeAudio()) {
            _state.update { it.copy(error = "Can't play audio right now.") }
            return
        }
        player.start()
        _state.update { it.copy(isPlaying = true) }
        startTicker()
    }

    /** The slider is being dragged to [position]. */
    fun scrub(position: Long) {
        isScrubbing = true
        _state.update { it.copy(position = position) }
    }

    /** Let go of the slider: jump there. */
    fun seek() {
        isScrubbing = false
        player?.seekTo(_state.value.position.toInt())
    }

    fun dismissError() = _state.update { it.copy(error = null) }

    /** Stops and forgets the current recording (leaving the tab, a call starting, signing out). */
    fun stop() {
        loadJob?.cancel(); loadJob = null
        ticker?.cancel(); ticker = null
        player?.release(); player = null
        isScrubbing = false
        _state.value = PlayerState()
        releaseAudio()
    }

    /** Deletes the downloaded recordings (signing out). */
    fun clearCache() {
        if (::context.isInitialized) cacheRoot().deleteRecursively()
    }

    // region Playing

    private fun play(file: File) {
        val player = MediaPlayer()
        try {
            player.setAudioAttributes(attributes)
            player.setDataSource(file.path)
            player.prepare()   // a local file: quick
        } catch (e: Exception) {
            player.release()
            file.delete()   // don't keep a file that won't play
            throw RecordingsError.BadFile()
        }
        player.setOnCompletionListener {
            if (it !== this.player) return@setOnCompletionListener
            ticker?.cancel(); ticker = null
            it.seekTo(0)
            _state.update { s -> s.copy(isPlaying = false, position = 0) }
            releaseAudio()
        }
        this.player = player
        _state.update { it.copy(length = player.duration.toLong().coerceAtLeast(0), position = 0) }
        resume()
    }

    private fun startTicker() {
        ticker?.cancel()
        ticker = scope.launch {
            while (isActive) {
                val player = player ?: break
                if (!isScrubbing) _state.update { it.copy(position = player.currentPosition.toLong()) }
                delay(250)
            }
        }
    }

    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private fun audio() = context.getSystemService(AudioManager::class.java)

    /** Paused by the system (a call, an alarm, another app's audio) or headphones unplugged. */
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0) pause()
    }

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = pause()
    }

    private fun takeAudio(): Boolean {
        if (focus != null) return true
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(attributes)
            .setOnAudioFocusChangeListener(focusListener, Handler(Looper.getMainLooper()))
            .build()
        if (audio().requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus = request
        ContextCompat.registerReceiver(context, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        return true
    }

    private fun releaseAudio() {
        val request = focus ?: return
        focus = null
        audio().abandonAudioFocusRequest(request)
        context.unregisterReceiver(noisy)
    }

    // endregion

    // region Files

    private fun cacheRoot() = File(context.cacheDir, "Recordings")

    /** Per account, as recording ids are only unique on one PBX. */
    private fun cacheDirectory(settings: AccountSettings) =
        File(cacheRoot(), "${settings.username}@${settings.domain}".lowercase().map { if (it.isLetterOrDigit()) it else '_' }.joinToString(""))

    private fun file(recording: Recording, settings: AccountSettings): File {
        val directory = cacheDirectory(settings)
        for (type in listOf("mp3", "wav")) {
            File(directory, "${recording.id}.$type").takeIf { it.isFile && it.length() > 0 }?.let { return it }
        }
        directory.mkdirs()
        val part = File(directory, "${recording.id}.part")
        try {
            val (status, type) = Pbx.client.download("recordings/play", settings, mapOf("id" to "${recording.id}"), part)
            when (status) {
                200 -> {}
                401 -> throw PbxError.Unauthorized()
                403 -> throw RecordingsError.Disabled()
                404 -> throw RecordingsError.NotFound()
                else -> throw PbxError.Http(status)
            }
            if (type == null || !type.startsWith("audio/")) throw RecordingsError.BadFile()
            val target = File(directory, "${recording.id}.${if ("wav" in type) "wav" else "mp3"}")
            target.delete()
            if (!part.renameTo(target)) throw RecordingsError.BadFile()
            return target
        } finally {
            part.delete()
        }
    }

    // endregion
}
