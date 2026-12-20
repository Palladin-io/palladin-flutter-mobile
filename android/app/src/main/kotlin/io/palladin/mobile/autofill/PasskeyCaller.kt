package io.palladin.mobile.autofill

import android.content.Context
import androidx.annotation.RequiresApi
import androidx.credentials.provider.CallingAppInfo
import io.palladin.mobile.R

/**
 * The caller of one Credential Manager request and the rpId it may use. A browser origin counts
 * only for an allowlisted, platform-authenticated browser and an rpId within it under the Public
 * Suffix List. Any other caller is a native app: its rpId still needs a Digital Asset Links proof
 * for [nativePackage] and [nativeSigner] before use.
 */
internal data class PasskeyCaller(
    val rpId: String,
    val origin: String,
    val nativePackage: String?,
    val nativeSigner: ByteArray?,
) {
    companion object {
        @RequiresApi(34)
        fun authorize(context: Context, caller: CallingAppInfo, requested: String?): PasskeyCaller {
            val allowlist = context.resources.openRawResource(R.raw.passkey_privileged_browsers)
                .bufferedReader().use { it.readText() }
            val browserOrigin = runCatching { caller.getOrigin(allowlist) }.getOrNull()
            if (browserOrigin != null) {
                PasskeyRpIdPolicy.initialize(context)
                require(AutofillOriginVerifier.isKnownBrowserPackage(caller.packageName))
                val rpId = requested ?: requireNotNull(PasskeyRpIdPolicy.webOriginHost(browserOrigin))
                require(PasskeyRpIdPolicy.authorizesWeb(browserOrigin, rpId))
                // Serialized WebAuthn origin: scheme and host only.
                return PasskeyCaller(rpId, "https://${PasskeyRpIdPolicy.webOriginHost(browserOrigin)}", null, null)
            }
            require(!caller.isOriginPopulated())
            val signers = caller.signingInfo.apkContentsSigners
            require(signers.size == 1 && !caller.signingInfo.hasMultipleSigners())
            val rpId = requireNotNull(requested)
            require(AutoFillCacheStore.normalizeDomain(rpId) == rpId)
            require(!AutofillOriginVerifier(context).isBrowser(caller.packageName))
            val signer = signers.single().toByteArray()
            return PasskeyCaller(rpId, PasskeyRpIdPolicy.apkKeyHashOrigin(signer), caller.packageName, signer)
        }
    }

    /** The installed-identity key a Digital Asset Links proof must cover for a native caller. */
    fun delegationKey(context: Context): CredentialAssociationKey? {
        val packageName = nativePackage ?: return null
        val key = CredentialAssociationIdentity.current(context, packageName, rpId) ?: return null
        val signer = java.security.MessageDigest.getInstance("SHA-256").digest(requireNotNull(nativeSigner))
            .joinToString(":") { "%02X".format(it.toInt() and 255) }
        // The installed package must be signed by exactly the signer the platform reported.
        return key.takeIf { it.signers == setOf(signer) }
    }

    override fun equals(other: Any?) = other is PasskeyCaller && rpId == other.rpId && origin == other.origin &&
        nativePackage == other.nativePackage && nativeSigner.contentEquals(other.nativeSigner)
    override fun hashCode() = origin.hashCode()
}

/** One passkey's display metadata, never a secret; RAM only while the app session is unlocked. */
internal data class PasskeyAccountHint(val vaultId: String, val entryId: String, val rpId: String, val username: String, val label: String)

/**
 * Lets the system sheet show real accounts while the app's source session is unlocked. Bound to
 * that session: lock, logout, account change and process death clear it. A hint only names a
 * row; signing still resolves the current Entry after request authorization.
 */
internal object PasskeyAccountHints {
    private var session: String? = null
    private var hints: List<PasskeyAccountHint> = emptyList()

    @Synchronized fun replace(session: String, hints: List<PasskeyAccountHint>) {
        require(hints.size <= 2048)
        this.session = session
        this.hints = hints.toList()
    }

    @Synchronized fun clear() { session = null; hints = emptyList() }

    /**
     * Account rows for the sheet, or null for the generic row: only for an authorized (and, for
     * a native app, delegation-verified) rpId while the request's own session is still current.
     */
    @Synchronized fun rowsFor(authorizedRpId: String?, requestSession: String?, currentSession: String?, verified: Boolean): List<PasskeyAccountHint>? {
        if (authorizedRpId == null || !verified || requestSession == null || currentSession != requestSession) return null
        return forRpId(currentSession, authorizedRpId)
    }

    /** Null when no unlocked session published hints, so the caller offers a generic row. */
    @Synchronized fun forRpId(currentSession: String?, rpId: String): List<PasskeyAccountHint>? {
        if (currentSession == null || session != currentSession) return null
        return hints.filter { it.rpId == rpId }
    }
}
