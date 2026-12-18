import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/widgets/app_fab.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_canvas_background.dart';
import '../../../../core/widgets/app_detail_tabs.dart';
import '../../../../core/widgets/app_header_surface.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../audit/domain/entities/audit_log_entry.dart';
import '../../../audit/presentation/widgets/entry_logs_tab.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../grants/presentation/widgets/context_grants_tab.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/presentation/cubit/edit_entry_cubit.dart';
import '../../../vault/presentation/cubit/vault_list_cubit.dart';
import '../../../vault/presentation/pages/entry_detail_page.dart';
import '../../../vault/presentation/widgets/confirm_entry_delete.dart';
import '../../../vault/presentation/widgets/entry_form_utils.dart';
import '../../../vault/presentation/widgets/entry_list_icon.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../cubit/mcp_server_states_cubit.dart';
import '../cubit/mcp_server_cubit.dart';
import '../mcp_format.dart';
import 'mcp_server_edit_page.dart';
import '../widgets/mcp_catalog_change_card.dart';
import '../widgets/mcp_classification_sheet.dart';
import '../widgets/mcp_tool_change_sheet.dart';
import '../widgets/mcp_details_tab.dart';
import '../widgets/mcp_tool_browser.dart';

/// Detail of an MCP server Entry. Opened through [EntryDetailPage.push].
class McpEntryDetailPage extends StatelessWidget {
  const McpEntryDetailPage({
    super.key,
    required this.entry,
    this.openAgentsTab = false,
    this.openToolsTab = false,
  });

  /// Presentation from the list; the page reads the current head itself.
  final EntryEntity entry;
  final bool openAgentsTab;

  /// Opens on Tools, where a pending catalog change is decided.
  final bool openToolsTab;

  @override
  Widget build(BuildContext context) => MultiBlocProvider(
    providers: [
      BlocProvider<McpServerCubit>(
        create: (_) => getIt<McpServerCubit>(param1: entry),
      ),
      BlocProvider<EditEntryCubit>(create: (_) => getIt<EditEntryCubit>()),
    ],
    child: MultiBlocListener(
      listeners: [
        BlocListener<AuthBloc, AuthState>(
          listener: (context, auth) {
            final cubit = context.read<McpServerCubit>();
            if (auth is! AuthAuthenticated || auth.privateKey == null) {
              cubit.lock();
            } else if (cubit.state is McpServerLocked) {
              cubit.load();
            }
          },
        ),
        BlocListener<McpServerCubit, McpServerState>(
          listenWhen: (previous, next) =>
              next is McpServerLoaded &&
              next.error != null &&
              (previous is! McpServerLoaded ||
                  previous.errorTick != next.errorTick),
          listener: (context, state) => _showMessage(
            context,
            (l10n) => mcpErrorMessage(l10n, (state as McpServerLoaded).error!),
          ),
        ),
        BlocListener<EditEntryCubit, EditEntryState>(
          listener: (context, state) {
            if (state is EditEntryDeleted) {
              Navigator.of(context).pop(EntryDetailDeleted(state.entryId));
            } else if (state is EditEntryError) {
              _showMessage(
                context,
                (l10n) => EntryFormUtils.errorMessage(l10n, state.kind),
              );
            }
          },
        ),
      ],
      child: _McpEntryDetailView(
        entry: entry,
        initialTab: openAgentsTab
            ? _McpEntryDetailViewState._agentsTabIndex
            : openToolsTab
            ? _McpEntryDetailViewState._toolsTabIndex
            : 0,
      ),
    ),
  );

  static void _showMessage(
    BuildContext context,
    String Function(AppLocalizations l10n) message,
  ) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message(AppLocalizations.of(context)!))),
    );
}

class _McpEntryDetailView extends StatefulWidget {
  const _McpEntryDetailView({required this.entry, required this.initialTab});

  final EntryEntity entry;
  final int initialTab;

  @override
  State<_McpEntryDetailView> createState() => _McpEntryDetailViewState();
}

class _McpEntryDetailViewState extends State<_McpEntryDetailView>
    with SingleTickerProviderStateMixin {
  static const _tabCount = 4;
  static const _toolsTabIndex = 1;
  static const _agentsTabIndex = 2;
  static const _padding = EdgeInsets.fromLTRB(
    AppSpacing.screenH,
    AppSpacing.section,
    AppSpacing.screenH,
    AppSpacing.section,
  );

  late final TabController _tabs = TabController(
    length: _tabCount,
    vsync: this,
    initialIndex: widget.initialTab,
  )..addListener(() => setState(() {}));

  @override
  void dispose() {
    // A decision here may have changed the server's row in the Entry list.
    if (getIt.isRegistered<McpServerStatesCubit>() &&
        getIt.checkLazySingletonInstanceExists<McpServerStatesCubit>()) {
      getIt<McpServerStatesCubit>().invalidate();
    }
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _edit(McpServer server) async {
    final cubit = context.read<McpServerCubit>();
    final saved = await McpServerEditPage.push(context, server);
    if (saved != null && mounted) await cubit.load();
  }

  Future<void> _delete() async {
    final cubit = context.read<EditEntryCubit>();
    if (!await confirmEntryDelete(context)) return;
    await cubit.deleteEntry(
      vaultId: widget.entry.vaultId,
      entryId: widget.entry.id,
    );
  }

  String? _vaultName(String vaultId) {
    if (!getIt.isRegistered<VaultListCubit>()) return null;
    return switch (getIt<VaultListCubit>().state) {
      VaultListLoaded(:final vaults) =>
        vaults.where((vault) => vault.id == vaultId).firstOrNull?.name,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = context.watch<McpServerCubit>().state;
    final auth = context.watch<AuthBloc>().state;
    final permissions = auth is AuthAuthenticated ? auth.permissions : 0;
    // Settings and classification read the MemberSecret, so they need both.
    const mcpWork = Permissions.grantManage | Permissions.vaultManage;
    final canManageAccess = (permissions & mcpWork) == mcpWork;
    final canEdit = (permissions & Permissions.vaultManage) != 0;
    final deleting = context.watch<EditEntryCubit>().state is EditEntryLoading;
    final entry = state is McpServerLoaded ? state.server.entry : widget.entry;
    final editable = state is McpServerLoaded && !state.server.behind;
    return AppCanvasBackground(
      child: Scaffold(
        backgroundColor: AppColors.transparent,
        floatingActionButton:
            canEdit && editable && _tabs.index == 0 && !deleting
            ? Padding(
                padding: EdgeInsets.only(
                  bottom: AppFab.overlayInset(context) - AppSpacing.lg,
                  right: AppSpacing.xs,
                ),
                child: AppFab(
                  icon: Icons.edit_outlined,
                  tooltip: l10n.entryEditAction,
                  onPressed: () => _edit(state.server),
                ),
              )
            : null,
        appBar: _McpDetailAppBar(
          entry: entry,
          vaultName: _vaultName(entry.vaultId),
          tabs: _tabs,
        ),
        body: TabBarView(
          controller: _tabs,
          children: [
            _loaded(
              state,
              (loaded) => McpDetailsTab(
                state: loaded,
                canChangeSettings: canManageAccess && !loaded.server.behind,
                onDelete: canEdit && !loaded.server.behind
                    ? (onPressed: deleting ? null : _delete)
                    : null,
                padding: _padding,
              ),
            ),
            _loaded(
              state,
              (loaded) => _tools(
                loaded,
                canClassify: canManageAccess && !loaded.server.behind,
              ),
            ),
            ContextGrantsTab(
              // Access was renewed: read the cards again.
              key: ValueKey(state is McpServerLoaded ? state.accessTick : 0),
              entryId: entry.id,
              mcpVaultId: entry.vaultId,
              keyChangedGrantIds: state is McpServerLoaded
                  ? state.keyChangedGrantIds
                  : const {},
              emptyTitle: l10n.entryAgentsEmptyTitle,
              emptyHint: l10n.entryAgentsEmptyHint,
              contentPadding: _padding,
            ),
            EntryLogsTab(
              vaultId: entry.vaultId,
              entryId: entry.id,
              active: _tabs.index == _tabCount - 1,
              eventTypes: AuditEventType.mcpServerRelevant,
              contentPadding: _padding,
            ),
          ],
        ),
      ),
    );
  }

  Widget _tools(McpServerLoaded state, {required bool canClassify}) {
    final server = state.server;
    final tools = server.tools;
    if (tools == null) {
      return McpLoadError(
        kind: McpErrorKind.unverified,
        onRetry: context.read<McpServerCubit>().load,
      );
    }
    final change = server.catalogChange;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: _padding,
          sliver: SliverMainAxisGroup(
            slivers: [
              if (change != null)
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SectionLabel(
                        AppLocalizations.of(context)!.mcpCatalogPendingTitle,
                      ),
                      McpCatalogChangeCard(
                        change: change,
                        busy: state.busy,
                        onOpen: (item) => McpToolChangeSheet.show(
                          context,
                          item,
                          usedBy: context
                              .read<McpServerCubit>()
                              .agentsUsing(item)
                              .catchError((Object _) => const <String>[]),
                        ),
                        onDecide: canClassify
                            ? (approve) => _decide(server, approve)
                            : null,
                      ),
                      if (change.skippedToolCount > 0)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: AppSpacing.innerGap,
                          ),
                          child: Text(
                            AppLocalizations.of(
                              context,
                            )!.mcpToolsSkipped(change.skippedToolCount),
                            style: TextStyle(
                              color: AppColors.onSurfaceSubtle(
                                Theme.of(context).brightness,
                              ),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      const SizedBox(height: AppSpacing.section),
                      _SectionLabel(
                        AppLocalizations.of(context)!.mcpCatalogApprovedTitle,
                      ),
                    ],
                  ),
                ),
              McpToolBrowser(
                tools: tools,
                skippedToolCount: server.skippedToolCount,
                onOpen: canClassify && !state.busy
                    ? (tool) => _classify(server, tool)
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _decide(McpServer server, bool approve) async {
    final cubit = context.read<McpServerCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context)!;
    await cubit.decideCatalogChange(server, approve: approve);
    final state = cubit.state;
    if (state is! McpServerLoaded || state.error != null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            approve
                ? l10n.mcpCatalogApprovedToast
                : l10n.mcpCatalogRejectedToast,
          ),
        ),
      );
  }

  Future<void> _classify(McpServer server, McpTool tool) async {
    final cubit = context.read<McpServerCubit>();
    final choice = await McpClassificationSheet.show(context, tool);
    if (choice == null || cubit.isClosed) return;
    await cubit.classifyTool(server, tool, choice.value);
  }

  Widget _loaded(
    McpServerState state,
    Widget Function(McpServerLoaded state) builder,
  ) => switch (state) {
    McpServerLoaded() => builder(state),
    McpServerLoading() || McpServerLocked() => ListView(
      padding: _padding,
      children: const [
        SkeletonBox(height: 72),
        SizedBox(height: AppSpacing.section),
        SkeletonBox(height: 220, delay: Duration(milliseconds: 80)),
      ],
    ),
    McpServerFailed(:final kind) => McpLoadError(
      kind: kind,
      onRetry: context.read<McpServerCubit>().load,
    ),
  };
}

/// Centred message with Retry, shown instead of content that did not open.
class McpLoadError extends StatelessWidget {
  const McpLoadError({super.key, required this.kind, required this.onRetry});

  final McpErrorKind kind;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              mcpErrorMessage(l10n, kind),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(foregroundColor: AppColors.brandRed),
              child: Text(l10n.vaultRetry),
            ),
          ],
        ),
      ),
    );
  }
}

class _McpDetailAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _McpDetailAppBar({
    required this.entry,
    required this.vaultName,
    required this.tabs,
  });

  final EntryEntity entry;
  final String? vaultName;
  final TabController tabs;

  static const double _tabBarHeight = 50;
  static const double _iconSize = 28;

  @override
  Size get preferredSize =>
      const Size.fromHeight(kToolbarHeight + _tabBarHeight);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppBar(
      flexibleSpace: const AppHeaderSurface(
        showDivider: false,
        child: SizedBox.expand(),
      ),
      backgroundColor: AppColors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: AppColors.transparent,
      centerTitle: false,
      titleSpacing: 0,
      iconTheme: IconThemeData(
        color: AppColors.onSurface(Theme.of(context).brightness),
      ),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new, size: 18),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: Row(
        children: [
          SizedBox(
            width: _iconSize,
            height: _iconSize,
            child: FittedBox(child: EntryListIcon(entry: entry)),
          ),
          const SizedBox(width: AppSpacing.innerGap),
          Expanded(
            // A bar would cut a long host; Details shows it whole.
            child: AppBarTitle(
              title: isolatedSuppliedText(entry.label),
              subtitle: vaultName,
            ),
          ),
        ],
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(_tabBarHeight),
        child: SizedBox(
          height: _tabBarHeight,
          child: AppDetailTabs(
            controller: tabs,
            tabs: [
              Tab(text: l10n.entryTabDetails),
              Tab(text: l10n.mcpTabTools),
              Tab(text: l10n.vaultTabAgents),
              Tab(text: l10n.vaultTabLogs),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.innerGap),
    child: Text(
      text,
      style: TextStyle(
        color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}
