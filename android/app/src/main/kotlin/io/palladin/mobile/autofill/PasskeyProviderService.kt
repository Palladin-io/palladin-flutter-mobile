package io.palladin.mobile.autofill

import android.app.PendingIntent
import android.content.Intent
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import androidx.annotation.RequiresApi
import androidx.credentials.exceptions.ClearCredentialException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialUnknownException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.provider.BeginCreateCredentialRequest
import androidx.credentials.provider.BeginCreateCredentialResponse
import androidx.credentials.provider.BeginCreatePublicKeyCredentialRequest
import androidx.credentials.provider.BeginGetCredentialRequest
import androidx.credentials.provider.BeginGetCredentialResponse
import androidx.credentials.provider.BeginGetPublicKeyCredentialOption
import androidx.credentials.provider.CreateEntry
import androidx.credentials.provider.CredentialProviderService
import androidx.credentials.provider.ProviderClearCredentialStateRequest
import androidx.credentials.provider.PublicKeyCredentialEntry
import io.palladin.mobile.R
import org.json.JSONObject

/**
 * Android 14+ passkey provider beside [PalladinAutofillService], which keeps passwords.
 * Begin requests run without UI and see no Entry: the Vault is encrypted until the user
 * authenticates. While the app session is unlocked, RAM-only [PasskeyAccountHints] name the
 * accounts; otherwise one row opens [PasskeyProviderActivity], where the user picks the passkey.
 */
@RequiresApi(34)
class PasskeyProviderService : CredentialProviderService() {
    override fun onBeginCreateCredentialRequest(
        request: BeginCreateCredentialRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<BeginCreateCredentialResponse, CreateCredentialException>,
    ) {
        if (request !is BeginCreatePublicKeyCredentialRequest) {
            callback.onError(CreateCredentialUnknownException())
            return
        }
        val entry = CreateEntry.Builder(getString(R.string.autofill_service_label), pendingIntent(PasskeyProviderActivity.ACTION_CREATE, 0))
            .build()
        callback.onResult(BeginCreateCredentialResponse.Builder().addCreateEntry(entry).build())
    }

    override fun onBeginGetCredentialRequest(
        request: BeginGetCredentialRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<BeginGetCredentialResponse, GetCredentialException>,
    ) {
        val options = request.beginGetCredentialOptions.filterIsInstance<BeginGetPublicKeyCredentialOption>()
        val option = options.firstOrNull()
        if (option == null) {
            callback.onResult(BeginGetCredentialResponse())
            return
        }
        val caller = request.callingAppInfo?.let { info ->
            runCatching { PasskeyCaller.authorize(this, info, JSONObject(option.requestJson).optString("rpId").takeIf(String::isNotEmpty)) }
                .getOrNull()
        }
        val hints = caller?.let { PasskeyAccountHints.forRpId(AutoFillRequestBroker.currentSourceSession(), it.rpId) }
        // Locked app or unverified caller: one row into Palladin, where the account is chosen.
        if (caller == null || hints == null) {
            callback.onResult(generic(options))
            return
        }
        val session = AutoFillRequestBroker.currentSourceSession()
        // Rows are read again when answering: a lock, logout or new session during the lookup ends them.
        val respond = { verified: Boolean ->
            val current = PasskeyAccountHints.forRpId(AutoFillRequestBroker.currentSourceSession().takeIf { it == session }, caller.rpId)
            callback.onResult(if (verified && current != null) accounts(option, current) else generic(options))
        }
        val key = if (caller.nativePackage == null) null else caller.delegationKey(this)
        when {
            caller.nativePackage == null -> respond(true)
            key == null -> respond(false)
            else -> {
                val stop = delegationLookup.submit(key) { verified ->
                    respond(verified && CredentialAssociationIdentity.current(this, key.packageName, key.host) == key)
                }
                cancellationSignal.setOnCancelListener { stop() }
            }
        }
    }

    /** Account rows for an rpId the caller is authorized for, from the unlocked session's hints. */
    private fun accounts(option: BeginGetPublicKeyCredentialOption, hints: List<PasskeyAccountHint>): BeginGetCredentialResponse {
        val response = BeginGetCredentialResponse.Builder()
        hints.forEach { hint ->
            val intent = Intent(this, PasskeyProviderActivity::class.java).setAction(PasskeyProviderActivity.ACTION_GET)
                .setPackage(packageName)
                .putExtra(PasskeyProviderActivity.EXTRA_VAULT_ID, hint.vaultId)
                .putExtra(PasskeyProviderActivity.EXTRA_ENTRY_ID, hint.entryId)
            response.addCredentialEntry(
                PublicKeyCredentialEntry.Builder(this, hint.username.ifEmpty { hint.label },
                    PendingIntent.getActivity(this, "${hint.vaultId}/${hint.entryId}".hashCode(), intent,
                        PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT), option)
                    .setDisplayName(hint.label)
                    .setAutoSelectAllowed(false)
                    .build(),
            )
        }
        return response.build()
    }

    // Only a credential entry's launch receives the final request.
    private fun generic(options: List<BeginGetPublicKeyCredentialOption>): BeginGetCredentialResponse {
        val response = BeginGetCredentialResponse.Builder()
        options.forEachIndexed { index, option ->
            response.addCredentialEntry(
                PublicKeyCredentialEntry.Builder(this, getString(R.string.passkey_provider_sign_in),
                    pendingIntent(PasskeyProviderActivity.ACTION_GET, index), option)
                    .setDisplayName(getString(R.string.autofill_service_label))
                    .setAutoSelectAllowed(false)
                    .build(),
            )
        }
        return response.build()
    }

    override fun onClearCredentialStateRequest(
        request: ProviderClearCredentialStateRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<Void?, ClearCredentialException>,
    ) = callback.onResult(null)

    // Mutable: the platform adds the full request to the launch intent.
    private fun pendingIntent(action: String, index: Int): PendingIntent = PendingIntent.getActivity(
        this,
        action.hashCode() + index,
        Intent(this, PasskeyProviderActivity::class.java).setAction(action).setPackage(packageName),
        PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private companion object {
        val delegationLookup = CredentialAssociationLookup(CredentialAssociationNetwork()::fetch)
    }
}
