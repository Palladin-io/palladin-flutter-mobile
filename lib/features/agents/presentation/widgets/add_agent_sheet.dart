import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/accent_button.dart';
import '../../../../core/widgets/app_action_footer.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/info_zone.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../domain/agent_pairing_metadata.dart';

/// "Add Agent": builds the non-secret pairing instruction for an AI Agent.
/// Pairing itself completes only after the member approves the request.
class AddAgentSheet extends StatefulWidget {
  const AddAgentSheet({
    super.key,
    required this.apiBaseUrl,
    required this.canCreateApiKey,
  });

  final String apiBaseUrl;
  final bool canCreateApiKey;

  static Future<void> show(
    BuildContext context, {
    required String apiBaseUrl,
    required bool canCreateApiKey,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        AddAgentSheet(apiBaseUrl: apiBaseUrl, canCreateApiKey: canCreateApiKey),
  );

  @override
  State<AddAgentSheet> createState() => _AddAgentSheetState();
}

class _AddAgentSheetState extends State<AddAgentSheet> {
  final _nameController = TextEditingController();
  late final TextEditingController _messageController;
  String? _suggestedName;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _messageController = TextEditingController();
    _nameController.addListener(() {
      _updateMessage();
      setState(() => _copied = false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _suggestedName ??= AgentPairingMetadata.friendlyName(
      Localizations.localeOf(context).languageCode,
    );
    _updateMessage();
  }

  String? get _command => AgentPairingMetadata.pairCommand(
    displayName: _effectiveName,
    apiBaseUrl: widget.apiBaseUrl,
  );

  void _updateMessage() {
    final command = _command;
    _messageController.text = command == null
        ? ''
        : AppLocalizations.of(context)!.agentAddMessage(command);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  String get _effectiveName => _nameController.text.trim().isEmpty
      ? _suggestedName ?? ''
      : _nameController.text;

  Future<void> _copy(String message) async {
    await Clipboard.setData(ClipboardData(text: message));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _share(String message, BuildContext buttonContext) {
    final box = buttonContext.findRenderObject() as RenderBox?;
    return Share.share(
      message,
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final normalized = AgentPairingMetadata.normalize(_effectiveName);
    final profileId = normalized == null
        ? null
        : AgentPairingMetadata.profileId(normalized);
    final command = _command;
    final message = _messageController.text;
    final nameError = normalized == null
        ? l10n.agentPairingInvalidName
        : profileId == null
        ? l10n.agentAddInvalidProfileName
        : null;
    final muted = TextStyle(
      fontSize: 12,
      height: 1.4,
      color: AppColors.onSurfaceSubtle(brightness),
    );

    return AppSheetFrame(
      title: l10n.agentAddTitle,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.canCreateApiKey) ...[
            InfoZone(
              heading: l10n.agentPairingApiKey,
              child: Text(
                l10n.agentAddExistingApiKeyRequired,
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
            const SizedBox(height: AppSpacing.section),
          ],
          OnboardingTextField(
            controller: _nameController,
            label: l10n.agentAddDisplayName,
            hintText: _suggestedName,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            borderColor: nameError != null ? AppColors.brandRed : null,
            focusBorderColor: nameError != null ? AppColors.brandRed : null,
            feedbackChild: Text(
              nameError ?? l10n.agentAddProfile(profileId ?? ''),
              style: nameError != null
                  ? const TextStyle(fontSize: 12, color: AppColors.brandRed)
                  : muted,
            ),
            feedbackVisible: true,
            feedbackReserveSpace: false,
          ),
          const SizedBox(height: AppSpacing.fieldGap),
          OnboardingTextField(
            key: const ValueKey('add-agent-message'),
            controller: _messageController,
            label: l10n.agentAddMessageLabel,
            readOnly: true,
            maxLines: 10,
          ),
          if (_copied)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                l10n.agentAddCopied,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.positiveAccent,
                ),
              ),
            ),
        ],
      ),
      footer: AppActionFooter(
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Builder(
                  builder: (buttonContext) => AccentButton(
                    height: null,
                    label: l10n.agentAddShare,
                    onPressed: command == null
                        ? null
                        : () => _share(message, buttonContext),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: PrimaryButton(
                  height: null,
                  label: l10n.agentAddCopy,
                  onPressed: command == null ? null : () => _copy(message),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
