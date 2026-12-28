import 'dart:async';
import 'widgets/navigation/dashboard_exit_guard.dart';
import 'widgets/common/route_not_found_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'core/backup/drive_backup.dart';
import 'core/theme/app_theme.dart';
import 'core/services/monthly_pdf_report_service.dart';
import 'core/utils/app_logger.dart';
import 'providers/auth_provider.dart';
import 'providers/day_rollover.dart';

import 'widgets/navigation/scaffold_with_bottom_nav_bar.dart';
import 'widgets/common/drive_outcome.dart';
import 'widgets/common/privacy_cover.dart';
import 'core/utils/once_per_profile.dart';

// Pages
import 'pages/more/budget_blueprint_page.dart';
import 'pages/auth/pin_setup_page.dart';
import 'pages/auth/login_page.dart';
import 'pages/dashboard/dashboard_page.dart';
import 'pages/accounts/accounts_page.dart';
import 'pages/transactions/transactions_page.dart';
import 'pages/budgets/budgets_page.dart';
import 'pages/more/more_page.dart';
import 'pages/more/user_guide_page.dart';
import 'pages/more/chatbot_page.dart';
import 'pages/more/ai_connection_page.dart';
import 'pages/more/monthly_reports_page.dart';
import 'pages/settings/settings_page.dart';
import 'pages/analytics/trend_analytics_page.dart';
import 'pages/analytics/analytics_advanced_page.dart';
import 'pages/accounts/account_comparison_page.dart';
import 'pages/partners/partners_page.dart';
import 'pages/partners/partner_detail_page.dart';
import 'models/account.dart';
import 'theme/app_theme.dart';

final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<NavigatorState> _shellNavigatorKey = GlobalKey<NavigatorState>();

class _RouterNotifier extends ChangeNotifier {
  void update() {
    notifyListeners();
  }
}

class MoneyManagerApp extends ConsumerStatefulWidget {
  const MoneyManagerApp({super.key});

  @override
  ConsumerState<MoneyManagerApp> createState() => _MoneyManagerAppState();
}

class _MoneyManagerAppState extends ConsumerState<MoneyManagerApp>
    with WidgetsBindingObserver {
  late final _RouterNotifier _routerNotifier;
  late final GoRouter _router;
  final _reportCatchUp = OncePerProfile();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(dayRolloverProvider); // records the day the app started
    _routerNotifier = _RouterNotifier();
    _router = GoRouter(
      navigatorKey: _rootNavigatorKey,
      initialLocation: '/dashboard',
      refreshListenable: _routerNotifier,
      redirect: (context, state) {
        final authState = ref.read(authProvider);
        final status = authState.status;
        final isLoggingIn = state.matchedLocation == '/login' ||
            state.matchedLocation == '/pin-setup';

        if (status == AuthStatus.undetermined) {
          return null; // Show nothing or loading spinner
        }

        if (status == AuthStatus.pinSetupRequired) {
          return state.matchedLocation == '/pin-setup' ? null : '/pin-setup';
        }

        if (status == AuthStatus.unauthenticated) {
          return state.matchedLocation == '/login' ? null : '/login';
        }

        // If authenticated but trying to go to login pages, redirect to dashboard
        if (status == AuthStatus.authenticated && isLoggingIn) {
          return '/dashboard';
        }

        return null;
      },
      errorBuilder: (context, state) => const RouteNotFoundPage(),
      routes: [
        GoRoute(
          path: '/pin-setup',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const PinSetupPage(),
        ),
        GoRoute(
          path: '/login',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const LoginPage(),
        ),
        GoRoute(
          path: '/analytics',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const TrendAnalyticsPage(),
        ),
        GoRoute(
          path: '/analytics-advanced',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const AnalyticsAdvancedPage(),
        ),
        GoRoute(
          path: '/user-guide',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const UserGuidePage(),
        ),
        GoRoute(
          path: '/account-comparison',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const AccountComparisonPage(),
        ),
        GoRoute(
          path: '/partner-sharing',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const PartnersPage(),
        ),
        GoRoute(
          path: '/partner-sharing/account-detail',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) {
            final account = state.extra;
            // Opened without an account (a saved or typed link): go to the partner list instead.
            if (account is! Account) return const PartnersPage();
            return PartnerDetailPage(account: account);
          },
        ),
        GoRoute(
          path: '/chatbot',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const ChatbotPage(),
        ),
        GoRoute(
          path: '/ai-connection',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const AiConnectionPage(),
        ),
        GoRoute(
          path: '/budget-blueprint',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const BudgetBlueprintPage(),
        ),
        GoRoute(
          path: '/monthly-reports',
          parentNavigatorKey: _rootNavigatorKey,
          builder: (context, state) => const MonthlyReportsPage(),
        ),
        
        // Shell navigation for main pages
        ShellRoute(
          navigatorKey: _shellNavigatorKey,
          builder: (context, state, child) {
            return DashboardExitGuard(
              atDashboard: state.uri.path == '/dashboard',
              isAuthenticated: () =>
                  mounted && ref.read(authProvider).status == AuthStatus.authenticated,
              child: ScaffoldWithBottomNavBar(child: child),
            );
          },
          routes: [
            GoRoute(
              path: '/dashboard',
              pageBuilder: (context, state) => NoTransitionPage(
                key: state.pageKey,
                child: const DashboardPage(),
              ),
            ),
            GoRoute(
              path: '/transactions',
              pageBuilder: (context, state) => NoTransitionPage(
                key: state.pageKey,
                child: const TransactionsPage(),
              ),
            ),
            GoRoute(
              path: '/accounts',
              pageBuilder: (context, state) => NoTransitionPage(
                key: state.pageKey,
                child: const AccountsPage(),
              ),
            ),
            GoRoute(
              path: '/budgets',
              pageBuilder: (context, state) => NoTransitionPage(
                key: state.pageKey,
                child: const BudgetsPage(),
              ),
            ),
            GoRoute(
              path: '/partners',
              pageBuilder: (context, state) => NoTransitionPage(
                key: state.pageKey,
                child: const MorePage(),
              ),
            ),
            GoRoute(
              path: '/settings',
              pageBuilder: (context, state) => NoTransitionPage(
                key: state.pageKey,
                child: const SettingsPage(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final auth = ref.read(authProvider.notifier);
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      auth.appBackgrounded();
      if (state == AppLifecycleState.paused) unawaited(DriveBackup.instance.run(leaving: true));
    } else if (state == AppLifecycleState.resumed) {
      auth.appResumed();
      if (ref.read(authProvider).status == AuthStatus.authenticated) {
        ref.read(dayRolloverProvider).onResumed();
      }
    }
  }

  /// The daily Drive backup, once the dashboard has loaded. Silent unless another phone stored
  /// newer data, which only the user can decide about.
  Future<void> _driveBackup() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    final outcome = await DriveBackup.instance.run();
    final context = _rootNavigatorKey.currentContext;
    if (context == null || !context.mounted || ref.read(authProvider).status != AuthStatus.authenticated) return;
    await showDriveOutcome(context, outcome, quiet: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    _routerNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ledgerCurrencyProvider); // keeps the display currency in step with the ledger
    final authState = ref.watch(authProvider);

    // Listen to changes to authProvider and notify the router notifier on status change
    ref.listen<AuthState>(authProvider, (previous, next) {
      if (previous?.status != next.status || previous?.profile?.id != next.profile?.id) {
        _routerNotifier.update();
      }
      if (previous?.status != AuthStatus.authenticated && next.status == AuthStatus.authenticated) {
        // The app may have locked on resume after a day change; reload once it is unlocked (#93).
        ref.read(dayRolloverProvider).onResumed();
        unawaited(_driveBackup());
      }
      final catchUpProfile = next.profile?.id;
      // Once per profile, not once per process: a second profile also gets its reports.
      if (next.status == AuthStatus.authenticated &&
          catchUpProfile != null &&
          _reportCatchUp.begin(catchUpProfile)) {
        // Wait for the dashboard to load and settle before the reports are prepared (#70).
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          await Future<void>.delayed(const Duration(seconds: 6));
          final current = ref.read(authProvider);
          if (!mounted ||
              current.status != AuthStatus.authenticated ||
              current.profile?.id != catchUpProfile) {
            _reportCatchUp.retry(catchUpProfile);
            return;
          }
          unawaited(MonthlyPdfReportService.instance.checkAndGeneratePreviousMonthReports(catchUpProfile,
              current.profile?.preferredCurrency ?? 'USD')
              .catchError((Object error, StackTrace stack) {
            _reportCatchUp.retry(catchUpProfile);
            AppLogger.w('Monthly report catch-up failed', tag: 'Startup');
          }));
        });
      }
    });

    // Dynamic theme selection
    final themePref = authState.profile?.themePreference ?? 'dark';
    final themeMode = themePref == 'light' ? ThemeMode.light : ThemeMode.dark;

    if (authState.status == AuthStatus.undetermined) {
      return MaterialApp(
        title: 'Money Manager',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: authState.errorMessage == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(authState.errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: ref.read(authProvider.notifier).checkProfile,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      );
    }

    return MaterialApp.router(
      title: 'Money Manager',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: _router,
      builder: (context, child) => PrivacyCover(child: child),
    );
  }
}



