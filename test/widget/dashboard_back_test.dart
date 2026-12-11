import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:money_manager/widgets/navigation/dashboard_exit_guard.dart';

void main() {
  testWidgets('Back pops shell pages and overlays before Dashboard exit',
      (tester) async {
    final activityCalls = <String>[];
    var authenticated = true;
    final backOwnership = <bool>[];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.detached));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const activityChannel = MethodChannel('com.example.money_manager/activity');
    messenger.setMockMethodCallHandler(activityChannel, (call) async {
      activityCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
        backOwnership.add(call.arguments as bool);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(activityChannel, null);
    });

    final router = GoRouter(
      initialLocation: '/dashboard',
      redirect: (context, state) {
        if (!authenticated && state.uri.path != '/login') return '/login';
        if (authenticated && state.uri.path == '/login') return '/dashboard';
        return null;
      },
      routes: [
        GoRoute(
          path: '/login',
          builder: (_, __) => const Scaffold(body: Text('PIN screen')),
        ),
        GoRoute(
          path: '/detail',
          builder: (_, __) => const Scaffold(body: Text('Transaction details')),
        ),
        GoRoute(
          path: '/draft',
          builder: (_, __) => const PopScope<void>(
            canPop: false,
            child: Scaffold(body: Text('Unsaved draft')),
          ),
        ),
        ShellRoute(
          builder: (_, state, child) => DashboardExitGuard(
            atDashboard: state.uri.path == '/dashboard',
            isAuthenticated: () => authenticated,
            child: child,
          ),
          routes: [
            GoRoute(
              path: '/dashboard',
              builder: (context, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (_) => const Text('Open sheet'),
                  ),
                  child: const Text('Dashboard'),
                ),
              ),
            ),
            for (final route in ['accounts', 'ledger', 'money-map', 'more'])
              GoRoute(
                path: '/$route',
                builder: (_, __) => Scaffold(body: Text(route)),
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      theme: ThemeData(platform: TargetPlatform.android),
      routerConfig: router,
    ));
    await tester.pumpAndSettle();

    Future<void> back() async {
      expect(backOwnership.last, isTrue,
          reason: 'Android must still route Back to Flutter');
      await messenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec
            .encodeMethodCall(const MethodCall('popRoute')),
        null,
      );
      await tester.pumpAndSettle();
    }

    await back();
    expect(find.text('Do you want to exit the app?'), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();

    for (final destination in ['/accounts', '/ledger', '/money-map', '/more']) {
      router.go(destination);
      await tester.pumpAndSettle();
    }
    await back();
    expect(find.text('Dashboard'), findsOneWidget);

    router.go('/ledger');
    await tester.pumpAndSettle();
    router.push<void>('/detail');
    await tester.pumpAndSettle();
    await back();
    expect(find.text('ledger'), findsOneWidget);
    router.push<void>('/draft');
    await tester.pumpAndSettle();
    await back();
    expect(find.text('Unsaved draft'), findsOneWidget);
    expect(find.text('Do you want to exit the app?'), findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    await back();
    expect(find.text('Dashboard'), findsOneWidget);

    await tester.tap(find.text('Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Open sheet'), findsOneWidget);
    await back();
    expect(find.text('Open sheet'), findsNothing);

    final confirmation = find.text('Do you want to exit the app?');
    expect(confirmation, findsNothing);
    await back();
    expect(confirmation, findsOneWidget);
    await back();
    await back();
    expect(confirmation, findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(confirmation, findsNothing);
    expect(activityCalls, isEmpty);
    await back();
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(activityCalls, ['finishActivity']);

    router.go('/ledger');
    await tester.pumpAndSettle();
    authenticated = false;
    router.refresh();
    await tester.pumpAndSettle();
    expect(find.text('PIN screen'), findsOneWidget);
    expect(backOwnership.last, isFalse);
    expect(router.canPop(), isFalse);
    expect(confirmation, findsNothing);
  });
}
