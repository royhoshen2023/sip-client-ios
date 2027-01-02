package com.royhoshen2023.sipphone.pbx

import com.royhoshen2023.sipphone.sip.AccountSettings
import com.royhoshen2023.sipphone.sip.SipTransport
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale

/** The Recordings tab's list and rows, as the iPhone app's RecordingsStore and RecordingsView. */
class RecordingsTest {
    private val account = AccountSettings("201", "pbx.example.com", SipTransport.TCP, "secret")
    private val other = AccountSettings("202", "pbx.example.com", SipTransport.TCP, "secret")

    private fun rec(id: Long, number: String = "20$id", name: String = "", direction: String = "in") =
        Recording(id, 1_767_000_000 + id, direction, number, name, 60 + id.toInt())

    private fun page(list: List<Recording>, hasMore: Boolean, enabled: Boolean = true) = JSONObject()
        .put("result", true).put("enabled", enabled).put("hasMore", hasMore).put("you", "201")
        .put("data", JSONArray().apply {
            list.forEach {
                put(JSONObject().put("id", it.id).put("time", it.time).put("direction", it.direction)
                    .put("number", it.number).put("name", it.name).put("duration", it.duration))
            }
        }).toString()

    private fun answer(status: Int, text: String) = PbxAnswer(status, text.toByteArray(), "application/json")

    /** A PBX that answers from [answers], and records the offsets asked for. */
    private class Fake(var answers: (offset: Int) -> PbxAnswer) {
        val asked = mutableListOf<Pair<String, Int>>()
        val list = RecordingsList { settings, offset, limit ->
            assertEquals(RecordingsList.PAGE_SIZE, limit)
            asked += settings.username to offset
            answers(offset)
        }
    }

    @Test fun readsThePage() {
        val page = RecordingPage.parse(page(listOf(rec(1, name = "Dana Levi"), rec(2, direction = "out")), hasMore = true))!!
        assertTrue(page.enabled)
        assertTrue(page.hasMore)
        assertEquals(listOf(rec(1, name = "Dana Levi"), rec(2, direction = "out")), page.data)
        assertNull(RecordingPage.parse("""{"result":false,"messages":["Unknown action"]}"""))
        assertNull(RecordingPage.parse("<html>MikoPBX</html>"))
    }

    @Test fun loadsPagesWithoutDuplicates() = runBlocking {
        val first = (1L..50L).map { rec(it) }
        // A call recorded meanwhile moves everything down one: the second page starts with the first's last.
        val second = listOf(rec(50), rec(51), rec(52))
        val pbx = Fake { offset -> answer(200, if (offset == 0) page(first, true) else page(second, false)) }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Loaded, pbx.list.state.value.load)
        assertEquals(50, pbx.list.state.value.recordings.size)
        pbx.list.loadMore(account)
        val s = pbx.list.state.value
        assertEquals((1L..52L).toList(), s.recordings.map { it.id })
        assertFalse(s.hasMore)
        pbx.list.loadMore(account)   // nothing more to ask for
        assertEquals(listOf("201" to 0, "201" to 50), pbx.asked)
    }

    @Test fun aFailedReloadKeepsTheListOnScreen() = runBlocking {
        val pbx = Fake { answer(200, page(listOf(rec(1)), false)) }
        pbx.list.reload(account)
        pbx.answers = { answer(500, "") }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Loaded, pbx.list.state.value.load)
        assertEquals(1, pbx.list.state.value.recordings.size)

        // With nothing on screen, it says why.
        pbx.list.clear()
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Failed("The PBX returned HTTP 500."), pbx.list.state.value.load)
    }

    @Test fun whatThePbxSays() = runBlocking {
        val pbx = Fake { answer(403, "") }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Disabled, pbx.list.state.value.load)

        pbx.answers = { answer(200, page(emptyList(), false, enabled = false)) }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Disabled, pbx.list.state.value.load)

        val tooOld = "Update the Simple Sip Phone module on MikoPBX to version 1.7.0 or later to listen to your call recordings."
        pbx.answers = { answer(404, "") }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Failed(tooOld), pbx.list.state.value.load)
        // A module before 1.7.0: MikoPBX answers the unknown address itself.
        pbx.answers = { answer(200, """{"result":false}""") }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Failed(tooOld), pbx.list.state.value.load)

        pbx.answers = { answer(401, "") }
        pbx.list.reload(account)
        assertEquals(RecordingsLoad.Failed("The PBX rejected your extension or SIP password."), pbx.list.state.value.load)

        pbx.answers = { answer(200, page(emptyList(), false)) }
        pbx.list.reload(account)
        assertEquals(RecordingsState(load = RecordingsLoad.Loaded), pbx.list.state.value)
    }

    @Test fun anotherAccountStartsAgain() = runBlocking {
        val pbx = Fake { answer(200, page(listOf(rec(1)), true)) }
        pbx.list.reload(account)
        pbx.answers = { throw java.io.IOException("unreachable") }
        pbx.list.reload(other)
        val s = pbx.list.state.value
        assertTrue(s.recordings.isEmpty())
        assertEquals(RecordingsLoad.Failed("Couldn't reach the PBX: unreachable"), s.load)
        pbx.list.loadMore(account)   // the old account's next page isn't asked for
        assertEquals(listOf("201" to 0, "202" to 0), pbx.asked)

        // An incomplete account has no list.
        pbx.list.reload(AccountSettings())
        assertEquals(RecordingsState(), pbx.list.state.value)
    }

    @Test fun aFailedNextPageOffersToTryAgain() = runBlocking {
        val pbx = Fake { offset -> if (offset == 0) answer(200, page(listOf(rec(1)), true)) else answer(502, "") }
        pbx.list.reload(account)
        pbx.list.loadMore(account)
        val s = pbx.list.state.value
        assertEquals("The PBX returned HTTP 502.", s.loadMoreError)
        assertTrue(s.hasMore)
        assertEquals(1, s.recordings.size)
    }

    @Test fun rowTexts() {
        val names = mapOf("203" to "Front desk")
        val pbxName = { n: String -> names[n] ?: "" }
        assertEquals("Dana Levi", rec(1, name = "Dana Levi").title(pbxName))
        assertEquals("Front desk", rec(3, number = "203").title(pbxName))
        assertEquals("0521234567", rec(4, number = "0521234567").title(pbxName))
        assertEquals("201", rec(1, name = "Dana Levi").detail("Dana Levi"))
        assertEquals("Incoming", rec(4, number = "0521234567").detail("0521234567"))
        assertEquals("Outgoing", rec(4, number = "0521234567", direction = "out").detail("0521234567"))
    }

    @Test fun whenText() {
        val zone = ZoneId.of("Asia/Jerusalem")
        val now = LocalDateTime.of(2027, 1, 14, 18, 0).atZone(zone)   // a Thursday
        fun at(day: Int, hour: Int) = Recording(1, LocalDateTime.of(2027, 1, day, hour, 30).atZone(zone).toEpochSecond(), "in", "201", "", 1)
        fun text(r: Recording) = r.whenText(now.toInstant().toEpochMilli(), zone, Locale.UK)
        assertEquals("12:30", text(at(14, 12)))
        assertEquals("Yesterday 09:30", text(at(13, 9)))
        assertEquals("Fri 12:30", text(at(8, 12)))
        assertEquals("07/01/2027, 12:30", text(at(7, 12)))
    }
}
