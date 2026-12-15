import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../domain/services/secret_reveal_authorizer.dart';
import 'entry_form_widgets.dart';

/// Master password or biometric confirmation before a private key leaves its
/// masked state. Resolves to `true` only after [authorizer] accepted the user.
class SecretRevealSheet extends StatefulWidget {
  const SecretRevealSheet({
    super.key,
    required this.title,
    required this.confirmLabel,
    required this.authorizer,
  });

  final String title;
  final String confirmLabel;
  final SecretRevealAuthorizer authorizer;

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String confirmLabel,
    required SecretRevealAuthorizer authorizer,
  }) async =>
      await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        backgroundColor: AppColors.transparent,
        builder: (_) => SecretRevealSheet(
          title: title,
          confirmLabel: confirmLabel,
          authorizer: authorizer,
        ),
      ) ??
      false;

  @override
  State<SecretRevealSheet> createState() => _SecretRevealSheetState();
}

class _SecretRevealSheetState extends State<SecretRevealSheet>
    with WidgetsBindingObserver {
  final _password = TextEditingController();
  bool _obscured = true;
  bool _biometric = false;
  bool _busy = false;
  bool _passwordPending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBiometric();
  }

  Future<void> _loadBiometric() async {
    final available = await widget.authorizer.biometricAvailable();
    if (!mounted || !available) return;
    setState(() => _biometric = true);
    // Dismissing the automatic prompt is a choice of the password, not an error.
    await _authorize(widget.authorizer.authorizeBiometric, null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The OS biometric prompt makes the app inactive; only a real background
    // transition drops the typed password.
    if (state == AppLifecycleState.paused && mounted) {
      setState(_password.clear);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  Future<void> _authorize(
    Future<bool> Function() verify,
    String? failure, {
    bool verifiesPassword = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _passwordPending = verifiesPassword;
      _error = null;
    });
    var accepted = false;
    try {
      accepted = await verify();
    } catch (_) {
      accepted = false;
    }
    if (!mounted) return;
    if (accepted) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    void submit() => _authorize(
      () => widget.authorizer.authorizePassword(_password.text),
      l10n.unlockWrongPassword,
      verifiesPassword: true,
    );
    final canSubmit = !_busy && _password.text.isNotEmpty;
    return AppSheetFrame(
      title: widget.title,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OnboardingTextField(
            label: l10n.unlockPasswordLabel,
            controller: _password,
            obscureText: _obscured,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: canSubmit ? (_) => submit() : null,
            borderColor: _error == null ? null : AppColors.brandRed,
            focusBorderColor: _error == null ? null : AppColors.brandRed,
            feedbackVisible: _error != null,
            feedbackReserveSpace: false,
            feedbackChild: Text(
              _error ?? '',
              style: const TextStyle(fontSize: 12, color: AppColors.brandRed),
            ),
            suffixIcon: EntryObscureToggle(
              obscured: _obscured,
              onPressed: () => setState(() => _obscured = !_obscured),
            ),
          ),
          if (_biometric) ...[
            const SizedBox(height: AppSpacing.section),
            Center(
              child: IconButton(
                onPressed: _busy
                    ? null
                    : () => _authorize(
                        widget.authorizer.authorizeBiometric,
                        l10n.unlockBiometricFailed,
                      ),
                iconSize: 40,
                constraints: const BoxConstraints(minWidth: 72, minHeight: 72),
                tooltip: l10n.passkeyUseBiometrics,
                icon: const Icon(
                  Icons.fingerprint,
                  size: 40,
                  color: AppColors.brandRed,
                ),
              ),
            ),
          ],
        ],
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: canSubmit ? submit : null,
        confirmLabel: widget.confirmLabel,
        confirmColor: AppColors.primaryAction,
        busy: _busy && _passwordPending,
      ),
    );
  }
}
