import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_action_footer.dart';
import '../../../core/widgets/app_bar_title.dart';
import '../../../core/widgets/app_dropdown_field.dart';
import '../../../core/widgets/app_screen.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../vault/domain/entities/vault_entity.dart';
import '../../vault/presentation/widgets/entry_field_row.dart';
import '../../vault/presentation/widgets/entry_form_widgets.dart';

/// Android: confirms storing a passkey a site or app is registering, on the
/// same structure as `AutoFillSavePage`. The host owns the request lifecycle.
class PasskeySavePage extends StatefulWidget {
  const PasskeySavePage({
    super.key,
    required this.rpId,
    required this.username,
    required this.vaults,
    required this.onSave,
    this.initialVault,
  });

  final String rpId;
  final String username;
  final List<VaultEntity> vaults;
  final VaultEntity? initialVault;
  final Future<void> Function(VaultEntity vault) onSave;

  @override
  State<PasskeySavePage> createState() => _PasskeySavePageState();
}

class _PasskeySavePageState extends State<PasskeySavePage> {
  late String? _vaultId = widget.initialVault?.id;
  bool _busy = false;

  Future<void> _save() async {
    final vault = widget.vaults
        .where((vault) => vault.id == _vaultId)
        .firstOrNull;
    if (_busy || vault == null) return;
    setState(() => _busy = true);
    try {
      await widget.onSave(vault);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String label, String value, IconData icon) => EntryFieldRow(
    icon: icon,
    value: value,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: null,
  ).labeled(label);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return AppScreen.appBar(
      safeAreaBottom: false,
      appBar: AppBar(
        titleSpacing: 0,
        centerTitle: false,
        title: AppBarTitle(title: l10n.passkeySaveTitle),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenH,
                AppSpacing.fieldGap,
                AppSpacing.screenH,
                AppSpacing.section,
              ),
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.cardFill(brightness),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.cardBorder(brightness)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _field(
                        l10n.passkeyServiceLabel,
                        widget.rpId,
                        Icons.language,
                      ),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: AppColors.cardBorder(brightness),
                      ),
                      _field(
                        l10n.passkeyAccountLabel,
                        widget.username,
                        Icons.person,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.section),
                AppDropdownField<String>(
                  label: l10n.approvalSummaryVault,
                  value: _vaultId,
                  hint: Text(l10n.globalEntriesChooseVault),
                  enabled: !_busy,
                  items: [
                    for (final vault in widget.vaults)
                      DropdownMenuItem(
                        value: vault.id,
                        child: Text(
                          vault.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() => _vaultId = id),
                ),
              ],
            ),
          ),
          AppActionFooter(
            child: EntrySaveButton(
              isLoading: _busy,
              onPressed: _vaultId == null ? null : _save,
            ),
          ),
        ],
      ),
    );
  }
}
