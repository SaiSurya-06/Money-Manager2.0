import '../../core/utils/money.dart';
import 'package:flutter/material.dart';
import '../../core/finance/input_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/debts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../models/debt_loan.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/status_pill.dart';
import '../../widgets/common/toast_notification.dart';
import '../../widgets/common/owned_entries_sheet.dart';
import '../../widgets/common/picker_theme.dart';
import '../../models/account.dart';
import '../../core/utils/currency_formatter.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glass_sheet.dart';
import '../../widgets/common/menu_text.dart';

/// A yearly rate as typed, with up to two decimals: 8.65, 10, 10.35.
String _rate(double percent) => NumberFormat('0.##').format(percent);

class DebtsPage extends ConsumerStatefulWidget {
  const DebtsPage({super.key});

  @override
  ConsumerState<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends ConsumerState<DebtsPage> {
  void _openAddDebtSheet([DebtLoan? debt]) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DebtFormSheet(debt: debt),
    );
  }

  void _showRecordPaymentDialog(DebtLoan debt, String currency) {
    final accounts = ref.read(accountsProvider).activeAccounts
        .where((a) => a.id != debt.linkedAccountId)
        .toList();
    if (accounts.isEmpty) {
      ToastNotification.show(context, 'Please create a funding account first.', isError: true);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (context) => DebtPaymentDialog(debt: debt, currency: currency),
    );
  }

  void _showHistory(DebtLoan debt, String currency) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => OwnedEntriesSheet(
        title: 'Payments to ${debt.name}',
        currency: currency,
        undoQuestion: 'Undo this payment? The debt and the account go back to what they were. '
            'An interest part stays in Transactions as an expense of its own.',
        load: () => ref.read(debtsProvider.notifier).entriesFor(debt.id!),
        undo: (id) async {
          final ok = await ref.read(debtsProvider.notifier).reverseEntry(id);
          return ok ? null : (ref.read(debtsProvider).errorMessage ?? 'The payment could not be undone.');
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final debtsState = ref.watch(debtsProvider);
    final authState = ref.watch(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final activeAccounts = ref.watch(accountsProvider).activeAccounts;
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: const BarTitle('Debt & Loan Tracker'),
        actions: [
          IconButton(
            tooltip: 'Add',
            onPressed: () => _openAddDebtSheet(),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      // The hero stays in place while the debts below it reload after a change.
      body: ListView(
        clipBehavior: Clip.none, // the hero is also painted behind the app bar
        padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          const PageHero(child: PageName('Debt & Loan Tracker')),
          if (debtsState.isLoading)
            const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
          else if (debtsState.debts.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 64),
              child: EmptyState(
                'No loans or debts tracked yet.',
                icon: Icons.credit_score_outlined,
                action: ElevatedButton.icon(
                  onPressed: () => _openAddDebtSheet(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add Debt / Loan'),
                ),
              ),
            )
          else ...[
            StrategyComparisonCard(
                debts: [for (final d in debtsState.debts) d.withLinkedBalance(activeAccounts)],
                currency: currency),
            ...debtsState.debts.map((stored) {
              // A linked debt shows what its account owes; the form still edits what is stored.
              final debt = stored.withLinkedBalance(activeAccounts);
              final paidAmount = (debt.originalAmount - debt.balance).clamp(0.0, double.infinity);
              final progress = debt.originalAmount > 0
                  ? (paidAmount / debt.originalAmount).clamp(0.0, 1.0)
                  : 0.0;

              final payoffMonths = debt.monthsToPayoff;
              final totalInterest = debt.totalInterestPaid;

              return Padding(
                key: ValueKey(debt.id), // an open schedule stays with its own debt
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: GlassmorphismCard(
                  padding: EdgeInsets.zero,
                  child: InkWell(
                    onTap: () => _openAddDebtSheet(stored),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text(debt.name, style: text.titleMedium)),
                                  const SizedBox(width: 8),
                                  StatusPill(debt.type.toUpperCase().replaceAll('_', ' ')),
                                ],
                              ),
                              for (final account in activeAccounts)
                                if (account.id == debt.linkedAccountId)
                                  Text('Linked to ${account.name}', style: text.bodySmall),
                              const SizedBox(height: 4),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  CurrencyFormatter.format(debt.balance, currency),
                                  style: text.titleLarge?.copyWith(color: palette.expense),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // Progress bar
                          LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(4)),
                          const SizedBox(height: 4),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 8,
                            children: [
                              Text('Paid: ${CurrencyFormatter.format(paidAmount, currency)}', style: text.bodySmall),
                              Text(
                                'Goal: ${CurrencyFormatter.format(debt.originalAmount, currency)} (${(progress * 100).toStringAsFixed(0)}%)',
                                style: text.bodySmall,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Projections
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end, // figures stay level when a label wraps
                            children: [
                              for (final (label, value, flex) in [
                                ('Interest Rate', '${_rate(debt.interestRate)}%', 3),
                                ('Monthly Payment', CurrencyFormatter.format(debt.monthlyPayment, currency), 4),
                                ('Start Date', DateFormat('MMM yyyy').format(debt.startDate), 3),
                              ])
                                Expanded(
                                  flex: flex,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(label, style: text.labelMedium),
                                        const SizedBox(height: 4),
                                        FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: text.titleSmall)),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Amortization Schedule Details
                          AmortizationScheduleWidget(debt: debt, currency: currency),
                          const SizedBox(height: 8),

                          // Timeline payoff projections
                          Row(
                            children: [
                              Icon(Icons.hourglass_empty, size: 16, color: palette.muted),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  payoffMonths == -1
                                      ? 'Will never pay off with current payment.'
                                      : payoffMonths == 0
                                          ? 'Paid off'
                                          : 'Timeline: $payoffMonths months (Interest: ${CurrencyFormatter.format(totalInterest, currency)})',
                                  style: text.bodyMedium?.copyWith(color: payoffMonths == -1 ? palette.gold : null),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                color: palette.muted,
                                onPressed: () => _showHistory(debt, currency),
                                icon: const Icon(Icons.history),
                                tooltip: 'Payment history',
                              ),
                              IconButton(
                                style: IconButton.styleFrom(
                                  backgroundColor: palette.goldTint,
                                  foregroundColor: palette.gold,
                                  fixedSize: const Size.square(48),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () => _showRecordPaymentDialog(debt, currency),
                                icon: const Icon(Icons.payment),
                                tooltip: 'Record Payment',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class DebtFormSheet extends ConsumerStatefulWidget {
  final DebtLoan? debt;
  const DebtFormSheet({super.key, this.debt});

  @override
  ConsumerState<DebtFormSheet> createState() => _DebtFormSheetState();
}

class _DebtFormSheetState extends ConsumerState<DebtFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _balanceController;
  late TextEditingController _originalAmountController;
  late TextEditingController _interestController;
  late TextEditingController _paymentController;
  late String _selectedType;
  late DateTime _selectedDate;
  int? _linkedAccountId;
  bool _busy = false;

  final List<String> _types = ['loan', 'credit_card'];

  @override
  void initState() {
    super.initState();
    final d = widget.debt;
    _nameController = TextEditingController(text: d?.name ?? '');
    _balanceController = TextEditingController(text: d?.balance.toString() ?? '');
    _originalAmountController = TextEditingController(text: d?.originalAmount.toString() ?? '');
    _interestController = TextEditingController(text: d?.interestRate.toString() ?? '');
    _paymentController = TextEditingController(text: d?.monthlyPayment.toString() ?? '');
    _selectedType = d?.type ?? 'loan';
    _selectedDate = d?.startDate ?? DateTime.now();
    _linkedAccountId = d?.linkedAccountId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    _originalAmountController.dispose();
    _interestController.dispose();
    _paymentController.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: InputRules.dateLimits(_selectedDate).first,
      lastDate: InputRules.dateLimits(_selectedDate).last,
      builder: pickerTheme,
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  /// One save or delete at a time, so a double tap cannot add the debt twice.
  Future<void> _once(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameController.text.trim();
    final balance = double.tryParse(_balanceController.text) ?? 0.0;
    final origAmount = double.tryParse(_originalAmountController.text) ?? 0.0;
    final rate = double.tryParse(_interestController.text) ?? 0.0;
    final pay = double.tryParse(_paymentController.text) ?? 0.0;

    bool success;
    if (widget.debt == null) {
      success = await ref.read(debtsProvider.notifier).addDebt(
            name: name,
            type: _selectedType,
            balance: balance,
            originalAmount: origAmount,
            interestRate: rate,
            monthlyPayment: pay,
            startDate: _selectedDate,
            linkedAccountId: _linkedAccountId,
          );
    } else {
      final updated = widget.debt!.copyWith(
        name: name,
        type: _selectedType,
        balance: balance,
        originalAmount: origAmount,
        interestRate: rate,
        monthlyPayment: pay,
        startDate: _selectedDate,
        linkedAccountId: _linkedAccountId,
      );
      success = await ref.read(debtsProvider.notifier).updateDebt(updated);
    }

    if (!mounted) return;
    if (success) {
      ToastNotification.show(context, widget.debt == null ? 'Debt added successfully.' : 'Debt updated.');
      Navigator.pop(context);
    } else {
      ToastNotification.show(context, ref.read(debtsProvider).errorMessage ?? 'The debt could not be saved.', isError: true);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Debt Tracker'),
        content: const Text('Are you sure you want to delete this debt tracker?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.expenseDark,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final success = await ref.read(debtsProvider.notifier).deleteDebt(widget.debt!.id!);
    if (!mounted) return;
    if (success) {
      ToastNotification.show(context, 'Debt tracker deleted.');
      Navigator.pop(context);
    } else {
      ToastNotification.show(context, ref.read(debtsProvider).errorMessage ?? 'The debt could not be deleted.', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    // Cards, and accounts that are in debt (a loan kept as an account).
    final linkable = ref.watch(accountsProvider).accounts
        .where((a) => a.id == widget.debt?.linkedAccountId ||
            (!a.isArchived && (a.type == 'Credit Card' || a.balanceMinorUnits < 0)))
        .toList();
    final link = linkable.any((a) => a.id == _linkedAccountId) ? _linkedAccountId! : 0;

    return Padding(
      // Outside the scroll view, so a focused field is never left behind the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.debt == null ? 'Track Debt / Loan' : 'Edit Debt Details', style: text.titleLarge),
              const SizedBox(height: 16),

              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Name (e.g. Home Loan)',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
                validator: (val) => val == null || val.trim().isEmpty ? 'Please enter a name' : null,
              ),
              const SizedBox(height: 16),

              DropdownButtonFormField<String>(
                isExpanded: true,
                value: _selectedType,
                decoration: const InputDecoration(labelText: 'Type', prefixIcon: Icon(Icons.category_outlined)),
                style: text.dropdown,
                items: _types
                    .map((type) => DropdownMenuItem(
                          value: type,
                          child: MenuText(type.replaceAll('_', ' ').toUpperCase()),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedType = val);
                },
              ),
              const SizedBox(height: 16),

              // One amount to a line: at half the width their labels were cut off.
              TextFormField(
                controller: _originalAmountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Original Debt',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid amount' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _balanceController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Current Balance',
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                ),
                validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid amount' : null,
              ),
              const SizedBox(height: 16),

              TextFormField(
                controller: _interestController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Interest Rate %',
                  prefixIcon: Icon(Icons.percent),
                  // The payoff maths reads the rate as yearly.
                  helperText: '% a year. Cards often show a monthly rate: 3.5% a month is 42% a year.',
                  helperMaxLines: 4,
                ),
                validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid rate' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _paymentController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Monthly Payment', prefixIcon: Icon(Icons.payment)),
                validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid payment' : null,
              ),
              const SizedBox(height: 16),

              DropdownButtonFormField<int>(
                value: link,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Linked account (optional)',
                  prefixIcon: Icon(Icons.link),
                  helperText: 'Choose the card or loan account that holds this same debt. '
                      'Net worth then counts it once, using that account\'s balance.',
                  helperMaxLines: 5,
                ),
                style: text.dropdown,
                items: [
                  const DropdownMenuItem(value: 0, child: MenuText('Not linked')),
                  for (final a in linkable)
                    DropdownMenuItem(
                      value: a.id!,
                      child: MenuText(a.isArchived ? '${a.name} (archived)' : a.name),
                    ),
                ],
                onChanged: (val) => setState(() => _linkedAccountId = val == 0 ? null : val),
              ),
              const SizedBox(height: 16),

              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _selectDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Start Date',
                    prefixIcon: Icon(Icons.calendar_today_outlined),
                  ),
                  child: Text(DateFormat('MMMM dd, yyyy').format(_selectedDate), style: text.bodyLarge),
                ),
              ),
              const SizedBox(height: 24),

              ElevatedButton(
                style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _busy ? null : () => _once(_save),
                child: Text(widget.debt == null ? 'Track Debt' : 'Save Changes'),
              ),
              if (widget.debt != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.expense,
                    iconColor: palette.expense,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _busy ? null : () => _once(_delete),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Stop Tracking'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class AmortizationScheduleWidget extends StatefulWidget {
  final DebtLoan debt;
  final String currency;
  const AmortizationScheduleWidget({super.key, required this.debt, required this.currency});

  @override
  State<AmortizationScheduleWidget> createState() => _AmortizationScheduleWidgetState();
}

class _AmortizationScheduleWidgetState extends State<AmortizationScheduleWidget> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    // Calculate schedule
    final List<Map<String, dynamic>> schedule = [];
    double tempBalance = widget.debt.balance;
    final rate = widget.debt.interestRate / 100 / 12;
    final payment = widget.debt.monthlyPayment;
    
    // A loan that has not started yet is scheduled from its start date (#61).
    DateTime paymentDate = widget.debt.startDate.isAfter(DateTime.now())
        ? widget.debt.startDate
        : DateTime.now();
    // In paise, as the lender charges it: one month's interest against the payment.
    final interestMinor = widget.debt.monthInterestMinor;
    final paymentMinor = widget.debt.monthlyPaymentMinorUnits;
    if (widget.debt.balanceMinorUnits > 0 && paymentMinor <= interestMinor) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          paymentMinor == 0
              ? 'No monthly payment is set.'
              : paymentMinor < interestMinor
                  ? 'The monthly payment does not cover the interest, so this debt will keep growing.'
                  : 'The payment only covers the interest, so the balance stays the same.',
          style: text.bodySmall?.copyWith(color: paymentMinor < interestMinor ? palette.expense : null),
        ),
      );
    }

    for (int i = 1; i <= 12; i++) {
      if (tempBalance <= 0) break;
      final interest = tempBalance * rate;
      final principal = (payment - interest).clamp(0.0, tempBalance);
      tempBalance = (tempBalance - principal).clamp(0.0, double.infinity);
      paymentDate = DateTime(paymentDate.year, paymentDate.month + 1, 1);
      
      schedule.add({
        'month': DateFormat('MMM yyyy').format(paymentDate),
        'principal': principal,
        'interest': interest,
        'remaining': tempBalance,
      });
      if (tempBalance <= 0) break;
    }

    if (schedule.isEmpty) return const SizedBox.shrink();

    // Material, not a Container, so the tap ripples on the well and is clipped to it.
    return Material(
      color: palette.well,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            expanded: _isExpanded,
            child: InkWell(
              onTap: () => setState(() => _isExpanded = !_isExpanded),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(child: Text('Amortization Schedule (Next 12 Mos)', style: text.labelLarge)),
                    const SizedBox(width: 8),
                    Icon(_isExpanded ? Icons.expand_less : Icons.expand_more, color: palette.muted),
                  ],
                ),
              ),
            ),
          ),
          if (_isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              // Amounts too long for the width shrink the table as a whole, so all its columns keep one size.
              child: LayoutBuilder(
                builder: (context, box) => FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: box.maxWidth),
                    child: Table(
                      defaultColumnWidth: const IntrinsicColumnWidth(flex: 2),
                      columnWidths: const {3: IntrinsicColumnWidth(flex: 2.5)},
                      children: [
                        TableRow(
                          children: [
                            _buildCell('Month', text.labelMedium, first: true),
                            _buildCell('Principal', text.labelMedium),
                            _buildCell('Interest', text.labelMedium),
                            _buildCell('Remaining', text.labelMedium),
                          ],
                        ),
                        ...schedule.map((row) {
                          final style = text.bodySmall?.copyWith(color: palette.ink);
                          return TableRow(
                            children: [
                              _buildCell(row['month'] as String, style, first: true),
                              _buildCell(CurrencyFormatter.format(row['principal'] as double, widget.currency), style),
                              _buildCell(CurrencyFormatter.format(row['interest'] as double, widget.currency), style),
                              _buildCell(CurrencyFormatter.format(row['remaining'] as double, widget.currency), style),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The month reads from the left; the amounts line up on the right so they can be compared.
  Widget _buildCell(String value, TextStyle? style, {bool first = false}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(first ? 0 : 8, 4, 0, 4),
      child: Text(value, textAlign: first ? TextAlign.left : TextAlign.right, style: style),
    );
  }
}

class StrategyComparisonCard extends StatelessWidget {
  final List<DebtLoan> debts;
  final String currency;
  const StrategyComparisonCard({super.key, required this.debts, required this.currency});

  @override
  Widget build(BuildContext context) {
    // A debt that is paid off has nothing left to order.
    final owed = [for (final d in debts) if (d.balanceMinorUnits > 0) d];
    if (owed.length < 2) return const SizedBox.shrink();

    final text = Theme.of(context).textTheme;

    // Sort for Snowball (smallest balance first)
    final snowballList = List<DebtLoan>.from(owed)..sort((a, b) => a.balance.compareTo(b.balance));

    // Sort for Avalanche (highest interest rate first)
    final avalancheList = List<DebtLoan>.from(owed)..sort((a, b) => b.interestRate.compareTo(a.interestRate));

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: GlassmorphismCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Debt Payoff Strategy Guide', style: text.titleMedium),
            const SizedBox(height: 4),
            Text('Compare two popular payoff strategies for your current debts:', style: text.bodySmall),
            const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Snowball
                  Expanded(
                    child: _strategy(
                      context,
                      '❄️ Debt Snowball',
                      DebtLoan.payoffPlan(snowballList),
                      'Pay smallest balance first for quick wins and motivation.',
                      [for (final d in snowballList) '- ${d.name} (${CurrencyFormatter.format(d.balance, currency)})'],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Avalanche
                  Expanded(
                    child: _strategy(
                      context,
                      '⚡ Debt Avalanche',
                      DebtLoan.payoffPlan(avalancheList),
                      'Pay highest interest first. Mathematically saves the most interest.',
                      [for (final d in avalancheList) '- ${d.name} (${_rate(d.interestRate)}%)'],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One order: what it gives at today's payments, each finished payment passed on, then how it works.
  Widget _strategy(BuildContext context, String name, ({int months, int interestMinor, DebtLoan? stuck}) plan,
      String advice, List<String> order) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: palette.well, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: text.titleSmall),
          const SizedBox(height: 4),
          if (plan.stuck == null) ...[
            Text('Debt-free in ${plan.months} months, interest', style: text.titleMedium),
            // On its own line it shrinks when it is long; inside the sentence it broke between two digits.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                CurrencyFormatter.format(plan.interestMinor / 100, currency),
                maxLines: 1,
                style: text.titleMedium,
              ),
            ),
          ] else
            Text(
              'Not debt-free at these payments: raise the payment on ${plan.stuck!.name}',
              style: text.titleMedium,
            ),
          const SizedBox(height: 8),
          Text(advice, style: text.bodySmall),
          const SizedBox(height: 8),
          Text('PAYOFF ORDER:', style: text.labelMedium),
          for (final line in order) Text(line, style: text.bodySmall?.copyWith(color: palette.ink)),
        ],
      ),
    );
  }
}

/// Records a payment towards a debt. It owns its amount field, and the button
/// stays off while the payment is being saved so a second tap cannot repeat it.
class DebtPaymentDialog extends ConsumerStatefulWidget {
  final DebtLoan debt;
  final String currency;
  const DebtPaymentDialog({super.key, required this.debt, required this.currency});

  @override
  ConsumerState<DebtPaymentDialog> createState() => _DebtPaymentDialogState();
}

class _DebtPaymentDialogState extends ConsumerState<DebtPaymentDialog> {
  final _amountController = TextEditingController();
  final _interestController = TextEditingController();
  int? _accountId;
  bool _saving = false;
  DateTime? _date; // null: today, when the payment is saved

  /// A debt linked to an active account follows that account's balance, so only
  /// the other debts split a payment into interest and principal.
  late final bool _splitsInterest;

  @override
  void initState() {
    super.initState();
    final debt = widget.debt;
    _splitsInterest = debt.interestRate > 0 &&
        !(debt.linkedAccountId != null &&
            ref.read(accountsProvider).activeAccounts.any((a) => a.id == debt.linkedAccountId));
    if (_splitsInterest) _interestController.text = (debt.monthInterestMinor / 100).toStringAsFixed(2);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _interestController.dispose();
    super.dispose();
  }

  int get _amountMinor => Money.fromMajorUnits(double.tryParse(_amountController.text) ?? 0.0).minorUnits;

  /// An EMI debited on the 31st and recorded on the 1st keeps the 31st.
  Future<void> _pickDate() async {
    final current = _date ?? DateTime.now();
    final limits = InputRules.dateLimits(current);
    final picked = await showDatePicker(
        context: context,
        initialDate: current,
        firstDate: limits.first,
        lastDate: limits.last,
        builder: pickerTheme);
    if (picked != null && mounted) setState(() => _date = picked);
  }

  /// The interest part in paise: 0 when left empty, -1 when it is not a number.
  int get _interestMinor {
    final text = _interestController.text.trim();
    if (!_splitsInterest || text.isEmpty) return 0;
    final value = double.tryParse(text);
    return value == null || value < 0 ? -1 : Money.fromMajorUnits(value).minorUnits;
  }

  Future<void> _submit(Account selected) async {
    if (_saving) return;
    final debt = widget.debt;
    final currency = widget.currency;
    final amt = double.tryParse(_amountController.text) ?? 0.0;
    final minor = Money.fromMajorUnits(amt).minorUnits;
    final interest = _interestMinor;
    String format(int paise) => CurrencyFormatter.format(paise / 100, currency);
    if (minor <= 0) {
      ToastNotification.show(context, 'Please enter a valid amount', isError: true);
      return;
    }
    if (interest < 0 || interest > minor) {
      ToastNotification.show(context, 'Enter an interest part from 0 up to the payment amount.', isError: true);
      return;
    }
    if (minor - interest > debt.balanceMinorUnits) {
      ToastNotification.show(
          context,
          interest == 0
              ? 'You owe ${CurrencyFormatter.format(debt.balance, currency)}. Enter that amount or less.'
              : 'You owe ${format(debt.balanceMinorUnits + interest)} with this month’s interest. Enter that amount or less.',
          isError: true);
      return;
    }
    // A credit card pays on credit up to its limit; any other account needs the money.
    if (!selected.canCover(minor)) {
      ToastNotification.show(
          context,
          selected.type == 'Credit Card'
              ? 'Not enough available credit on the selected card.'
              : 'Insufficient balance in selected account.',
          isError: true);
      return;
    }
    setState(() => _saving = true);
    final success = await ref
        .read(debtsProvider.notifier)
        .recordPayment(debt.id!, amt, selected.id!, interestMinor: interest, date: _date);
    if (!mounted) return;
    setState(() => _saving = false);
    if (success) {
      ToastNotification.show(
          context,
          interest == 0
              ? 'Payment of ${CurrencyFormatter.format(amt, currency)} recorded.'
              : 'Payment of ${format(minor)} recorded: ${format(interest)} interest and ${format(minor - interest)} off the balance.');
      Navigator.pop(context);
    } else {
      ToastNotification.show(context, ref.read(debtsProvider).errorMessage ?? 'The payment could not be saved.', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final debt = widget.debt;
    final currency = widget.currency;
    final eligible = ref.watch(accountsProvider).activeAccounts
        .where((a) => a.id != debt.linkedAccountId)
        .toList();
    final selected = eligible.where((a) => a.id == (_accountId ?? eligible.firstOrNull?.id)).firstOrNull;
    final amountMinor = _amountMinor, interestMinor = _interestMinor;
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      scrollable: true,
      title: Text('Record Payment to ${debt.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: 'Current Balance: ',
              style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted),
              children: [TextSpan(text: CurrencyFormatter.format(debt.balance, currency), style: text.titleMedium)],
            ),
          ),
          const SizedBox(height: 24),
          DropdownButtonFormField<int>(
            key: ValueKey(selected?.id),
            value: selected?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Source Account'),
            style: text.dropdown,
            items: eligible.map((acc) => DropdownMenuItem(
              value: acc.id,
              // Shrinks rather than losing the end of the name or of the amount.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${acc.name} (${CurrencyFormatter.format(acc.balance, currency)})'),
              ),
            )).toList(),
            onChanged: _saving ? null : (val) {
              if (val != null) setState(() => _accountId = val);
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _amountController,
            style: text.displaySmall,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Payment Amount',
              prefixIcon: Icon(Icons.payment),
            ),
          ),
          if (_splitsInterest) ...[
            const SizedBox(height: 16),
            TextFormField(
              controller: _interestController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Interest part',
                prefixIcon: Icon(Icons.percent),
                helperText: 'One month’s interest on the balance. Change it to match your loan statement.',
                helperMaxLines: 5,
              ),
            ),
            if (amountMinor > 0 && interestMinor >= 0 && interestMinor <= amountMinor) ...[
              const SizedBox(height: 8),
              Text(
                '${CurrencyFormatter.format(interestMinor / 100, currency)} goes to interest and '
                '${CurrencyFormatter.format((amountMinor - interestMinor) / 100, currency)} lowers the balance.',
                style: text.bodyMedium,
              ),
            ],
          ],
          const SizedBox(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _saving ? null : _pickDate,
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Payment date',
                prefixIcon: Icon(Icons.calendar_today_outlined),
              ),
              child: Text(DateFormat('MMMM dd, yyyy').format(_date ?? DateTime.now()), style: text.bodyLarge),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: selected == null || _saving ? null : () => _submit(selected),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
