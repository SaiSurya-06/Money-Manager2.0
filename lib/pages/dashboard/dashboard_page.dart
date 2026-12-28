import '../../widgets/common/analytics_load_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/transactions_provider.dart';
import '../../providers/accounts_provider.dart';
import '../transactions/quick_add_sheet.dart';
import '../analytics/trend_analytics_page.dart' show safeToSpendTodayProvider;
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/toast_notification.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/utils/motion.dart';

// Sub-widgets
import 'widgets/summary_cards.dart';
import 'widgets/chart_section.dart';
import 'widgets/calendar_widget.dart';
import 'widgets/today_summary_card.dart';
import 'widgets/credit_card_usage_card.dart';
import '../../theme/app_theme.dart';

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});

  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage> {
  final ScrollController _scrollController = ScrollController();
  // Only the add button listens to this, so reversing scroll direction does not
  // rebuild the charts and calendar (#95).
  final ValueNotifier<bool> _showFab = ValueNotifier<bool>(true);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(() {
      if (_scrollController.position.userScrollDirection == ScrollDirection.reverse) {
        _showFab.value = false;
      } else if (_scrollController.position.userScrollDirection == ScrollDirection.forward) {
        _showFab.value = true;
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _showFab.dispose();
    super.dispose();
  }

  String _getLocaleGreeting(WidgetRef ref) {
    final hour = DateTime.now().hour;
    if (hour < 12) {
      return 'good_morning'.tr(ref);
    } else if (hour < 17) {
      return 'good_afternoon'.tr(ref);
    } else {
      return 'good_evening'.tr(ref);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final analyticsState = ref.watch(analyticsProvider);
    final transactionsState = ref.watch(transactionsProvider);

    // Placeholders only before the first figures exist; a refresh updates in place (#63).
    final showSkeleton = analyticsState.isLoading && !analyticsState.hasData;

    final profile = authState.profile;
    final userName = profile?.name ?? 'User';
    final currency = profile?.preferredCurrency ?? 'USD';

    final text = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: ValueListenableBuilder<bool>(
        valueListenable: _showFab,
        builder: (context, show, child) => AnimatedOpacity(
          opacity: show ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 250),
          child: AnimatedScale(
            scale: show ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 250),
            child: child,
          ),
        ),
        // The full form opens from the Ledger's add button; the Dashboard keeps Quick add only.
        child: FloatingActionButton.extended(
          heroTag: 'quick-add',
          tooltip: 'Quick add by typing',
          onPressed: () => showQuickAddSheet(context),
          icon: const Icon(Icons.edit_note),
          label: const Text('Quick add'),
        ),
      ),
      body: AnalyticsLoadGuard(child: SafeArea(
        top: false, // the hero runs up behind the status bar
        child: Stack(
          fit: StackFit.expand,
          children: [
            RefreshIndicator(
              edgeOffset: MediaQuery.paddingOf(context).top,
              onRefresh: () async {
                // Trigger state reload
                ref.read(accountsProvider.notifier).loadAccounts();
                ref.read(transactionsProvider.notifier).loadTransactions(postDue: true);
              },
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.0, end: 1.0),
                duration: entranceDuration(context),
                curve: Curves.easeOutQuart,
                builder: (context, value, child) => Opacity(opacity: value, child: child),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PageHero(
                        // The first row stands where the other tabs have their app bar, its icons up to the edge.
                        padding: const EdgeInsets.fromLTRB(16, 4, 0, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const LogoTile(),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text('money_manager'.tr(ref), style: text.titleLarge),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => GoRouter.of(context).push('/analytics'),
                                  icon: const Icon(Icons.trending_up),
                                  tooltip: 'Trend Analytics',
                                ),
                                IconButton(
                                  onPressed: () => GoRouter.of(context).push('/settings'),
                                  icon: const Icon(Icons.settings_outlined),
                                  tooltip: 'Settings',
                                ),
                                IconButton(
                                  onPressed: () {
                                    ref.read(authProvider.notifier).logout();
                                    ToastNotification.show(context, 'Logged out successfully.');
                                  },
                                  icon: const Icon(Icons.logout),
                                  tooltip: 'Log Out',
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 16, right: 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${_getLocaleGreeting(ref)},',
                                    style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted),
                                  ),
                                  Text(
                                    userName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.titleLarge,
                                  ),
                                  const SizedBox(height: 32),
                                  SummaryCards(
                                    totalBalance: ref.watch(activeNetWorthMinorProvider) / 100,
                                    cardBalance: ref.watch(activeCardBalanceMinorProvider) / 100,
                                    monthlyIncome: analyticsState.monthlyIncome,
                                    monthlyExpenses: analyticsState.monthlyExpenses,
                                    netSavings: analyticsState.netSavings,
                                    healthScore: analyticsState.displayedHealthScore,
                                    currency: currency,
                                    isLoading: showSkeleton,
                                    safeToday: ref.watch(safeToSpendTodayProvider),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 88), // the add button floats over the last 88
                        // The hero has cleared the status bar; lists and grids below it must not add it again.
                        child: MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          child: Column(
                            children: [
                              // Today's Summary Section
                              if (!showSkeleton) ...[
                                TodaySummaryCard(
                                  todayIncome: analyticsState.todayIncome,
                                  todayExpenses: analyticsState.todayExpenses,
                                  majorExpenseCategory: analyticsState.todayMajorExpenseCategory,
                                  majorExpenseAmount: analyticsState.todayMajorExpenseAmount,
                                  majorIncomeCategory: analyticsState.todayMajorIncomeCategory,
                                  majorIncomeAmount: analyticsState.todayMajorIncomeAmount,
                                  currency: currency,
                                ),
                                const CreditCardUsageCard(),
                                const SizedBox(height: 24),
                              ],

                              // 2. Charts Section
                              ChartSection(
                                monthlyData: analyticsState.monthlyData,
                                categoryData: analyticsState.categoryData,
                                incomeCategoryData: analyticsState.incomeCategoryData,
                                personCategoryData: analyticsState.personCategoryData,
                                personIncomeCategoryData: analyticsState.personIncomeCategoryData,
                                netWorthData: analyticsState.netWorthData,
                                isLoading: showSkeleton,
                              ),
                              const SizedBox(height: 24),

                              // 3. Interactive Calendar Section
                              CalendarWidget(
                                transactions: transactionsState.transactions,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Frosts behind the clock once the page has scrolled up under it.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.paddingOf(context).top,
              child: const IgnorePointer(child: GlassBar()),
            ),
          ],
        ),
      )),
    );
  }
}
