package com.royhoshen2023.sipphone.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import com.royhoshen2023.sipphone.ui.icons.Backspace
import androidx.compose.material.icons.filled.Call
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconToggleButton
import com.royhoshen2023.sipphone.pbx.DndState
import com.royhoshen2023.sipphone.ui.icons.DarkMode
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.royhoshen2023.sipphone.AppNavigation
import com.royhoshen2023.sipphone.pbx.ExtensionPresence
import com.royhoshen2023.sipphone.pbx.Presence
import com.royhoshen2023.sipphone.pbx.PresenceState
import com.royhoshen2023.sipphone.pbx.WatchedExtension
import com.royhoshen2023.sipphone.sip.SipManager
import com.royhoshen2023.sipphone.sip.SipState

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun KeypadScreen(
    state: SipState,
    modifier: Modifier = Modifier,
    initialNumber: String = "",
    presence: PresenceState = Presence.state.collectAsStateWithLifecycle().value,
    dnd: DndState = DndState(),
    onDnd: (Boolean) -> Unit = {},
) {
    var number by rememberSaveable { mutableStateOf(initialNumber) }
    // A number to call from elsewhere (Call back when the account wasn't registered in time).
    val requested by AppNavigation.keypadNumber.collectAsStateWithLifecycle()
    LaunchedEffect(requested) {
        requested?.let {
            number = it
            AppNavigation.keypadNumberTaken()
        }
    }

    Column(modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        // Registration state and the last call's problem, small at the top.
        Column(Modifier.padding(top = 8.dp, start = 24.dp, end = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(
                    if (dnd.isOn) DndPurple else if (state.isRegistered) CallGreen else Color.Gray))
                Text(keypadStatus(state, dnd), Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelMedium,
                    color = if (dnd.isOn) DndPurple else MaterialTheme.colorScheme.onSurfaceVariant)
                if (dnd.isSupported) DndButton(dnd, onDnd)
            }
            dnd.error?.let {
                Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.error,
                    textAlign = TextAlign.Center)
            }
            state.problem?.let {
                Text(it.keypadNote, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center)
            }
            state.lastCallError?.let {
                Text("Last call failed: $it", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.error,
                    textAlign = TextAlign.Center)
            }
        }

        Spacer(Modifier.weight(1f))

        // The number, large. Tap it to type a sip: address or IP with the keyboard.
        BasicTextField(
            value = number,
            onValueChange = { number = it },
            singleLine = true,
            textStyle = TextStyle(
                fontSize = if (number.length > 12) 30.sp else 40.sp,
                textAlign = TextAlign.Center,
                color = MaterialTheme.colorScheme.onSurface,
            ),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None,
            ),
            modifier = Modifier.fillMaxWidth().height(60.dp).padding(horizontal = 24.dp).semantics { contentDescription = "Number" },
        )

        // The same height with or without a match, so the keypad doesn't move.
        Box(Modifier.fillMaxWidth().height(24.dp).padding(horizontal = 24.dp), contentAlignment = Alignment.Center) {
            WatchedExtension.matching(presence.watched, number)?.let { MatchedExtension(it, presence.live[it.number]) }
        }
        Spacer(Modifier.height(12.dp))
        KeypadGrid { number += it }

        // Call button, with delete to its right once something is typed.
        Row(
            Modifier.padding(top = 20.dp, bottom = 24.dp),
            horizontalArrangement = Arrangement.spacedBy(KeySpacing),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Spacer(Modifier.size(KeySize))
            Box(
                Modifier.size(KeySize).clip(CircleShape).background(CallGreen)
                    .combinedClickable(onClick = {
                        if (number.isEmpty()) {
                            number = SipManager.lastDialed()   // like the phone app: fill in the last number called
                        } else {
                            SipManager.dial(number)
                        }
                    })
                    .semantics { contentDescription = if (number.isEmpty()) "Redial" else "Call" },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Call, contentDescription = null, tint = Color.White, modifier = Modifier.size(34.dp))
            }
            Box(
                Modifier.size(KeySize).clip(CircleShape)
                    .alpha(if (number.isEmpty()) 0f else 1f)
                    .combinedClickable(
                        enabled = number.isNotEmpty(),
                        onClick = { number = number.dropLast(1) },
                        onLongClick = { number = "" },
                    )
                    .semantics { contentDescription = "Delete" },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.AutoMirrored.Filled.Backspace, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(26.dp))
            }
        }
    }
}

/** The PBX extension the typed number belongs to, with its live status, as on the Extensions tab. */
@Composable
private fun MatchedExtension(ext: WatchedExtension, live: ExtensionPresence?) {
    val status = ext.statusText(live)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.clearAndSetSemantics { contentDescription = if (ext.name.isEmpty()) status else "${ext.name}, $status" },
    ) {
        StatusDot(ext.tone(live), 8)
        Spacer(Modifier.width(6.dp))
        if (ext.name.isNotEmpty()) {
            Text(ext.name, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false))
            Text(" · ", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Text(status, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
    }
}

/** "Registered", or "Do Not Disturb" while it's on (with the registration's state when not registered). */
private fun keypadStatus(state: SipState, dnd: DndState) = when {
    !dnd.isOn -> state.registrationText
    state.isRegistered -> "Do Not Disturb"
    else -> "${state.registrationText} · Do Not Disturb"
}

/** Turns Do Not Disturb on or off on the PBX: calls then go to the extension's "on busy" forwarding. */
@Composable
private fun DndButton(dnd: DndState, onDnd: (Boolean) -> Unit) {
    IconToggleButton(checked = dnd.isOn, onCheckedChange = onDnd, enabled = !dnd.isSaving) {
        if (dnd.isSaving) {
            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
        } else {
            Icon(if (dnd.isOn) Icons.Filled.DarkMode else Icons.Outlined.DarkMode, contentDescription = "Do Not Disturb",
                tint = if (dnd.isOn) DndPurple else MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(20.dp))
        }
    }
}

@Composable
fun StatusDot(on: Boolean, size: Int) {
    Box(Modifier.size(size.dp).clip(CircleShape).background(if (on) CallGreen else Color.Gray))
}
