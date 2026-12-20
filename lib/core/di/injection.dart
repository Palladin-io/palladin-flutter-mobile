import 'package:url_launcher/url_launcher.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'dart:async';

import '../../features/autofill/data/autofill_token_authority_guard.dart';
import '../../features/autofill/data/shared_member_database.dart';

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

import '../storage/device_secure_storage.dart';
import '../utils/app_logger.dart';
import '../storage/ios_biometric_key_store.dart';
import '../storage/protected_account_unlock_reader.dart';
import '../../features/autofill/data/autofill_request_controller.dart';
import '../../features/autofill/data/autofill_password_verifier.dart';
import '../../features/autofill/data/autofill_credential_source.dart';
import '../../features/autofill/data/passkey_credential_source.dart';
import '../../features/autofill/data/passkey_identity_publisher.dart';
import '../../features/autofill/data/passkey_registration_service.dart';
import '../../features/autofill/data/autofill_source_access_service.dart';
import '../../features/autofill/data/autofill_source_invalidator.dart';
import '../../features/autofill/data/autofill_source_preparation_service.dart';
import '../../features/autofill/data/autofill_source_configuration_loader.dart';
import '../storage/account_secret_store.dart';
import '../crypto/identity/device_pairing.dart';
import '../crypto/identity/qr_sign_in.dart';
import '../storage/device_owner_verifier.dart';
import '../../features/secret_key/data/datasources/qr_sign_in_remote_datasource.dart';
import '../../features/secret_key/presentation/cubit/qr_sign_in_approval_cubit.dart';
import '../../features/secret_key/data/datasources/secret_key_transfer_remote_datasource.dart';
import '../../features/secret_key/presentation/cubit/device_transfer_sender_cubit.dart';
import '../../features/secret_key/presentation/cubit/secret_key_acquisition_cubit.dart';
import '../../features/secret_key/data/services/emergency_kit_pdf_service.dart';

import '../../features/vault/domain/entities/entry_entity.dart';
import '../../features/mcp/data/datasources/mcp_remote_datasource.dart';
import '../../features/mcp/data/repositories/mcp_repository_impl.dart';
import '../../features/mcp/data/services/mcp_entry_reader.dart';
import '../../features/mcp/data/services/mcp_dependency_service.dart';
import '../../features/mcp/data/services/mcp_grant_service.dart';
import '../../features/mcp/data/repositories/mcp_add_repository_impl.dart';
import '../../features/mcp/data/services/mcp_new_server_sealer.dart';
import '../../features/mcp/data/services/mcp_edit_sign_in.dart';
import '../../features/mcp/data/services/mcp_session_revoker.dart';
import '../../features/mcp/data/upstream/mcp_oauth_callbacks.dart';
import '../../features/mcp/data/upstream/mcp_oauth_client.dart';
import '../../features/mcp/data/upstream/mcp_upstream.dart';
import '../../features/mcp/domain/repositories/mcp_add_repository.dart';
import '../../features/mcp/data/services/mcp_server_editing.dart';
import '../../features/mcp/data/services/mcp_state_key_rotation.dart';
import '../../features/mcp/domain/repositories/mcp_repository.dart';
import '../../features/mcp/presentation/cubit/mcp_server_cubit.dart';
import '../../features/mcp/presentation/cubit/mcp_server_states_cubit.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_it/get_it.dart';

import '../../features/vault/data/datasources/entry_sharing_remote_datasource.dart';
import '../../features/vault/data/datasources/entry_share_copy_datasource.dart';
import '../../features/vault/data/datasources/vault_signing_key_remote_datasource.dart';
import '../../features/vault/data/services/vault_signing_key_migration_service.dart';
import '../../features/vault/data/services/agent_discovery_reconciler.dart';
import '../../features/vault/data/services/entry_sharing/entry_share_copy_service.dart';
import '../../features/vault/data/services/entry_sharing/entry_share_crypto_service.dart';
import '../../features/vault/data/services/entry_sharing/entry_share_recipient_authority.dart';
import '../../config/env_config.dart';
import '../crypto/vault_session_store.dart';
import '../../features/submissions/data/datasources/submission_remote_datasource.dart';
import '../../features/submissions/data/repositories/submission_review_repository_impl.dart';
import '../../features/submissions/domain/repositories/submission_review_repository.dart';
import '../../features/submissions/presentation/cubit/submission_review_cubit.dart';
import '../../features/submissions/presentation/cubit/submissions_cubit.dart';
import '../permissions.dart';
import '../identity/organization_member_directory_service.dart';
import '../../features/auth/data/datasources/auth_remote_datasource.dart';
import '../../features/auth/data/datasources/password_auth_remote_datasource.dart';
import '../../features/auth/data/repositories/auth_repository_impl.dart';
import '../../features/auth/data/services/hibp_service.dart';
import '../../features/auth/data/services/password_auth_crypto_service.dart';
import '../../features/unlock/data/services/identity_kdf_service.dart';
import '../../features/vault/data/services/vault_list_crypto_service.dart';
import '../../features/vault/data/services/vault_creation_service.dart';
import '../../features/vault/data/services/key_entry_creation_service.dart';
import '../../features/vault/data/services/canonical_entry_detail_service.dart';
import '../../features/vault/data/services/local_current_entry_service.dart';
import '../../features/vault/data/services/sign_in_candidate_service.dart';
import '../../features/vault/data/services/script_access_impact_service.dart';
import '../../features/approval/data/services/script_execution_package_service.dart';
import '../../features/vault/data/services/canonical_import_projection_service.dart';
import '../../features/vault/data/services/entry_history_service.dart';
import '../../features/auth/domain/repositories/auth_repository.dart';
import '../../features/auth/presentation/bloc/auth_bloc.dart';
import '../../features/auth/presentation/cubit/change_password_cubit.dart';
import '../../features/auth/presentation/cubit/login_cubit.dart';
import '../../features/auth/presentation/cubit/register_cubit.dart';
import '../../features/auth/presentation/cubit/totp_enroll_cubit.dart';
import '../../features/auth/presentation/cubit/verify_email_cubit.dart';
import '../../features/autofill/data/autofill_cache_bridge.dart';
import '../../features/autofill/data/autofill_mutation_notifier.dart';
import '../../features/autofill/domain/autofill_cache_invalidator.dart';
import '../../features/onboarding/data/datasources/onboarding_remote_datasource.dart';
import '../../features/onboarding/data/services/default_vault_provisioner.dart';
import '../../features/api_keys/presentation/bloc/api_keys_cubit.dart';
import '../../features/agents/data/datasources/agents_remote_data_source.dart';
import '../../features/agents/data/repositories/agent_pairing_repository.dart';
import '../../features/agents/data/repositories/agents_repository_impl.dart';
import '../../features/agents/domain/repositories/agents_repository.dart';
import '../../features/agents/presentation/bloc/agents_cubit.dart';
import '../../features/approval/data/datasources/approval_remote_datasource.dart';
import '../../features/approval/data/repositories/approval_repository_impl.dart';
import '../../features/vault/data/services/entry_v2_crypto_service.dart';
import '../../features/approval/data/services/grant_approval_review_service.dart';
import '../../features/approval/data/services/grant_history_reason_resolver.dart';
import '../../features/approval/domain/repositories/approval_repository.dart';
import '../../features/approval/presentation/cubit/grant_access_cubit.dart';
import '../../features/approval/presentation/cubit/grant_approval_cubit.dart';
import '../../features/approval/presentation/cubit/pending_grants_cubit.dart';
import '../../features/approval/presentation/cubit/regrant_cubit.dart';
import '../../features/audit/data/datasources/audit_remote_datasource.dart';
import '../../features/audit/data/repositories/audit_repository_impl.dart';
import '../../features/audit/domain/repositories/audit_repository.dart';
import '../../features/audit/presentation/audit_presentation_resolver.dart';
import '../../features/audit/presentation/cubit/audit_log_cubit.dart';
import '../../features/audit/presentation/cubit/entry_logs_cubit.dart';
import '../../features/dashboard/data/datasources/dashboard_remote_datasource.dart';
import '../../features/dashboard/data/repositories/dashboard_repository_impl.dart';
import '../../features/dashboard/data/repositories/local_search_repository_impl.dart';
import '../../features/dashboard/domain/repositories/dashboard_repository.dart';
import '../../features/dashboard/domain/repositories/local_search_repository.dart';
import '../../features/dashboard/presentation/cubit/dashboard_cubit.dart';
import '../../features/dashboard/presentation/cubit/search_cubit.dart';
import '../../features/dashboard/presentation/cubit/search_session_controller.dart';
import '../../features/grants/data/datasources/grants_remote_datasource.dart';
import '../../features/grants/data/repositories/grants_repository_impl.dart';
import '../../features/grants/data/services/grant_entry_label_resolver.dart';
import '../../features/grants/data/services/grant_reason_resolver.dart';
import '../../features/grants/domain/repositories/grants_repository.dart';
import '../../features/grants/presentation/cubit/org_grants_cubit.dart';
import '../../features/notifications/data/datasources/notification_center_remote_datasource.dart';
import '../../features/notifications/data/datasources/push_token_remote_datasource.dart';
import '../../features/notifications/data/repositories/notification_center_repository_impl.dart';
import '../../features/notifications/data/services/notification_permission_service.dart';
import '../../features/notifications/data/services/notification_presentation_resolver.dart';
import '../../features/notifications/data/services/notification_sharing_entry_resolver.dart';
import '../../features/notifications/data/services/notification_signalr_service.dart';
import '../../features/notifications/data/services/push_notification_service.dart';
import '../../features/notifications/domain/repositories/notification_center_repository.dart';
import '../../features/notifications/presentation/cubit/notification_center_cubit.dart';
import '../../features/notifications/presentation/cubit/notification_preferences_cubit.dart';
import '../../features/notifications/presentation/cubit/push_navigation_cubit.dart';
import '../../features/public_asset_catalog/data/public_asset_remote_datasource.dart';
import '../../features/public_asset_catalog/data/public_asset_repository_impl.dart';
import '../../features/public_asset_catalog/domain/repositories/public_asset_repository.dart';
import '../../features/public_asset_catalog/domain/services/website_icon_service.dart';
import '../analytics/analytics_service.dart';
import '../deep_link/deep_link_service.dart';
import '../../features/recovery/data/datasources/recovery_remote_datasource.dart';
import '../../features/settings/data/datasources/settings_remote_data_source.dart';
import '../../features/settings/data/repositories/settings_repository_impl.dart';
import '../../features/settings/domain/repositories/settings_repository.dart';
import '../../features/settings/presentation/bloc/settings_cubit.dart';
import '../../features/settings/presentation/bloc/team_cubit.dart';
import '../../features/settings/presentation/bloc/permissions_cubit.dart';
import '../../features/vault/presentation/cubit/entry_history_cubit.dart';
import '../../features/recovery/data/services/recovery_crypto_service.dart';
import '../../features/recovery/presentation/cubit/recovery_cubit.dart';
import '../../features/unlock/data/datasources/account_remote_datasource.dart';
import '../../features/unlock/data/services/unlock_crypto_service.dart';
import '../../features/unlock/presentation/cubit/unlock_cubit.dart';
import '../../features/vault/data/datasources/entry_remote_datasource.dart';
import '../../features/vault/data/datasources/member_sync_remote_datasource.dart';
import '../../features/vault/data/datasources/vault_remote_datasource.dart';
import '../../features/vault/data/datasources/vault_members_remote_datasource.dart';
import '../../features/vault/data/datasources/agent_discovery_remote_datasource.dart';
import '../../features/vault/data/repositories/entry_repository_impl.dart';
import '../../features/vault/data/repositories/vault_repository_impl.dart';
import '../../features/vault/data/repositories/vault_members_repository_impl.dart';
import '../../features/vault/data/export/export_sharer.dart';
import '../../features/vault/data/export/protected_export_staging.dart';
import '../../features/vault/data/export/export_serializers.dart';
import '../../features/vault/data/export/canonical_export_service.dart';
import '../../features/vault/data/services/encrypted_presentation_asset_service.dart';
import '../../features/vault/data/services/entry_revision_floors.dart';
import '../../features/vault/data/services/member_sync_cache.dart';
import '../../features/vault/data/services/member_sync_service.dart';
import '../../features/vault/data/services/member_sync_session_authority_provider.dart';
import '../../features/vault/data/services/member_entry_list_service.dart';
import '../../features/vault/data/services/member_index_preparation_service.dart';
import '../../features/vault/data/services/member_vault_key_context_store.dart';
import '../../features/vault/data/services/totp_service.dart';
import '../../features/vault/data/services/vault_crypto_service.dart';
import '../../features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import '../../features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import '../../features/vault/data/services/vault_rotation_crypto_service.dart';
import '../../features/vault/data/services/vault_settings_service.dart';
import '../../features/vault/domain/repositories/entry_repository.dart';
import '../../features/vault/domain/repositories/vault_repository.dart';
import '../../features/vault/domain/repositories/vault_members_repository.dart';
import '../../features/vault/presentation/cubit/create_entry_cubit.dart';
import '../../features/vault/presentation/cubit/create_vault_cubit.dart';
import '../../features/vault/presentation/cubit/edit_entry_cubit.dart';
import '../../features/vault/presentation/cubit/entry_agents_cubit.dart';
import '../../features/vault/presentation/cubit/entry_list_cubit.dart';
import '../../features/vault/presentation/cubit/global_entries_cubit.dart';
import '../../features/vault/presentation/cubit/entry_archive_cubit.dart';
import '../../features/vault/presentation/cubit/recently_deleted_cubit.dart';
import '../../features/vault/presentation/cubit/agent_discovery_cubit.dart';
import '../../features/vault/presentation/cubit/export_cubit.dart';
import '../../features/vault/presentation/cubit/import_wizard_cubit.dart';
import '../../features/vault/presentation/cubit/vault_detail_cubit.dart';
import '../../features/vault/presentation/cubit/vault_list_cubit.dart';
import '../../features/vault/presentation/cubit/vault_members_cubit.dart';
import '../network/api_client.dart';
import '../storage/biometric_key_store.dart';
import '../storage/biometric_storage_key_store.dart';
import '../storage/secure_token_storage.dart';

/// Global service locator instance.
final getIt = GetIt.instance;

/// Registers all dependencies into [getIt].
///
/// Must be called once during app startup, before `runApp()`.
void configureDependencies(EnvConfig config) {
  final nativeAutoFill =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  // Config
  getIt.registerSingleton<EnvConfig>(config);

  // Storage
  getIt.registerLazySingleton<FlutterSecureStorage>(() => deviceSecureStorage);
  getIt.registerLazySingleton<SecureTokenStorage>(
    () => SecureTokenStorage(
      getIt<FlutterSecureStorage>(),
      beforeAccessTokenWrite: nativeAutoFill
          ? (previous, next) => guardAutoFillTokenReplacement(
              previous: previous,
              next: next,
              source: getIt<AutoFillSourceAccessService>(),
            )
          : null,
    ),
  );
  // Enclave-bound, biometric-gated store for the master key (biometric
  // unlock). Never holds the raw MK in a form readable without a fresh
  // biometric authentication — see BiometricStorageKeyStore.
  getIt.registerLazySingleton<AutoFillRequestController>(
    () => AutoFillRequestController(
      source: getIt<AutoFillSourceAccessService>(),
      authority: getIt<MemberSyncSessionAuthorityProvider>(),
    ),
  );
  getIt.registerLazySingleton<AutoFillPasswordVerifier>(
    () => AutoFillPasswordVerifier(
      account: getIt<AccountRemoteDatasource>(),
      crypto: getIt<UnlockCryptoService>(),
      authority: getIt<MemberSyncSessionAuthorityProvider>(),
      captureAuthorization:
          getIt<AutoFillRequestController>().capturePasswordAuthorization,
    ),
  );
  getIt.registerLazySingleton<AutoFillSourceConfigurationLoader>(
    () => AutoFillSourceConfigurationLoader(
      authorityProvider: getIt<MemberSyncSessionAuthorityProvider>(),
      accountDatasource: getIt<AccountRemoteDatasource>(),
      config: config,
    ),
  );
  getIt.registerLazySingleton<AutoFillSourceAccessService>(
    () => AutoFillSourceAccessService(
      loadConfiguration: getIt<AutoFillSourceConfigurationLoader>().load,
    ),
  );
  BiometricRequestUnlock? activeRequestUnlock() {
    final requests = getIt<AutoFillRequestController>();
    if (requests.request == null) return null;
    return (copy) => requests.readBiometricMasterKey(
      promptTitle: copy.promptTitle,
      cancelLabel: copy.cancelLabel,
    );
  }

  getIt.registerLazySingleton<BiometricKeyStore>(() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final source = getIt<AutoFillSourceAccessService>();
      return IOSBiometricKeyStore(
        markerStorage: getIt<FlutterSecureStorage>(),
        sourceTicket: source.biometricSourceTicket,
        withMutation: source.withBiometricMutation,
        activeRequestUnlock: activeRequestUnlock,
      );
    }
    // Unlock the app locally first. The host authorizes the verified app
    // session for the exact AutoFill request before exposing any credentials.
    return BiometricStorageKeyStore(
      markerStorage: getIt<FlutterSecureStorage>(),
      guardRequestUnlock: (unlock) {
        final requests = getIt<AutoFillRequestController>();
        return requests.request == null
            ? unlock()
            : requests.guardLocalBiometricUnlock(unlock);
      },
    );
  });
  getIt.registerLazySingleton<AutoFillMutationNotifier>(
    AutoFillMutationNotifier.new,
  );
  getIt.registerLazySingleton<VaultSessionStore>(VaultSessionStore.new);
  getIt.registerLazySingleton<AutoFillCacheBridge>(
    MethodChannelAutoFillCacheBridge.new,
  );

  // Network
  getIt.registerLazySingleton<Dio>(
    () => createDio(config, getIt<SecureTokenStorage>()),
  );
  getIt.registerLazySingleton<OrganizationMemberDirectoryService>(
    () => OrganizationMemberDirectoryService(
      dio: getIt<Dio>(),
      tokenStorage: getIt<SecureTokenStorage>(),
    ),
  );
  getIt.registerLazySingleton<PublicAssetRemoteDatasource>(
    () => PublicAssetRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<PublicAssetRepository>(
    () => PublicAssetRepositoryImpl(getIt<PublicAssetRemoteDatasource>()),
  );
  getIt.registerLazySingleton<WebsiteIconService>(
    () => WebsiteIconService(getIt<PublicAssetRepository>()),
  );

  // Auth — data layer
  getIt.registerLazySingleton<AuthRemoteDatasource>(
    () => AuthRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<AuthRepository>(
    () => AuthRepositoryImpl(
      remoteDatasource: getIt<AuthRemoteDatasource>(),
      tokenStorage: getIt<SecureTokenStorage>(),
      biometricKeyStore: getIt<BiometricKeyStore>(),
      autoFillCacheInvalidator: getIt<AutoFillCacheInvalidator>(),
      currentEntryCacheInvalidator: getIt<MemberSyncService>(),
      accountSecrets: getIt<AccountSecretStore>(),
    ),
  );

  // Auth — presentation layer (factory: new instance per provider)
  getIt.registerFactory<AuthBloc>(
    () => AuthBloc(
      authRepository: getIt<AuthRepository>(),
      vaultSessionStore: getIt<VaultSessionStore>(),
    ),
  );

  // Email + master-password auth — data layer.
  getIt.registerLazySingleton<PasswordAuthCryptoService>(
    () => PasswordAuthCryptoService(),
  );
  getIt.registerLazySingleton<HibpService>(() => HibpService());
  getIt.registerLazySingleton<PasswordAuthRemoteDatasource>(
    () => PasswordAuthRemoteDatasource(getIt<Dio>()),
  );

  // Email + master-password auth — presentation layer. Each screen owns a
  // fresh cubit per mount so failed-attempt state never leaks between
  // sessions, and any in-memory password held for master-key derivation is
  // dropped when the cubit closes.
  getIt.registerFactory<RegisterCubit>(
    () => RegisterCubit(
      accountSecrets: getIt<AccountSecretStore>(),
      accountDatasource: getIt<AccountRemoteDatasource>(),
      datasource: getIt<PasswordAuthRemoteDatasource>(),
      cryptoService: getIt<PasswordAuthCryptoService>(),
      tokenStorage: getIt<SecureTokenStorage>(),
    ),
  );
  getIt.registerFactory<LoginCubit>(
    () => LoginCubit(
      accountSecrets: getIt<AccountSecretStore>(),
      datasource: getIt<PasswordAuthRemoteDatasource>(),
      identityKdfService: getIt<IdentityKdfService>(),
      accountDatasource: getIt<AccountRemoteDatasource>(),
      unlockCryptoService: getIt<UnlockCryptoService>(),
      tokenStorage: getIt<SecureTokenStorage>(),
      keyStore: getIt<BiometricKeyStore>(),
    ),
  );
  getIt.registerFactory<VerifyEmailCubit>(
    () => VerifyEmailCubit(
      datasource: getIt<PasswordAuthRemoteDatasource>(),
      authRepository: getIt<AuthRepository>(),
      defaultVaultProvisioner: getIt<DefaultVaultProvisioner>(),
    ),
  );
  getIt.registerFactory<ChangePasswordCubit>(
    () => ChangePasswordCubit(
      accountDatasource: getIt<AccountRemoteDatasource>(),
      datasource: getIt<PasswordAuthRemoteDatasource>(),
      cryptoService: getIt<PasswordAuthCryptoService>(),
      keyStore: getIt<BiometricKeyStore>(),
    ),
  );
  getIt.registerFactory<TotpEnrollCubit>(
    () => TotpEnrollCubit(
      datasource: getIt<PasswordAuthRemoteDatasource>(),
      accountDatasource: getIt<AccountRemoteDatasource>(),
      cryptoService: getIt<PasswordAuthCryptoService>(),
    ),
  );

  // Custom-scheme and verified https app links. Singleton — owns the link
  // stream subscription for the whole session; the app-level listener routes
  // resolved links via GoRouter.
  // The MCP sign-in callback is a verified https link on the same host; a
  // missing host offers no sign-in.
  getIt.registerLazySingleton<McpOAuthCallbacks>(
    () => McpOAuthCallbacks(
      redirectUri: switch (Uri.tryParse(config.sharingWebOrigin)) {
        final origin? when origin.scheme == 'https' && origin.host.isNotEmpty =>
          Uri.parse('${origin.origin}/oauth/mcp/callback'),
        _ => null,
      },
    ),
  );
  getIt.registerLazySingleton<DeepLinkService>(
    () => DeepLinkService(
      webOrigin: config.sharingWebOrigin,
      consume: getIt<McpOAuthCallbacks>().accept,
    ),
  );

  // Default Vault provisioning
  getIt.registerLazySingleton<OnboardingRemoteDatasource>(
    () => OnboardingRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<DefaultVaultProvisioner>(
    () => DefaultVaultProvisioner(
      remoteDatasource: getIt<OnboardingRemoteDatasource>(),
      vaultCryptoService: getIt<VaultCryptoService>(),
      tokenStorage: getIt<SecureTokenStorage>(),
      accountRemoteDatasource: getIt<AccountRemoteDatasource>(),
    ),
  );

  // Unlock — data layer
  getIt.registerLazySingleton<ProtectedAccountUnlockReader>(
    () => ProtectedAccountUnlockReader(
      authority: getIt<MemberSyncSessionAuthorityProvider>(),
      config: config,
    ),
  );
  getIt.registerLazySingleton<AccountRemoteDatasource>(
    () => AccountRemoteDatasource(
      getIt<Dio>(),
      sessionRevision: () => getIt<SecureTokenStorage>().authorityRevision,
      readProtectedUnlock: getIt<ProtectedAccountUnlockReader>().read,
    ),
  );
  getIt.registerLazySingleton<UnlockCryptoService>(() => UnlockCryptoService());
  getIt.registerLazySingleton<IdentityKdfService>(
    () => IdentityKdfService(accountSecrets: getIt<AccountSecretStore>()),
  );

  // Secret Key — trusted-device copy and device-to-device transfer relay.
  getIt.registerLazySingleton<AccountSecretStore>(AccountSecretStore.new);
  unawaited(
    getIt<AccountSecretStore>().migrateLegacyKeychainItems().catchError((
      Object error,
    ) {
      AppLogger.w(
        'SecretKey',
        'Keychain migration deferred: ${error.runtimeType}',
      );
    }),
  );
  getIt.registerLazySingleton<DevicePairingCrypto>(DevicePairingCrypto.new);
  getIt.registerLazySingleton<SecretKeyTransferRemoteDatasource>(
    () => SecretKeyTransferRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerFactoryParam<DeviceTransferSenderCubit, String, void>(
    (accountId, _) => DeviceTransferSenderCubit(
      accountId: accountId,
      datasource: getIt<SecretKeyTransferRemoteDatasource>(),
      crypto: getIt<DevicePairingCrypto>(),
      secretStore: getIt<AccountSecretStore>(),
    ),
  );
  getIt.registerLazySingleton<QrSignInRemoteDatasource>(
    () => QrSignInRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerFactoryParam<QrSignInApprovalCubit, String, void>(
    (accountId, _) => QrSignInApprovalCubit(
      accountId: accountId,
      datasource: getIt<QrSignInRemoteDatasource>(),
      accountDatasource: getIt<AccountRemoteDatasource>(),
      crypto: QrSignInCrypto(),
      secretStore: getIt<AccountSecretStore>(),
      sessionStore: getIt<VaultSessionStore>(),
      verifier: DeviceOwnerVerifier(),
    ),
  );
  getIt.registerFactoryParam<SecretKeyAcquisitionCubit, String, void>(
    (accountId, _) => SecretKeyAcquisitionCubit(
      accountId: accountId,
      datasource: getIt<SecretKeyTransferRemoteDatasource>(),
      crypto: getIt<DevicePairingCrypto>(),
    ),
  );
  getIt.registerLazySingleton<EmergencyKitPdfService>(
    EmergencyKitPdfService.new,
  );

  // Unlock — presentation layer (factory: fresh cubit on each mount
  // so failed-password state doesn't leak between unlock sessions)
  getIt.registerFactory<UnlockCubit>(
    () => UnlockCubit(
      accountSecrets: getIt<AccountSecretStore>(),
      datasource: getIt<AccountRemoteDatasource>(),
      cryptoService: getIt<UnlockCryptoService>(),
      keyStore: getIt<BiometricKeyStore>(),
      defaultVaultProvisioner: getIt<DefaultVaultProvisioner>(),
      captureRequestAuthorization: () {
        final requests = getIt<AutoFillRequestController>();
        return requests.request != null
            ? requests.preparePasswordAuthorization()
            : null;
      },
    ),
  );

  // Recovery — data layer (reuses the unlock AccountRemoteDatasource
  // for GET /api/account so both flows share one implementation)
  getIt.registerLazySingleton<RecoveryCryptoService>(
    () => RecoveryCryptoService(),
  );
  getIt.registerLazySingleton<RecoveryRemoteDatasource>(
    () => RecoveryRemoteDatasource(
      dio: getIt<Dio>(),
      accountDatasource: getIt<AccountRemoteDatasource>(),
    ),
  );

  // Recovery — presentation layer (factory: fresh cubit per mount so
  // any failed-recovery state is discarded when the user leaves)
  getIt.registerFactory<RecoveryCubit>(
    () => RecoveryCubit(
      accountSecrets: getIt<AccountSecretStore>(),
      datasource: getIt<RecoveryRemoteDatasource>(),
      cryptoService: getIt<RecoveryCryptoService>(),
      sessionUserId: () => getIt<SecureTokenStorage>().userId,
    ),
  );

  // Vault — data layer
  getIt.registerLazySingleton<VaultCryptoService>(() => VaultCryptoService());
  getIt.registerLazySingleton<EntryV2CryptoService>(
    () => EntryV2CryptoService(),
  );
  getIt.registerLazySingleton<VaultRemoteDatasource>(
    () => VaultRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<VaultMembersRemoteDatasource>(
    () => VaultMembersRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<VaultMembersRepository>(
    () => VaultMembersRepositoryImpl(getIt<VaultMembersRemoteDatasource>()),
  );
  getIt.registerLazySingleton<AgentDiscoveryRemoteDatasource>(
    () => AgentDiscoveryRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<MemberSyncRemoteDatasource>(
    () => MemberSyncRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<SharedMemberDatabase>(
    () => SharedMemberDatabase(source: getIt<AutoFillSourceAccessService>()),
  );
  getIt.registerLazySingleton<MemberSyncCache>(
    () => SqliteMemberSyncCache(
      databaseLoader: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
          ? getIt<SharedMemberDatabase>().open
          : null,
      captureMutationSession: nativeAutoFill
          ? getIt<AutoFillSourceAccessService>().captureSessionGuard
          : null,
      mutationGuard: nativeAutoFill
          ? getIt<AutoFillSourceAccessService>().withCiphertextMutation
          : null,
    ),
  );
  getIt.registerLazySingleton<SqliteEntryRevisionFloors>(
    () => SqliteEntryRevisionFloors(
      apiBaseUrl: config.apiBaseUrl,
      accountId: () => getIt<SecureTokenStorage>().userId,
    ),
  );
  getIt.registerLazySingleton<EntryRevisionFloors>(
    () => getIt<SqliteEntryRevisionFloors>(),
  );
  getIt.registerLazySingleton<RevokedMcpGrants>(
    () => getIt<SqliteEntryRevisionFloors>(),
  );
  getIt.registerLazySingleton<MemberSyncSessionAuthorityProvider>(
    () => MemberSyncSessionAuthorityProvider(getIt<SecureTokenStorage>()),
  );
  getIt.registerLazySingleton<MemberVaultKeyContextStore>(
    MemberVaultKeyContextStore.new,
  );
  getIt.registerLazySingleton<VaultProtocolEnvelopeService>(
    () => VaultProtocolEnvelopeService(),
  );
  getIt.registerLazySingleton<VaultProtocolSignatureService>(
    () => VaultProtocolSignatureService(),
  );
  getIt.registerLazySingleton<MemberSyncService>(
    () => MemberSyncService(
      remote: getIt<MemberSyncRemoteDatasource>(),
      cache: getIt<MemberSyncCache>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
      vaultKeys: getIt<VaultRotationCryptoService>(),
    ),
  );
  getIt.registerLazySingleton<MemberEntryListService>(
    () => MemberEntryListService(
      vaults: getIt<VaultRemoteDatasource>(),
      keys: getIt<VaultRotationCryptoService>(),
      sync: getIt<MemberSyncService>(),
      authorityProvider: getIt<MemberSyncSessionAuthorityProvider>(),
      keyContexts: getIt<MemberVaultKeyContextStore>(),
    ),
  );
  getIt.registerLazySingleton<VaultRotationCryptoService>(
    () => VaultRotationCryptoService(
      envelopes: getIt<VaultProtocolEnvelopeService>(),
    ),
  );
  getIt.registerLazySingleton<VaultSigningKeyRemoteDatasource>(
    () => VaultSigningKeyRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<VaultSigningKeyMigrationService>(
    () => VaultSigningKeyMigrationService(
      vaults: getIt<VaultRemoteDatasource>(),
      remote: getIt<VaultSigningKeyRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      keys: getIt<VaultRotationCryptoService>(),
      // Lazy: the canonical Entry service also depends on this migration.
      scriptPackages: () => getIt<CanonicalEntryDetailService>(),
    ),
  );
  getIt.registerLazySingleton<AgentDiscoveryReconciler>(
    () => AgentDiscoveryReconciler(
      vaults: getIt<VaultRemoteDatasource>(),
      discovery: getIt<AgentDiscoveryRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      crypto: getIt<VaultRotationCryptoService>(),
      signingKeyMigration: getIt<VaultSigningKeyMigrationService>(),
      organizationId: () => getIt<AuthRepository>().getOrganizationId(),
    ),
  );
  getIt.registerLazySingleton<EncryptedPresentationAssetService>(
    () => EncryptedPresentationAssetService(
      remote: getIt<VaultRemoteDatasource>(),
      entries: getIt<EntryRemoteDatasource>(),
      keys: getIt<VaultRotationCryptoService>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
    ),
  );
  getIt.registerLazySingleton<VaultSettingsService>(
    () => VaultSettingsService(
      remote: getIt<VaultRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      assets: getIt<EncryptedPresentationAssetService>(),
    ),
  );
  getIt.registerLazySingleton<KeyEntryCreationService>(
    () => KeyEntryCreationService(
      sessions: getIt<VaultSessionStore>(),
      entries: getIt<EntryRemoteDatasource>(),
      vaults: getIt<VaultRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
      autoFillMutationNotifier: getIt<AutoFillMutationNotifier>(),
    ),
  );
  getIt.registerLazySingleton<CanonicalEntryDetailService>(
    () => CanonicalEntryDetailService(
      entries: getIt<EntryRemoteDatasource>(),
      vaults: getIt<VaultRemoteDatasource>(),
      keys: getIt<VaultRotationCryptoService>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      envelopes: getIt<VaultProtocolEnvelopeService>(),
      grants: getIt<GrantsRemoteDatasource>(),
      entryV2: getIt<EntryV2CryptoService>(),
      autoFillMutationNotifier: getIt<AutoFillMutationNotifier>(),
      scriptPackages: getIt<ScriptExecutionPackageService>(),
      signingKeyMigration: getIt<VaultSigningKeyMigrationService>(),
      revisionFloors: getIt<EntryRevisionFloors>(),
    ),
  );
  getIt.registerLazySingleton<ScriptAccessImpactService>(
    () => ScriptAccessImpactService(getIt<Dio>()),
  );
  getIt.registerLazySingleton<CanonicalImportProjectionService>(
    () => CanonicalImportProjectionService(
      vaults: getIt<VaultRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
    ),
  );
  getIt.registerLazySingleton<EntryHistoryService>(
    () => EntryHistoryService(
      entries: getIt<EntryRemoteDatasource>(),
      canonical: getIt<CanonicalEntryDetailService>(),
      memberDirectory: getIt<OrganizationMemberDirectoryService>(),
    ),
  );
  getIt.registerLazySingleton<VaultRepository>(
    () => VaultRepositoryImpl(
      getIt<VaultRemoteDatasource>(),
      autoFillMutationNotifier: getIt<AutoFillMutationNotifier>(),
    ),
  );
  getIt.registerLazySingleton<VaultListCryptoService>(
    () => VaultListCryptoService(
      remote: getIt<VaultRemoteDatasource>(),
      crypto: getIt<VaultCryptoService>(),
      keyContexts: getIt<MemberVaultKeyContextStore>(),
    ),
  );
  getIt.registerLazySingleton<VaultCreationService>(
    () => VaultCreationService(
      remote: getIt<VaultRemoteDatasource>(),
      accountRemote: getIt<AccountRemoteDatasource>(),
      tokenStorage: getIt<SecureTokenStorage>(),
      crypto: getIt<VaultCryptoService>(),
    ),
  );

  // VaultListCubit is a singleton so cached vault data survives tab
  // switches. Use BlocProvider.value (never BlocProvider) to avoid
  // automatic close() on widget disposal.
  getIt.registerLazySingleton<VaultListCubit>(
    () => VaultListCubit(
      repository: getIt<VaultRepository>(),
      listService: getIt<VaultListCryptoService>(),
    ),
  );
  getIt.registerLazySingleton<MemberIndexPreparationService>(
    () => MemberIndexPreparationService(
      vaults: getIt<VaultListCubit>(),
      entries: getIt<MemberEntryListService>(),
    ),
  );
  getIt.registerFactory<VaultDetailCubit>(
    () => VaultDetailCubit(
      repository: getIt<VaultRepository>(),
      listService: getIt<VaultListCryptoService>(),
      settingsService: getIt<VaultSettingsService>(),
    ),
  );
  getIt.registerFactoryParam<VaultMembersCubit, String, void>(
    (vaultId, _) => VaultMembersCubit(
      repository: getIt<VaultMembersRepository>(),
      vaultId: vaultId,
    ),
  );
  getIt.registerFactory<CreateVaultCubit>(
    () => CreateVaultCubit(creationService: getIt<VaultCreationService>()),
  );

  // Entry — data layer
  getIt.registerLazySingleton<TotpService>(() => const TotpService());
  getIt.registerLazySingleton<EntryRemoteDatasource>(
    () => EntryRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<EntrySharingRemoteDatasource>(
    () => EntrySharingRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<EntryShareCryptoService>(
    EntryShareCryptoService.new,
  );
  getIt.registerFactory<EntryShareCopyService>(
    () => EntryShareCopyService(
      remote: EntryShareCopyDatasource(
        getIt<EnvConfig>(),
        getIt<SecureTokenStorage>(),
        getIt<VaultSessionStore>(),
      ),
      vaultCrypto: getIt<VaultCryptoService>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
      autoFill: getIt<AutoFillMutationNotifier>(),
    ),
  );
  getIt.registerLazySingleton<EntryShareRecipientAuthority>(
    () => EntryShareRecipientAuthority(
      getIt<SecureTokenStorage>(),
      getIt<VaultSessionStore>(),
    ),
  );
  getIt.registerLazySingleton<LocalCurrentEntryService>(
    () => LocalCurrentEntryService(
      reader: getIt<MemberSyncService>(),
      authorityProvider: getIt<MemberSyncSessionAuthorityProvider>(),
      vaultKeys: getIt<VaultRotationCryptoService>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
      canonicalAdapter: getIt<CanonicalEntryDetailService>(),
    ),
  );
  getIt.registerLazySingleton<McpEntryReader>(
    () => McpEntryReader(
      index: getIt<MemberSyncService>(),
      entries: getIt<LocalCurrentEntryService>(),
      sessions: getIt<VaultSessionStore>(),
      floors: getIt<EntryRevisionFloors>(),
      indexUpdates: getIt<MemberSyncService>().indexUpdates,
    ),
  );
  getIt.registerLazySingleton<McpRemoteDatasource>(
    () => McpRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<McpDependencyService>(
    () => McpDependencyService(
      remote: getIt<McpRemoteDatasource>(),
      reader: getIt<McpEntryReader>(),
      index: getIt<MemberSyncService>(),
    ),
  );
  getIt.registerLazySingleton<McpGrantService>(
    () => McpGrantService(
      remote: getIt<McpRemoteDatasource>(),
      grants: getIt<GrantsRemoteDatasource>(),
      vaults: getIt<VaultRemoteDatasource>(),
      keys: getIt<VaultRotationCryptoService>(),
      reader: getIt<McpEntryReader>(),
      discovery: getIt<AgentDiscoveryRemoteDatasource>(),
      revoked: getIt<RevokedMcpGrants>(),
    ),
  );
  getIt.registerLazySingleton<McpStateKeyRotation>(
    () => McpStateKeyRotation(
      remote: getIt<McpRemoteDatasource>(),
      reader: getIt<McpEntryReader>(),
      grants: getIt<McpGrantService>(),
      canonical: getIt<CanonicalEntryDetailService>(),
      floors: getIt<EntryRevisionFloors>(),
      revoked: getIt<RevokedMcpGrants>(),
    ),
  );
  getIt.registerLazySingleton<McpOAuthClient>(
    () => McpOAuthClient(
      upstream: McpUpstream(),
      callbacks: getIt<McpOAuthCallbacks>(),
      // The system browser, never a view inside the app (RFC 8252).
      launch: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
      clientName: 'Palladin',
    ),
  );
  getIt.registerLazySingleton<McpRepository>(
    () => McpRepositoryImpl(
      editing: McpServerEditing(
        remote: getIt<McpRemoteDatasource>(),
        reader: getIt<McpEntryReader>(),
        grants: getIt<McpGrantService>(),
        canonical: getIt<CanonicalEntryDetailService>(),
        floors: getIt<EntryRevisionFloors>(),
        revoked: getIt<RevokedMcpGrants>(),
        signIn: McpEditSignIn(
          remote: getIt<McpRemoteDatasource>(),
          oauth: getIt<McpOAuthClient>(),
          revoker: McpSessionRevoker(),
        ),
      ),
      rotation: getIt<McpStateKeyRotation>(),
      revoked: getIt<RevokedMcpGrants>(),
      remote: getIt<McpRemoteDatasource>(),
      reader: getIt<McpEntryReader>(),
      grants: getIt<McpGrantService>(),
      canRepairGrants: () async {
        const needed = Permissions.vaultManage | Permissions.grantManage;
        final permissions = await getIt<AuthRepository>().getPermissions();
        return (permissions & needed) == needed;
      },
    ),
  );
  getIt.registerLazySingleton<McpAddRepository>(
    () => McpAddRepositoryImpl(
      remote: getIt<McpRemoteDatasource>(),
      reader: getIt<McpEntryReader>(),
      vaults: getIt<VaultRemoteDatasource>(),
      entries: getIt<EntryRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      sealer: McpNewServerSealer(
        entryCrypto: getIt<EntryV2CryptoService>(),
        grants: getIt<McpGrantService>(),
      ),
      oauth: getIt<McpOAuthClient>(),
      revoker: McpSessionRevoker(),
    ),
  );
  getIt.registerLazySingleton<McpServerStatesCubit>(
    () => McpServerStatesCubit(repository: getIt<McpRepository>()),
  );
  getIt.registerFactoryParam<McpServerCubit, EntryEntity, void>(
    (entry, _) => McpServerCubit(
      repository: getIt<McpRepository>(),
      vaultId: entry.vaultId,
      entryId: entry.id,
      indexUpdates: getIt<MemberSyncService>().indexUpdates,
      grants: getIt<GrantsRepository>(),
    ),
  );
  getIt.registerLazySingleton<SignInCandidateService>(
    () => SignInCandidateService(
      index: getIt<MemberSyncService>(),
      entries: getIt<LocalCurrentEntryService>(),
    ),
  );
  getIt.registerLazySingleton<EntryRepository>(
    () => EntryRepositoryImpl(
      entryDatasource: getIt<EntryRemoteDatasource>(),
      canonicalImport: getIt<CanonicalImportProjectionService>(),
      autoFillMutationNotifier: getIt<AutoFillMutationNotifier>(),
      localCurrentEntry: getIt<LocalCurrentEntryService>(),
      canonicalDetails: getIt<CanonicalEntryDetailService>(),
      sessions: getIt<VaultSessionStore>(),
      memberIndex: getIt<MemberSyncService>(),
    ),
  );
  getIt.registerLazySingleton<AutoFillCredentialSource>(
    () => AutoFillCredentialSource(
      memberIndex: getIt<MemberSyncService>(),
      localEntries: getIt<LocalCurrentEntryService>(),
    ),
  );
  getIt.registerLazySingleton<PasskeyCredentialSource>(
    () => PasskeyCredentialSource(
      memberIndex: getIt<MemberSyncService>(),
      localEntries: getIt<LocalCurrentEntryService>(),
    ),
  );
  getIt.registerLazySingleton<PasskeyRegistrationService>(
    () => PasskeyRegistrationService(
      memberIndex: getIt<MemberSyncService>(),
      passkeys: getIt<PasskeyCredentialSource>(),
      store: getIt<KeyEntryCreationService>().createPasskey,
    ),
  );
  getIt.registerLazySingleton<AutoFillSourcePreparationService>(
    () => AutoFillSourcePreparationService(
      source: getIt<AutoFillSourceAccessService>(),
      metadata: getIt<MemberSyncService>(),
      authority: getIt<MemberSyncSessionAuthorityProvider>(),
      passkeyIdentities: kIsWeb
          ? null
          : switch (defaultTargetPlatform) {
              TargetPlatform.iOS => PasskeyIdentityPublisher(
                source: getIt<PasskeyCredentialSource>(),
              ),
              TargetPlatform.android => PasskeyAccountHintPublisher(
                source: getIt<PasskeyCredentialSource>(),
              ),
              _ => null,
            },
    ),
  );
  getIt.registerLazySingleton<AutoFillSourceInvalidator>(
    () => AutoFillSourceInvalidator(
      source: getIt<AutoFillSourceAccessService>(),
      legacy: getIt<AutoFillCacheBridge>(),
      supported: nativeAutoFill,
    ),
  );
  getIt.registerLazySingleton<AutoFillCacheInvalidator>(
    () => getIt<AutoFillSourceInvalidator>(),
  );

  // Entry — presentation layer (factory: fresh cubit per page mount so
  // stale loading / reveal state never leaks across vaults).
  getIt.registerFactory<GlobalEntriesCubit>(
    () => GlobalEntriesCubit(
      localEntries: getIt<LocalCurrentEntryService>(),
      index: getIt<MemberSyncService>(),
      loader: getIt<MemberEntryListService>(),
      indexUpdates: getIt<MemberSyncService>().indexUpdates,
    ),
  );
  // `param2` carries the sealed VK from Vault detail to avoid a redundant fetch.
  getIt.registerFactoryParam<EntryListCubit, String, String?>(
    (vaultId, wrappedVK) => EntryListCubit(
      repository: getIt<EntryRepository>(),
      vaultId: vaultId,
      wrappedVK: wrappedVK,
      indexLoader: getIt<MemberEntryListService>(),
    ),
  );
  getIt.registerFactoryParam<EntryArchiveCubit, String, void>(
    (vaultId, _) => EntryArchiveCubit(
      vaultId: vaultId,
      index: getIt<MemberSyncService>(),
      sync: getIt<MemberEntryListService>(),
      restorer: getIt<CanonicalEntryDetailService>(),
      mcp: getIt<McpRepository>(),
    ),
  );
  getIt.registerFactoryParam<RecentlyDeletedCubit, String, void>(
    (vaultId, _) => RecentlyDeletedCubit(
      vaultId: vaultId,
      remote: getIt<EntryRemoteDatasource>(),
      index: getIt<MemberSyncService>(),
      sync: getIt<MemberEntryListService>(),
      lifecycle: getIt<CanonicalEntryDetailService>(),
    ),
  );
  getIt.registerFactory<CreateEntryCubit>(
    () =>
        CreateEntryCubit(keyCreationService: getIt<KeyEntryCreationService>()),
  );
  getIt.registerFactory<AgentDiscoveryCubit>(
    () => AgentDiscoveryCubit(getIt<AgentDiscoveryRemoteDatasource>()),
  );
  getIt.registerFactory<EditEntryCubit>(
    () => EditEntryCubit(
      repository: getIt<EntryRepository>(),
      canonicalService: getIt<CanonicalEntryDetailService>(),
      localCurrentEntry: getIt<LocalCurrentEntryService>(),
    ),
  );
  getIt.registerFactory<EntryAgentsCubit>(
    () => EntryAgentsCubit(getIt<CanonicalEntryDetailService>()),
  );
  getIt.registerFactory<EntryHistoryCubit>(
    () => EntryHistoryCubit(getIt<EntryHistoryService>()),
  );

  // Import wizard — one cubit per wizard mount, scoped to the
  // target vault. `param1` is the vault id.
  getIt.registerFactoryParam<ImportWizardCubit, String, void>(
    (vaultId, _) => ImportWizardCubit(
      repository: getIt<EntryRepository>(),
      vaultId: vaultId,
      websiteIconService: getIt<WebsiteIconService>(),
    ),
  );

  // Export flow — reveals + serializes + shares a vault.
  getIt.registerLazySingleton<ExportSharer>(
    () => const SharePlusExportSharer(),
  );
  getIt.registerLazySingleton<ProtectedExportStaging>(
    () => MethodChannelProtectedExportStaging(),
  );
  getIt.registerLazySingleton<CanonicalExportService>(
    () => CanonicalExportService(
      index: getIt<MemberEntryListService>(),
      canonical: getIt<CanonicalEntryDetailService>(),
      entries: getIt<EntryRemoteDatasource>(),
      writerFactory: (format) => ProtectedExportWriter(
        staging: getIt<ProtectedExportStaging>(),
        format: format,
      ),
    ),
  );
  getIt.registerFactory<ExportCubit>(
    () => ExportCubit(
      service: getIt<CanonicalExportService>(),
      sharer: getIt<ExportSharer>(),
      staging: getIt<ProtectedExportStaging>(),
    ),
  );

  // Settings — data layer (org + API keys)
  getIt.registerLazySingleton<SettingsRemoteDataSource>(
    () => SettingsRemoteDataSource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<SettingsRepository>(
    () => SettingsRepositoryImpl(getIt<SettingsRemoteDataSource>()),
  );

  // Settings — presentation layer (factory: fresh cubit per page mount
  // so stale loading / error state never leaks across visits).
  getIt.registerFactory<SettingsCubit>(
    () => SettingsCubit(repository: getIt<SettingsRepository>()),
  );
  getIt.registerFactory<TeamCubit>(
    () => TeamCubit(repository: getIt<SettingsRepository>()),
  );
  getIt.registerFactory<PermissionsCubit>(
    () => PermissionsCubit(repository: getIt<SettingsRepository>()),
  );

  // API keys — presentation layer (factory: fresh cubit per page mount;
  // the list and detail screens each mount their own instance and load
  // independently, so stale state never leaks across visits). Reuses
  // [SettingsRepository] for the shared API-key endpoints.
  getIt.registerFactory<ApiKeysCubit>(
    () => ApiKeysCubit(repository: getIt<SettingsRepository>()),
  );

  // Agents — data layer
  getIt.registerLazySingleton<AgentsRemoteDataSource>(
    () => AgentsRemoteDataSource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<AgentPairingRepository>(
    () => AgentPairingRepository(getIt<Dio>()),
  );
  getIt.registerLazySingleton<AgentsRepository>(
    () => AgentsRepositoryImpl(getIt<AgentsRemoteDataSource>()),
  );

  // Agents — singleton so the list page and the detail page share one
  // cubit instance. State changes in the detail (icon save, approve,
  // deactivate) are immediately visible in the list without a reload.
  // Lives for the whole app lifecycle (never close()-d) — call
  // AgentsCubit.reset() on logout / org-switch to clear the prior session.
  getIt.registerLazySingleton<AgentsCubit>(
    () => AgentsCubit(repository: getIt<AgentsRepository>()),
  );

  // Notifications (push) — data layer
  getIt.registerLazySingleton<PushTokenRemoteDatasource>(
    () => PushTokenRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<NotificationCenterRemoteDatasource>(
    () => NotificationCenterRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<NotificationCenterRepository>(
    () => NotificationCenterRepositoryImpl(
      getIt<NotificationCenterRemoteDatasource>(),
    ),
  );
  getIt.registerLazySingleton<NotificationPresentationResolver>(
    () => NotificationPresentationResolver(
      index: getIt<MemberSyncService>(),
      grants: getIt<GrantsRepository>(),
      agents: getIt<AgentsRepository>(),
      memberDirectory: getIt<OrganizationMemberDirectoryService>(),
    ),
  );
  getIt.registerLazySingleton<NotificationSharingEntryResolver>(
    () => NotificationSharingEntryResolver(
      entries: getIt<MemberEntryListService>(),
      readAuthority: getIt<MemberSyncSessionAuthorityProvider>().current,
    ),
  );
  // Singleton: the shell reads summary state for the Inbox badge while the
  // Inbox page owns the same cached list.
  getIt.registerLazySingleton<NotificationCenterCubit>(
    () => NotificationCenterCubit(
      repository: getIt<NotificationCenterRepository>(),
      resolver: getIt<NotificationPresentationResolver>(),
    ),
  );
  // Factory: the preferences screen owns transient per-row saving state, so a
  // fresh instance per page mount keeps it from leaking across visits.
  getIt.registerFactory<NotificationPreferencesCubit>(
    () => NotificationPreferencesCubit(
      repository: getIt<NotificationCenterRepository>(),
    ),
  );

  // Agent submissions: one repository with no plaintext cache, a singleton
  // list behind the Inbox cards and a review cubit per screen.
  getIt.registerLazySingleton<SubmissionReviewRepository>(
    () => SubmissionReviewRepositoryImpl(
      remote: SubmissionRemoteDatasource(getIt<Dio>()),
      sessionAuthority: getIt<MemberSyncSessionAuthorityProvider>(),
      keys: getIt<VaultSessionStore>(),
      agents: getIt<AgentsRemoteDataSource>(),
      grants: getIt<GrantsRemoteDatasource>(),
      vaults: getIt<VaultRemoteDatasource>(),
      entries: getIt<EntryRemoteDatasource>(),
      vaultCrypto: getIt<VaultCryptoService>(),
      entryCrypto: getIt<EntryV2CryptoService>(),
      canonical: getIt<CanonicalEntryDetailService>(),
      index: getIt<MemberSyncService>(),
      autoFill: getIt<AutoFillMutationNotifier>(),
      mcpSealer: McpNewServerSealer(
        entryCrypto: getIt<EntryV2CryptoService>(),
        grants: getIt<McpGrantService>(),
      ),
    ),
  );
  getIt.registerLazySingleton<SubmissionsCubit>(
    () => SubmissionsCubit(
      repository: getIt<SubmissionReviewRepository>(),
      icons: getIt<WebsiteIconService>(),
    ),
  );
  getIt.registerFactoryParam<SubmissionReviewCubit, String, void>((
    submissionId,
    _,
  ) {
    final auth = getIt<AuthBloc>();
    // The review belongs to the unlocked key and permission it opened with;
    // any lock, key replacement or permission loss ends it.
    core.SecretKeyHandle? currentKey() {
      final state = auth.state;
      return state is AuthAuthenticated &&
              !state.isVaultLocked &&
              (state.permissions & Permissions.grantManage) != 0
          ? state.privateKey
          : null;
    }

    final initial = currentKey();
    core.SecretKeyHandle? sameKey() {
      final key = currentKey();
      return identical(key, initial) ? key : null;
    }

    return SubmissionReviewCubit(
      submissionId: submissionId,
      repository: getIt<SubmissionReviewRepository>(),
      index: getIt<MemberSyncService>(),
      memberKey: sameKey,
      sessionEnded: auth.stream.where((_) => sameKey() == null),
    );
  });

  // Push service is a singleton: it owns long-lived FCM stream
  // subscriptions and the device's token lifecycle for the whole app
  // session. Driven by the auth listener — registerForCurrentUser() on
  // login, unregister() on logout.
  getIt.registerLazySingleton<PushNotificationService>(
    () => PushNotificationService(
      datasource: getIt<PushTokenRemoteDatasource>(),
      secureStorage: getIt<FlutterSecureStorage>(),
    ),
  );

  // Stateless permission helper used by DashboardCubit for the onboarding
  // checklist step. Singleton — no state, no streams.
  getIt.registerLazySingleton<NotificationPermissionService>(
    () => NotificationPermissionService(),
  );

  // AnalyticsService is a process-wide singleton (initialized in bootstrap)
  // — register it in the locator so callers depend on the interface rather
  // than the static `instance`, which makes them unit-testable.
  getIt.registerLazySingleton<AnalyticsService>(
    () => AnalyticsService.instance,
  );

  // PushNavigationCubit is a singleton so the app-level deep-link
  // listener stays bound for the whole session; the push service feeds
  // tapped messages into it and the listener performs router.go(...).
  getIt.registerLazySingleton<PushNavigationCubit>(
    () => PushNavigationCubit(
      analytics: getIt<AnalyticsService>(),
      repository: getIt<NotificationCenterRepository>(),
    ),
  );

  // In-app real-time channel (SignalR). Singleton: holds the live hub
  // connection for the session, driven by the auth listener in app.dart
  // (connect on login, disconnect on logout).
  getIt.registerLazySingleton<NotificationSignalRService>(
    () => NotificationSignalRService(
      config: getIt<EnvConfig>(),
      tokenStorage: getIt<SecureTokenStorage>(),
    ),
  );

  // Grants — data layer
  getIt.registerLazySingleton<GrantsRemoteDatasource>(
    () => GrantsRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<GrantReasonResolver>(
    () => LocalGrantReasonResolver(
      vaults: getIt<VaultRemoteDatasource>(),
      keys: getIt<VaultRotationCryptoService>(),
    ),
  );
  getIt.registerLazySingleton<GrantEntryLabelResolver>(
    () => GrantEntryLabelResolver(entries: getIt<MemberEntryListService>()),
  );
  getIt.registerLazySingleton<GrantsRepository>(
    () => GrantsRepositoryImpl(
      getIt<GrantsRemoteDatasource>(),
      reasonResolver: getIt<GrantReasonResolver>(),
      entryLabelResolver: getIt<GrantEntryLabelResolver>(),
      vaultSessionStore: getIt<VaultSessionStore>(),
      mcpGrants: getIt<McpGrantService>(),
    ),
  );

  // OrgGrantsCubit: factory per Approvals "history" segment mount so filter /
  // search state never leaks across visits.
  getIt.registerFactory<OrgGrantsCubit>(
    () => OrgGrantsCubit(
      repository: getIt<GrantsRepository>(),
      mcp: getIt<McpRepository>(),
    ),
  );

  // Audit — data layer.
  getIt.registerLazySingleton<AuditRemoteDatasource>(
    () => AuditRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<AuditRepository>(
    () => AuditRepositoryImpl(getIt<AuditRemoteDatasource>()),
  );
  getIt.registerLazySingleton<AuditPresentationResolver>(
    () => LocalAuditPresentationResolver(
      agentsRepository: getIt<AgentsRepository>(),
      agentsCubit: getIt<AgentsCubit>(),
      vaultListCubit: getIt<VaultListCubit>(),
      vaultMembersRepository: getIt<VaultMembersRepository>(),
      memberIndex: getIt<MemberSyncService>(),
      grantsRepository: getIt<GrantsRepository>(),
      // Resolved lazily: most logs have no MCP rows.
      mcpToolNames: (vaultId, entryId) =>
          getIt<McpRepository>().toolNames(vaultId, entryId),
    ),
  );

  // EntryLogsCubit: factory per entry-detail Logs tab mount, scoped to a
  // vault + entry (param1 = vaultId, param2 = entryId). Presentation names
  // resolve only from unlocked local projections/repositories.
  getIt.registerFactoryParam<EntryLogsCubit, String, String>(
    (vaultId, entryId) => EntryLogsCubit(
      auditRepository: getIt<AuditRepository>(),
      agentsRepository: getIt<AgentsRepository>(),
      vaultListCubit: getIt<VaultListCubit>(),
      vaultMembersRepository: getIt<VaultMembersRepository>(),
      memberSync: getIt<MemberSyncService>(),
      vaultId: vaultId,
      entryId: entryId,
      presentationResolver: getIt<AuditPresentationResolver>(),
    ),
  );

  // AuditLogCubit: factory per Logs surface mount. `param1` is the vault id
  // for the vault-detail Logs tab; pass `null` for the org-wide
  // Logs screen. Scope is inferred from whether a vault id is given.
  getIt.registerFactoryParam<AuditLogCubit, String?, dynamic>(
    (vaultId, _) => AuditLogCubit(
      auditRepository: getIt<AuditRepository>(),
      presentationResolver: getIt<AuditPresentationResolver>(),
      scope: vaultId == null ? AuditLogScope.org : AuditLogScope.vault,
      vaultId: vaultId,
    ),
  );

  // Approval flow — data layer.
  getIt.registerLazySingleton<ApprovalRemoteDatasource>(
    () => ApprovalRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<ScriptExecutionPackageService>(
    ScriptExecutionPackageService.new,
  );
  getIt.registerLazySingleton<GrantApprovalReviewService>(
    () => GrantApprovalReviewService(
      vaults: getIt<VaultRemoteDatasource>(),
      entries: getIt<CanonicalEntryDetailService>(),
      keys: getIt<VaultRotationCryptoService>(),
      envelopes: getIt<VaultProtocolEnvelopeService>(),
      signatures: getIt<VaultProtocolSignatureService>(),
      discovery: getIt<AgentDiscoveryRemoteDatasource>(),
      approval: getIt<ApprovalRemoteDatasource>(),
      memberIndex: getIt<MemberSyncService>(),
    ),
  );
  getIt.registerLazySingleton<ApprovalRepository>(
    () => ApprovalRepositoryImpl(
      approvalDatasource: getIt<ApprovalRemoteDatasource>(),
      entryDatasource: getIt<EntryRemoteDatasource>(),
      vaultDatasource: getIt<VaultRemoteDatasource>(),
      cryptoService: getIt<EntryV2CryptoService>(),
      vaultKeys: getIt<VaultRotationCryptoService>(),
      canonicalEntries: getIt<CanonicalEntryDetailService>(),
      discovery: getIt<AgentDiscoveryRemoteDatasource>(),
      signingKeyMigration: getIt<VaultSigningKeyMigrationService>(),
      memberIndex: getIt<MemberSyncService>(),
      scriptPackages: getIt<ScriptExecutionPackageService>(),
    ),
  );

  // Approval flow — presentation layer.
  // PendingGrantsCubit: singleton so the shell can drive the Approvals nav
  // badge (pending count) and the inbox page shares the same live list. The
  // page provides it via BlocProvider.value (never closes the singleton).
  getIt.registerLazySingleton<PendingGrantsCubit>(
    () => PendingGrantsCubit(repository: getIt<ApprovalRepository>()),
  );
  // GrantApprovalCubit: factory parameterized by the PendingGrant being
  // acted on. param1 = the grant; the owner's private key is passed at
  // call time (never held by DI / the cubit), so the in-memory key
  // material stays scoped to the approve action.
  getIt.registerFactoryParam<GrantApprovalCubit, PendingGrant, void>(
    (grant, _) => GrantApprovalCubit(
      repository: getIt<ApprovalRepository>(),
      reviewService: getIt<GrantApprovalReviewService>(),
      grant: grant,
    ),
  );
  // RegrantCubit: factory per "Grant again" sheet; param1 = the re-grant args
  // derived from the terminal grant.
  getIt.registerFactoryParam<RegrantCubit, RegrantArgs, void>(
    (args, _) => switch (args) {
      FullRegrantArgs(:final vaultId, :final agentId) => FullRegrantCubit(
        repository: getIt<ApprovalRepository>(),
        agentsRepository: getIt<AgentsRepository>(),
        vaultId: vaultId,
        agentId: agentId,
      ),
      GranularRegrantArgs(
        :final vaultId,
        :final agentId,
        :final entryId,
        :final selectedFieldIds,
      ) =>
        GranularRegrantCubit(
          repository: getIt<ApprovalRepository>(),
          agentsRepository: getIt<AgentsRepository>(),
          vaultId: vaultId,
          agentId: agentId,
          entryId: entryId,
          selectedFieldIds: selectedFieldIds,
        ),
      ScriptExecutionRegrantArgs(
        :final vaultId,
        :final agentId,
        :final scriptEntryId,
      ) =>
        ScriptExecutionRegrantCubit(
          repository: getIt<ApprovalRepository>(),
          agentsRepository: getIt<AgentsRepository>(),
          vaultId: vaultId,
          agentId: agentId,
          scriptEntryId: scriptEntryId,
        ),
    },
  );

  // GrantAccessCubit: factory per "Add agent / Add grant" sheet. The subject
  // is chosen in-sheet, so no construction args.
  getIt.registerFactory<GrantAccessCubit>(
    () => GrantAccessCubit(repository: getIt<ApprovalRepository>()),
  );

  // Dashboard — data layer.
  getIt.registerLazySingleton<DashboardRemoteDatasource>(
    () => DashboardRemoteDatasource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<DashboardRepository>(
    () => DashboardRepositoryImpl(getIt<DashboardRemoteDatasource>()),
  );
  getIt.registerLazySingleton<LocalSearchRepository>(
    () => LocalSearchRepositoryImpl(
      vaults: getIt<VaultListCubit>(),
      memberIndex: getIt<MemberSyncService>(),
      entryLoader: getIt<MemberEntryListService>(),
      preparation: getIt<MemberIndexPreparationService>(),
    ),
  );
  getIt.registerLazySingleton<SearchSessionController>(
    SearchSessionController.new,
  );

  // Dashboard — presentation. Singleton so the home tab keeps its
  // resolved state across shell tab switches; the page calls load() on
  // each mount to refresh.
  getIt.registerLazySingleton<DashboardCubit>(
    () => DashboardCubit(
      repository: getIt<DashboardRepository>(),
      auditRepository: getIt<AuditRepository>(),
      auditPresentationResolver: getIt<AuditPresentationResolver>(),
      recentActivityEntryNameUpdates: getIt<MemberSyncService>().indexUpdates,
      pendingGrantsCubit: getIt<PendingGrantsCubit>(),
      analytics: getIt<AnalyticsService>(),
      notificationPermissionService: getIt<NotificationPermissionService>(),
      localSearchRepository: getIt<LocalSearchRepository>(),
    ),
  );

  // SearchCubit: factory so each dashboard mount gets a fresh instance
  // (no stale results leak across visits). Reuses the shared
  // DashboardRepository for the /api/search endpoint.
  getIt.registerFactory<SearchCubit>(
    () => SearchCubit(
      repository: getIt<DashboardRepository>(),
      localRepository: getIt<LocalSearchRepository>(),
      analytics: getIt<AnalyticsService>(),
      sessionController: getIt<SearchSessionController>(),
    ),
  );
}
