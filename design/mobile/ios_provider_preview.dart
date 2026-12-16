import 'package:flutter/cupertino.dart';
import 'package:mobile_palladin/core/theme/app_symbols.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

/// STAND-IN for native UIKit screens, preview only. It repeats the structure of
/// `ios/CredentialProvider/CredentialProviderViewController.swift`: a centered
/// status label, a stack of system buttons and Cancel, 24pt margins, 20pt
/// container and 12pt stack spacing. The product screens stay in Swift.
class IosPasskeySavePreview extends StatefulWidget {
  const IosPasskeySavePreview({
    super.key,
    required this.rpId,
    required this.username,
    required this.vaults,
    required this.initialVault,
  });

  final String rpId;
  final String username;
  final List<VaultEntity> vaults;
  final VaultEntity initialVault;

  @override
  State<IosPasskeySavePreview> createState() => _IosPasskeySavePreviewState();
}

class _IosPasskeySavePreviewState extends State<IosPasskeySavePreview> {
  late VaultEntity _vault = widget.initialVault;

  Future<void> _chooseVault() async {
    final l10n = AppLocalizations.of(context)!;
    final picked = await showCupertinoModalPopup<VaultEntity>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        actions: [
          for (final vault in widget.vaults)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(context).pop(vault),
              child: Text(vault.name),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.vaultCancel),
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _vault = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _ProviderScreen(
      status: l10n.passkeySaveTitle,
      children: [
        _LabeledValue(label: l10n.passkeyServiceLabel, value: widget.rpId),
        _LabeledValue(label: l10n.passkeyAccountLabel, value: widget.username),
        _LabeledValue(
          label: l10n.approvalSummaryVault,
          value: _vault.name,
          onPressed: _chooseVault,
        ),
        _SystemButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(l10n.entrySaveAction),
        ),
      ],
    );
  }
}

class IosPasskeyPickerPreview extends StatelessWidget {
  const IosPasskeyPickerPreview({super.key, required this.passkeys});

  final List<EntryEntity> passkeys;

  @override
  Widget build(BuildContext context) => _ProviderScreen(
    status: AppLocalizations.of(context)!.passkeySignInTitle,
    children: [
      for (final passkey in passkeys)
        _SystemButton(
          onPressed: () => Navigator.of(context).maybePop(),
          leading: AppSymbols.passkey,
          child: Text('${passkey.label}\n${passkey.username}'),
        ),
    ],
  );
}

class _ProviderScreen extends StatelessWidget {
  const _ProviderScreen({required this.status, required this.children});

  final String status;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CupertinoTheme(
    // The extension has no tint of its own, so UIKit draws system blue.
    data: CupertinoThemeData(
      brightness: CupertinoTheme.brightnessOf(context),
      primaryColor: CupertinoColors.systemBlue,
    ),
    child: Builder(builder: _body),
  );

  Widget _body(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: CupertinoColors.systemBackground,
    child: DefaultTextStyle(
      style: CupertinoTheme.of(context).textTheme.textStyle,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                status,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: children.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, index) => children[index],
                ),
              ),
              const SizedBox(height: 20),
              _SystemButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(AppLocalizations.of(context)!.vaultCancel),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _LabeledValue extends StatelessWidget {
  const _LabeledValue({
    required this.label,
    required this.value,
    this.onPressed,
  });

  final String label;
  final String value;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Row(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 17,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: onPressed == null
              ? Text(
                  value,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 17,
                    color: CupertinoColors.label.resolveFrom(context),
                  ),
                )
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerRight,
                  onPressed: onPressed,
                  child: Text(value, style: const TextStyle(fontSize: 17)),
                ),
        ),
      ],
    ),
  );
}

class _SystemButton extends StatelessWidget {
  const _SystemButton({
    required this.child,
    required this.onPressed,
    this.leading,
  });

  final Widget child;
  final VoidCallback onPressed;
  final IconData? leading;

  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: EdgeInsets.zero,
    minimumSize: const Size(48, 48),
    onPressed: onPressed,
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontSize: 17),
      child: leading == null
          ? child
          : Row(
              children: [
                Icon(leading, size: 22),
                const SizedBox(width: 8),
                Expanded(child: child),
              ],
            ),
    ),
  );
}
