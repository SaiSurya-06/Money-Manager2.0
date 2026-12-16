import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/analytics_provider.dart';

/// Reports a failed analytics load over [child]. Before anything has loaded it
/// replaces [child], so zeros and default scores are never shown as data (#29).
class AnalyticsLoadGuard extends ConsumerWidget {
  const AnalyticsLoadGuard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (error, hasData) =
        ref.watch(analyticsProvider.select((s) => (s.errorMessage, s.hasData)));
    if (error == null) return child;
    final notice = Material(
      color: Theme.of(context).colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(12),
      child: ListTile(
        leading: const Icon(Icons.error_outline),
        title: Text(hasData ? '$error Showing the last figures that loaded.' : error),
        subtitle: const Text('The health score is unavailable.'),
        trailing: TextButton(
          onPressed: () => ref.read(analyticsProvider.notifier).refreshAnalytics(),
          child: const Text('Retry'),
        ),
      ),
    );
    if (!hasData) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: notice));
    }
    return Stack(children: [
      child,
      Positioned(left: 12, right: 12, bottom: 12, child: notice),
    ]);
  }
}
