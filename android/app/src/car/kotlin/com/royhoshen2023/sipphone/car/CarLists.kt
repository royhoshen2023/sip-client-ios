package com.royhoshen2023.sipphone.car

import com.royhoshen2023.sipphone.history.CallRecord
import com.royhoshen2023.sipphone.pbx.ExtensionPresence
import com.royhoshen2023.sipphone.pbx.StatusTone
import com.royhoshen2023.sipphone.pbx.WatchedExtension

/** The picture at the start of a car list row. */
enum class CarGlyph { INCOMING, OUTGOING, MISSED, DOT }

/** One row of a car list: what's shown, and the number tapping it calls. */
data class CarRow(
    val title: String,
    val detail: String,
    val number: String,
    val glyph: CarGlyph,
    /** The status colour, for a [CarGlyph.DOT]. */
    val tone: StatusTone = StatusTone.UNKNOWN,
)

/**
 * The rows of SipPhone's lists on the car's screen, as the iPhone app's CarPlaySceneDelegate makes them
 * (keep the two in step). Plain Kotlin, without the Car App Library, so unit tests can check it.
 */
object CarLists {
    const val NOT_SET_UP = "Set up SipPhone on your phone: enter your SIP account in SipPhone's Account tab."
    const val NO_RECENTS = "No recent calls"
    const val NOT_REGISTERED = "Not registered: status may be out of date"
    const val NOT_CONNECTED = "SipPhone isn't connected to the PBX yet. Try again in a moment."

    /** The call history, newest first, as many as the car shows: "detail · when". */
    fun recents(records: List<CallRecord>, limit: Int, pbxName: (String) -> String, now: Long = System.currentTimeMillis()): List<CarRow> =
        records.take(limit.coerceAtLeast(1)).map { record ->
            val name = record.displayName(pbxName)
            CarRow(
                title = name.ifEmpty { record.number },
                detail = "${record.detailText(name)} · ${record.whenText(now)}",
                number = record.number,
                glyph = when {
                    record.isMissed -> CarGlyph.MISSED
                    record.direction == CallRecord.Direction.INCOMING -> CarGlyph.INCOMING
                    else -> CarGlyph.OUTGOING
                },
            )
        }

    /**
     * The PBX's extensions with their status, leaving out this phone's own and disabled ones: "Name (203)".
     * Without live status (not registered), the PBX list's status.
     */
    fun extensions(
        watched: List<WatchedExtension>, live: Map<String, ExtensionPresence>, isActive: Boolean, me: String, limit: Int,
    ): List<CarRow> = watched.asSequence()
        .filter { it.number != me && !it.isDisabled }
        .take(limit.coerceAtLeast(1))
        .map { ext ->
            val state = if (isActive) live[ext.number] else null
            CarRow(
                title = if (ext.name.isEmpty()) ext.number else "${ext.name} (${ext.number})",
                detail = ext.statusText(state),
                number = ext.number,
                glyph = CarGlyph.DOT,
                tone = ext.tone(state),
            )
        }
        .toList()

    /** Shown when the Extensions list is empty. */
    fun noExtensions(isLoading: Boolean, error: String?): String =
        if (isLoading) "Loading extensions…" else error ?: "No extensions"
}
