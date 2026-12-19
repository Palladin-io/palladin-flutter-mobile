import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../../core/widgets/accent_button.dart';
import '../../../../core/widgets/app_action_footer.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_dropdown_field.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/app_segmented_control.dart';
import '../../../../core/widgets/confirmation_sheet.dart';
import '../../../../core/widgets/icon_color_browser_sheet.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../../public_asset_catalog/domain/services/website_icon_service.dart';
import '../../../public_asset_catalog/presentation/website_icon_auto_resolver.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../vault/presentation/widgets/entry_form_widgets.dart';
import '../../../vault/presentation/widgets/entry_icon_tile.dart';
import '../../../vault/presentation/widgets/vault_visuals.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/repositories/mcp_repository.dart';
import '../cubit/mcp_server_edit_cubit.dart';
import '../mcp_format.dart';

/// Edits a saved server: name, description and icon, its address, and the
/// sign-in: an API key with its header and Key Entry, or OAuth. A new address
/// or a switch to OAuth needs a new sign-in, saved with the edit.
class McpServerEditPage extends StatelessWidget {
  const McpServerEditPage({super.key, required this.server});

  final McpServer server;

  /// The previous-session result of a save, or null when nothing was saved.
  static Future<McpPreviousSession?> push(
    BuildContext context,
    McpServer server,
  ) => Navigator.of(
    context,
    rootNavigator: true,
  ).push(MaterialPageRoute(builder: (_) => McpServerEditPage(server: server)));

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) =>
        McpServerEditCubit(repository: getIt<McpRepository>(), server: server)
          ..load(),
    child: const _McpServerEditView(),
  );
}

class _McpServerEditView extends StatefulWidget {
  const _McpServerEditView();

  @override
  State<_McpServerEditView> createState() => _McpServerEditViewState();
}

class _McpServerEditViewState extends State<_McpServerEditView> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _url = TextEditingController();
  final _header = TextEditingController();
  McpServerConnection? _saved;
  McpAuthKind _auth = McpAuthKind.oauth;

  /// The Key Entry as the member saw it when choosing it; the save refuses
  /// another revision.
  EntryEntity? _key;

  /// Shown icon reference; changes only when the member or the address does.
  String? _icon;
  bool _iconChanged = false;
  bool _manualIcon = false;
  late final _iconResolver = WebsiteIconAutoResolver(
    service: getIt.isRegistered<WebsiteIconService>()
        ? getIt<WebsiteIconService>()
        : null,
    onReference: (reference) => _setIcon(reference),
    onResolved: (_) {},
    onAutomaticCleared: () => _setIcon(null),
  );

  McpServer get _server => context.read<McpServerEditCubit>().server;

  @override
  void initState() {
    super.initState();
    final entry = _server.entry;
    _name.text = entry.label;
    _description.text = _server.description;
    _icon = entry.icon;
    // A preset glyph is a manual choice; a website icon follows the address.
    _manualIcon = _icon != null && !_icon!.startsWith('public-asset:');
  }

  @override
  void dispose() {
    _iconResolver.dispose();
    _name.dispose();
    _description.dispose();
    _url.dispose();
    _header.dispose();
    super.dispose();
  }

  void _setIcon(String? reference) {
    if (!mounted) return;
    setState(() {
      _icon = reference;
      _iconChanged = true;
    });
  }

  void _onLoaded(McpServerConnection connection) {
    _saved = connection;
    _auth = connection.authKind;
    _url.text = connection.url;
    _header.text = connection.headerName ?? '';
    final keyId = connection.keyEntryId;
    _key = keyId == null
        ? null
        : switch (_server.keyEntry) {
                final linked? when linked.entryId == keyId => linked.entry,
                _ => null,
              } ??
              getIt<McpRepository>()
                  .keyEntries(_server.entry.vaultId)
                  .where((key) => key.id == keyId)
                  .firstOrNull;
  }

  Future<void> _chooseIcon() async {
    final l10n = AppLocalizations.of(context)!;
    final result = await IconColorBrowserSheet.show(
      context,
      icons: [
        for (final choice in EntryVisuals.iconChoices)
          (
            name: choice.name,
            icon: choice.icon,
            paletteColor: choice.paletteColor,
          ),
      ],
      colorOptions: const [],
      initialIconKey: _manualIcon ? _icon : null,
      initialColor: AppColors.onSurface(Theme.of(context).brightness),
      title: l10n.agentIconBrowserTitle,
      confirmLabel: l10n.agentIconChoose,
    );
    final icon = result?.iconKey;
    if (!mounted || icon == null) return;
    _manualIcon = true;
    _setIcon(icon);
  }

  void _automaticIcon() {
    _manualIcon = false;
    _setIcon(null);
    _iconResolver.resolve(_host(_url.text) ?? _server.entry.urlDomain ?? '');
  }

  static String? _host(String url) => Uri.tryParse(url.trim())?.host;

  static String? _origin(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri == null || !uri.hasAuthority ? null : uri.origin;
  }

  McpKeyConnection? get _keyConnection {
    final key = _key;
    if (_auth != McpAuthKind.apiKey || key == null) return null;
    return McpKeyConnection(
      url: _url.text.trim(),
      headerName: _header.text.trim(),
      keyEntry: key,
    );
  }

  /// Whether the server at the entered address needs a new sign-in.
  bool _needsSignIn(McpServerConnection saved) =>
      _auth == McpAuthKind.oauth &&
      (saved.authKind != McpAuthKind.oauth || _url.text.trim() != saved.url);

  /// Asks before a key or extra headers reach another origin; null cancels.
  Future<({McpExtraHeadersChoice? headers})?> _confirmHost(
    McpServerConnection saved,
    String url, {
    required bool sendsKey,
  }) async {
    final from = _origin(saved.url), to = _origin(url);
    if (from == null || to == null || from == to) return (headers: null);
    final headers = saved.extraHeaderNames;
    if (!sendsKey && headers.isEmpty) return (headers: null);
    McpExtraHeadersChoice? choice;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final l10n = AppLocalizations.of(sheetContext)!;
          return ConfirmationSheet(
            title: l10n.mcpHostChangeTitle(
              isolatedSuppliedText(_server.entry.label),
            ),
            message: [
              if (sendsKey) '${l10n.mcpHostChangeKey}\n',
              l10n.mcpHostChangeBody(
                Uri.parse(saved.url).authority,
                Uri.parse(url).authority,
              ),
            ].join('\n'),
            choice: headers.isEmpty
                ? null
                : _HeadersChoice(
                    names: headers,
                    value: choice,
                    onChanged: (value) => setSheetState(() => choice = value),
                  ),
            canConfirm: headers.isEmpty || choice != null,
            confirmLabel: l10n.entrySaveAction,
            cancelLabel: l10n.vaultCancel,
          );
        },
      ),
    );
    return confirmed == true ? (headers: choice) : null;
  }

  Future<void> _save(McpServerConnection saved) async {
    final cubit = context.read<McpServerEditCubit>();
    final connection = _keyConnection;
    final oauthUrl = _needsSignIn(saved) ? _url.text.trim() : null;
    var headers = (headers: null as McpExtraHeadersChoice?);
    if (connection != null || oauthUrl != null) {
      final decision = await _confirmHost(
        saved,
        connection?.url ?? oauthUrl!,
        sendsKey:
            connection != null &&
            saved.authKind == McpAuthKind.apiKey &&
            saved.keyEntryId == connection.keyEntryId,
      );
      if (decision == null || !mounted) return;
      headers = decision;
    }
    if (_iconChanged && !_manualIcon) {
      final host = _host(_url.text) ?? _server.entry.urlDomain ?? '';
      _icon = await _iconResolver.ensureNow(host) ?? _icon;
    }
    await cubit.save(
      McpServerEdit(
        name: _name.text,
        description: _description.text,
        icon: _iconChanged ? (reference: _icon) : null,
        keyConnection: connection,
        oauthUrl: oauthUrl,
        extraHeaders: headers.headers,
      ),
    );
  }

  void _onState(BuildContext context, McpServerEditState state) {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    switch (state) {
      case McpServerEditReady(:final connection) when _saved == null:
        setState(() => _onLoaded(connection));
      case McpServerEditReady(:final error?):
        messenger.showSnackBar(
          SnackBar(content: Text(mcpErrorMessage(l10n, error))),
        );
      case McpServerEditSaved(:final previousSession):
        if (previousSession == McpPreviousSession.mayRemain) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                l10n.mcpEndPreviousSession(
                  _server.signInHost ?? _server.entry.urlDomain ?? '',
                ),
              ),
            ),
          );
        }
        Navigator.of(context).pop(previousSession);
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return BlocListener<AuthBloc, AuthState>(
      // What the member entered stays only until the Vault locks.
      listenWhen: (_, state) =>
          state is! AuthAuthenticated || state.isVaultLocked,
      listener: (context, _) {
        // A sign-in not saved ends now, also while a sheet covers the page.
        context.read<McpServerEditCubit>().repository.cancelEditSignIn();
        final page = ModalRoute.of(context);
        Navigator.of(context)
          ..popUntil((route) => route == page || route.isFirst)
          ..maybePop();
      },
      child: BlocConsumer<McpServerEditCubit, McpServerEditState>(
        listener: _onState,
        builder: (context, state) => AppScreen.appBar(
          safeAreaBottom: false,
          appBar: AppBar(
            backgroundColor: AppColors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            surfaceTintColor: AppColors.transparent,
            iconTheme: IconThemeData(color: AppColors.onSurface(brightness)),
            leading: IconButton(
              icon: const Icon(Icons.close, size: 22),
              onPressed: () => Navigator.of(context).pop(),
              tooltip: l10n.vaultCancel,
            ),
            titleSpacing: 0,
            centerTitle: false,
            title: AppBarTitle(
              title: l10n.entryEditAction,
              subtitle: isolatedSuppliedText(_server.entry.label),
            ),
          ),
          body: switch (state) {
            McpServerEditFailed(:final kind) => Padding(
              padding: AppScreen.screenPadding,
              child: Text(mcpErrorMessage(l10n, kind)),
            ),
            McpServerEditLoading() => const Padding(
              padding: AppScreen.screenPadding,
              child: SkeletonBox(height: 240),
            ),
            _ => _form(l10n, state),
          },
        ),
      ),
    );
  }

  Widget _form(AppLocalizations l10n, McpServerEditState state) {
    final saved = _saved;
    final busy = state is McpServerEditReady && state.busy;
    final keys = getIt<McpRepository>().keyEntries(_server.entry.vaultId);
    final apiKey = _auth == McpAuthKind.apiKey;
    final needsSignIn = saved != null && _needsSignIn(saved);
    // A sign-in counts only for the address it was made for.
    final signedIn = switch (state) {
      McpServerEditReady(signedIn: final s?) when s.url == _url.text.trim() =>
        s.account,
      _ => null,
    };
    final complete =
        _name.text.trim().isNotEmpty &&
        (!apiKey ||
            (_origin(_url.text) != null &&
                _header.text.trim().isNotEmpty &&
                _key != null)) &&
        (!needsSignIn || signedIn != null);
    const gap = SizedBox(height: AppSpacing.fieldGap);
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.section,
              AppSpacing.screenH,
              AppSpacing.section,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    EntryIconTile(
                      icon: _icon ?? 'dns',
                      accentColor: AppColors.onSurface(
                        Theme.of(context).brightness,
                      ),
                      onTap: busy ? () {} : _chooseIcon,
                    ),
                    const SizedBox(width: AppSpacing.innerGap),
                    Expanded(
                      child: OnboardingTextField(
                        controller: _name,
                        label: l10n.entryLabelLabel,
                        enabled: !busy,
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                if (_manualIcon)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: busy ? null : _automaticIcon,
                      child: Text(l10n.mcpIconAutomatic),
                    ),
                  ),
                gap,
                OnboardingTextField(
                  controller: _description,
                  label: l10n.entryDescriptionLabel,
                  maxLines: 3,
                  enabled: !busy,
                ),
                if (saved != null) ...[
                  gap,
                  AppDropdownField<McpAuthKind>(
                    label: l10n.mcpFieldAuth,
                    value: _auth,
                    enabled: !busy,
                    items: [
                      for (final kind in McpAuthKind.values)
                        DropdownMenuItem(
                          value: kind,
                          child: Text(mcpAuthLabel(l10n, kind)),
                        ),
                    ],
                    onChanged: (kind) {
                      if (kind == null) return;
                      setState(() {
                        _auth = kind;
                        _key ??= keys.firstOrNull;
                      });
                    },
                  ),
                ],
                if (saved != null) ...[
                  gap,
                  OnboardingTextField(
                    controller: _url,
                    label: l10n.mcpFieldServerUrl,
                    keyboardType: TextInputType.url,
                    enabled: !busy,
                    onChanged: (url) {
                      setState(() {});
                      if (!_manualIcon) _iconResolver.resolve(_host(url) ?? '');
                    },
                  ),
                ],
                if (needsSignIn) ...[
                  gap,
                  _SignIn(
                    account: signedIn,
                    busy: busy,
                    onSignIn: _origin(_url.text) == null
                        ? null
                        : () => context.read<McpServerEditCubit>().signIn(
                            _url.text.trim(),
                          ),
                  ),
                ],
                if (apiKey) ...[
                  gap,
                  OnboardingTextField(
                    controller: _header,
                    label: l10n.mcpAddKeyHeader,
                    enabled: !busy,
                    onChanged: (_) => setState(() {}),
                  ),
                  gap,
                  AppDropdownField<String>(
                    label: l10n.mcpFieldKeyEntry,
                    value: keys.any((key) => key.id == _key?.id)
                        ? _key?.id
                        : null,
                    enabled: !busy,
                    items: [
                      for (final key in keys)
                        DropdownMenuItem(
                          value: key.id,
                          child: Text(
                            key.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) => setState(
                      () =>
                          _key = keys.where((key) => key.id == id).firstOrNull,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        AppActionFooter(
          child: EntrySaveButton(
            isLoading: busy,
            onPressed: saved != null && complete && !busy
                ? () => _save(saved)
                : null,
          ),
        ),
      ],
    );
  }
}

/// The new sign-in: its host and account once done, else the action.
class _SignIn extends StatelessWidget {
  const _SignIn({
    required this.account,
    required this.busy,
    required this.onSignIn,
  });

  final McpSignInAccount? account;
  final bool busy;
  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final signedIn = account;
    if (signedIn == null) {
      return AccentButton(
        label: l10n.mcpAddSignIn,
        onPressed: busy ? null : onSignIn,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _row(l10n.mcpFieldSignInHost, signedIn.signInHost),
        if (signedIn.account case final name?)
          _row(l10n.mcpAddAccount, isolatedSuppliedText(name)),
      ],
    );
  }

  static Widget _row(String label, String value) => EntryFieldRow(
    icon: Icons.info_outline,
    value: value,
    wrap: true,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: null,
  ).labeled(label);
}

/// Keep or remove all extra headers; nothing is preselected.
class _HeadersChoice extends StatelessWidget {
  const _HeadersChoice({
    required this.names,
    required this.value,
    required this.onChanged,
  });

  final List<String> names;
  final McpExtraHeadersChoice? value;
  final ValueChanged<McpExtraHeadersChoice> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${l10n.mcpAddExtraHeaders}: '
            '${names.map(isolatedSuppliedText).join(', ')}',
            style: TextStyle(
              color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: AppSpacing.innerGap),
          AppSegmentedControl<McpExtraHeadersChoice?>(
            value: value,
            options: [
              AppSegment(
                value: McpExtraHeadersChoice.keep,
                label: l10n.mcpHostHeadersKeep,
              ),
              AppSegment(
                value: McpExtraHeadersChoice.remove,
                label: l10n.mcpHostHeadersRemove,
              ),
            ],
            onChanged: (choice) {
              if (choice != null) onChanged(choice);
            },
          ),
        ],
      ),
    );
  }
}
