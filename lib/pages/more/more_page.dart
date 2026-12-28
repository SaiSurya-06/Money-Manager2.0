import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../categories/categories_page.dart';
import '../savings/savings_goals_page.dart';
import '../debts/debts_page.dart';
import '../../core/ai/assistant_name.dart';
import '../../core/utils/motion.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';

// Class representation of a feature in the More page
class FeatureItem {
  final String label;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final String routeName;

  FeatureItem({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    required this.routeName,
  });
}

// Provider to keep track of recently accessed features
final recentlyUsedProvider = StateNotifierProvider<RecentlyUsedNotifier, List<String>>((ref) {
  return RecentlyUsedNotifier();
});

class RecentlyUsedNotifier extends StateNotifier<List<String>> {
  RecentlyUsedNotifier() : super(['/settings', '/user-guide', 'categories']); // Initial shortcuts

  void addFeature(String routeName) {
    final current = List<String>.from(state);
    current.remove(routeName);
    current.insert(0, routeName);
    if (current.length > 3) {
      current.removeLast();
    }
    state = current;
  }
}

class MorePage extends ConsumerStatefulWidget {
  const MorePage({super.key});

  @override
  ConsumerState<MorePage> createState() => _MorePageState();
}

class _MorePageState extends ConsumerState<MorePage> {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    // List of all features available
    final assistantName = ref.watch(assistantNameProvider);
    final List<FeatureItem> allFeatures = [
      FeatureItem(
        label: 'Monthly Financial Reports',
        subtitle: 'Automated A4 income, expense & budget PDFs',
        icon: Icons.picture_as_pdf_outlined,
        routeName: '/monthly-reports',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/monthly-reports');
          context.push('/monthly-reports');
        },
      ),
      FeatureItem(
        label: 'User Guide & Help',
        subtitle: 'Learn how to use profiles, security, budgets, and goals',
        icon: Icons.menu_book_outlined,
        routeName: '/user-guide',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/user-guide');
          context.push('/user-guide');
        },
      ),
      FeatureItem(
        label: 'Settings',
        subtitle: 'Preferences & backup',
        icon: Icons.settings_outlined,
        routeName: '/settings',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/settings');
          context.push('/settings');
        },
      ),
      FeatureItem(
        label: 'Categories',
        subtitle: 'Manage P2P & types',
        icon: Icons.category_outlined,
        routeName: 'categories',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('categories');
          Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (context) => const CategoriesPage()),
          );
        },
      ),
      FeatureItem(
        label: 'Savings Goals',
        subtitle: 'Optimize targets',
        icon: Icons.track_changes,
        routeName: 'savings-goals',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('savings-goals');
          Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (context) => const SavingsGoalsPage()),
          );
        },
      ),
      FeatureItem(
        label: 'Debt Tracker',
        subtitle: 'Payoffs & rates',
        icon: Icons.money_off_csred_outlined,
        routeName: 'debt-tracker',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('debt-tracker');
          Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (context) => const DebtsPage()),
          );
        },
      ),
      FeatureItem(
        label: 'Trend Analytics',
        subtitle: 'Forecasts & metrics',
        icon: Icons.trending_up,
        routeName: '/analytics',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/analytics');
          context.push('/analytics');
        },
      ),
      FeatureItem(
        label: 'Advanced Analytics',
        subtitle: 'YoY & Timelines',
        icon: Icons.analytics_outlined,
        routeName: '/analytics-advanced',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/analytics-advanced');
          context.push('/analytics-advanced');
        },
      ),
      FeatureItem(
        label: 'Account Comparison',
        subtitle: 'Side-by-side performance comparison',
        icon: Icons.compare_arrows_outlined,
        routeName: '/account-comparison',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/account-comparison');
          context.push('/account-comparison');
        },
      ),
      FeatureItem(
        label: 'Partner Sharing',
        subtitle: 'Sync accounts & transactions with your partner',
        icon: Icons.people_outline,
        routeName: '/partner-sharing',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/partner-sharing');
          context.push('/partner-sharing');
        },
      ),
      FeatureItem(
        label: assistantName ?? 'AI Financial Assistant',
        // With a name of its own, the search still finds it by what it is.
        subtitle: assistantName == null ? 'Ask AI doubts about your finances' : 'Your AI financial assistant',
        icon: Icons.chat_bubble_outline,
        routeName: '/chatbot',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/chatbot');
          context.push('/chatbot');
        },
      ),
      FeatureItem(
        label: 'Budget Blueprint',
        subtitle: 'Get your custom budget blueprint & tips',
        icon: Icons.lightbulb_outline,
        routeName: '/budget-blueprint',
        onTap: () {
          ref.read(recentlyUsedProvider.notifier).addFeature('/budget-blueprint');
          context.push('/budget-blueprint');
        },
      ),
    ];

    // Filter features by query
    final filteredFeatures = allFeatures.where((item) {
      return item.label.toLowerCase().contains(_searchQuery) ||
          item.subtitle.toLowerCase().contains(_searchQuery);
    }).toList();

    // Get recently used items
    final recentlyUsedRoutes = ref.watch(recentlyUsedProvider);
    final recentlyUsedFeatures = recentlyUsedRoutes
        .map((route) => allFeatures.firstWhere((item) => item.routeName == route,
            orElse: () => allFeatures.first))
        .toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(flexibleSpace: const GlassBar(), title: const Text('More')),
      body: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: entranceDuration(context),
        curve: Curves.easeOutQuart,
        builder: (context, value, child) => Opacity(opacity: value, child: child),
        child: SingleChildScrollView(
          clipBehavior: Clip.none, // the hero and what scrolls up are seen through the bar
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageHero(
                padding: const EdgeInsets.only(top: 8, bottom: 24), // the shortcuts scroll to the screen's edges
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Search Input Bar
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: 'Search features...',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchController.text.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Clear',
                                  icon: const Icon(Icons.clear),
                                  onPressed: () => _searchController.clear(),
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        ),
                      ),
                    ),

                    // Recently Used section (only visible when not searching)
                    if (_searchQuery.isEmpty && recentlyUsedFeatures.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text('Recently Used', style: text.labelMedium),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: _scaled(context, 48),
                        child: ListView.separated(
                          clipBehavior: Clip.none, // the cards' shadows reach out of this strip
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: recentlyUsedFeatures.length,
                          separatorBuilder: (context, index) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final item = recentlyUsedFeatures[index];
                            return _buildRecentCard(context, item);
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // All Features list or Grid
                    Text(_searchQuery.isEmpty ? 'All Features' : 'Search Results', style: text.titleMedium),
                    const SizedBox(height: 8),

                    if (_searchQuery.isNotEmpty) ...[
                      if (filteredFeatures.isEmpty)
                        const EmptyState('No matching features found.', icon: Icons.search_off)
                      else
                        // Render filtered list of wide cards
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: EdgeInsets.zero,
                          itemCount: filteredFeatures.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final item = filteredFeatures[index];
                            return _buildWideCard(context, item);
                          },
                        )
                    ] else ...[
                      // Original Custom Premium Grid Layout: indexes of the list above, wide or two to a row
                      _buildWideCard(context, allFeatures[0]),
                      for (final (left, right) in const [(1, 2), (3, 4), (5, 6), (9, 10)]) ...[
                        const SizedBox(height: 8),
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 8,
                            children: [
                              Expanded(child: _buildSquareCard(context, allFeatures[left])),
                              Expanded(child: _buildSquareCard(context, allFeatures[right])),
                            ],
                          ),
                        ),
                      ],
                      for (final wide in const [7, 8, 11]) ...[
                        const SizedBox(height: 8),
                        _buildWideCard(context, allFeatures[wide]),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A pane of glass that opens its feature; screen readers announce it as one button, "label, description".
  Widget _featureButton(FeatureItem item, {required Widget child}) => Semantics(
        button: true,
        label: '${item.label}. ${item.subtitle}',
        excludeSemantics: true,
        onTap: item.onTap,
        child: GlassmorphismCard(
          padding: EdgeInsets.zero,
          child: InkWell(onTap: item.onTap, child: Padding(padding: const EdgeInsets.all(16), child: child)),
        ),
      );

  Widget _buildRecentCard(BuildContext context, FeatureItem item) {
    return GlassmorphismCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: item.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              IconTile(item.icon, size: 32),
              const SizedBox(width: 8),
              Text(item.label, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSquareCard(BuildContext context, FeatureItem item) {
    return _featureButton(
      item,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconTile(item.icon),
          const SizedBox(height: 12),
          ..._words(context, item),
        ],
      ),
    );
  }

  Widget _buildWideCard(BuildContext context, FeatureItem item) {
    return _featureButton(
      item,
      child: Row(
        children: [
          IconTile(item.icon),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _words(context, item),
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: AppPalette.of(context).muted, size: 24),
        ],
      ),
    );
  }

  List<Widget> _words(BuildContext context, FeatureItem item) {
    final text = Theme.of(context).textTheme;
    return [
      Text(item.label, style: text.titleSmall),
      const SizedBox(height: 4),
      Text(item.subtitle, style: text.bodySmall),
    ];
  }
}

/// Card heights grow with the system text size so large text is not cut off.
double _scaled(BuildContext context, double height) =>
    height * (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 2.0);
