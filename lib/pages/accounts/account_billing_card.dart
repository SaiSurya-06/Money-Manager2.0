import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/credit_cards/card_billing.dart';
import '../../core/utils/currency_formatter.dart';
import '../../models/account.dart';
import '../../providers/card_billing_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../budgets/widgets/financial_info.dart';

class AccountBillingCard extends ConsumerWidget {
  const AccountBillingCard({
    super.key,
    required this.account,
    required this.date,
    required this.currency,
    required this.configure,
  });

  final Account account;
  final DateTime date;
  final String currency;
  final VoidCallback configure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final encoded = account.billingConfiguration;
    var enabled = false;
    if (encoded != null) {
      try {
        enabled = BillingConfiguration.decode(encoded).enabled;
      } catch (_) {
        return const Center(
            child: Text('Billing configuration could not be read.'));
      }
    }
    if (!enabled) {
      return TextButton.icon(
        onPressed: configure,
        icon: const Icon(Icons.event_outlined),
        label: const Text('Configure Billing Cycle'),
      );
    }
    final summary =
        ref.watch(cardBillingProvider((account, billingDate(date))));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: GlassmorphismCard(
        padding: const EdgeInsets.all(16),
        child: summary.when(
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => Text(error is FormatException
              ? error.message
              : 'Billing is unavailable. Reopen this card to retry.'),
          data: (value) => _BillingSummary(value, currency, billingDate(date)),
        ),
      ),
    );
  }
}

class _BillingSummary extends StatelessWidget {
  const _BillingSummary(this.summary, this.currency, this.today);

  final CardBillingSummary summary;
  final String currency;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final due = summary.oldestDue;
    final format = DateFormat.yMMMd();
    final status = summary.credit > 0
        ? 'Credit balance'
        : due == null
            ? ((summary.latestStatementAmount ?? 0) == 0
                ? 'No billed amount'
                : 'Paid')
            : due.isBefore(today)
                ? 'Overdue'
                : summary.partiallyPaid
                    ? 'Partially paid'
                    : 'Payment due';
    String money(int value) => CurrencyFormatter.format(value / 100, currency);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FinancialLabel(FinancialMetric.cardEstimate),
        Text(status, style: Theme.of(context).textTheme.titleSmall),
        Wrap(
          spacing: 24,
          runSpacing: 4,
          children: [
            FinancialValue(FinancialMetric.cardOutstanding,
                money(summary.billed + summary.unbilled)),
            FinancialValue(FinancialMetric.cardBilled, money(summary.billed)),
            FinancialValue(
                FinancialMetric.cardUnbilled, money(summary.unbilled)),
          ],
        ),
        if (summary.credit > 0) Text('Credit balance ${money(summary.credit)}'),
        if (summary.latestStatementAmount != null)
          Text(
              'Latest statement at close ${money(summary.latestStatementAmount!)}'),
        if (due != null)
          FinancialValue(FinancialMetric.cardDue, format.format(due)),
        FinancialValue(
            FinancialMetric.cardClose, format.format(summary.nextClose)),
        Text(
            'Current cycle ${format.format(summary.periodStart)} – ${format.format(summary.nextClose)}'),
        Text('Next statement due ${format.format(summary.nextDue)}'),
      ],
    );
  }
}
