import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glass_sheet.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/animated_counter.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/skeleton_loader.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/transactions_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/analytics_provider.dart';
import '../../../models/category.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../transactions/transaction_form.dart';
import 'package:intl/intl.dart';
import '../../../theme/app_theme.dart';
import '../../analytics/widgets/overview_tab.dart' show safeTodayNote;

/// The health score bands every screen uses, so one score has one label and colour (MISS-4).
({String label, Color color}) healthScoreBand(double? score) {
  if (score == null) return (label: 'Unavailable', color: Colors.grey);
  if (score >= 85) return (label: 'Excellent', color: Colors.greenAccent);
  if (score >= 70) return (label: 'Good', color: Colors.tealAccent);
  if (score >= 50) return (label: 'Fair', color: Colors.orangeAccent);
  return (label: 'Critical', color: AppColors.expense);
}

class SummaryCards extends ConsumerStatefulWidget {
  final double totalBalance;

  /// Negative while the credit cards are owed something; net worth leaves it out.
  final double cardBalance;
  final double monthlyIncome;
  final double monthlyExpenses;
  final double netSavings;
  final double? healthScore;
  final String currency;
  final bool isLoading;

  /// Safe to Spend Today (safeToSpendTodayProvider), the lead figure above the net worth when given.
  final ({double amount, bool hasLimit, bool capped})? safeToday;

  const SummaryCards({
    super.key,
    required this.totalBalance,
    this.cardBalance = 0,
    required this.monthlyIncome,
    required this.monthlyExpenses,
    required this.netSavings,
    required this.healthScore,
    required this.currency,
    required this.isLoading,
    this.safeToday,
  });

  @override
  ConsumerState<SummaryCards> createState() => _SummaryCardsState();
}

class _SummaryCardsState extends ConsumerState<SummaryCards> {
  bool _isNetWorthVisible = false;

  Future<void> _toggleNetWorthVisibility() async {
    if (_isNetWorthVisible) {
      setState(() {
        _isNetWorthVisible = false;
      });
      return;
    }

    if (ref.read(authProvider).netWorthRevealed) {
      setState(() {
        _isNetWorthVisible = true;
      });
      return;
    }

    final authState = ref.read(authProvider);
    final authNotifier = ref.read(authProvider.notifier);

    bool authenticated = false;

    // 1. Try Biometrics if enabled and available
    if (authState.profile?.biometricEnabled == true && authState.isBiometricAvailable) {
      authenticated = await authNotifier.authenticateBiometrically();
    }

    // 2. Fallback to PIN dialog if not authenticated
    if (!authenticated) {
      if (!mounted) return;
      final pinVerified = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => PinVerificationDialog(
          onVerify: (pin) async {
            return await authNotifier.verifyPin(pin, authenticateSession: false);
          },
        ),
      );
      authenticated = pinVerified ?? false;
    }

    if (authenticated) {
      authNotifier.revealNetWorth();
      if (!mounted) return;
      setState(() {
        _isNetWorthVisible = true;
      });
    }
  }

  Widget _buildHealthScoreGauge(double? score) {
    final color = AppPalette.of(context).state(healthScoreBand(score).color);
    return SizedBox(
      width: 56,
      height: 56,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CircularProgressIndicator(
            value: (score ?? 0) / 100.0,
            strokeWidth: 4,
            strokeAlign: CircularProgressIndicator.strokeAlignInside,
            backgroundColor: color.withValues(alpha: 0.15),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
          Center(
            child: Text(
              score?.toStringAsFixed(0) ?? '--',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ],
      ),
    );
  }

  /// The page's lead figure, straight on the hero.
  Widget _safeToSpend(({double amount, bool hasLimit, bool capped}) safe, String? note) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('SAFE TO SPEND TODAY', overflow: TextOverflow.ellipsis, style: text.labelMedium),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            // No budget or plan: there is no allowance to show, and 0 would read as none left.
            safe.hasLimit ? CurrencyFormatter.format(safe.amount, widget.currency) : 'Set a budget to see this',
            style: safe.hasLimit
                ? text.displayMedium?.copyWith(color: safe.amount < 0 ? palette.expense : null)
                : text.headlineMedium,
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodySmall),
        ],
      ],
    );
  }

  /// One of the month's three amounts.
  Widget _monthAmount(IconData icon, Color color, String label, double value,
      {Color? valueColor, VoidCallback? onTap}) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 16),
                  const SizedBox(width: 4),
                  Text(label, style: text.labelMedium),
                ],
              ),
              const SizedBox(height: 4),
              AnimatedCounter(
                value: value,
                style: text.titleMedium!.copyWith(color: valueColor),
                formatter: (val) => CurrencyFormatter.format(val, widget.currency),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Figures that loaded without a score mean there are no records yet, not a failure (AN-14).
    final loaded = ref.watch(analyticsProvider.select((s) => s.hasData && s.errorMessage == null));
    final noRecords = widget.healthScore == null && loaded;
    final safe = widget.safeToday;
    // Nothing or less than nothing left today gets the same reason Trend Analytics gives under it.
    final note = safe != null && safe.hasLimit && safe.amount <= 0
        ? safeTodayNote(safe.amount, hasLimit: true, capped: safe.capped).subtitle
        : null;
    if (widget.isLoading) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLoader(width: 240, height: 64),
          SizedBox(height: 24),
          SkeletonLoader(height: 144),
          SizedBox(height: 8),
          SkeletonLoader(height: 80),
        ],
      );
    }

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final surplus = widget.netSavings >= 0;
    final divider = SizedBox(height: 32, child: VerticalDivider(width: 1, color: palette.line));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (safe != null) ...[
          _safeToSpend(safe, note),
          const SizedBox(height: 24),
        ],
        GlassmorphismCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('NET WORTH', style: text.labelMedium),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 56, // the ring's height, so the two halves share their lines
                      child: Row(
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: _isNetWorthVisible
                                  ? AnimatedCounter(
                                      value: widget.totalBalance,
                                      style: text.headlineMedium!,
                                      formatter: (val) => CurrencyFormatter.format(val, widget.currency),
                                    )
                                  : Text('••••••', style: text.headlineMedium),
                            ),
                          ),
                          IconButton(
                            tooltip: _isNetWorthVisible ? 'Hide net worth' : 'Show net worth',
                            icon: Icon(
                              _isNetWorthVisible ? Icons.visibility_off : Icons.visibility,
                              color: palette.muted,
                              size: 20,
                            ),
                            onPressed: _toggleNetWorthVisibility,
                          ),
                        ],
                      ),
                    ),
                    if (_isNetWorthVisible && widget.cardBalance < 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        'After card dues: ${CurrencyFormatter.format(widget.totalBalance + widget.cardBalance, widget.currency)}',
                        style: text.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          surplus ? Icons.trending_up : Icons.trending_down,
                          color: surplus ? palette.income : palette.expense,
                          size: 16,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            surplus ? 'Surplus this month' : 'Deficit this month',
                            style: text.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: Column(
                  children: [
                    Text('HEALTH SCORE', textAlign: TextAlign.center, style: text.labelMedium),
                    const SizedBox(height: 8),
                    _buildHealthScoreGauge(widget.healthScore),
                    const SizedBox(height: 8),
                    Text(
                      noRecords ? 'Add income and spending to get a score' : healthScoreBand(widget.healthScore).label,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(color: palette.ink),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        GlassmorphismCard(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // Three equal columns, as wide as the longest amount needs. When that is too much, all three shrink together.
          child: LayoutBuilder(
            builder: (context, box) => FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: IntrinsicWidth(
                  child: Row(
                    children: [
                      _monthAmount(Icons.arrow_downward, palette.income, 'INCOME', widget.monthlyIncome,
                          onTap: () => _showTransactionsSheet(context, 'income')),
                      divider,
                      _monthAmount(Icons.arrow_upward, palette.expense, 'EXPENSES', widget.monthlyExpenses,
                          onTap: () => _showTransactionsSheet(context, 'expense')),
                      divider,
                      _monthAmount(Icons.savings_outlined, palette.muted, 'NET FLOW', widget.netSavings,
                          valueColor: surplus ? palette.income : palette.expense),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _showTransactionsSheet(BuildContext context, String type) {
    final txsState = ref.read(transactionsProvider);
    final categoriesState = ref.read(categoriesProvider);
    final accountsState = ref.read(accountsProvider);

    final now = DateTime.now();
    final currentYear = now.year;
    final currentMonth = now.month;

    // The rows that make up the header total: no split parts, card bills or goal moves (AN-05).
    final filtered = txsState.transactions.where((tx) {
      if (tx.parentId != null || tx.isInternal) return false;
      if (tx.type != type) return false;
      return tx.date.year == currentYear && tx.date.month == currentMonth;
    }).toList();

    filtered.sort((a, b) => b.date.compareTo(a.date));

    final categoryMap = {for (var c in categoriesState.categories) c.id ?? 0: c};
    final accountMap = {for (var a in accountsState.accounts) a.id ?? 0: a.name};

    final totalAmount = type == 'income' ? widget.monthlyIncome : widget.monthlyExpenses;
    final titleLabel = type == 'income' ? 'Income Transactions' : 'Expense Transactions';
    final formattedMonth = DateFormat('MMMM yyyy').format(now);

    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final text = Theme.of(context).textTheme;
        final palette = AppPalette.of(context);
        final themeColor = type == 'income' ? palette.income : palette.expense;
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titleLabel, style: text.titleLarge),
                  const SizedBox(height: 4),
                  Text(formattedMonth, style: text.bodySmall),
                  const SizedBox(height: 16),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      CurrencyFormatter.format(totalAmount, widget.currency),
                      style: text.displaySmall?.copyWith(color: themeColor),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Expanded(
                    child: filtered.isEmpty
                        ? const EmptyState('No transactions recorded this month.', icon: Icons.receipt_long_outlined)
                        : ListView.separated(
                            controller: scrollController,
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, indent: 56),
                            itemBuilder: (context, index) {
                              final tx = filtered[index];
                              final cat = categoryMap[tx.categoryId] ?? const Category(name: 'Uncategorized', icon: 'category', color: '757575', isDefault: false, type: 'both');
                              final accountName = accountMap[tx.accountId] ?? 'Unknown Account';
                              final catColor = Color(int.tryParse('0xFF${cat.color}') ?? 0xFF757575);

                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                                leading: IconTile(CategoryIconHelper.getIcon(cat.icon), color: catColor),
                                title: Text(tx.title, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${cat.name} · $accountName · ${DateFormat('MMM dd').format(tx.date)}',
                                      style: text.bodySmall,
                                    ),
                                    if (tx.note != null && tx.note!.trim().isNotEmpty)
                                      Text(
                                        tx.note!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodySmall?.copyWith(fontStyle: FontStyle.italic),
                                      ),
                                  ],
                                ),
                                trailing: Text(
                                  '${type == 'expense' ? '-' : '+'}${CurrencyFormatter.format(tx.amount, widget.currency)}',
                                  style: text.titleMedium?.copyWith(color: themeColor),
                                ),
                                onTap: () {
                                  Navigator.pop(context);
                                  showGlassSheet<void>(
                                    context: context,
                                    isScrollControlled: true,
                                    builder: (context) => TransactionForm(transaction: tx),
                                  );
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class PinVerificationDialog extends StatefulWidget {
  final Future<bool> Function(String) onVerify;
  const PinVerificationDialog({super.key, required this.onVerify});

  @override
  State<PinVerificationDialog> createState() => _PinVerificationDialogState();
}

class _PinVerificationDialogState extends State<PinVerificationDialog> {
  String _pin = '';
  final int _pinLength = 4;
  bool _isError = false;

  void _onKeypadTap(String key) {
    if (_pin.length >= _pinLength) return;
    setState(() {
      _pin += key;
      _isError = false;
    });

    if (_pin.length == _pinLength) {
      _verify();
    }
  }

  void _onBackspace() {
    if (_pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _isError = false;
    });
  }

  Future<void> _verify() async {
    final success = await widget.onVerify(_pin);
    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _pin = '';
        _isError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return Dialog(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Enter PIN', style: text.headlineSmall),
            const SizedBox(height: 8),
            Text(
              _isError ? 'Incorrect PIN. Try again.' : 'Enter your PIN to show Net Worth',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: _isError ? palette.expense : palette.muted),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_pinLength, (index) {
                final active = index < _pin.length;
                return Container(
                  width: 12,
                  height: 12,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active ? AppColors.gold : palette.well,
                    border: Border.all(color: active ? AppColors.gold : palette.muted),
                  ),
                );
              }),
            ),
            const SizedBox(height: 24),
            // Numeric Keypad
            Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildKey('1'),
                    _buildKey('2'),
                    _buildKey('3'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildKey('4'),
                    _buildKey('5'),
                    _buildKey('6'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildKey('7'),
                    _buildKey('8'),
                    _buildKey('9'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    SizedBox.square(
                      dimension: 64,
                      child: IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(false),
                      ),
                    ),
                    _buildKey('0'),
                    SizedBox.square(
                      dimension: 64,
                      child: IconButton(
                        tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                        icon: const Icon(Icons.backspace_outlined),
                        onPressed: _onBackspace,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKey(String digit) {
    return Material(
      color: AppPalette.of(context).well,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _onKeypadTap(digit),
        child: SizedBox.square(
          dimension: 64,
          child: Center(child: Text(digit, style: Theme.of(context).textTheme.headlineMedium)),
        ),
      ),
    );
  }
}
