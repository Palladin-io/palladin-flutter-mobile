package io.palladin.mobile.autofill

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PasskeyRpIdPolicyTest {
    // A Public Suffix List excerpt; the real list loads from Android assets at runtime.
    private val suffixes = setOf("com", "io", "github.io", "co.uk", "uk")
    private fun registrable(host: String): String? {
        val labels = host.split('.')
        return labels.indices.map { labels.drop(it).joinToString(".") }
            .firstOrNull { it !in suffixes && it.substringAfter('.', "") in suffixes }
    }
    private fun authorizes(origin: String, rpId: String) = PasskeyRpIdPolicy.authorizesWeb(origin, rpId, ::registrable)

    @Test
    fun rpIdIsTheHostOrARegistrableParent() {
        assertTrue(authorizes("https://login.example.com", "login.example.com"))
        assertTrue(authorizes("https://login.example.com", "example.com"))
        assertTrue(authorizes("https://a.b.example.co.uk", "example.co.uk"))
        // Chrome reports the origin with an empty path.
        assertTrue(authorizes("https://webauthn.io/", "webauthn.io"))
    }

    @Test
    fun foreignHostPublicSuffixHttpAndIpAreRejected() {
        assertFalse(authorizes("https://example.com", "login.example.com"))
        assertFalse(authorizes("https://evil-example.com", "example.com"))
        assertFalse(authorizes("https://example.com", "other.com"))
        assertFalse(authorizes("https://user.github.io", "github.io"))
        assertFalse(authorizes("https://example.co.uk", "co.uk"))
        assertFalse(authorizes("http://example.com", "example.com"))
        assertFalse(authorizes("https://127.0.0.1", "127.0.0.1"))
        assertFalse(authorizes("https://example.com:8443", "example.com"))
        assertFalse(authorizes("https://user@example.com", "example.com"))
        assertFalse(authorizes("https://example.com/path", "example.com"))
        assertFalse(authorizes("https://example.com", "EXAMPLE.com"))
    }

    @Test
    fun nativeOriginIsTheUnpaddedHashOfTheSigner() {
        // SHA-256 of an empty input, FIPS 180-2 test vector.
        val digest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
            .chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        assertEquals(
            "android:apk-key-hash:" + java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(digest),
            PasskeyRpIdPolicy.apkKeyHashOrigin(ByteArray(0)),
        )
    }
}
