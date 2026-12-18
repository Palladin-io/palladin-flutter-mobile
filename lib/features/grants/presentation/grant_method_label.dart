import '../../../l10n/generated/app_localizations.dart';
import '../domain/entities/grant_method.dart';

/// Localized delivery-channel label, shared by the picker, grant cards and
/// notifications so the user never sees protocol ids (`get` / `exec` / `inject`).
String grantMethodLabel(AppLocalizations l10n, GrantMethod m) => switch (m) {
  GrantMethod.inject => l10n.approvalMethodInjectLabel,
  GrantMethod.exec => l10n.approvalMethodExecLabel,
  GrantMethod.hermes => l10n.approvalMethodHermesLabel,
  GrantMethod.playwright => l10n.approvalMethodPlaywrightLabel,
  GrantMethod.get => l10n.approvalMethodGetLabel,
};

String grantMethodDescription(AppLocalizations l10n, GrantMethod m) =>
    switch (m) {
      GrantMethod.inject => l10n.approvalMethodInjectDesc,
      GrantMethod.exec => l10n.approvalMethodExecDesc,
      GrantMethod.hermes => l10n.approvalMethodHermesDesc,
      GrantMethod.playwright => l10n.approvalMethodPlaywrightDesc,
      GrantMethod.get => l10n.approvalMethodGetDesc,
    };

/// Display-ordered summary. With [collapseAll], every channel reads "All";
/// an approval restricted to the request always lists the names instead.
String grantMethodsSummary(
  AppLocalizations l10n,
  Iterable<GrantMethod> methods, {
  bool collapseAll = true,
}) {
  final selected = kGrantMethodsDisplayOrder.where(methods.contains).toList();
  if (collapseAll && selected.length == kGrantMethodsDisplayOrder.length) {
    return l10n.approvalMethodAllLabel;
  }
  return selected.map((m) => grantMethodLabel(l10n, m)).join(', ');
}
