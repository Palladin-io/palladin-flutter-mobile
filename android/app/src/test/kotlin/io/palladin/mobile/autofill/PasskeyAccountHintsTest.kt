package io.palladin.mobile.autofill

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PasskeyAccountHintsTest {
    private val hint = PasskeyAccountHint("vault", "entry", "example.com", "alice", "Example")

    @After fun clear() = PasskeyAccountHints.clear()

    @Test fun hintsBelongToTheirUnlockedSessionAndRpId() {
        PasskeyAccountHints.replace("session", listOf(hint, hint.copy(entryId = "other", rpId = "other.com")))
        assertEquals(listOf(hint), PasskeyAccountHints.forRpId("session", "example.com"))
        assertEquals(emptyList<PasskeyAccountHint>(), PasskeyAccountHints.forRpId("session", "login.example.com"))
        assertNull(PasskeyAccountHints.forRpId("replacement", "example.com"))
        assertNull(PasskeyAccountHints.forRpId(null, "example.com"))
        PasskeyAccountHints.clear()
        assertNull(PasskeyAccountHints.forRpId("session", "example.com"))
    }

    @Test fun lockedSessionOrUnauthorizedCallerGetsOnlyTheGenericRow() {
        PasskeyAccountHints.replace("session", listOf(hint))
        assertEquals(listOf(hint), PasskeyAccountHints.rowsFor("example.com", "session", "session", verified = true))
        assertNull("unauthorized rpId", PasskeyAccountHints.rowsFor(null, "session", "session", verified = true))
        assertNull("delegation not verified", PasskeyAccountHints.rowsFor("example.com", "session", "session", verified = false))
        assertNull("locked app has no source session", PasskeyAccountHints.rowsFor("example.com", null, null, verified = true))
        assertNull("session ended during the lookup", PasskeyAccountHints.rowsFor("example.com", "session", null, verified = true))
        assertNull("replaced session", PasskeyAccountHints.rowsFor("example.com", "session", "other", verified = true))
        PasskeyAccountHints.clear()
        assertNull("lock or logout cleared the hints", PasskeyAccountHints.rowsFor("example.com", "session", "session", verified = true))
    }
}
