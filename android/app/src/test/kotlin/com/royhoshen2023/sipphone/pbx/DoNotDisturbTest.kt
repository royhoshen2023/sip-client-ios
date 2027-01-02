package com.royhoshen2023.sipphone.pbx

import com.royhoshen2023.sipphone.pbx.DoNotDisturb.DndChange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The module's answers, read as the iPhone app's DoNotDisturb.swift reads them. */
class DoNotDisturbTest {
    @Test fun readsTheModulesAnswer() {
        assertEquals(true, DoNotDisturb.readDnd("""{"dnd":true}"""))
        assertEquals(false, DoNotDisturb.readDnd("""{"dnd":false,"extension":"201"}"""))
        assertNull(DoNotDisturb.readDnd("""{"result":true}"""))
        assertNull(DoNotDisturb.readDnd("<html>MikoPBX</html>"))
        assertNull(DoNotDisturb.readDnd(""))
    }

    @Test fun whatAChangeMeans() {
        assertEquals(DndChange.Done(true), DoNotDisturb.changeResult(200, """{"dnd":true}"""))
        assertEquals(DndChange.Done(false), DoNotDisturb.changeResult(200, """{"dnd":false}"""))
        assertEquals(DndChange.Failed("Unexpected answer from the PBX."), DoNotDisturb.changeResult(200, "<html></html>"))
        assertEquals(DndChange.Failed("The PBX rejected your extension or SIP password."), DoNotDisturb.changeResult(401, ""))
        assertEquals(DndChange.Unsupported("Do Not Disturb needs the Simple Sip Phone module 1.9.0 or later on the PBX."),
            DoNotDisturb.changeResult(404, ""))
        assertEquals(DndChange.Failed("The PBX returned HTTP 500."), DoNotDisturb.changeResult(500, ""))
    }
}
