import '../../core/utils/money.dart';
import 'package:flutter/material.dart';
import '../../core/finance/input_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/debts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../models/debt_loan.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/toast_notification.dart';
import '../../widgets/common/owned_entries_sheet.dart';
import '../../widgets/common/picker_theme.dart';
import '../../models/account.dart';
import '../../core/utils/currency_formatter.dart';
import '../../theme/app_theme.dart';

/// A yearly rate as typed, with up to two decimals: 8.65, 10, 10.35.
String _rate(double percent) => NumberFormat('0.##').format(percent);

class DebtsPage extends ConsumerStatefulWidget {
  const DebtsPage({super.key});

  @override
  ConsumerState<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends ConsumerState<DebtsPage> {
  void _openAddDebtSheet([DebtLoan? debt]) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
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
    showModalBottomSheet<void>(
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeAccounts = ref.watch(accountsProvider).activeAccounts;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Debt & Loan Tracker'),
        actions: [
          IconButton(tooltip: 'Add', 
            onPressed: () => _openAddDebtSheet(),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      body: debtsState.isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.expense))
          : debtsState.debts.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.credit_score_outlined, size: 64, color: Colors.grey.withValues(alpha: 0.5)),
                      const SizedBox(height: 16),
                      const Text(
                        'No loans or debts tracked yet.',
                        style: TextStyle(color: Colors.grey, fontSize: 14),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () => _openAddDebtSheet(),
                        icon: const Icon(Icons.add),
                        label: const Text('Add Debt / Loan'),
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16.0),
                  children: [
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
                        padding: const EdgeInsets.only(bottom: 16.0),
                        child: TiltCardGesture(
                          onTap: () => _openAddDebtSheet(stored),
                          child: GlassmorphismCard(
                            padding: const EdgeInsets.all(18.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          debt.name,
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          debt.type.toUpperCase().replaceAll('_', ' '),
                                          style: const TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold, letterSpacing: 1.0),
                                        ),
                                        for (final account in activeAccounts)
                                          if (account.id == debt.linkedAccountId)
                                            Text(
                                              'Linked to ${account.name}',
                                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                                            ),
                                      ],
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: AppColors.expense.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        CurrencyFormatter.format(debt.balance, currency),
                                        style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.expense, fontSize: 15),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                
                                // Progress bar
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Paid: ${CurrencyFormatter.format(paidAmount, currency)}',
                                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                                    ),
                                    Text(
                                      'Goal: ${CurrencyFormatter.format(debt.originalAmount, currency)} (${(progress * 100).toStringAsFixed(0)}%)',
                                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 6,
                                    backgroundColor: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.04),
                                    valueColor: const AlwaysStoppedAnimation<Color>(AppColors.expense),
                                  ),
                                ),
                                const SizedBox(height: 16),

                                // Projections
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('Interest Rate', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                        const SizedBox(height: 2),
                                        Text('${_rate(debt.interestRate)}%', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('Monthly Payment', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                        const SizedBox(height: 2),
                                        Text(CurrencyFormatter.format(debt.monthlyPayment, currency), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('Start Date', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                        const SizedBox(height: 2),
                                        Text(DateFormat('MMM yyyy').format(debt.startDate), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      ],
                                    ),
                                  ],
                                ),
                                const Divider(height: 24, thickness: 0.5),

                                // Amortization Schedule Details
                                AmortizationScheduleWidget(debt: debt, currency: currency),

                                const Divider(height: 24, thickness: 0.5),

                                // Timeline payoff projections
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Row(
                                        children: [
                                          const Icon(Icons.hourglass_empty, size: 16, color: Colors.grey),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              payoffMonths == -1
                                                  ? 'Will never pay off with current payment.'
                                                  : payoffMonths == 0
                                                      ? 'Paid off'
                                                      : 'Timeline: $payoffMonths months (Interest: ${CurrencyFormatter.format(totalInterest, currency)})',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w500,
                                                color: payoffMonths == -1 ? Colors.orange : Colors.grey,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: () => _showHistory(debt, currency),
                                      icon: const Icon(Icons.history, size: 18),
                                      tooltip: 'Payment history',
                                    ),
                                    IconButton(
                                      style: IconButton.styleFrom(
                                        backgroundColor: AppColors.expense.withValues(alpha: 0.1),
                                        foregroundColor: AppColors.expense,
                                      ),
                                      onPressed: () => _showRecordPaymentDialog(debt, currency),
                                      icon: const Icon(Icons.payment, size: 18),
                                      tooltip: 'Record Payment',
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
    );
  }
}

class TiltCardGesture extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;
  const TiltCardGesture({super.key, required this.child, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: child,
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
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppColors.expense,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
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
        backgroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.dialogDark : Colors.white,
        title: const Text('Delete Debt Tracker', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        content: const Text('Are you sure you want to delete this debt tracker?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.expense,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Cards, and accounts that are in debt (a loan kept as an account).
    final linkable = ref.watch(accountsProvider).accounts
        .where((a) => a.id == widget.debt?.linkedAccountId ||
            (!a.isArchived && (a.type == 'Credit Card' || a.balanceMinorUnits < 0)))
        .toList();
    final link = linkable.any((a) => a.id == _linkedAccountId) ? _linkedAccountId! : 0;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.insetDark : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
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
                widget.debt == null ? 'Track Debt / Loan' : 'Edit Debt Details',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name (e.g. Home Loan)', prefixIcon: Icon(Icons.badge_outlined)),
                validator: (val) => val == null || val.trim().isEmpty ? 'Please enter a name' : null,
              ),
              const SizedBox(height: 12),

              DropdownButtonFormField<String>(
                isExpanded: true,
                value: _selectedType,
                decoration: const InputDecoration(labelText: 'Type', prefixIcon: Icon(Icons.category_outlined)),
                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                items: _types.map((type) => DropdownMenuItem(value: type, child: Text(type.replaceAll('_', ' ').toUpperCase()))).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedType = val);
                },
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _originalAmountController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Original Debt', prefixIcon: Icon(Icons.money)),
                      validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid amount' : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _balanceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Current Balance', prefixIcon: Icon(Icons.account_balance_wallet)),
                      validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid amount' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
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
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _paymentController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Monthly Payment', prefixIcon: Icon(Icons.payment)),
                      validator: (val) => (double.tryParse(val ?? '') ?? -1) < 0 ? 'Invalid payment' : null,
                    ),
                  ),
                ],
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
                  helperMaxLines: 3,
                ),
                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                items: [
                  const DropdownMenuItem(value: 0, child: Text('Not linked')),
                  for (final a in linkable)
                    DropdownMenuItem(
                      value: a.id!,
                      child: Text(a.isArchived ? '${a.name} (archived)' : a.name,
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (val) => setState(() => _linkedAccountId = val == 0 ? null : val),
              ),
              const SizedBox(height: 16),

              InkWell(
                onTap: _selectDate,
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Start Date', prefixIcon: Icon(Icons.calendar_today)),
                  child: Text(DateFormat('MMMM dd, yyyy').format(_selectedDate), style: const TextStyle(fontSize: 14)),
                ),
              ),
              const SizedBox(height: 24),

              ElevatedButton(
                onPressed: _busy ? null : () => _once(_save),
                child: Text(widget.debt == null ? 'Track Debt' : 'Save Changes'),
              ),
              if (widget.debt != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.expense,
                    side: const BorderSide(color: AppColors.expense),
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _busy ? null : () => _once(_delete),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Stop Tracking', style: TextStyle(fontWeight: FontWeight.bold)),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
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
          style: TextStyle(
              fontSize: 12, color: paymentMinor < interestMinor ? AppColors.expense : Colors.grey),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _isExpanded = !_isExpanded),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Amortization Schedule (Next 12 Mos)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey),
                ),
                Icon(
                  _isExpanded ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: Colors.grey,
                ),
              ],
            ),
          ),
        ),
        if (_isExpanded) ...[
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.02),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.withValues(alpha: 0.15)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(2),
                1: FlexColumnWidth(2),
                2: FlexColumnWidth(2),
                3: FlexColumnWidth(2.5),
              },
              children: [
                TableRow(
                  children: [
                    _buildHeaderCell('Month'),
                    _buildHeaderCell('Principal'),
                    _buildHeaderCell('Interest'),
                    _buildHeaderCell('Remaining'),
                  ],
                ),
                ...schedule.map((row) => TableRow(
                  children: [
                    _buildCell(row['month'] as String),
                    _buildCell(CurrencyFormatter.format(row['principal'] as double, widget.currency)),
                    _buildCell(CurrencyFormatter.format(row['interest'] as double, widget.currency)),
                    _buildCell(CurrencyFormatter.format(row['remaining'] as double, widget.currency)),
                  ],
                )),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildHeaderCell(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        text,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildCell(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        text,
        style: const TextStyle(fontSize: 10),
        textAlign: TextAlign.center,
      ),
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

    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    // Sort for Snowball (smallest balance first)
    final snowballList = List<DebtLoan>.from(owed)..sort((a, b) => a.balance.compareTo(b.balance));
    
    // Sort for Avalanche (highest interest rate first)
    final avalancheList = List<DebtLoan>.from(owed)..sort((a, b) => b.interestRate.compareTo(a.interestRate));

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: GlassmorphismCard(
        padding: const EdgeInsets.all(16),
        color: isDark ? AppColors.dialogDark.withValues(alpha: 0.4) : Colors.black.withValues(alpha: 0.02),
        borderColor: AppColors.expense.withValues(alpha: 0.2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.analytics_outlined, color: AppColors.expense, size: 20),
                SizedBox(width: 8),
                Text(
                  'Debt Payoff Strategy Guide',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Compare two popular payoff strategies for your current debts:',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Snowball
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '❄️ Debt Snowball',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isDark ? Colors.blue.shade300 : Colors.blue.shade700,
                          ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Pay smallest balance first for quick wins and motivation.',
                        style: TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      const Text('PAYOFF ORDER:', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey)),
                      ...snowballList.map((d) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '- ${d.name} (${CurrencyFormatter.format(d.balance, currency)})',
                          style: const TextStyle(fontSize: 10),
                        ),
                      )),
                      _outcome(DebtLoan.payoffPlan(snowballList)),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                // Avalanche
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '⚡ Debt Avalanche',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isDark ? Colors.amber.shade300 : Colors.amber.shade700,
                          ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Pay highest interest first. Mathematically saves the most interest.',
                        style: TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      const Text('PAYOFF ORDER:', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey)),
                      ...avalancheList.map((d) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '- ${d.name} (${_rate(d.interestRate)}%)',
                          style: const TextStyle(fontSize: 10),
                        ),
                      )),
                      _outcome(DebtLoan.payoffPlan(avalancheList)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// What the order gives at today's payments, each finished payment passed on.
  Widget _outcome(({int months, int interestMinor, DebtLoan? stuck}) plan) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          plan.stuck == null
              ? 'Debt-free in ${plan.months} months, interest ${CurrencyFormatter.format(plan.interestMinor / 100, currency)}'
              : 'Not debt-free at these payments: raise the payment on ${plan.stuck!.name}',
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
        ),
      );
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
    return AlertDialog(
      scrollable: true,
      title: Text('Record Payment to ${debt.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Current Balance: ${CurrencyFormatter.format(debt.balance, currency)}',
            style: const TextStyle(fontSize: 13, color: Colors.grey),
          ),
          const SizedBox(height: 16),
          const Text('Source Account', style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 6),
          DropdownButtonFormField<int>(
            key: ValueKey(selected?.id),
            value: selected?.id,
            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
            items: eligible.map((acc) => DropdownMenuItem(value: acc.id, child: Text('${acc.name} (${CurrencyFormatter.format(acc.balance, currency)})'))).toList(),
            onChanged: _saving ? null : (val) {
              if (val != null) setState(() => _accountId = val);
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Payment Amount',
              prefixIcon: Icon(Icons.payment),
            ),
          ),
          if (_splitsInterest) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _interestController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Interest part',
                prefixIcon: Icon(Icons.percent),
                helperText: 'One month’s interest on the balance. Change it to match your loan statement.',
                helperMaxLines: 3,
              ),
            ),
            if (amountMinor > 0 && interestMinor >= 0 && interestMinor <= amountMinor) ...[
              const SizedBox(height: 8),
              Text(
                '${CurrencyFormatter.format(interestMinor / 100, currency)} goes to interest and '
                '${CurrencyFormatter.format((amountMinor - interestMinor) / 100, currency)} lowers the balance.',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ],
          const SizedBox(height: 12),
          InkWell(
            onTap: _saving ? null : _pickDate,
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Payment date',
                prefixIcon: Icon(Icons.calendar_today),
              ),
              child: Text(DateFormat('MMMM dd, yyyy').format(_date ?? DateTime.now())),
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
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.expense,
            foregroundColor: Colors.white,
          ),
          onPressed: selected == null || _saving ? null : () => _submit(selected),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
