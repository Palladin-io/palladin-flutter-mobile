import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../../domain/entities/agent_key_protection.dart';
import '../guardians/guardian_sections.dart';
import 'agent_approval_summary.dart';
import 'agent_format.dart';
import 'agent_icon_picker.dart';
import 'agent_metadata_card.dart';
import 'agent_type_autocomplete.dart';
import 'agent_key_protection_row.dart';

/// Values an admin sets when approving a pending agent.
///
/// All fields are optional — a `null` field tells the API to keep its
/// server-side default. The selected icon color is currently a UI-only
/// affordance (mirrors the web preset highlight) and is not persisted.
typedef ApproveAgentResult = ({
  String? name,
  String? type,
  String? iconKey,
  String? iconColor,
});

/// Approve-agent form shown as a bottom sheet before a pending agent is
/// granted access.
///
/// Mirrors the web panel's `ApproveAgentDialog`: title + subtitle, name
/// input, agent-type autocomplete combobox (built-in suggestions + free
/// form), icon picker (15 presets + "more" tile that opens a browser
/// with the full glyph catalogue plus a six-color picker) and an
/// equal-width Cancel / Connect footer.
///
/// Resolves to an [ApproveAgentResult] when the admin confirms, or
/// `null` when they cancel / dismiss without confirming.
class ApproveAgentSheet extends StatefulWidget {
  const ApproveAgentSheet({
    super.key,
    required this.agentId,
    this.agent,
    this.initialName,
    this.initialType,
    this.keyProtection,
  });

  final String agentId;

  /// Loaded Agent whose last-seen data is shown; `null` shows identity only.
  final Agent? agent;

  /// Pre-fills the name input — pass the agent's existing display name
  /// so re-opening the sheet does not lose the prior input.
  final String? initialName;

  /// Pre-fills the type input — pass the type the agent reported during
  /// enrollment (`X-Agent-Type`) so the operator confirms it rather than
  /// re-typing it from scratch.
  final String? initialType;

  /// Key protection declared by the Agent at pairing; shown as information.
  final AgentKeyProtection? keyProtection;

  /// Opens the sheet and returns the admin's choices, or `null` on
  /// cancel / dismiss.
  static Future<ApproveAgentResult?> show(
    BuildContext context, {
    required String agentId,
    Agent? agent,
    String? initialName,
    String? initialType,
    AgentKeyProtection? keyProtection,
  }) {
    return showModalBottomSheet<ApproveAgentResult>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ApproveAgentSheet(
        agentId: agentId,
        agent: agent,
        initialName: initialName,
        initialType: initialType,
        keyProtection: keyProtection,
      ),
    );
  }

  @override
  State<ApproveAgentSheet> createState() => _ApproveAgentSheetState();
}

class _ApproveAgentSheetState extends State<ApproveAgentSheet> {
  late final TextEditingController _nameController;

  /// Wire value of the chosen type: a built-in value or the typed text.
  String? _selectedTypeValue;

  /// Selected Material icon name, or `null` when none chosen.
  String? _selectedIcon;

  /// Selected accent color for the icon picker — purely UI-only today
  /// (the mobile API does not yet round-trip an iconColor field).
  Color _selectedColor = defaultAgentColor;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.initialName?.trim() ?? '',
    );
    final type = widget.initialType?.trim() ?? '';
    _selectedTypeValue = type.isEmpty ? null : type;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _connect() {
    final name = _nameController.text.trim();
    final typeText = _selectedTypeValue?.trim() ?? '';
    // file:// paths are local — agent icon upload requires the agent ID which
    // doesn't exist until after approval. Send null for now; upload is future work.
    final iconForApi = (_selectedIcon?.startsWith('file://') ?? false)
        ? null
        : _selectedIcon;
    Navigator.of(context).pop<ApproveAgentResult>((
      name: name.isEmpty ? null : name,
      type: typeText.isEmpty ? null : typeText,
      iconKey: iconForApi,
      iconColor: agentColorHex(_selectedColor),
    ));
  }

  void _cancel() {
    Navigator.of(context).pop<ApproveAgentResult?>(null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final agent = widget.agent;
    final protection = widget.keyProtection ?? agent?.keyProtection;

    return AppSheetFrame(
      title: l10n.agentApproveTitle,
      subtitle: AgentGuardians.maybeInstance == null
          ? Text(l10n.agentApproveSetupHint)
          : null,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentApprovalSummary(
            agentId: widget.agentId,
            name: _nameController.text,
            type: _selectedTypeValue,
            iconKey: _selectedIcon ?? agent?.iconKey,
            iconColor: _selectedIcon == null
                ? agent?.iconColor
                : agentColorHex(_selectedColor),
            rows: [
              if (agent != null) ...[
                AgentMetadataRow(
                  label: l10n.agentsDetailLastHostname,
                  value: agent.lastHostname ?? '—',
                ),
                AgentMetadataRow(
                  label: l10n.agentsDetailLastIp,
                  value: agent.lastIp ?? '—',
                ),
                AgentMetadataRow(
                  label: l10n.agentsDetailPublicKey,
                  value: agent.publicKeyDisplay,
                ),
              ],
              if (protection != null) AgentKeyProtectionRow(value: protection),
            ],
          ),
          if (AgentGuardians.maybeInstance case final guardians?) ...[
            const SizedBox(height: AppSpacing.section),
            ApprovalOwnershipCard(
              guardians: guardians,
              agentId: widget.agentId,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          OnboardingTextField(
            controller: _nameController,
            onChanged: (_) => setState(() {}),
            label: l10n.agentNameLabel,
            hintText: l10n.agentNamePlaceholder,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppSpacing.lg),
          AgentTypeAutocomplete(
            initialType: _selectedTypeValue,
            onChanged: (value) => setState(() => _selectedTypeValue = value),
          ),
          const SizedBox(height: AppSpacing.lg),
          AgentIconPicker(
            selected: _selectedIcon,
            selectedColor: _selectedColor,
            onChanged: (iconKey, color) => setState(() {
              _selectedIcon = iconKey;
              _selectedColor = color;
            }),
          ),
          if (protection != null) ...[
            const SizedBox(height: AppSpacing.xl),
            AgentKeyProtectionInfo(value: protection),
          ],
        ],
      ),
      footer: SheetActionButtons(
        onCancel: _cancel,
        onConfirm: _connect,
        cancelLabel: l10n.apiKeysCancel,
        confirmLabel: l10n.agentConnect,
        confirmColor: AppColors.positiveAccent,
        confirmIcon: null,
        equalActions: true,
      ),
    );
  }
}
