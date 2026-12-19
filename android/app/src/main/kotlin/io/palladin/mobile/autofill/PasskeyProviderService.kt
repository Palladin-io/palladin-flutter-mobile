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

/**
 * Android 14+ passkey provider beside [PalladinAutofillService], which keeps passwords.
 * Begin requests run without UI and see no Entry: the Vault is encrypted until the user
 * authenticates in [PasskeyProviderActivity], so each offers one entry into Palladin, where
 * the user picks the passkey.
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
        val response = BeginGetCredentialResponse.Builder()
        // One credential entry per passkey option: only a credential entry's launch receives
        // the final request. The account is chosen in Palladin after authentication.
        request.beginGetCredentialOptions.filterIsInstance<BeginGetPublicKeyCredentialOption>().forEachIndexed { index, option ->
            response.addCredentialEntry(
                PublicKeyCredentialEntry.Builder(this, getString(R.string.passkey_provider_sign_in),
                    pendingIntent(PasskeyProviderActivity.ACTION_GET, index), option)
                    .setDisplayName(getString(R.string.autofill_service_label))
                    .setAutoSelectAllowed(false)
                    .build(),
            )
        }
        callback.onResult(response.build())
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
}
