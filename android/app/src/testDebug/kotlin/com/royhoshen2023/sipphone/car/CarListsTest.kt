package com.royhoshen2023.sipphone.car

import com.royhoshen2023.sipphone.history.CallRecord
import com.royhoshen2023.sipphone.pbx.ExtensionPresence
import com.royhoshen2023.sipphone.pbx.StatusTone
import com.royhoshen2023.sipphone.pbx.WatchedExtension
import org.junit.Assert.assertEquals
import org.junit.Test

/** The car's lists, as the iPhone app's CarPlaySceneDelegate makes them (test builds only, as Android Auto is). */
class CarListsTest {
    private val now = System.currentTimeMillis()

    private fun rec(number: String, name: String, direction: CallRecord.Direction, outcome: CallRecord.Outcome) =
        CallRecord(callId = number, number = number, name = name, direction = direction, outcome = outcome, date = now - 60_000, duration = 65)

    @Test fun recents() {
        val records = listOf(
            rec("203", "Dana Levi", CallRecord.Direction.INCOMING, CallRecord.Outcome.MISSED),
            rec("215", "", CallRecord.Direction.OUTGOING, CallRecord.Outcome.ANSWERED),
            rec("0521234567", "", CallRecord.Direction.INCOMING, CallRecord.Outcome.ANSWERED),
        )
        val rows = CarLists.recents(records, limit = 2, pbxName = { if (it == "215") "Reception" else "" }, now = now)
        assertEquals(2, rows.size)   // the car's list limit
        assertEquals(CarGlyph.MISSED, rows[0].glyph)
        assertEquals("Dana Levi", rows[0].title)
        assertEquals("203", rows[0].number)
        assertEquals("Reception", rows[1].title)   // the PBX's name when the call had none
        assertEquals(CarGlyph.OUTGOING, rows[1].glyph)
        assertEquals("${records[1].detailText("Reception")} · ${records[1].whenText(now)}", rows[1].detail)
        assertEquals(CarGlyph.INCOMING, CarLists.recents(records.drop(2), 6, { "" }, now).single().glyph)
    }

    @Test fun extensions() {
        val watched = listOf(
            WatchedExtension("201", "Noa Shapiro", "Available"),   // this phone
            WatchedExtension("202", "Front desk", "Available"),
            WatchedExtension("203", "Dana Levi", "Available", dnd = true),
            WatchedExtension("204", "", "Unavailable"),
            WatchedExtension("205", "Old fax", "Disabled"),
            WatchedExtension("206", "Workshop", "Available"),
        )
        val live = mapOf("202" to ExtensionPresence.OnCall, "203" to ExtensionPresence.Waiting, "206" to ExtensionPresence.Ringing)
        val rows = CarLists.extensions(watched, live, isActive = true, me = "201", limit = 10)
        assertEquals(listOf("202", "203", "204", "206"), rows.map { it.number })   // not yours, not disabled
        assertEquals("Front desk (202)", rows[0].title)
        assertEquals("On a call", rows[0].detail)
        assertEquals(StatusTone.BUSY, rows[0].tone)
        assertEquals("Do not disturb", rows[1].detail)
        assertEquals(StatusTone.DO_NOT_DISTURB, rows[1].tone)
        assertEquals("204", rows[2].title)
        assertEquals("Offline", rows[2].detail)
        assertEquals(StatusTone.RINGING, rows[3].tone)

        // Not registered: the PBX list's status, not the last live one.
        val stale = CarLists.extensions(watched, live, isActive = false, me = "201", limit = 2)
        assertEquals(listOf("202", "203"), stale.map { it.number })
        assertEquals("Free", stale[0].detail)
    }

    @Test fun emptyLists() {
        assertEquals("Loading extensions…", CarLists.noExtensions(isLoading = true, error = "ignored"))
        assertEquals("No extensions", CarLists.noExtensions(isLoading = false, error = null))
        assertEquals("Set up your SIP account first.", CarLists.noExtensions(isLoading = false, error = "Set up your SIP account first."))
    }
}
