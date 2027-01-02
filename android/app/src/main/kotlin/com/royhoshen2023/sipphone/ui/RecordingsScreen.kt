package com.royhoshen2023.sipphone.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.royhoshen2023.sipphone.history.CallRecord
import com.royhoshen2023.sipphone.pbx.PlayerState
import com.royhoshen2023.sipphone.pbx.Recording
import com.royhoshen2023.sipphone.pbx.RecordingsLoad
import com.royhoshen2023.sipphone.pbx.RecordingsState
import com.royhoshen2023.sipphone.ui.icons.CallMade
import com.royhoshen2023.sipphone.ui.icons.CallReceived
import com.royhoshen2023.sipphone.ui.icons.GraphicEq
import com.royhoshen2023.sipphone.ui.icons.Pause
import com.royhoshen2023.sipphone.ui.icons.PauseCircle
import com.royhoshen2023.sipphone.ui.icons.PlayCircle
import kotlinx.coroutines.launch

/** What the Recordings tab does; the app's are RecordingsStore's and RecordingPlayer's. */
class RecordingsActions(
    val reload: suspend () -> Unit = {},
    val loadMore: suspend () -> Unit = {},
    /** Play, pause or resume a recording. */
    val toggle: (Recording) -> Unit = {},
    val stop: () -> Unit = {},
    /** The slider dragged to a position in milliseconds; [seek] when it's let go. */
    val scrub: (Long) -> Unit = {},
    val seek: () -> Unit = {},
    val dismissError: () -> Unit = {},
)

/**
 * Recordings of the calls this extension made or answered, from the PBX (Simple Sip Phone module 1.7+,
 * when the admin has turned them on), as the iPhone app's RecordingsView. Tap one to listen.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RecordingsScreen(
    store: RecordingsState,
    player: PlayerState,
    hasAccount: Boolean,
    actions: RecordingsActions,
    modifier: Modifier = Modifier,
    /** The PBX's name for a number, from the extension list. */
    pbxName: (String) -> String = { "" },
) {
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    val reload: () -> Unit = { scope.launch { actions.reload() } }

    Column(modifier.fillMaxSize()) {
        Text("Recordings", style = MaterialTheme.typography.headlineMedium,
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 8.dp))
        Box(Modifier.weight(1f)) {
            val failed = store.load as? RecordingsLoad.Failed
            when {
                !hasAccount -> Placeholder(Icons.Filled.GraphicEq, "No account", "Set up your SIP account first.")
                store.load == RecordingsLoad.Disabled -> Placeholder(Icons.Filled.GraphicEq, "Recordings are turned off",
                    "Your PBX administrator can turn them on in MikoPBX: Modules → Simple Sip Phone → " +
                        "“Let app users play recordings of their own calls”.", reload)
                failed != null -> Placeholder(Icons.Filled.Warning, "Can't load recordings", failed.message, reload)
                store.recordings.isEmpty() && store.load == RecordingsLoad.Loaded -> Placeholder(Icons.Filled.GraphicEq,
                    "No recordings", "Recordings of the calls you make or answer appear here when the PBX records them.", reload)
                store.recordings.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                else -> PullToRefreshBox(
                    isRefreshing = refreshing,
                    onRefresh = {
                        scope.launch {
                            refreshing = true
                            try { actions.reload() } finally { refreshing = false }
                        }
                    },
                    modifier = Modifier.fillMaxSize(),
                ) {
                    LazyColumn(Modifier.fillMaxSize()) {
                        items(store.recordings, key = { it.id }) { recording ->
                            val title = recording.title(pbxName)
                            val isCurrent = player.current?.id == recording.id
                            RecordingRow(recording, title, isCurrent, isCurrent && player.isPlaying, isCurrent && player.isLoading) {
                                actions.toggle(recording)
                            }
                            HorizontalDivider(Modifier.padding(start = 58.dp))
                        }
                        if (store.hasMore) {
                            item(key = "more") {
                                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                                    if (store.loadMoreError != null) {
                                        TextButton(onClick = { scope.launch { actions.loadMore() } }) { Text("Load more") }
                                    } else {
                                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                                    }
                                }
                                // The end of the list came into view: load the next page.
                                LaunchedEffect(store.recordings.size) { actions.loadMore() }
                            }
                        }
                    }
                }
            }
        }
        player.current?.let { PlayerBar(player, it.title(pbxName), actions) }
    }

    player.error?.let { message ->
        AlertDialog(
            onDismissRequest = actions.dismissError,
            title = { Text("Can't play the recording") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = actions.dismissError) { Text("OK") } },
        )
    }
}

@Composable
private fun RecordingRow(recording: Recording, title: String, isCurrent: Boolean, isPlaying: Boolean, isLoading: Boolean, onTap: () -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val whenText = recording.whenText()
    val length = CallRecord.durationText(recording.duration)
    val detail = recording.detail(title)
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onTap).padding(horizontal = 16.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) {
                contentDescription = "$title, $detail, $whenText, $length"
                onClick(label = if (isPlaying) "pause" else "play") { onTap(); true }
            },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(30.dp), contentAlignment = Alignment.Center) {
            if (isCurrent && isLoading) {
                CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
            } else {
                Icon(if (isPlaying) Icons.Filled.PauseCircle else Icons.Filled.PlayCircle, contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(30.dp))
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(if (recording.isOutgoing) Icons.AutoMirrored.Filled.CallMade else Icons.AutoMirrored.Filled.CallReceived,
                    contentDescription = null, tint = muted, modifier = Modifier.size(14.dp))
                Spacer(Modifier.width(4.dp))
                Text(detail, style = MaterialTheme.typography.bodySmall, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Spacer(Modifier.width(8.dp))
        Column(horizontalAlignment = Alignment.End) {
            Text(whenText, style = MaterialTheme.typography.bodySmall, color = muted, maxLines = 1)
            Text(length, style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"), color = muted)
        }
    }
}

/** Play / pause, position and a slider for the current recording, above the tab bar. */
@Composable
private fun PlayerBar(player: PlayerState, title: String, actions: RecordingsActions) {
    val current = player.current ?: return
    Surface(color = MaterialTheme.colorScheme.surfaceContainer, tonalElevation = 2.dp) {
        Column(Modifier.fillMaxWidth()) {
            HorizontalDivider()
            Row(Modifier.padding(start = 16.dp, end = 4.dp, top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), maxLines = 1,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                IconButton(onClick = actions.stop) {
                    Icon(Icons.Filled.Close, contentDescription = "Close player", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            Row(Modifier.padding(start = 4.dp, end = 16.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                IconButton(onClick = { actions.toggle(current) }, enabled = !player.isLoading) {
                    Icon(if (player.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                        contentDescription = if (player.isPlaying) "Pause" else "Play")
                }
                val style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum")
                val muted = MaterialTheme.colorScheme.onSurfaceVariant
                if (player.isLoading) {
                    Text("Getting the recording from the PBX…", style = style, color = muted, modifier = Modifier.weight(1f))
                } else {
                    Text(time(player.position), style = style)
                    Slider(
                        value = player.position.toFloat().coerceIn(0f, player.length.coerceAtLeast(1).toFloat()),
                        onValueChange = { actions.scrub(it.toLong()) },
                        onValueChangeFinished = actions.seek,
                        valueRange = 0f..player.length.coerceAtLeast(1).toFloat(),
                        modifier = Modifier.weight(1f).semantics { contentDescription = "Position" },
                    )
                    Text("-" + time((player.length - player.position).coerceAtLeast(0)), style = style)
                }
            }
        }
    }
}

private fun time(ms: Long) = CallRecord.durationText((ms / 1000).toInt())

/** A message filling the screen, with an optional "Try again". */
@Composable
private fun Placeholder(icon: ImageVector, title: String, text: String, retry: (() -> Unit)? = null) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(
        Modifier.fillMaxSize().padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
    ) {
        Icon(icon, contentDescription = null, tint = muted, modifier = Modifier.size(48.dp))
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        Text(text, style = MaterialTheme.typography.bodyMedium, color = muted, textAlign = TextAlign.Center)
        if (retry != null) Button(onClick = retry, modifier = Modifier.padding(top = 4.dp)) { Text("Try again") }
    }
}
