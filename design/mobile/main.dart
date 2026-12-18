import 'package:flutter/material.dart';
import 'package:palladin_crypto/palladin_crypto.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/router/app_router.dart';
import 'package:mobile_palladin/core/theme/app_theme.dart';
import 'package:mobile_palladin/core/theme/theme_cubit.dart';
import 'package:mobile_palladin/core/l10n/locale_cubit.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/shell/presentation/cubit/library_view_cubit.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

import 'package:mobile_palladin/core/analytics/analytics_service.dart';
import 'package:mobile_palladin/features/privacy/presentation/consent_cubit.dart';

import 'settings_adapters.dart';
import 'preview_binding.dart';
import 'phone_frame.dart';
import 'bootstrap.dart';
import 'activity_adapters.dart';
import 'guardians_adapters.dart';
import 'pairing_adapters.dart';

import 'package:mobile_palladin/core/deep_link/pending_link_route.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/approve_grant_sheet.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/grant_access_sheet.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/grant_methods_selector.dart';

import 'submission_adapters.dart';
import 'vault_adapters.dart';

/// Set when the Agent guardians fixtures (`?as=`) are active.
GuardiansPreview? guardiansPreview;

Future<void> main() async {
  PreviewBinding();
  // `methods=list|inline|chips` switches the delivery selector variant.
  GrantMethodsSelector.designLayout = GrantMethodsLayout.values.firstWhere(
    (layout) => layout.name == Uri.base.queryParameters['methods'],
    orElse: () => GrantMethodsLayout.list,
  );
  // The browser build loads a stand-in core (design/mobile/build_web.sh).
  await PalladinCrypto.init();
  guardiansPreview = prepareGuardiansPreview(Uri.base.queryParameters);
  await registerPreviewBootstrap();
  await registerVaultPreview();
  registerActivityPreview();
  await registerSettingsPreview();
  registerPairingPreview();
  if (guardiansPreview case final preview?) {
    await registerGuardiansPreview(preview);
  }
  registerSubmissionPreview();
  final auth = getIt<AuthBloc>().state;
  if (auth is AuthAuthenticated) {
    await getIt<VaultListCubit>().loadVaults(auth.privateKey);
  }
  runApp(const MobilePreviewApp());
}

class MobilePreviewApp extends StatefulWidget {
  const MobilePreviewApp({super.key, this.initialRoute});

  /// Opens a screen directly; `?route=` in the browser.
  final String? initialRoute;
  @override
  State<MobilePreviewApp> createState() => _MobilePreviewAppState();
}

class _MobilePreviewAppState extends State<MobilePreviewApp> {
  final prefs = PreviewPreferences();
  final navigatorKey = GlobalKey<NavigatorState>();
  late final router = createRouter(
    getIt<AuthBloc>(),
    navigatorKey: navigatorKey,
    pendingLink: PendingLinkRoute(),
  );

  @override
  void initState() {
    super.initState();
    // Simulates an opened approval link; with `screen=unlock` it resumes
    // after unlocking, like a native app link.
    final pairingId = previewPairingIds[Uri.base.queryParameters['pairing']];
    if (pairingId != null) router.go(AppRoutes.agentPairing(pairingId));
    final route = widget.initialRoute ?? Uri.base.queryParameters['route'];
    if (route != null) router.go(route);
    // `inbox` opens the Inbox; `submission=new|update` simulates a push tap
    // that lands on the review screen above the Inbox.
    final params = Uri.base.queryParameters;
    if (params.containsKey('inbox') || params.containsKey('submission')) {
      router.go('/inbox');
    }
    // `sheet=grant-access` opens Grant access from the Work Vault Agents tab;
    // `sheet=approve` opens the Claude Code request for the Palladin
    // extension and Hermes above the Inbox.
    switch (params['sheet']) {
      case 'grant-access':
        router.go(AppRoutes.vaultAgents('vault-work'));
        _showAfterFirstFrame(
          (context) =>
              GrantAccessSheet.show(context, const GrantForVault('vault-work')),
        );
      case 'approve':
        router.go('/inbox');
        _showAfterFirstFrame(
          (context) =>
              ApproveGrantSheet.show(context, activityPreview.pending.first),
        );
      default:
        if ((params['sheet'], route, guardiansPreview) case (
          final sheet?,
          final route?,
          final preview?,
        )) {
          Future<void>.delayed(const Duration(milliseconds: 600), () {
            final context = router.routerDelegate.navigatorKey.currentContext;
            if (context != null && context.mounted) {
              openPreviewSheet(context, preview, sheet, route);
            }
          });
        }
    }
    final submission = params['submission'];
    if (submission != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) =>
            router.push(AppRoutes.submissionReview('submission-$submission')),
      );
    }
  }

  /// Detail pages may not exist for the next person; tabs always do.
  void _onViewerSwitched() {
    final path = router.routerDelegate.currentConfiguration.uri.path;
    router.go(path.startsWith('/agents') ? AppRoutes.agents : path);
  }

  void _showAfterFirstFrame(void Function(BuildContext context) show) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = navigatorKey.currentContext;
      if (context != null) show(context);
    });
  }

  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MultiBlocProvider(
    providers: [
      BlocProvider(
        create: (_) => ConsentCubit(
          MemoryConsentRemoteDataSource(),
          AnalyticsService.instance,
        )..bind('demo-user', 'en'),
      ),
      BlocProvider<AuthBloc>.value(value: getIt<AuthBloc>()),
      BlocProvider(create: (_) => LibraryViewCubit(prefs)),
      BlocProvider(create: (_) => ThemeCubit(prefs, initial: prefs.theme)),
      BlocProvider(create: (_) => LocaleCubit(prefs, initial: prefs.language)),
    ],
    child: Builder(
      builder: (context) => MaterialApp.router(
        title: 'Palladin · Mobile design',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light().copyWith(platform: TargetPlatform.iOS),
        darkTheme: AppTheme.dark().copyWith(platform: TargetPlatform.iOS),
        themeMode: context.watch<ThemeCubit>().state,
        locale: context.watch<LocaleCubit>().state,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (context, child) =>
            _PreviewHost(onViewerSwitched: _onViewerSwitched, child: child!),
      ),
    ),
  );
}

/// Phone frame sized by `phone=small|large` and `scale=`, with the guardian
/// fixtures' person switch beside it.
class _PreviewHost extends StatelessWidget {
  const _PreviewHost({required this.onViewerSwitched, required this.child});

  final VoidCallback onViewerSwitched;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final params = Uri.base.queryParameters;
    final frame = PreviewPhoneFrame(
      size: switch (params['phone']) {
        'small' => const Size(320, 568),
        'large' => const Size(430, 932),
        _ => PreviewPhoneFrame.screenSize,
      },
      textScale: double.tryParse(params['scale'] ?? '') ?? 1,
      child: child,
    );
    final preview = guardiansPreview;
    if (preview == null) return frame;
    return Stack(
      children: [
        Positioned.fill(child: frame),
        Positioned(
          left: 16,
          top: 16,
          // Keeps browser focus inside the phone before its first layout.
          child: ExcludeFocus(
            child: GuardiansViewerSwitch(
              preview: preview,
              onSwitched: onViewerSwitched,
            ),
          ),
        ),
      ],
    );
  }
}
