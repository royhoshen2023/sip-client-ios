package com.royhoshen2023.sipphone.ui

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import com.royhoshen2023.sipphone.AppNavigation
import com.royhoshen2023.sipphone.AppTab
import com.royhoshen2023.sipphone.history.CallHistory
import com.royhoshen2023.sipphone.ui.icons.Dialpad
import com.royhoshen2023.sipphone.ui.icons.Groups
import com.royhoshen2023.sipphone.ui.icons.History
import com.royhoshen2023.sipphone.pbx.DoNotDisturb
import com.royhoshen2023.sipphone.pbx.Presence
import com.royhoshen2023.sipphone.pbx.RecordingPlayer
import com.royhoshen2023.sipphone.pbx.RecordingsStore
import com.royhoshen2023.sipphone.sip.AccountSettings
import com.royhoshen2023.sipphone.ui.icons.GraphicEq
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalView
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.royhoshen2023.sipphone.sip.CallPhase
import com.royhoshen2023.sipphone.sip.SipManager

private val AppTab.label get() = when (this) {
    AppTab.KEYPAD -> "Keypad"
    AppTab.RECENTS -> "Recents"
    AppTab.EXTENSIONS -> "Extensions"
    AppTab.RECORDINGS -> "Recordings"
    AppTab.ACCOUNT -> "Account"
}

private val AppTab.icon get() = when (this) {
    AppTab.KEYPAD -> Icons.Filled.Dialpad
    AppTab.RECENTS -> Icons.Filled.History
    AppTab.EXTENSIONS -> Icons.Filled.Groups
    AppTab.RECORDINGS -> Icons.Filled.GraphicEq
    AppTab.ACCOUNT -> Icons.Filled.AccountCircle
}

/** The tabs, or the call while there is one (as the iPhone app's ContentView). */
@Composable
fun MainScreen() {
    val state by SipManager.state.collectAsStateWithLifecycle()
    val settings by SipManager.settings.collectAsStateWithLifecycle()
    val setup by SipManager.pendingSetup.collectAsStateWithLifecycle()
    val records by CallHistory.records.collectAsStateWithLifecycle()
    val unseenMissed by CallHistory.unseenMissed.collectAsStateWithLifecycle()
    val requestedTab by AppNavigation.tab.collectAsStateWithLifecycle()
    val presence by Presence.state.collectAsStateWithLifecycle()
    val dnd by DoNotDisturb.state.collectAsStateWithLifecycle()
    var tab by rememberSaveable { mutableStateOf(if (settings.isComplete) AppTab.KEYPAD else AppTab.ACCOUNT) }
    AskForCallPermissions()
    LaunchedEffect(requestedTab) {
        requestedTab?.let {
            tab = it
            AppNavigation.tabShown()
        }
    }
    // Missed calls are seen once Recents is on screen, also those that come in while it is.
    LaunchedEffect(tab, unseenMissed) {
        if (tab == AppTab.RECENTS && unseenMissed > 0) CallHistory.markMissedSeen()
    }

    if (state.phase != CallPhase.IDLE) {
        CallScreen(state)
        return
    }
    MainTabs(tab, unseenMissed, onTab = { tab = it }) { padding ->
        when (tab) {
            AppTab.KEYPAD -> {
                // When the Keypad appears, and whenever the registration or the account changes.
                LaunchedEffect("${settings.username}@${settings.domain}|${state.isRegistered}") { DoNotDisturb.refresh(settings) }
                KeypadScreen(state, Modifier.padding(padding), dnd = dnd, onDnd = { DoNotDisturb.switch(it, settings) })
            }
            AppTab.RECENTS -> RecentsScreen(
                records, canCall = state.isRegistered,
                onCall = SipManager::dial, onDelete = CallHistory::delete, onClear = CallHistory::clear,
                modifier = Modifier.padding(padding),
            )
            AppTab.EXTENSIONS -> ExtensionsScreen(
                presence, me = settings.username, isRegistered = state.isRegistered, hasAccount = settings.isComplete,
                onCall = SipManager::dial, refresh = Presence::refreshDirectory, modifier = Modifier.padding(padding),
            )
            AppTab.RECORDINGS -> RecordingsTab(settings, Modifier.padding(padding))
            AppTab.ACCOUNT -> AccountScreen(state, settings, Modifier.padding(padding))
        }
    }
    setup?.let { SetupSheet(it, settings) { tab = AppTab.ACCOUNT } }
}

/** The Recordings tab, with the app's list and player. */
@Composable
private fun RecordingsTab(settings: AccountSettings, modifier: Modifier) {
    val store by RecordingsStore.state.collectAsStateWithLifecycle()
    val player by RecordingPlayer.state.collectAsStateWithLifecycle()
    // Each time the tab opens, and for another account.
    LaunchedEffect("${settings.username}@${settings.domain}") { RecordingsStore.reload(settings) }
    // Leaving the tab, or a call taking over the screen, stops playback.
    DisposableEffect(Unit) { onDispose { RecordingPlayer.stop() } }
    // While a recording plays, the screen stays on: turning off would pause it.
    val view = LocalView.current
    DisposableEffect(player.isPlaying) {
        view.keepScreenOn = player.isPlaying
        onDispose { view.keepScreenOn = false }
    }
    RecordingsScreen(
        store, player, hasAccount = settings.isComplete,
        actions = RecordingsActions(
            reload = { RecordingsStore.reload(settings) },
            loadMore = { RecordingsStore.loadMore(settings) },
            toggle = { RecordingPlayer.toggle(it, settings) },
            stop = RecordingPlayer::stop,
            scrub = RecordingPlayer::scrub,
            seek = RecordingPlayer::seek,
            dismissError = RecordingPlayer::dismissError,
        ),
        modifier = modifier,
        pbxName = Presence::name,
    )
}

/** The tab bar, with the number of unseen missed calls on Recents, around the tab's screen. */
@Composable
internal fun MainTabs(tab: AppTab, unseenMissed: Int, onTab: (AppTab) -> Unit, content: @Composable (PaddingValues) -> Unit) {
    Scaffold(
        bottomBar = {
            NavigationBar {
                AppTab.entries.forEach {
                    NavigationBarItem(
                        selected = tab == it,
                        onClick = { onTab(it) },
                        icon = {
                            if (it == AppTab.RECENTS && unseenMissed > 0) {
                                BadgedBox(badge = { Badge { Text("$unseenMissed") } }) {
                                    Icon(it.icon, contentDescription = "$unseenMissed missed")
                                }
                            } else {
                                Icon(it.icon, contentDescription = null)
                            }
                        },
                        label = { Text(it.label) },
                    )
                }
            }
        },
        content = content,
    )
}

/**
 * The microphone, notifications and (Android 12+) nearby devices, which linphone needs to find Bluetooth
 * headsets and cars. Asked once when the app first opens; the Account tab says what's still missing.
 * Then, once, full-screen calls (Android 14+), which only Settings can allow: without them a call on
 * a locked phone is just a notification.
 */
@Composable
private fun AskForCallPermissions() {
    val context = LocalContext.current
    var askFullScreen by rememberSaveable { mutableStateOf(false) }
    val checkFullScreen = {
        val prefs = context.getSharedPreferences("ui", Context.MODE_PRIVATE)
        if (!canRingFullScreen(context) && !prefs.getBoolean(ASKED_FULL_SCREEN, false)) {
            prefs.edit { putBoolean(ASKED_FULL_SCREEN, true) }
            askFullScreen = true
        }
    }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { checkFullScreen() }
    LaunchedEffect(Unit) {
        val wanted = buildList {
            add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
            if (Build.VERSION.SDK_INT >= 31) add(Manifest.permission.BLUETOOTH_CONNECT)
        }.filter { ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED }
        if (wanted.isNotEmpty()) ask.launch(wanted.toTypedArray()) else checkFullScreen()
    }
    if (askFullScreen) {
        FullScreenCallsDialog(
            onOpen = {
                askFullScreen = false
                if (Build.VERSION.SDK_INT >= 34) {
                    try {
                        context.startActivity(fullScreenSettings(context))
                    } catch (_: ActivityNotFoundException) {
                        // The Account tab still lists it under Missing.
                    }
                }
            },
            onDismiss = { askFullScreen = false },
        )
    }
}

private const val ASKED_FULL_SCREEN = "askedFullScreen"

@Composable
internal fun FullScreenCallsDialog(onOpen: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Allow full-screen calls") },
        text = {
            Text("So a call can ring on the whole screen while the phone is locked. Android keeps this in " +
                "Settings: turn on Allow full screen notifications there.")
        },
        confirmButton = { TextButton(onClick = onOpen) { Text("Open settings") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Not now") } },
    )
}
