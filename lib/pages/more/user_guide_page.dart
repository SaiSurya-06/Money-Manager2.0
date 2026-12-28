import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/toast_notification.dart';
import '../categories/categories_page.dart';
import '../savings/savings_goals_page.dart';
import '../debts/debts_page.dart';
import '../../core/utils/motion.dart';
import '../../theme/app_theme.dart';

const _guideTabs = {'/dashboard', '/transactions', '/accounts', '/budgets', '/partners', '/settings'};

/// Tabs replace each other; every other screen is pushed so Back returns to the guide (#90).
@visibleForTesting
void openGuideRoute(BuildContext context, String route) {
  final router = GoRouter.of(context);
  _guideTabs.contains(route) ? router.go(route) : router.push(route);
}

class UserGuidePage extends StatefulWidget {
  const UserGuidePage({super.key});

  @override
  State<UserGuidePage> createState() => _UserGuidePageState();
}

class _UserGuidePageState extends State<UserGuidePage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategory = 'All';
  bool _isLoading = true;
  List<Map<String, dynamic>> _guideItems = [];

  final List<String> _categories = [
    'All',
    'Security',
    'Transactions',
    'Accounts',
    'Budgets',
    'Goals',
    'Analytics',
    'Sync',
    'Settings',
    'Categories'
  ];

  @override
  void initState() {
    super.initState();
    _loadGuideData();
  }

  Future<void> _loadGuideData() async {
    try {
      final jsonString = await rootBundle.loadString('assets/user_guide.json');
      final List<dynamic> jsonList = jsonDecode(jsonString) as List<dynamic>;
      setState(() {
        _guideItems = jsonList.map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          // Parse hex color string to Color
          final colorHex = map['color'] as String;
          map['color'] = Color(int.parse(colorHex));
          // Parse icon string to IconData
          map['icon'] = _getIconData(map['icon'] as String);
          return map;
        }).toList();
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
      });
      if (mounted) {
        ToastNotification.show(context, 'Failed to load user guide: $e', isError: true);
      }
    }
  }

  IconData _getIconData(String name) {
    switch (name) {
      case 'people_outline':
        return Icons.people_outline;
      case 'lock_outline':
        return Icons.lock_outline;
      case 'call_split':
        return Icons.call_split;
      case 'import_export':
        return Icons.import_export;
      case 'credit_card_outlined':
        return Icons.credit_card_outlined;
      case 'pie_chart_outline':
        return Icons.pie_chart_outline;
      case 'track_changes':
        return Icons.track_changes;
      case 'analytics_outlined':
        return Icons.analytics_outlined;
      case 'sync':
        return Icons.sync;
      case 'settings_brightness':
        return Icons.settings_brightness;
      case 'person_pin':
        return Icons.person_pin;
      default:
        return Icons.help_outline;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    // Filter items based on category and search query
    final filteredItems = _guideItems.where((item) {
      final matchesCategory = _selectedCategory == 'All' || item['category'] == _selectedCategory;
      final matchesSearch = (item['title'] as String).toLowerCase().contains(_searchQuery.toLowerCase()) ||
          (item['summary'] as String).toLowerCase().contains(_searchQuery.toLowerCase()) ||
          (item['steps'] as List<dynamic>).any((step) => (step as String).toLowerCase().contains(_searchQuery.toLowerCase()));
      return matchesCategory && matchesSearch;
    }).toList();

    // On a low screen the keyboard would cover the search field, so the name moves into the app bar.
    final low = StandingHero.scrolls(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: low ? const Text('User Guide & Help') : null,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: entranceDuration(context),
        curve: Curves.easeOutQuart,
        builder: (context, value, child) => Opacity(opacity: value, child: child),
        child: StandingHero(
          hero: PageHero(
            padding: EdgeInsets.fromLTRB(0, low ? 0 : 8, 0, 8), // the chips scroll to the screen's edges
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: low ? null : const PageName('User Guide & Help'),
                ),
                SizedBox(height: low ? 0 : 16),

                // Search Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Search help articles...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear',
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    onChanged: (val) {
                      setState(() => _searchQuery = val);
                    },
                  ),
                ),
                const SizedBox(height: 8),

                // Category chips
                SizedBox(
                  height: math.max(48.0, MediaQuery.textScalerOf(context).scale(20) + 16),
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _categories.length,
                    itemBuilder: (context, idx) {
                      final cat = _categories[idx];
                      final isSelected = _selectedCategory == cat;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(cat),
                          // 'All' is narrower than its touch target and would stand off the page's edge.
                          labelPadding: idx == 0 ? const EdgeInsets.symmetric(horizontal: 11) : null,
                          showCheckmark: false,
                          selected: isSelected,
                          onSelected: (selected) {
                            if (selected) {
                              setState(() => _selectedCategory = cat);
                            }
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          child: Column(
            children: [
              const ScrollHairline(),

              // Guide Items List
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            if (filteredItems.isEmpty)
                              const EmptyState('No matching guide articles found.', icon: Icons.search_off)
                            else
                              ...filteredItems.map((item) {
                                final routeStr = item['route'] as String?;
                                final hasRoute = routeStr != null && routeStr.isNotEmpty;
                                return GlassmorphismCard(
                                  padding: EdgeInsets.zero,
                                  child: ExpansionTile(
                                    leading: IconTile(item['icon'] as IconData),
                                    // The tile already shows a symbol, so the emoji in front of the title stays out.
                                    title: Text((item['title'] as String).replaceFirst(RegExp(r'^\W+'), ''), style: text.titleSmall),
                                    subtitle: Text(item['summary'] as String, style: text.bodySmall),
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4, bottom: 12),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            ...(item['steps'] as List<dynamic>).map((step) {
                                              return Padding(
                                                padding: const EdgeInsets.only(bottom: 8),
                                                child: Row(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Container(
                                                      margin: const EdgeInsets.only(top: 8),
                                                      width: 4,
                                                      height: 4,
                                                      decoration: BoxDecoration(
                                                        color: palette.muted,
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 12),
                                                    Expanded(child: Text(step as String, style: text.bodyMedium)),
                                                  ],
                                                ),
                                              );
                                            }),
                                            if (hasRoute) ...[
                                              const SizedBox(height: 8),
                                              OutlinedButton.icon(
                                                onPressed: () {
                                                  if (routeStr.startsWith('/')) {
                                                    openGuideRoute(context, routeStr);
                                                  } else {
                                                    if (routeStr == 'savings-goals') {
                                                      Navigator.push(
                                                        context,
                                                        MaterialPageRoute<void>(builder: (context) => const SavingsGoalsPage()),
                                                      );
                                                    } else if (routeStr == 'categories') {
                                                      Navigator.push(
                                                        context,
                                                        MaterialPageRoute<void>(builder: (context) => const CategoriesPage()),
                                                      );
                                                    } else if (routeStr == 'debt-tracker') {
                                                      Navigator.push(
                                                        context,
                                                        MaterialPageRoute<void>(builder: (context) => const DebtsPage()),
                                                      );
                                                    }
                                                  }
                                                },
                                                icon: const Icon(Icons.open_in_new, size: 16),
                                                label: Text('Go to ${item['category']}'),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
