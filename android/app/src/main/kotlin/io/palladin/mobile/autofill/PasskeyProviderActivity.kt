package io.palladin.mobile.autofill

import android.content.Intent
import android.os.Bundle
import androidx.annotation.RequiresApi
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.provider.CallingAppInfo
import androidx.credentials.provider.PendingIntentHandler
import androidx.fragment.app.FragmentActivity
import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * Owns one Credential Manager passkey request and its original result. The rpId is authorized
 * here from the platform's caller identity; Flutter receives only the WebAuthn request fields
 * and returns the response the shared core produced. No key material passes through here.
 */
@RequiresApi(34)
class PasskeyProviderActivity : FragmentActivity(), AutoFillRequestOwner {
    private var create = false
    internal val registration get() = create
    private lateinit var rpId: String
    private var caller: PasskeyCaller? = null
    private var nativeCaller: String? = null
    /** This request's own Digital Asset Links proof; never a cached password-AutoFill one. */
    private var delegation: CredentialAssociationKey? = null
    private var stopLookup: (() -> Unit)? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        try {
            create = intent.action == ACTION_CREATE
            val passkey = if (create) createRequest() else getRequest()
            if (nativeCaller == null) AutoFillRequestBroker.openPasskey(this, rpId, passkey)
            else requireDelegation(passkey)
        } catch (error: Exception) {
            // Debug builds only; the exception type and frame carry no request values.
            if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                android.util.Log.d("PalladinPasskeyTrace", "REJECTED ${error.javaClass.simpleName} at ${error.stackTrace.firstOrNull()}")
            }
            cancel()
        }
    }

    /**
     * A native app may use a passkey only when the rpId's Digital Asset Links delegate
     * `get_login_creds` to its exact package and signer. A verified App Link alone is not
     * credential authority, so the statement is fetched for this request.
     */
    private fun requireDelegation(passkey: Map<String, Any?>) {
        val key = requireNotNull(requireNotNull(caller).delegationKey(this))
        stopLookup = delegationLookup.submit(key) { allowed ->
            runOnUiThread {
                stopLookup = null
                if (ownerGone()) return@runOnUiThread
                if (!allowed || CredentialAssociationIdentity.current(this, key.packageName, key.host) != key) {
                    cancel()
                    return@runOnUiThread
                }
                delegation = key
                try { AutoFillRequestBroker.openPasskey(this, rpId, passkey) } catch (_: Exception) { cancel() }
            }
        }
    }

    private fun getRequest(): Map<String, Any?> {
        require(intent.action == ACTION_GET)
        val request = requireNotNull(PendingIntentHandler.retrieveProviderGetCredentialRequest(intent))
        val option = request.credentialOptions.filterIsInstance<GetPublicKeyCredentialOption>().single()
        val json = JSONObject(option.requestJson)
        val origin = authorize(request.callingAppInfo, json.optString("rpId").takeIf(String::isNotEmpty))
        return mapOf(
            "kind" to "get",
            "rpId" to rpId,
            "origin" to origin,
            "androidPackageName" to nativeCaller,
            "challenge" to json.getString("challenge"),
            "clientDataHash" to option.clientDataHash?.let(::base64Url),
            "allowCredentials" to credentialIds(json.optJSONArray("allowCredentials")),
            // The account row chosen in the system sheet; Flutter resolves it against the current index.
            "selectedVaultId" to intent.getStringExtra(EXTRA_VAULT_ID),
            "selectedEntryId" to intent.getStringExtra(EXTRA_ENTRY_ID),
        )
    }

    private fun createRequest(): Map<String, Any?> {
        val request = requireNotNull(PendingIntentHandler.retrieveProviderCreateCredentialRequest(intent))
        val calling = request.callingRequest as CreatePublicKeyCredentialRequest
        val json = JSONObject(calling.requestJson)
        val rp = json.getJSONObject("rp")
        val user = json.getJSONObject("user")
        val origin = authorize(request.callingAppInfo, rp.optString("id").takeIf(String::isNotEmpty))
        val parameters = json.optJSONArray("pubKeyCredParams") ?: JSONArray()
        val algorithms = (0 until parameters.length()).map(parameters::getJSONObject)
            .filter { it.optString("type") == "public-key" }.map { it.getInt("alg") }
        require(parameters.length() == 0 || algorithms.isNotEmpty())
        val selection = json.optJSONObject("authenticatorSelection")
        // A security-key-only registration belongs to another authenticator.
        require(selection?.optString("authenticatorAttachment") != "cross-platform")
        return mapOf(
            "kind" to "create",
            "rpId" to rpId,
            "origin" to origin,
            "androidPackageName" to nativeCaller,
            "challenge" to json.getString("challenge"),
            "clientDataHash" to calling.clientDataHash?.let(::base64Url),
            "rpName" to rp.optString("name"),
            "userHandle" to user.getString("id"),
            "username" to user.optString("name"),
            "userDisplayName" to user.optString("displayName"),
            "algorithms" to algorithms,
            "excludeCredentials" to credentialIds(json.optJSONArray("excludeCredentials")),
        )
    }

    private fun authorize(caller: CallingAppInfo, requested: String?): String {
        val authorized = PasskeyCaller.authorize(this, caller, requested)
        this.caller = authorized
        rpId = authorized.rpId
        nativeCaller = authorized.nativePackage
        return authorized.origin
    }

    private fun nativeOriginVerified(): Boolean {
        val caller = nativeCaller ?: return false
        val proof = delegation ?: return false
        return !AutofillOriginVerifier(this).isBrowser(caller) &&
            CredentialAssociationIdentity.current(this, caller, rpId) == proof
    }

    override fun ownerGone(): Boolean = isDestroyed || isFinishing

    override fun originVerified(host: String): Boolean =
        ::rpId.isInitialized && host == rpId && !ownerGone() && (nativeCaller == null || nativeOriginVerified())

    internal fun complete(response: String) {
        val result = Intent()
        if (create) {
            PendingIntentHandler.setCreateCredentialResponse(result, CreatePublicKeyCredentialResponse(response))
        } else {
            PendingIntentHandler.setGetCredentialResponse(result, GetCredentialResponse(PublicKeyCredential(response)))
        }
        completeAutoFillResult(this, result)
    }

    /** Hands the request back, so the caller can use another authenticator. */
    override fun cancel() {
        if (isFinishing) return
        val result = Intent()
        if (create) {
            PendingIntentHandler.setCreateCredentialException(result, CreateCredentialCancellationException())
        } else {
            PendingIntentHandler.setGetCredentialException(result, GetCredentialCancellationException())
        }
        if (isDestroyed) return
        completeAutoFillResult(this, result)
    }

    override fun onDestroy() {
        stopLookup?.invoke()
        AutoFillRequestBroker.destroyed(this)
        super.onDestroy()
    }

    private fun credentialIds(array: JSONArray?): List<String> = (0 until (array?.length() ?: 0))
        .map { requireNotNull(array).getJSONObject(it) }
        .filter { it.optString("type", "public-key") == "public-key" }
        .map { it.getString("id") }

    private fun base64Url(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    companion object {
        const val ACTION_GET = "io.palladin.mobile.passkey.GET"
        const val ACTION_CREATE = "io.palladin.mobile.passkey.CREATE"
        const val EXTRA_VAULT_ID = "io.palladin.mobile.passkey.VAULT_ID"
        const val EXTRA_ENTRY_ID = "io.palladin.mobile.passkey.ENTRY_ID"
        private val delegationLookup = CredentialAssociationLookup(CredentialAssociationNetwork()::fetch)
    }
}
