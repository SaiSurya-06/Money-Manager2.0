import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/credit_cards/card_billing.dart';
import '../../core/utils/currency_formatter.dart';
import '../../models/account.dart';
import '../../providers/card_billing_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/notice.dart';
import '../../widgets/common/status_pill.dart';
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
    const margin = EdgeInsets.fromLTRB(16, 0, 16, 24);
    Widget problem(String message) => Notice(
          icon: Icons.error_outline,
          color: AppPalette.of(context).expense,
          child: Text(message),
        );
    final encoded = account.billingConfiguration;
    var enabled = false;
    if (encoded != null) {
      try {
        enabled = BillingConfiguration.decode(encoded).enabled;
      } catch (_) {
        return Padding(padding: margin, child: problem('Billing configuration could not be read.'));
      }
    }
    if (!enabled) {
      return Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.fromLTRB(4, 0, 16, 16),
        child: TextButton.icon(
          onPressed: configure,
          icon: const Icon(Icons.event_outlined),
          label: const Text('Configure Billing Cycle'),
        ),
      );
    }
    final summary =
        ref.watch(cardBillingProvider((account, billingDate(date))));
    return Padding(
      padding: margin,
      child: summary.when(
        loading: () => const GlassmorphismCard(child: LinearProgressIndicator()),
        error: (error, _) => problem(error is FormatException
            ? error.message
            : 'Billing is unavailable. Reopen this card to retry.'),
        data: (value) => _BillingSummary(value, currency, billingDate(date)),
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
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final (status, tone) = summary.credit > 0
        ? ('Credit balance', palette.income)
        : due == null
            ? ((summary.latestStatementAmount ?? 0) == 0
                ? ('No billed amount', null)
                : ('Paid', palette.income))
            : due.isBefore(today)
                ? ('Overdue', palette.expense)
                : summary.partiallyPaid
                    ? ('Partially paid', palette.gold)
                    : ('Payment due', palette.gold);
    String money(int value) => CurrencyFormatter.format(value / 100, currency);
    // One line of the statement. The value goes under its label where the two do not fit side by side.
    Widget line(FinancialMetric metric, Widget value, [TextStyle? style]) => SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [FinancialLabel(metric, style: style), value],
          ),
        );
    return GlassmorphismCard(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), // the first line is 48 high, for its info button
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(FinancialMetric.cardEstimate, StatusPill(status, color: tone), text.titleSmall),
          line(
            FinancialMetric.cardBilled,
            FittedBox(fit: BoxFit.scaleDown, child: Text(money(summary.billed), style: text.headlineMedium)),
          ),
          if (summary.credit > 0) Text('Credit balance ${money(summary.credit)}', style: text.bodySmall),
          if (summary.latestStatementAmount != null)
            Text('Latest statement at close ${money(summary.latestStatementAmount!)}', style: text.bodySmall),
          if (due != null)
            line(FinancialMetric.cardDue, Text(format.format(due), style: text.titleSmall))
          else
            const SizedBox(height: 16),
          const Divider(),
          line(FinancialMetric.cardUnbilled, Text(money(summary.unbilled), style: text.titleSmall)),
          line(
            FinancialMetric.cardOutstanding,
            Text(money(summary.billed + summary.unbilled), style: text.titleSmall),
          ),
          const Divider(),
          line(FinancialMetric.cardClose, Text(format.format(summary.nextClose), style: text.titleSmall)),
          Text(
            'Current cycle ${format.format(summary.periodStart)} – ${format.format(summary.nextClose)}',
            style: text.bodySmall,
          ),
          const SizedBox(height: 4),
          Text('Next statement due ${format.format(summary.nextDue)}', style: text.bodySmall),
        ],
      ),
    );
  }
}
