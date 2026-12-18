import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/account.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/toast_notification.dart';
import 'package:intl/intl.dart';
import '../../core/credit_cards/card_billing.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/money.dart';
import '../../providers/transactions_provider.dart' show transactionsProvider;
import '../budgets/widgets/financial_info.dart';
import 'account_form_preview.dart';
import '../../theme/app_theme.dart';

class AccountForm extends ConsumerStatefulWidget {
  final Account? account;

  const AccountForm({super.key, this.account});

  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _balanceController;
  late TextEditingController _limitController;
  late TextEditingController _billingStartController;
  late TextEditingController _statementDueController;
  late TextEditingController _minimumDueController;
  final _initialBilledController = TextEditingController();
  BillingConfiguration? _savedBilling;
  DateTime? _initialDue;
  bool _billingEnabled = false;
  bool _billingUnreadable = false;
  bool _saving = false;
  int _futureAdjustment = 0;
  late String _selectedType;
  late String _selectedIcon;
  late String _selectedColor;
  late bool _isShared;

  final List<String> _types = [
    'Bank',
    'Cash',
    'Credit Card',
    'Savings',
    'Investment'
  ];

  final List<Map<String, String>> _icons = [
    {'name': 'Bank', 'key': 'account_balance'},
    {'name': 'Cash', 'key': 'payments'},
    {'name': 'Card', 'key': 'credit_card'},
    {'name': 'Savings', 'key': 'savings'},
    {'name': 'Investment', 'key': 'trending_up'},
  ];

  final List<Map<String, String>> _colors = [
    {'name': 'Emerald', 'hex': '#00A86B'},
    {'name': 'Red', 'hex': '#E53935'},
    {'name': 'Sapphire', 'hex': '#1E88E5'},
    {'name': 'Purple', 'hex': '#8E24AA'},
    {'name': 'Orange', 'hex': '#FB8C00'},
    {'name': 'Gold', 'hex': '#D4AF37'},
    {'name': 'Rose Gold', 'hex': '#B76E79'},
    {'name': 'Charcoal', 'hex': '#36454F'},
    {'name': 'Midnight Blue', 'hex': '#191970'},
    {'name': 'Orchid', 'hex': '#DA70D6'},
  ];

  @override
  void initState() {
    super.initState();
    final acc = widget.account;
    _nameController = TextEditingController(text: acc?.name ?? '');
    _balanceController =
        TextEditingController(text: acc?.balance.toString() ?? '0.0');
    _limitController =
        TextEditingController(text: acc?.limitAmount?.toString() ?? '');
    final source = acc?.billingConfiguration;
    if (source != null) {
      try {
        _savedBilling = BillingConfiguration.decode(source);
        _billingEnabled = _savedBilling!.enabled;
      } catch (_) {
        _billingUnreadable = true;
      }
    }
    final rule = _savedBilling?.rules.last;
    if (acc?.id != null && acc?.type == 'Credit Card') {
      _futureAdjustment = CardBilling.initialOutstanding(acc!,
              ref.read(transactionsProvider).transactions, DateTime.now()) +
          acc.balanceMinorUnits;
    }
    _billingStartController = TextEditingController(
        text: (rule?.statementDay ?? acc?.billingCycleStartDay)?.toString() ??
            '');
    _statementDueController = TextEditingController(
        text: (rule?.dueDay ?? acc?.statementDueDay)?.toString() ?? '');
    _minimumDueController =
        TextEditingController(text: acc?.minimumDue?.toString() ?? '');
    _selectedType = acc?.type ?? 'Bank';
    _selectedIcon = acc?.icon ?? 'account_balance';
    _selectedColor = acc?.color ?? '#1E88E5';
    _isShared = acc?.isShared ?? false;

    _nameController.addListener(() => setState(() {}));
    _balanceController.addListener(() => setState(() {}));
    _limitController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    _limitController.dispose();
    _billingStartController.dispose();
    _statementDueController.dispose();
    _minimumDueController.dispose();
    _initialBilledController.dispose();
    super.dispose();
  }

  int get _initialOutstanding {
    final balance = double.tryParse(_balanceController.text);
    if (balance == null || !balance.isFinite) return 0;
    return -Money.fromMajorUnits(balance).minorUnits + _futureAdjustment;
  }

  int? get _initialBilled {
    final text = _initialBilledController.text.trim();
    if (!RegExp(r'^[0-9]+(?:\.[0-9]{1,2})?$').hasMatch(text)) return null;
    final parts = text.split('.');
    final whole = int.tryParse(parts.first);
    if (whole == null || whole > _initialOutstanding ~/ 100) return null;
    final fraction =
        parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0'));
    return whole * 100 + fraction;
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final original = widget.account;
    final now = billingDate(DateTime.now());
    var encoded = original?.billingConfiguration;
    if (_selectedType == 'Credit Card' && !_billingUnreadable) {
      try {
        if (_savedBilling != null) {
          final last = _savedBilling!.rules.last;
          final statementDay = _billingEnabled
              ? int.parse(_billingStartController.text.trim())
              : last.statementDay;
          final dueDay = _billingEnabled
              ? int.parse(_statementDueController.text.trim())
              : last.dueDay;
          if (_billingEnabled != _savedBilling!.enabled ||
              statementDay != last.statementDay ||
              dueDay != last.dueDay) {
            encoded = _savedBilling!
                .edit(
                  enabled: _billingEnabled,
                  today: now,
                  statementDay: statementDay,
                  dueDay: dueDay,
                )
                .encode();
          }
        } else if (_billingEnabled) {
          final billed = _initialOutstanding > 0 ? _initialBilled! : 0;
          if (billed > 0 && _initialDue == null) {
            throw const FormatException(
                'Select the oldest unpaid statement due date.');
          }
          if (original?.id != null) {
            final actualAdjustment = CardBilling.initialOutstanding(original!,
                    ref.read(transactionsProvider).transactions, now) +
                original.balanceMinorUnits;
            if (actualAdjustment != _futureAdjustment) {
              setState(() => _futureAdjustment = actualAdjustment);
              throw const FormatException(
                  'Dated transactions changed. Review the updated split and save again.');
            }
          }
          encoded = BillingConfiguration(
            enabled: true,
            initialOutstanding: _initialOutstanding,
            initialBilled: billed,
            initialDue: billed > 0 ? _initialDue : null,
            rules: [
              BillingRule(now, int.parse(_billingStartController.text.trim()),
                  int.parse(_statementDueController.text.trim()))
            ],
          ).encode();
        }
      } on FormatException catch (error) {
        ToastNotification.show(context, error.message, isError: true);
        return;
      }
    }

    final name = _nameController.text.trim();
    final balance = double.parse(_balanceController.text);
    final limit = _selectedType == 'Credit Card'
        ? double.tryParse(_limitController.text)
        : null;
    final minimumDue = _selectedType == 'Credit Card'
        ? double.tryParse(_minimumDueController.text)
        : null;
    setState(() => _saving = true);
    final accounts = ref.read(accountsProvider.notifier);
    final bool success;
    if (original == null) {
      final id = await accounts.addAccount(
          name,
          _selectedType,
          balance,
          _selectedIcon,
          _selectedColor,
          _isShared,
          limit,
          null,
          null,
          minimumDue,
          encoded);
      success = id != null;
    } else {
      final updated = original.copyWith(
        name: name,
        type: _selectedType,
        balance: balance,
        icon: _selectedIcon,
        color: _selectedColor,
        isShared: _isShared,
        limitAmount: limit,
        minimumDue: minimumDue,
        billingConfiguration: encoded,
      );
      success = await accounts.updateAccount(
        updated,
        updateBalance: updated.balanceMinorUnits != original.balanceMinorUnits,
        billingPrevious:
            encoded == original.billingConfiguration ? null : original,
      );
    }

    if (!mounted) return;
    setState(() => _saving = false);
    if (success) {
      ToastNotification.show(
        context,
        original == null
            ? 'Account created successfully!'
            : 'Account updated successfully!',
      );
      Navigator.pop(context);
    } else {
      final error = ref.read(accountsProvider).errorMessage;
      ToastNotification.show(context, error ?? 'Could not save this account.',
          isError: true);
    }
  }

  int? _validDay(String text) {
    final value = int.tryParse(text.trim());
    return value != null && value >= 1 && value <= 31 ? value : null;
  }

  Widget _billingFields(String currency) {
    if (_billingUnreadable) {
      return const Text(
          'Saved billing settings could not be read. Other account edits are available.');
    }

    final day = _validDay(_billingStartController.text);
    final due = _validDay(_statementDueController.text);
    final today = billingDate(DateTime.now());
    final effective = nextBillingDay(today);
    final rule =
        day != null && due != null ? BillingRule(effective, day, due) : null;
    final first = rule?.closeInMonth(effective);
    final next = first == null || !first.isBefore(effective)
        ? first
        : rule!.closeInMonth(DateTime.utc(effective.year, effective.month + 1));
    final dateFormat = DateFormat.yMMMd();
    final outstanding = _initialOutstanding;
    final billed = _initialBilled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable billing cycle'),
          subtitle:
              const Text('Track estimated statements and unbilled spending'),
          value: _billingEnabled,
          onChanged: (value) => setState(() => _billingEnabled = value),
        ),
        if (_billingEnabled) ...[
          const FinancialLabel(FinancialMetric.cardClose),
          TextFormField(
            controller: _billingStartController,
            keyboardType: TextInputType.number,
            decoration:
                const InputDecoration(labelText: 'Statement day of month'),
            onChanged: (_) => setState(() {}),
            validator: (value) => _validDay(value ?? '') == null
                ? 'Enter a day from 1 to 31'
                : null,
          ),
          const FinancialLabel(FinancialMetric.cardDue),
          TextFormField(
            controller: _statementDueController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'Due day of the following month'),
            onChanged: (_) => setState(() {}),
            validator: (value) => _validDay(value ?? '') == null
                ? 'Enter a day from 1 to 31'
                : null,
          ),
          const SizedBox(height: 12),
          if (next != null) ...[
            Text('Next statement ${dateFormat.format(next)}'),
            Text('Payment due ${dateFormat.format(rule!.dueFor(next))}'),
          ],
          if (_savedBilling != null)
            Text(
                'Schedule changes apply from ${dateFormat.format(effective)}. Existing statement due dates stay in place.'),
          if (_savedBilling == null && outstanding > 0) ...[
            const SizedBox(height: 16),
            Text(
                'Classify ${CurrencyFormatter.format(outstanding / 100, currency)} outstanding through ${dateFormat.format(today)}. This keeps your ledger balance intact.'),
            TextFormField(
              controller: _initialBilledController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Remaining billed amount',
                  helperText: 'Enter 0 when no bill is unpaid.'),
              onChanged: (_) => setState(() {}),
              validator: (_) => billed == null || billed > outstanding
                  ? 'Enter an amount up to the outstanding balance'
                  : null,
            ),
            if (billed != null && billed <= outstanding)
              Text(
                  'Initial unbilled ${CurrencyFormatter.format((outstanding - billed) / 100, currency)}'),
            if (billed != null && billed > 0)
              OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined),
                label: Text(_initialDue == null
                    ? 'Select oldest unpaid due date'
                    : 'Oldest unpaid due ${dateFormat.format(_initialDue!)}'),
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate: _initialDue ?? DateTime.now(),
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2200),
                  );
                  if (mounted && date != null) {
                    setState(() => _initialDue = billingDate(date));
                  }
                },
              ),
          ],
        ],
      ],
    );
  }

  Future<void> _toggleArchive() async {
    final acc = widget.account!;
    final accId = acc.id!;
    if (acc.isArchived) {
      final success =
          await ref.read(accountsProvider.notifier).restoreAccount(accId);
      if (success && mounted) {
        ToastNotification.show(context, 'Account restored successfully.');
        Navigator.pop(context);
      }
    } else {
      final success =
          await ref.read(accountsProvider.notifier).archiveAccount(accId);
      if (success && mounted) {
        ToastNotification.show(context,
            'Account archived. It is now hidden from active selection.');
        Navigator.pop(context);
      }
    }
  }

  Future<void> _delete() async {
    final accId = widget.account!.id!;
    final txCount =
        await ref.read(accountsProvider.notifier).getTransactionCount(accId);

    if (txCount > 0) {
      if (!mounted) return;
      final shouldArchive = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Account Has Transactions'),
          content: Text(
            'This account has $txCount recorded transaction(s). To protect your financial history and ensure reporting integrity, it cannot be permanently deleted.\n\n'
            'Would you like to archive this account instead? Archiving preserves all historical records while hiding the account from daily transactions.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Archive Account'),
            ),
          ],
        ),
      );

      if (shouldArchive == true && mounted) {
        final success =
            await ref.read(accountsProvider.notifier).archiveAccount(accId);
        if (success && mounted) {
          ToastNotification.show(context, 'Account archived successfully.');
          Navigator.pop(context);
        }
      }
      return;
    }

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Account'),
        content: const Text(
            'This account has 0 transactions. Are you sure you want to permanently delete it?'),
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

    if (confirmed == true && mounted) {
      final success =
          await ref.read(accountsProvider.notifier).deleteAccount(accId);
      if (success && mounted) {
        ToastNotification.show(context, 'Account deleted.');
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currency =
        ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';

    // Mock an account for live preview
    final previewAccount = Account(
      id: widget.account?.id,
      name: _nameController.text.trim().isEmpty
          ? 'Account Preview'
          : _nameController.text.trim(),
      type: _selectedType,
      balance: double.tryParse(_balanceController.text) ?? 0.0,
      icon: _selectedIcon,
      color: _selectedColor,
      isShared: _isShared,
      createdAt: widget.account?.createdAt ?? DateTime.now(),
      limitAmount: double.tryParse(_limitController.text),
      isArchived: widget.account?.isArchived ?? false,
      billingCycleStartDay: int.tryParse(_billingStartController.text),
      statementDueDay: int.tryParse(_statementDueController.text),
      minimumDue: double.tryParse(_minimumDueController.text),
    );

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 20,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Drag Handle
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
                widget.account == null ? 'Create New Account' : 'Edit Account',
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),

              // Dynamic Card Preview
              AccountFormPreview(account: previewAccount, currency: currency),
              const SizedBox(height: 20),

              // Name Field
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Account Name',
                  prefixIcon: Icon(Icons.edit_outlined),
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Please enter an account name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              // Initial / Current Balance Field
              TextFormField(
                controller: _balanceController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: _selectedType == 'Credit Card'
                      ? 'Outstanding Balance (negative for debt)'
                      : 'Current Balance',
                  prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
                ),
                validator: (val) {
                  if (val == null || val.isEmpty) {
                    return 'Please enter a balance';
                  }
                  if (double.tryParse(val)?.isFinite != true) {
                    return 'Please enter a valid number';
                  }
                  return null;
                },
              ),

              if (_selectedType == 'Credit Card') ...[
                const SizedBox(height: 16),
                TextFormField(
                  controller: _limitController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Total Credit Limit',
                    prefixIcon: Icon(Icons.credit_score_outlined),
                  ),
                  validator: (val) {
                    if (val == null || val.isEmpty) {
                      return 'Please enter a credit limit';
                    }
                    if (double.tryParse(val)?.isFinite != true ||
                        double.parse(val) <= 0) {
                      return 'Please enter a valid limit';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                _billingFields(currency),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _minimumDueController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Minimum Amount Due (optional)',
                    prefixIcon: Icon(Icons.price_check_outlined),
                  ),
                ),
              ],

              const SizedBox(height: 16),

              // Account Type dropdown
              DropdownButtonFormField<String>(
                isExpanded: true,
                value: _selectedType,
                decoration: const InputDecoration(
                  labelText: 'Account Type',
                  prefixIcon: Icon(Icons.category_outlined),
                ),
                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                items: _types.map((type) {
                  return DropdownMenuItem(value: type, child: Text(type));
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedType = val;

                      // Auto-select icon match type
                      if (val == 'Bank') _selectedIcon = 'account_balance';
                      if (val == 'Cash') _selectedIcon = 'payments';
                      if (val == 'Credit Card') _selectedIcon = 'credit_card';
                      if (val == 'Savings') _selectedIcon = 'savings';
                      if (val == 'Investment') _selectedIcon = 'trending_up';
                    });
                  }
                },
              ),

              const SizedBox(height: 20),

              // Color Selection Row
              const Text(
                'Color Tag',
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 48,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _colors.length,
                  itemBuilder: (context, index) {
                    final item = _colors[index];
                    final hexStr = '0xFF${item["hex"]!.replaceAll("#", "")}';
                    final color = Color(int.parse(hexStr));
                    final isSelected = _selectedColor == item['hex'];

                    return GestureDetector(
                      onTap: () =>
                          setState(() => _selectedColor = item['hex']!),
                      child: Container(
                        width: 38,
                        height: 38,
                        margin: const EdgeInsets.only(right: 12),
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: isSelected
                              ? Border.all(
                                  color: isDark ? Colors.white : Colors.black,
                                  width: 3)
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              ),

              const SizedBox(height: 16),

              // Icon Selection Row
              const Text(
                'Card Icon',
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 52,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _icons.length,
                  itemBuilder: (context, index) {
                    final item = _icons[index];
                    final key = item['key']!;
                    final isSelected = _selectedIcon == key;

                    IconData iconData;
                    if (key == 'account_balance') {
                      iconData = Icons.account_balance;
                    } else if (key == 'payments') {
                      iconData = Icons.payments;
                    } else if (key == 'credit_card') {
                      iconData = Icons.credit_card;
                    } else if (key == 'savings') {
                      iconData = Icons.savings;
                    } else {
                      iconData = Icons.trending_up;
                    }

                    return GestureDetector(
                      onTap: () => setState(() => _selectedIcon = key),
                      child: Container(
                        width: 44,
                        height: 44,
                        margin: const EdgeInsets.only(right: 12),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppColors.expense.withValues(alpha: 0.15)
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : Colors.black.withValues(alpha: 0.03)),
                          borderRadius: BorderRadius.circular(12),
                          border: isSelected
                              ? Border.all(
                                  color: AppColors.expense, width: 2)
                              : null,
                        ),
                        child: Icon(
                          iconData,
                          color: isSelected
                              ? AppColors.expense
                              : Colors.grey,
                        ),
                      ),
                    );
                  },
                ),
              ),

              const SizedBox(height: 12),
              SwitchListTile(
                key: const Key('account-shared-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Share with partner',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                subtitle: const Text(
                  'Sends this account, its balance and its non-private transactions to a connected partner.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                value: _isShared,
                activeColor: AppColors.expense,
                onChanged: (val) => setState(() => _isShared = val),
              ),
              const SizedBox(height: 12),

              // Save Action Button
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(
                    widget.account == null ? 'Create Account' : 'Save Changes'),
              ),

              if (widget.account != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.gold,
                    side: const BorderSide(color: AppColors.gold),
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _toggleArchive,
                  icon: Icon(widget.account!.isArchived
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined),
                  label: Text(
                    widget.account!.isArchived
                        ? 'Restore Account'
                        : 'Archive Account',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.expense,
                    side: const BorderSide(color: AppColors.expense),
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _delete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete Account',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
