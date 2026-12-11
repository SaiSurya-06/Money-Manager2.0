import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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
  static const _steps = [
    (
      'Set planned income',
      '₹20,000',
      'Enter the income you expect during the selected month. Planning income does not create a transaction or change account balances.',
    ),
    (
      'Allocate your income',
      '₹20,000 allocated',
      'Assign money to essentials, lifestyle, savings, debt repayments and other commitments. For example, ₹7,000 essentials, ₹4,000 lifestyle, ₹6,000 savings and ₹3,000 debt repayment.',
    ),
    (
      'Understand your spending budget',
      '₹11,000 for spending',
      'In this example, essentials and lifestyle make up the spending budget. Savings and debt are separate commitments. An expense counts toward the budget when it is marked eligible.',
    ),
    (
      'Understand the daily allowance',
      '₹354.84 on day one',
      'A ₹11,000 budget is split across 31 days. A few days receive one paisa less so the daily amounts add up to exactly ₹11,000.',
    ),
    (
      'Use daily rollover',
      '₹550 available tomorrow',
      'If you spend ₹250 of today’s ₹400, the remaining ₹150 adds to tomorrow’s ₹400 base. Overspending reduces tomorrow’s allowance.',
    ),
    (
      'Start each month independently',
      '₹0 opening rollover',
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
    final theme = Theme.of(context);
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
          Text(progress),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (_step + 1) / _steps.length,
            semanticsLabel: progress,
          ),
          const SizedBox(height: 16),
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(example,
                  style:
                      TextStyle(color: theme.colorScheme.onPrimaryContainer)),
            ),
          ),
          const SizedBox(height: 12),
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
