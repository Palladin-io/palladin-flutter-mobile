package io.palladin.mobile.autofill

import android.content.Context
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttp
import java.net.URI
import java.security.MessageDigest
import java.util.Base64
import java.util.Locale

/**
 * WebAuthn rpId scope for an origin the platform reported: HTTPS only, the rpId is the
 * origin host or a registrable parent of it, never a public suffix or an IP address.
 * The same rule as the browser extension; the request supplies only the rpId to narrow.
 */
internal object PasskeyRpIdPolicy {
    private val host = Regex("^[a-z0-9.-]{1,253}$")

    /** The host of an HTTPS origin without user info, port or path; Chrome reports `https://host/`. */
    fun webOriginHost(origin: String): String? = runCatching {
        val uri = URI(origin)
        if (!uri.scheme.equals("https", ignoreCase = false) || uri.rawUserInfo != null || uri.port != -1 ||
            (!uri.rawPath.isNullOrEmpty() && uri.rawPath != "/") || uri.rawQuery != null || uri.rawFragment != null) return null
        uri.host?.lowercase(Locale.ROOT)?.takeIf { host.matches(it) && !it.endsWith('.') && !isIpAddress(it) }
    }.getOrNull()

    fun authorizesWeb(origin: String, rpId: String, registrable: (String) -> String? = ::registrableDomain): Boolean {
        val originHost = webOriginHost(origin) ?: return false
        if (!host.matches(rpId) || rpId.startsWith('.') || rpId.endsWith('.') || isIpAddress(rpId)) return false
        if (rpId != originHost && !originHost.endsWith(".$rpId")) return false
        val site = registrable(originHost) ?: return false
        return registrable(rpId) == site && (rpId == site || rpId.endsWith(".$site"))
    }

    /**
     * The registrable domain by OkHttp's bundled Public Suffix List; null for a public suffix.
     * On Android the list loads from app assets, so [initialize] must run first.
     */
    fun registrableDomain(host: String): String? = "https://$host/".toHttpUrlOrNull()?.topPrivateDomain()

    fun initialize(context: Context) = OkHttp.initialize(context.applicationContext)

    /** The origin Android reports for a native app: `android:apk-key-hash:<sha256 of its signer>`. */
    fun apkKeyHashOrigin(signer: ByteArray): String =
        "android:apk-key-hash:" + Base64.getUrlEncoder().withoutPadding()
            .encodeToString(MessageDigest.getInstance("SHA-256").digest(signer))

    private fun isIpAddress(value: String) = value.all { it.isDigit() || it == '.' } || value.contains(':')
}
