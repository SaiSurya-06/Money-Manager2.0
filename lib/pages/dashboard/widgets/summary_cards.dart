import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/common/glassmorphism_card.dart';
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
  final double monthlyIncome;
  final double monthlyExpenses;
  final double netSavings;
  final double? healthScore;
  final String currency;
  final bool isLoading;

  /// Safe to Spend Today (safeToSpendTodayProvider), shown under the net worth when given.
  final ({double amount, bool hasLimit, bool capped})? safeToday;

  const SummaryCards({
    super.key,
    required this.totalBalance,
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
    final color = healthScoreBand(score).color;
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CircularProgressIndicator(
            value: (score ?? 0) / 100.0,
            strokeWidth: 4.5,
            backgroundColor: color.withValues(alpha: 0.15),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
          Text(
            score?.toStringAsFixed(0) ?? '--',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              ),
          ),
        ],
      ),
    );
  }

  /// The net worth card's contents: with Safe to Spend Today, the net worth centred above a divider and
  /// Safe to Spend Today below it at its own height; without it, spread over the card as before.
  Widget _netWorthLayout(({double amount, bool hasLimit, bool capped})? safe, String? note, List<Widget> netWorth) {
    if (safe == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: netWorth,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: netWorth,
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Divider(color: Colors.white24, height: 1, thickness: 1),
        ),
        Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'SAFE TO SPEND TODAY',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.5),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    // No budget or plan: there is no allowance to show, and 0 would read as none left.
                    safe.hasLimit ? CurrencyFormatter.format(safe.amount, widget.currency) : 'Set a budget to see this',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: safe.hasLimit ? 22 : 12,
                      fontWeight: safe.hasLimit ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: 2),
                Text(note, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600)),
              ],
            ],
        ),
      ],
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
    // Both top cards share one height, grown with the text size; Safe to Spend Today needs more room.
    final topHeight = (safe == null ? 140.0 : (note == null ? 204.0 : 230.0)) *
        (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 2.0);
    if (widget.isLoading) {
      return Column(
        children: [
          Row(
            children: [
              Expanded(flex: 3, child: SkeletonLoader(height: topHeight, borderRadius: 24)),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: SkeletonLoader(height: topHeight, borderRadius: 24)),
            ],
          ),
          const SizedBox(height: 12),
          const Row(
            children: [
              Expanded(child: SkeletonLoader(height: 90, borderRadius: 16)),
              SizedBox(width: 12),
              Expanded(child: SkeletonLoader(height: 90, borderRadius: 16)),
              SizedBox(width: 12),
              Expanded(child: SkeletonLoader(height: 90, borderRadius: 16)),
            ],
          )
        ],
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        // Row 1: Net Worth Card & Health Score Card
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Net Worth Card (2x1 column equivalent)
            Expanded(
              flex: 3,
              child: Container(
                height: topHeight,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(
                    colors: [AppColors.expense, AppColors.gold],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.expense.withValues(alpha: 0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                padding: const EdgeInsets.only(left: 20, right: 20, top: 16, bottom: 14),
                child: _netWorthLayout(safe, note, [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'NET WORTH',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                            ),
                        ),
                        IconButton(
                          tooltip: _isNetWorthVisible ? 'Hide net worth' : 'Show net worth',
                          icon: Icon(
                            _isNetWorthVisible ? Icons.visibility_off : Icons.visibility,
                            color: Colors.white70,
                            size: 18,
                          ),
                          onPressed: _toggleNetWorthVisibility,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: _isNetWorthVisible
                          ? FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: AnimatedCounter(
                                value: widget.totalBalance,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  ),
                                formatter: (val) => CurrencyFormatter.format(val, widget.currency),
                              ),
                            )
                          : const FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '••••••',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          widget.netSavings >= 0 ? Icons.trending_up : Icons.trending_down,
                          color: widget.netSavings >= 0 ? Colors.greenAccent : Colors.orangeAccent,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            widget.netSavings >= 0 ? 'Surplus this month' : 'Deficit this month',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 10,
                              ),
                          ),
                        ),
                      ],
                    ),
                ]),
              ),
            ),
            
            const SizedBox(width: 12),
            
            // Financial Health Score Bento Card (1x1 column equivalent)
            Expanded(
              flex: 2,
              child: GlassmorphismCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                child: SizedBox(
                  height: topHeight - 28, // the net worth card's height less this card's padding
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'HEALTH SCORE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                          letterSpacing: 1.0,
                          ),
                      ),
                      
                      // Circular Score indicator
                      _buildHealthScoreGauge(widget.healthScore),
                      
                      // Flexible and capped: the longer sentence must never overflow the card.
                      Flexible(
                        child: Text(
                          noRecords ? 'Add income and spending to get a score' : healthScoreBand(widget.healthScore).label,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: healthScoreBand(widget.healthScore).color,
                            ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        
        const SizedBox(height: 12),

        // Row 2: Income, Expenses, & Savings Grid Row
        Row(
          children: [
            // Income
            Expanded(
              child: GlassmorphismCard(
                padding: EdgeInsets.zero,
                borderRadius: 20,
                color: isDark 
                    ? AppColors.income.withValues(alpha: 0.08) 
                    : AppColors.incomeLight.withValues(alpha: 0.08),
                borderColor: (isDark ? AppColors.income : AppColors.incomeLight).withValues(alpha: 0.25),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _showTransactionsSheet(context, 'income'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.arrow_downward, color: isDark ? AppColors.income : AppColors.incomeLight, size: 12),
                            const SizedBox(width: 4),
                            const Flexible(child: Text(
                              'INCOME',
 overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.grey,
                                letterSpacing: 0.5,
                                ),
                            )),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: AnimatedCounter(
                              value: widget.monthlyIncome,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : AppColors.inkDark,
                                ),
                              formatter: (val) => CurrencyFormatter.format(val, widget.currency),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            
            const SizedBox(width: 10),

            // Expenses
            Expanded(
              child: GlassmorphismCard(
                padding: EdgeInsets.zero,
                borderRadius: 20,
                color: isDark 
                    ? AppColors.expense.withValues(alpha: 0.06) 
                    : AppColors.expense.withValues(alpha: 0.04),
                borderColor: AppColors.expense.withValues(alpha: 0.15),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _showTransactionsSheet(context, 'expense'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.arrow_upward, color: AppColors.expense, size: 12),
                            SizedBox(width: 4),
                            Flexible(child: Text(
                              'EXPENSES',
 overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.grey,
                                letterSpacing: 0.5,
                                ),
                            )),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: AnimatedCounter(
                              value: widget.monthlyExpenses,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : AppColors.inkDark,
                                ),
                              formatter: (val) => CurrencyFormatter.format(val, widget.currency),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            
            const SizedBox(width: 10),

            // Savings
            Expanded(
              child: GlassmorphismCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                color: isDark 
                    ? const Color(0xFFA855F7).withValues(alpha: 0.06) 
                    : const Color(0xFFA855F7).withValues(alpha: 0.04),
                borderColor: const Color(0xFFA855F7).withValues(alpha: 0.15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.savings_outlined, color: Color(0xFFA855F7), size: 12),
                        SizedBox(width: 4),
                        Flexible(child: Text(
                          'NET FLOW',
 overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                            letterSpacing: 0.5,
                            ),
                        )),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: AnimatedCounter(
                          value: widget.netSavings,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: widget.netSavings >= 0 
                                ? Colors.green 
                                : AppColors.expense,
                            ),
                          formatter: (val) => CurrencyFormatter.format(val, widget.currency),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showTransactionsSheet(BuildContext context, String type) {
    final txsState = ref.read(transactionsProvider);
    final categoriesState = ref.read(categoriesProvider);
    final accountsState = ref.read(accountsProvider);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBgColor = isDark ? AppColors.dialogDark : Colors.white;
    final textColor = isDark ? Colors.white : AppColors.inkDark;
    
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
    final themeColor = type == 'income' ? Colors.green : AppColors.expense;
    final titleLabel = type == 'income' ? 'Income Transactions' : 'Expense Transactions';
    final formattedMonth = DateFormat('MMMM yyyy').format(now);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: sheetBgColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: const EdgeInsets.only(top: 16, left: 16, right: 16),
              child: Column(
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    titleLabel,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: themeColor,
                      ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formattedMonth,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.grey,
                      ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      color: themeColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      CurrencyFormatter.format(totalAmount, widget.currency),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: themeColor,
                        ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.receipt_long_outlined, size: 48, color: Colors.grey.withValues(alpha: 0.5)),
                                const SizedBox(height: 12),
                                Text(
                                  'No transactions recorded this month.',
                                  style: TextStyle(color: Colors.grey.withValues(alpha: 0.8), fontSize: 13),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final tx = filtered[index];
                              final cat = categoryMap[tx.categoryId] ?? const Category(name: 'Uncategorized', icon: 'category', color: '757575', isDefault: false, type: 'both');
                              final accountName = accountMap[tx.accountId] ?? 'Unknown Account';
                              final catColor = Color(int.tryParse('0xFF${cat.color}') ?? 0xFF757575);

                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                leading: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: catColor.withValues(alpha: 0.12),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    CategoryIconHelper.getIcon(cat.icon),
                                    color: catColor,
                                    size: 18,
                                  ),
                                ),
                                title: Text(
                                  tx.title,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: textColor,
                                    ),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 2),
                                    Text(
                                      '${cat.name} · $accountName · ${DateFormat('MMM dd').format(tx.date)}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark ? Colors.white54 : Colors.black54,
                                        ),
                                    ),
                                    if (tx.note != null && tx.note!.trim().isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        tx.note!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontStyle: FontStyle.italic,
                                          color: isDark ? Colors.white38 : Colors.black38,
                                          ),
                                      ),
                                    ],
                                  ],
                                ),
                                trailing: Text(
                                  '${type == 'expense' ? '-' : '+'}${CurrencyFormatter.format(tx.amount, widget.currency)}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: themeColor,
                                    ),
                                ),
                                onTap: () {
                                  Navigator.pop(context);
                                  showModalBottomSheet<void>(
                                    context: context,
                                    isScrollControlled: true,
                                    backgroundColor: Colors.transparent,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Enter PIN',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : AppColors.inkDark,
                ),
            ),
            const SizedBox(height: 8),
            Text(
              _isError ? 'Incorrect PIN. Try again.' : 'Enter your PIN to show Net Worth',
              style: TextStyle(
                fontSize: 13,
                color: _isError ? AppColors.expense : (isDark ? Colors.grey : AppColors.mutedText),
                ),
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
                    color: active
                        ? AppColors.expense
                        : (isDark ? Colors.white12 : Colors.black12),
                    border: Border.all(
                      color: active 
                          ? AppColors.expense 
                          : (isDark ? Colors.white30 : Colors.black38),
                      width: 1.5,
                    ),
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
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildKey('4'),
                    _buildKey('5'),
                    _buildKey('6'),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildKey('7'),
                    _buildKey('8'),
                    _buildKey('9'),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(tooltip: 'Close', 
                      icon: Icon(Icons.close, color: isDark ? Colors.white70 : Colors.black54),
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                    _buildKey('0'),
                    IconButton(
                      icon: Icon(Icons.backspace_outlined, color: isDark ? Colors.white70 : Colors.black54),
                      onPressed: _onBackspace,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 50,
      height: 50,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark ? AppColors.insetDark : Colors.black.withValues(alpha: 0.02),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _onKeypadTap(digit),
        child: Center(
          child: Text(
            digit,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : AppColors.inkDark,
              ),
          ),
        ),
      ),
    );
  }
}

