import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../../core/widgets/app_action_footer.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_dropdown_field.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/app_segmented_control.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../../public_asset_catalog/domain/services/website_icon_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../vault/presentation/widgets/entry_form_widgets.dart';
import '../../domain/entities/mcp_add.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/repositories/mcp_add_repository.dart';
import '../../domain/repositories/mcp_repository.dart';
import '../cubit/mcp_add_cubit.dart';
import '../widgets/mcp_tool_browser.dart';

/// Adds an MCP server to [vaultId]: address or config, the key, the tools,
/// then the save. Pops with the new Entry id.
class McpAddPage extends StatelessWidget {
  const McpAddPage({super.key, required this.vaultId, this.vaultName});

  final String vaultId;
  final String? vaultName;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => McpAddCubit(repository: getIt<McpAddRepository>()),
    child: _McpAddView(vaultId: vaultId, vaultName: vaultName),
  );
}

class _McpAddView extends StatefulWidget {
  const _McpAddView({required this.vaultId, required this.vaultName});

  final String vaultId;
  final String? vaultName;

  @override
  State<_McpAddView> createState() => _McpAddViewState();
}

enum _KeySource { newKey, existing }

class _McpAddViewState extends State<_McpAddView> {
  final _input = TextEditingController();
  final _header = TextEditingController();
  final _key = TextEditingController();
  final _name = TextEditingController();
  _KeySource _source = _KeySource.newKey;
  EntryEntity? _keyEntry;

  @override
  void dispose() {
    _input.dispose();
    _header.dispose();
    _key.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onState(BuildContext context, McpAddState state) {
    switch (state) {
      case McpAddKey(:final source, error: null, busy: false):
        _header.text =
            source.keyHeaderName ??
            source.keyHeaderCandidates.firstOrNull ??
            'Authorization';
        _name.text = source.name;
      case McpAddConnected(error: null, busy: false):
        // The key is in the repository now; the field forgets it.
        _key.clear();
      case McpAddSaved(:final entryId):
        Navigator.of(context).pop(entryId);
      default:
        break;
    }
  }

  Future<void> _save(McpAddConnected state) async {
    final l10n = AppLocalizations.of(context)!;
    final cubit = context.read<McpAddCubit>();
    // Only the public host leaves the device for the icon.
    final icon = getIt.isRegistered<WebsiteIconService>()
        ? await getIt<WebsiteIconService>().ensureOne(state.source.host)
        : null;
    final name = _name.text.trim();
    await cubit.save(
      vaultId: widget.vaultId,
      name: name,
      keyLabel: l10n.mcpReviewKeyName(name),
      iconReference: icon?.reference,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return BlocListener<AuthBloc, AuthState>(
      // A lock drops the key, the address and the unfinished add at once,
      // also while a sheet or menu covers the page.
      listenWhen: (_, state) =>
          state is! AuthAuthenticated || state.isVaultLocked,
      listener: (context, _) {
        context.read<McpAddCubit>().repository.clear();
        final page = ModalRoute.of(context);
        Navigator.of(context)
          ..popUntil((route) => route == page || route.isFirst)
          ..maybePop();
      },
      child: BlocConsumer<McpAddCubit, McpAddState>(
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
              title: l10n.entryAddTitle,
              subtitle: widget.vaultName,
            ),
          ),
          body: switch (state) {
            McpAddInput(:final error) => _inputStage(l10n, error),
            McpAddDetecting() => const Padding(
              padding: AppScreen.screenPadding,
              child: SkeletonBox(height: 160),
            ),
            final McpAddKey key
                when key.detection.authKind == McpAuthKind.oauth =>
              _signInStage(l10n, key),
            final McpAddKey key => _keyStage(l10n, key),
            final McpAddConnected connected => _toolsStage(l10n, connected),
            McpAddSaved() => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }

  Widget _form({required List<Widget> children, required Widget footer}) =>
      Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenH,
                0,
                AppSpacing.screenH,
                AppSpacing.section,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
          AppActionFooter(child: footer),
        ],
      );

  Widget _error(String? message) => message == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: AppSpacing.innerGap),
          child: Text(
            message,
            style: const TextStyle(color: AppColors.brandRed, fontSize: 11),
          ),
        );

  Widget _inputStage(AppLocalizations l10n, McpAddErrorKind? error) => _form(
    children: [
      OnboardingTextField(
        controller: _input,
        label: l10n.mcpAddUrlLabel,
        keyboardType: TextInputType.url,
        maxLines: 4,
        onChanged: (_) => setState(() {}),
      ),
      _error(error == null ? null : mcpAddErrorMessage(l10n, error)),
    ],
    footer: PrimaryButton(
      label: l10n.mcpAddContinue,
      onPressed: _input.text.trim().isEmpty
          ? null
          : () => context.read<McpAddCubit>().start(_input.text),
    ),
  );

  /// The sign-in host is always shown before the browser opens.
  Widget _signInStage(AppLocalizations l10n, McpAddKey state) {
    final cubit = context.read<McpAddCubit>();
    return _form(
      children: [
        _row(l10n.mcpFieldHost, state.source.host),
        if (state.detection.signInHost case final host?)
          _row(l10n.mcpFieldSignInHost, host),
        if (state.busy)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.section),
            child: Text(
              l10n.mcpAddWaiting,
              style: TextStyle(
                color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
                fontSize: 13,
              ),
            ),
          ),
        _error(switch (state.error) {
          null => null,
          final kind => mcpAddErrorMessage(l10n, kind),
        }),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: state.busy ? null : cubit.useApiKey,
            child: Text(l10n.mcpAddUseApiKey),
          ),
        ),
      ],
      footer: PrimaryButton(
        label: state.error == null ? l10n.mcpAddSignIn : l10n.mcpAddTryAgain,
        isLoading: state.busy,
        onPressed: state.busy ? null : cubit.signIn,
      ),
    );
  }

  Widget _keyStage(AppLocalizations l10n, McpAddKey state) {
    final source = state.source;
    final keys = getIt<McpRepository>().keyEntries(widget.vaultId);
    const gap = SizedBox(height: AppSpacing.fieldGap);
    final ready =
        _header.text.trim().isNotEmpty &&
        switch (_source) {
          _KeySource.newKey =>
            _key.text.trim().isNotEmpty || source.hasPastedKey,
          _KeySource.existing => _keyEntry != null,
        };
    return _form(
      children: [
        _row(l10n.mcpFieldHost, source.host),
        if (state.detection.signInHost case final host?)
          _row(l10n.mcpFieldSignInHost, host),
        if (source.extraHeaderNames.isNotEmpty)
          _row(
            l10n.mcpAddExtraHeaders,
            source.extraHeaderNames.map(isolatedSuppliedText).join(', '),
          ),
        gap,
        if (source.keyHeaderCandidates.length > 1)
          AppDropdownField<String>(
            label: l10n.mcpAddKeyHeader,
            value: _header.text,
            enabled: !state.busy,
            items: [
              for (final name in source.keyHeaderCandidates)
                DropdownMenuItem(value: name, child: Text(name)),
            ],
            onChanged: (name) => setState(() => _header.text = name ?? ''),
          )
        else
          OnboardingTextField(
            controller: _header,
            label: l10n.mcpAddKeyHeader,
            enabled: !state.busy,
            onChanged: (_) => setState(() {}),
          ),
        gap,
        AppSegmentedControl<_KeySource>(
          value: _source,
          options: [
            AppSegment(value: _KeySource.newKey, label: l10n.mcpAddNewKey),
            if (keys.isNotEmpty)
              AppSegment(
                value: _KeySource.existing,
                label: l10n.mcpAddExistingKey,
              ),
          ],
          onChanged: (value) => setState(() => _source = value),
        ),
        gap,
        if (_source == _KeySource.newKey)
          OnboardingTextField(
            controller: _key,
            label: l10n.mcpAuthApiKey,
            obscureText: true,
            enabled: !state.busy,
            onChanged: (_) => setState(() {}),
          )
        else
          AppDropdownField<EntryEntity>(
            label: l10n.mcpFieldKeyEntry,
            value: _keyEntry,
            enabled: !state.busy,
            items: [
              for (final key in keys)
                DropdownMenuItem(
                  value: key,
                  child: Text(key.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (key) => setState(() => _keyEntry = key),
          ),
        _error(switch (state.error) {
          null => null,
          McpAddErrorKind.rejected => l10n.mcpAddKeyRejected,
          final kind => mcpAddErrorMessage(l10n, kind),
        }),
      ],
      footer: PrimaryButton(
        label: l10n.mcpAddTest,
        isLoading: state.busy,
        onPressed: ready && !state.busy
            ? () => context.read<McpAddCubit>().connectWithKey(
                headerName: _header.text,
                value: _source == _KeySource.newKey ? _key.text : null,
                keyEntry: _source == _KeySource.existing ? _keyEntry : null,
              )
            : null,
      ),
    );
  }

  Widget _toolsStage(AppLocalizations l10n, McpAddConnected state) => Column(
    children: [
      Expanded(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenH,
                0,
                AppSpacing.screenH,
                AppSpacing.section,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OnboardingTextField(
                          controller: _name,
                          label: l10n.entryLabelLabel,
                          enabled: !state.busy,
                          onChanged: (_) => setState(() {}),
                        ),
                        _row(l10n.mcpFieldHost, state.source.host),
                        if (state.tools.account case final account?)
                          _row(
                            l10n.mcpAddAccount,
                            isolatedSuppliedText(account),
                          ),
                        if (state.tools.automaticRefresh == false)
                          _row(l10n.mcpFieldRefresh, l10n.mcpRefreshManual),
                        _error(switch (state.error) {
                          null => null,
                          final kind => mcpAddErrorMessage(l10n, kind),
                        }),
                        const SizedBox(height: AppSpacing.section),
                      ],
                    ),
                  ),
                  McpToolBrowser(
                    tools: state.tools.tools,
                    skippedToolCount: state.tools.skippedToolCount,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      AppActionFooter(
        child: EntrySaveButton(
          isLoading: state.busy,
          onPressed: _name.text.trim().isEmpty || state.busy
              ? null
              : () => _save(state),
        ),
      ),
    ],
  );

  Widget _row(String label, String value) => EntryFieldRow(
    icon: Icons.info_outline,
    value: value,
    wrap: true,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: null,
  ).labeled(label);
}

String mcpAddErrorMessage(AppLocalizations l10n, McpAddErrorKind kind) =>
    switch (kind) {
      McpAddErrorKind.invalidInput ||
      McpAddErrorKind.notAConfiguration => l10n.mcpAddInvalidInput,
      McpAddErrorKind.localAddress => l10n.mcpAddLocalAddress,
      McpAddErrorKind.noRemoteServer => l10n.mcpAddNoRemoteServer,
      McpAddErrorKind.placeholder => l10n.mcpAddPlaceholder,
      McpAddErrorKind.authNotRequired => l10n.mcpAddAuthNotRequired,
      McpAddErrorKind.unreachable => l10n.errorCannotConnectToServer,
      McpAddErrorKind.timeout => l10n.mcpAddTimeout,
      McpAddErrorKind.rejected => l10n.mcpAddKeyRejected,
      McpAddErrorKind.tooLarge => l10n.mcpAddTooLarge,
      McpAddErrorKind.invalidResponse => l10n.mcpAddInvalidResponse,
      McpAddErrorKind.oauthRefused => l10n.mcpAddOAuthRefused,
      McpAddErrorKind.signInNotCompleted => l10n.mcpAddNotCompleted,
      McpAddErrorKind.forbidden => l10n.entryErrorForbidden,
      McpAddErrorKind.locked ||
      McpAddErrorKind.unknown => l10n.entryErrorUnknown,
    };
