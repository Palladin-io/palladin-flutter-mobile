import '../../../l10n/generated/app_localizations.dart';

/// "Passkey · account": the type has to be spelled out because a passkey with
/// a service logo looks like the login Entry of the same service.
String passkeySubtitle(AppLocalizations l10n, String? account) =>
    account == null || account.isEmpty
    ? l10n.entryTypePasskey
    : '${l10n.entryTypePasskey} · $account';
