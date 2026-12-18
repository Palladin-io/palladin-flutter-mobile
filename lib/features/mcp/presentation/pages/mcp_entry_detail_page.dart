import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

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
import '../../../audit/presentation/widgets/entry_logs_tab.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../grants/presentation/widgets/context_grants_tab.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/presentation/cubit/edit_entry_cubit.dart';
import '../../../vault/presentation/pages/entry_detail_page.dart';
import '../../../vault/presentation/widgets/confirm_entry_delete.dart';
import '../../../vault/presentation/widgets/entry_form_utils.dart';
import '../../../vault/presentation/widgets/entry_list_icon.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../cubit/mcp_server_cubit.dart';
import '../mcp_format.dart';
import '../widgets/mcp_classification_sheet.dart';
import '../widgets/mcp_details_tab.dart';
import '../widgets/mcp_tool_browser.dart';

/// Detail of an MCP server Entry. Opened through [EntryDetailPage.push].
class McpEntryDetailPage extends StatelessWidget {
  const McpEntryDetailPage({
    super.key,
    required this.entry,
    this.openAgentsTab = false,
  });

  /// Presentation from the list; the page reads the current head itself.
  final EntryEntity entry;
  final bool openAgentsTab;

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
      child: _McpEntryDetailView(entry: entry, openAgentsTab: openAgentsTab),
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
  const _McpEntryDetailView({required this.entry, required this.openAgentsTab});

  final EntryEntity entry;
  final bool openAgentsTab;

  @override
  State<_McpEntryDetailView> createState() => _McpEntryDetailViewState();
}

class _McpEntryDetailViewState extends State<_McpEntryDetailView>
    with SingleTickerProviderStateMixin {
  static const _tabCount = 4;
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
    initialIndex: widget.openAgentsTab ? _agentsTabIndex : 0,
  )..addListener(() => setState(() {}));

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final cubit = context.read<EditEntryCubit>();
    if (!await confirmEntryDelete(context)) return;
    await cubit.deleteEntry(
      vaultId: widget.entry.vaultId,
      entryId: widget.entry.id,
    );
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
    return AppCanvasBackground(
      child: Scaffold(
        backgroundColor: AppColors.transparent,
        appBar: _McpDetailAppBar(
          entry: entry,
          tabs: _tabs,
          toolbarHeight: _McpDetailAppBar.toolbarHeightFor(context, entry),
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
              entryId: entry.id,
              mcpVaultId: entry.vaultId,
              emptyTitle: l10n.entryAgentsEmptyTitle,
              emptyHint: l10n.entryAgentsEmptyHint,
              contentPadding: _padding,
            ),
            EntryLogsTab(
              vaultId: entry.vaultId,
              entryId: entry.id,
              active: _tabs.index == _tabCount - 1,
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
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: _padding,
          sliver: McpToolBrowser(
            tools: tools,
            skippedToolCount: server.skippedToolCount,
            onOpen: canClassify && !state.busy
                ? (tool) => _classify(server, tool)
                : null,
          ),
        ),
      ],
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
    required this.tabs,
    required this.toolbarHeight,
  });

  final EntryEntity entry;
  final TabController tabs;
  final double toolbarHeight;

  static const double _tabBarHeight = 50;
  static const double _iconSize = 28;

  /// Tall enough for the whole host: a cut end could make a look-alike host
  /// read as a known one.
  static double toolbarHeightFor(BuildContext context, EntryEntity entry) {
    final host = entry.urlDomain;
    if (host == null || host.isEmpty) return kToolbarHeight;
    final width =
        MediaQuery.sizeOf(context).width -
        kToolbarHeight -
        _iconSize -
        AppSpacing.innerGap -
        NavigationToolbar.kMiddleSpacing;
    final painter = TextPainter(
      text: TextSpan(text: host, style: AppBarTitle.subtitleStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width > 0 ? width : 1);
    final lines = painter.computeLineMetrics().length;
    final extra = painter.height * (lines - 1) / lines;
    painter.dispose();
    return kToolbarHeight + extra;
  }

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight + _tabBarHeight);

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
      toolbarHeight: toolbarHeight,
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
            child: AppBarTitle(
              title: entry.label,
              subtitle: entry.urlDomain,
              wrapSubtitle: true,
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
