import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_dropdown_field.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../domain/agent_pairing_metadata.dart';
import '../bloc/agent_pairing_cubit.dart';
import '../../domain/agent_guardians.dart';
import '../guardians/guardian_sections.dart';
import 'agent_approval_summary.dart';
import 'agent_format.dart';
import 'agent_icon_picker.dart';
import 'agent_key_protection_row.dart';
import 'agent_metadata_card.dart';
import 'agent_type_autocomplete.dart';

/// Browser-pairing approval opened from an `/agent-pairing/<id>` link.
/// Resolves to the activated Agent id, or `null` when closed or rejected.
class AgentPairingSheet extends StatelessWidget {
  const AgentPairingSheet({super.key});

  static Future<String?> show(
    BuildContext context, {
    required AgentPairingCubit Function() createCubit,
  }) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (_) => BlocProvider(
      create: (_) => createCubit()..load(),
      child: const AgentPairingSheet(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return BlocConsumer<AgentPairingCubit, AgentPairingState>(
      listenWhen: (_, current) =>
          current is AgentPairingFinished &&
          current.outcome == AgentPairingOutcome.approved,
      listener: (context, state) =>
          Navigator.of(context).pop((state as AgentPairingFinished).agentId),
      buildWhen: (previous, current) =>
          previous.runtimeType != current.runtimeType ||
          current is! AgentPairingReady,
      builder: (context, state) => switch (state) {
        AgentPairingReady() => const _PairingForm(),
        AgentPairingLoading() => AppSheetFrame(
          title: l10n.agentPairingTitle,
          showClose: true,
          onClose: () => Navigator.of(context).pop(),
          body: const _LoadingBody(),
        ),
        AgentPairingLoadFailed(:final unavailable) => _MessageFrame(
          message: unavailable
              ? l10n.agentPairingUnavailable
              : l10n.agentPairingLoadError,
          onRetry: unavailable
              ? null
              : () => context.read<AgentPairingCubit>().load(),
        ),
        AgentPairingFinished(:final outcome) => _MessageFrame(
          message: switch (outcome) {
            AgentPairingOutcome.approved => l10n.agentPairingApproved,
            AgentPairingOutcome.rejected => l10n.agentPairingRejected,
            AgentPairingOutcome.expired => l10n.agentPairingExpired,
          },
        ),
      },
    );
  }
}

class _LoadingBody extends StatelessWidget {
  const _LoadingBody();

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < 4; i++) ...[
        if (i > 0) const SizedBox(height: AppSpacing.cardGap),
        SkeletonBox(height: 44, delay: Duration(milliseconds: i * 80)),
      ],
    ],
  );
}

class _MessageFrame extends StatelessWidget {
  const _MessageFrame({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return AppSheetFrame(
      title: l10n.agentPairingTitle,
      showClose: true,
      onClose: () => Navigator.of(context).pop(),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: TextStyle(
              color: AppColors.onSurface(brightness),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.brandRed,
                ),
                child: Text(l10n.agentsRetry),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

const String _createKeyChoice = '__create__';

class _PairingForm extends StatefulWidget {
  const _PairingForm();

  @override
  State<_PairingForm> createState() => _PairingFormState();
}

class _PairingFormState extends State<_PairingForm> {
  late final AgentPairingReady _initial;
  late final TextEditingController _name;
  final _newKeyName = TextEditingController();

  /// Wire value of the chosen type; starts as the runtime-declared type.
  String? _typeValue;
  String? _keyChoice;
  String? _iconKey;
  bool _nameTouched = false;
  bool _nameEdited = false;
  bool _newKeyTouched = false;

  @override
  void initState() {
    super.initState();
    _initial = context.read<AgentPairingCubit>().state as AgentPairingReady;
    _name = TextEditingController(text: _initial.initialDisplayName);
    _typeValue = _initial.claim.type;
    final claim = _initial.claim;
    _keyChoice = claim.apiKeys.isNotEmpty
        ? claim.apiKeys.first.apiKeyId
        : claim.canCreateApiKey
        ? _createKeyChoice
        : null;
  }

  @override
  void dispose() {
    _name.dispose();
    _newKeyName.dispose();
    super.dispose();
  }

  void _approve(AgentPairingCubit cubit) {
    final choice = _keyChoice;
    if (choice == null) return;
    cubit.approve(
      displayName: _name.text,
      key: choice == _createKeyChoice
          ? NewPairingKey(_newKeyName.text)
          : ExistingPairingKey(choice),
      type: _typeValue,
      iconKey: _iconKey,
      hiddenVaultIds:
          AgentGuardians.maybeInstance?.takeHiddenOnApproval() ?? const {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cubit = context.watch<AgentPairingCubit>();
    final state = cubit.state;
    final ready = state is AgentPairingReady ? state : _initial;
    final claim = ready.claim;
    final busy = ready.action != null;
    final creatingKey = _keyChoice == _createKeyChoice;
    final nameValid = AgentPairingMetadata.normalize(_name.text) != null;
    final newKeyValid = !creatingKey || _newKeyName.text.trim().isNotEmpty;
    final canApprove = !busy && nameValid && newKeyValid && _keyChoice != null;
    final nameError = ready.nameConflict
        ? l10n.agentPairingNameConflict
        : ready.fallbackNameUnavailable && !_nameEdited
        ? l10n.agentPairingFallbackNameUnavailable
        : _nameTouched && !nameValid
        ? l10n.agentPairingInvalidName
        : null;
    final newKeyError = _newKeyTouched && !newKeyValid
        ? l10n.agentPairingNewApiKeyNameRequired
        : null;
    final locale = Localizations.localeOf(context).toString();

    return AppSheetFrame(
      title: l10n.agentPairingTitle,
      showClose: true,
      onClose: busy ? null : () => Navigator.of(context).pop(),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentApprovalSummary(
            agentId: claim.pairingId,
            name: _name.text,
            type: _typeValue,
            iconKey: _iconKey,
            rows: [
              AgentMetadataRow(
                label: l10n.agentPairingHostname,
                value: _orDash(claim.hostname),
              ),
              AgentMetadataRow(
                label: l10n.agentPairingIp,
                value: _orDash(claim.ip),
              ),
              AgentMetadataRow(
                label: l10n.agentPairingPublicKey,
                value: claim.publicKeyHint,
              ),
              AgentMetadataRow(
                label: l10n.agentPairingExpires,
                value: formatAgentDateTime(claim.expiresAt, locale),
              ),
              if (claim.keyProtection case final protection?)
                AgentKeyProtectionRow(value: protection),
            ],
          ),
          if (AgentGuardians.maybeInstance case final guardians?) ...[
            const SizedBox(height: AppSpacing.section),
            ApprovalOwnershipCard(guardians: guardians),
          ],
          const SizedBox(height: AppSpacing.section),
          _feedbackField(
            controller: _name,
            label: l10n.agentPairingDisplayName,
            error: nameError,
            enabled: !busy,
            onChanged: () {
              cubit.clearNameConflict();
              setState(() {
                _nameTouched = true;
                _nameEdited = true;
              });
            },
          ),
          const SizedBox(height: AppSpacing.fieldGap),
          AgentTypeAutocomplete(
            initialType: _initial.claim.type,
            onChanged: (value) => setState(() => _typeValue = value),
          ),
          const SizedBox(height: AppSpacing.fieldGap),
          if (claim.apiKeys.isEmpty && !claim.canCreateApiKey)
            Text(
              l10n.agentPairingNoAvailableApiKey,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
              ),
            )
          else
            AppDropdownField<String>(
              label: l10n.agentPairingApiKey,
              value: _keyChoice,
              hint: Text(l10n.agentPairingSelectApiKey),
              enabled: !busy,
              items: [
                for (final key in claim.apiKeys)
                  DropdownMenuItem(
                    value: key.apiKeyId,
                    child: Text(
                      '${key.name} · ${key.keyHint}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (claim.canCreateApiKey)
                  DropdownMenuItem(
                    value: _createKeyChoice,
                    child: Text(l10n.agentPairingCreateApiKey),
                  ),
              ],
              onChanged: (value) => setState(() {
                _keyChoice = value;
                _newKeyTouched = false;
              }),
            ),
          if (creatingKey) ...[
            const SizedBox(height: AppSpacing.fieldGap),
            _feedbackField(
              controller: _newKeyName,
              label: l10n.agentPairingNewApiKeyName,
              error: newKeyError,
              enabled: !busy,
              onChanged: () => setState(() => _newKeyTouched = true),
            ),
          ],
          const SizedBox(height: AppSpacing.section),
          AgentIconPicker(
            selected: _iconKey,
            // Approve persists only the icon, so each preset keeps its own
            // colour (web parity) and no colour choice is offered.
            selectedColor: switch (_iconKey) {
              final key? => agentIconColor(key),
              null => defaultAgentColor,
            },
            allowCustomImage: false,
            allowColorChoice: false,
            initials: (agentId: claim.pairingId, name: _name.text.trim()),
            onChanged: busy
                ? (_, _) {}
                : (iconKey, _) => setState(() => _iconKey = iconKey),
          ),
          if (ready.actionError != null) ...[
            const SizedBox(height: AppSpacing.fieldGap),
            Text(
              l10n.agentPairingActionError,
              style: const TextStyle(fontSize: 12, color: AppColors.brandRed),
            ),
          ],
          if (claim.keyProtection case final protection?) ...[
            const SizedBox(height: AppSpacing.section),
            AgentKeyProtectionInfo(value: protection),
          ],
        ],
      ),
      footer: SheetActionButtons(
        onCancel: busy ? null : cubit.reject,
        onConfirm: canApprove ? () => _approve(cubit) : null,
        cancelLabel: l10n.agentPairingReject,
        confirmLabel: l10n.agentConnect,
        confirmColor: AppColors.positiveAccent,
        confirmIcon: null,
        busy: ready.action == AgentPairingAction.approving,
        equalActions: true,
      ),
    );
  }

  Widget _feedbackField({
    required TextEditingController controller,
    required String label,
    required String? error,
    required bool enabled,
    required VoidCallback onChanged,
  }) => OnboardingTextField(
    controller: controller,
    label: label,
    enabled: enabled,
    textCapitalization: TextCapitalization.words,
    onChanged: (_) => onChanged(),
    borderColor: error != null ? AppColors.brandRed : null,
    focusBorderColor: error != null ? AppColors.brandRed : null,
    feedbackChild: Text(
      error ?? '',
      style: const TextStyle(fontSize: 12, color: AppColors.brandRed),
    ),
    feedbackVisible: error != null,
    feedbackReserveSpace: false,
  );

  static String _orDash(String? value) =>
      value == null || value.trim().isEmpty ? '—' : value;
}
