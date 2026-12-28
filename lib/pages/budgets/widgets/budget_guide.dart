import '../../../core/utils/currency_formatter.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../../theme/app_theme.dart';

Future<void> showBudgetGuide(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const BudgetGuide(),
    );

Future<void> showFirstBudgetGuide(BuildContext context) async {
  File? preference;
  try {
    final folder = await getApplicationSupportDirectory();
    preference = File('${folder.path}/budget_guide_seen');
    if (await preference.exists()) return;
  } on FileSystemException {
    // The guide is still available when preference storage is unavailable.
  } on PlatformException {
    // Planning remains available if Android cannot resolve the directory.
  }
  if (!context.mounted) return;
  await showBudgetGuide(context);
  try {
    await preference?.writeAsString('1');
  } on FileSystemException {
    // Dismissing help must not stop budget creation.
  }
}

class BudgetGuide extends StatefulWidget {
  const BudgetGuide({super.key});

  @override
  State<BudgetGuide> createState() => _BudgetGuideState();
}

class _BudgetGuideState extends State<BudgetGuide> {
  static final _steps = [
    (
      'Set planned income',
      '${CurrencyFormatter.symbol}20,000',
      'Enter the income you expect during the selected month. Planning income does not create a transaction or change account balances.',
    ),
    (
      'Allocate your income',
      '${CurrencyFormatter.symbol}20,000 allocated',
      'Assign money to essentials, lifestyle, savings, debt repayments and other commitments. For example, ${CurrencyFormatter.symbol}7,000 essentials, ${CurrencyFormatter.symbol}4,000 lifestyle, ${CurrencyFormatter.symbol}6,000 savings and ${CurrencyFormatter.symbol}3,000 debt repayment.',
    ),
    (
      'Understand your spending budget',
      '${CurrencyFormatter.symbol}11,000 for spending',
      'In this example, essentials and lifestyle make up the spending budget. Savings and debt are separate commitments. An expense counts toward the budget when it is marked eligible.',
    ),
    (
      'Understand the daily allowance',
      '${CurrencyFormatter.symbol}354.84 on day one',
      'A ${CurrencyFormatter.symbol}11,000 budget is split across 31 days. A few days receive one paisa less so the daily amounts add up to exactly ${CurrencyFormatter.symbol}11,000.',
    ),
    (
      'Use daily rollover',
      '${CurrencyFormatter.symbol}550 available tomorrow',
      'If you spend ${CurrencyFormatter.symbol}250 of today’s ${CurrencyFormatter.symbol}400, the remaining ${CurrencyFormatter.symbol}150 adds to tomorrow’s ${CurrencyFormatter.symbol}400 base. Overspending reduces tomorrow’s allowance.',
    ),
    (
      'Start each month independently',
      '${CurrencyFormatter.symbol}0 opening rollover',
      'Daily rollover resets at the start of each month. Previous savings or overspending stay in historical reports. Account balances and ledger records continue as usual.',
    ),
    (
      'Track and review',
      'Plan · Track · Review · Adjust',
      'Plan your allocations, Track daily spending, Review performance and Adjust your budget as needed. The amounts in this guide are examples.',
    ),
  ];
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (title, example, description) = _steps[_step];
    final progress = 'Step ${_step + 1} of ${_steps.length}';
    final isLast = _step == _steps.length - 1;
    return AlertDialog(
      scrollable: true,
      title: const Text('Budget Guide'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(progress, style: text.labelMedium),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (_step + 1) / _steps.length,
            borderRadius: BorderRadius.circular(4),
            semanticsLabel: progress,
          ),
          const SizedBox(height: 24),
          Text(title, style: text.titleMedium),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppPalette.of(context).well,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(example, style: text.titleLarge),
          ),
          const SizedBox(height: 16),
          Text(description),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Skip guide')),
        if (_step > 0)
          TextButton(
              onPressed: () => setState(() => _step--),
              child: const Text('Back')),
        FilledButton(
          onPressed: isLast
              ? () => Navigator.pop(context)
              : () => setState(() => _step++),
          child: Text(isLast ? 'Get Started' : 'Next'),
        ),
      ],
    );
  }
}
