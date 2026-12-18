import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../providers/card_billing_provider.dart';

import '../../core/utils/currency_formatter.dart';
import '../../models/account.dart';
import '../../theme/app_theme.dart';

class AccountCard extends StatelessWidget {
  final Account account;
  final String currency;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool compact;
  final DateTime? billingDay;

  const AccountCard({
    super.key,
    required this.account,
    required this.currency,
    required this.onTap,
    this.onLongPress,
    this.compact = false,
    this.billingDay,
  });

  IconData _getIconData(String iconName) {
    switch (iconName) {
      case 'account_balance':
        return Icons.account_balance;
      case 'payments':
        return Icons.payments;
      case 'credit_card':
        return Icons.credit_card;
      case 'savings':
        return Icons.savings;
      case 'trending_up':
        return Icons.trending_up;
      default:
        return Icons.wallet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accountColor = Color(
      int.tryParse('0xFF${account.color.replaceAll('#', '')}') ?? 0xFFE53935,
    );
    final accent = Color.alphaBlend(
      colors.onSurface.withValues(alpha: isDark ? 0.20 : 0.35),
      accountColor,
    );
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final amountStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
    );
    final billing = billingDay != null;
    final useCompact = compact && !billing;
    final rawLimit = account.limitAmount ?? 0;
    final limit = rawLimit.isFinite ? rawLimit : 0.0;
    final limitMinor =
        billing && limit > 0 ? account.limitAmountMinorUnits : null;
    final hasBillingLimit = (limitMinor ?? 0) > 0;
    final showsCreditDetails = account.type == 'Credit Card' && limit > 0;
    final utilization =
        showsCreditDetails ? account.pendingPayment / limit : 0.0; // signed: an overpaid card owes nothing
    final usedColor = utilization > 0.8
        ? colors.error
        : utilization > 0.5
            ? (isDark ? Colors.orangeAccent : Colors.brown)
            : (isDark ? Colors.greenAccent : Colors.green.shade800);
    final amount = billing
        ? (hasBillingLimit ? account.availableCreditMinorUnits / 100 : 0.0)
        : (showsCreditDetails
            ? limit - account.pendingPayment
            : account.balance);

    final amountText = Text(
      CurrencyFormatter.format(amount, currency),
      style: amountStyle?.copyWith(
        color: amount < 0 ? colors.error : colors.onSurface,
      ),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          account.name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          account.isArchived ? '${account.type} · Archived' : account.type,
          style: detailStyle,
        ),
      ],
    );

    final icon = Container(
      width: useCompact ? 34 : 40,
      height: useCompact ? 34 : 40,
      decoration: BoxDecoration(
        color: accountColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(_getIconData(account.icon), size: 19, color: accent),
    );
    final pending = Text(
      'Pending payment: ${CurrencyFormatter.format(account.pendingPayment, currency)}',
      style: detailStyle?.copyWith(
        color: account.pendingPayment > 0 ? colors.error : null,
        fontWeight: FontWeight.w600,
      ),
    );
    final used = Text(
      'Utilized: ${(utilization * 100).toStringAsFixed(0)}% of ${CurrencyFormatter.format(limit, currency)}',
      style: detailStyle,
    );
    final progress = AnimatedCreditProgressBar(
      ratio: utilization.clamp(0.0, 1.0),
      activeColor: usedColor,
    );

    return Material(
      color: Color.alphaBlend(
        accountColor.withValues(alpha: isDark ? 0.12 : 0.07),
        colors.surfaceContainerLow,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withValues(alpha: 0.32)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.all(useCompact ? 12 : 16),
          child: useCompact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: icon),
                    const SizedBox(height: 8),
                    Text(
                      account.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      account.isArchived
                          ? '${account.type} · Archived'
                          : account.type,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: detailStyle,
                    ),
                    const SizedBox(height: 7),
                    Text(showsCreditDetails ? 'Remaining limit' : 'Balance',
                        style: detailStyle),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: amountText,
                    ),
                    if (showsCreditDetails) ...[
                      const Spacer(),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: pending,
                      ),
                      const SizedBox(height: 5),
                      progress,
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: used,
                      ),
                    ],
                  ],
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final stacked = constraints.maxWidth < 320 ||
                        MediaQuery.textScalerOf(context).scale(16) > 21;
                    final amountBlock = Column(
                      crossAxisAlignment: stacked
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.end,
                      children: [
                        if (billing || showsCreditDetails)
                          Text('Remaining limit', style: detailStyle),
                        if (billing && !hasBillingLimit)
                          Text('Unavailable', style: detailStyle)
                        else
                          amountText,
                      ],
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            icon,
                            const SizedBox(width: 12),
                            Expanded(
                              child: stacked
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        details,
                                        const SizedBox(height: 6),
                                        amountBlock,
                                      ],
                                    )
                                  : details,
                            ),
                            if (!stacked) ...[
                              const SizedBox(width: 12),
                              Flexible(child: amountBlock),
                            ],
                          ],
                        ),
                        if (billing) ...[
                          const SizedBox(height: 10),
                          Divider(height: 1, color: colors.outlineVariant),
                          const SizedBox(height: 10),
                          _BilledCreditDetails(
                            account: account,
                            day: billingDay!,
                            limitMinor: hasBillingLimit ? limitMinor : null,
                            currency: currency,
                            style: detailStyle,
                          ),
                        ] else if (showsCreditDetails) ...[
                          const SizedBox(height: 10),
                          Divider(height: 1, color: colors.outlineVariant),
                          const SizedBox(height: 10),
                          pending,
                          const SizedBox(height: 6),
                          used,
                          const SizedBox(height: 8),
                          progress,
                        ],
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _BilledCreditDetails extends ConsumerWidget {
  const _BilledCreditDetails({
    required this.account,
    required this.day,
    required this.limitMinor,
    required this.currency,
    required this.style,
  });

  final Account account;
  final DateTime day;
  final int? limitMinor;
  final String currency;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(cardBillingProvider((account, day)));
    final outstanding = account.pendingPaymentMinorUnits;
    final limit = limitMinor;
    String money(int amount) =>
        CurrencyFormatter.format(amount / 100, currency);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        summary.when(
          skipLoadingOnReload: false,
          loading: () => Text('Updating billing amounts…', style: style),
          error: (_, __) => Text(
              'Billing amounts unavailable. Open the card for details.',
              style: style),
          data: (value) {
            final due = value.oldestDue;
            final dueLabel =
                due == null ? '' : ' — Due ${DateFormat.yMMMMd().format(due)}';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Billed: ${money(value.billed)}$dueLabel', style: style),
                Text('Unbilled: ${money(value.unbilled)}', style: style),
                if (value.credit > 0)
                  Text('Credit balance: ${money(value.credit)}', style: style),
                if (limit != null) ...[
                  const SizedBox(height: 8),
                  CreditLimitSegments(
                    billed: value.billed / limit,
                    unbilled: value.unbilled / limit,
                    available:
                        math.max(0, account.availableCreditMinorUnits) / limit,
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        Text('Total outstanding: ${money(outstanding)}',
            style: style?.copyWith(fontWeight: FontWeight.w700)),
        if (limit != null)
          Text(
              'Utilized: ${(outstanding * 100 / limit).toStringAsFixed(0)}% of ${money(limit)}',
              style: style),
      ],
    );
  }
}

class CreditLimitSegments extends StatelessWidget {
  const CreditLimitSegments({
    super.key,
    required this.billed,
    required this.unbilled,
    required this.available,
  });

  final double billed;
  final double unbilled;
  final double available;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final red = math.min(1.0, billed);
    final yellow = math.min(1.0 - red, unbilled);
    String percent(double value) => '${(value * 100).toStringAsFixed(2)}%';

    return Semantics(
      container: true,
      label: 'Credit limit breakdown. Billed ${percent(billed)}, '
          'unbilled ${percent(unbilled)}, available credit ${percent(available)}.'
          '${billed + unbilled > 1 ? ' Display capped at the credit limit.' : ''}',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            width: constraints.maxWidth,
            height: 6,
            child: ColoredBox(
              color: colors.onSurface.withValues(alpha: 0.16),
              child: Row(
                // Childless fills need the track's full height to paint.
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: constraints.maxWidth * red,
                    child: const ColoredBox(color: AppColors.expense),
                  ),
                  SizedBox(
                    width: constraints.maxWidth * yellow,
                    child: const ColoredBox(color: AppColors.gold),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SliverAccountBoxes extends StatelessWidget {
  const SliverAccountBoxes({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.fullWidth,
  });

  final int itemCount;
  final bool Function(int index)? fullWidth;
  final Widget Function(BuildContext context, int index, bool compact)
      itemBuilder;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final fitsBoxes = constraints.crossAxisExtent >= 344 &&
            MediaQuery.textScalerOf(context).scale(16) <= 19.2;
        if (!fitsBoxes) {
          return SliverList.separated(
            itemCount: itemCount,
            itemBuilder: (context, index) => itemBuilder(context, index, false),
            separatorBuilder: (_, __) => const SizedBox(height: 12),
          );
        }
        final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: constraints.crossAxisExtent >= 720 ? 3 : 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: 214,
        );
        Widget grid(int start, int count) => SliverGrid(
              gridDelegate: gridDelegate,
              delegate: SliverChildBuilderDelegate(
                (context, index) => itemBuilder(context, start + index, true),
                childCount: count,
              ),
            );

        final predicate = fullWidth;
        if (predicate == null) return grid(0, itemCount);
        final groups = <Widget>[];
        var start = 0;
        while (start < itemCount) {
          final wide = predicate(start);
          var end = start + 1;
          while (end < itemCount && predicate(end) == wide) {
            end++;
          }
          final offset = start;
          final count = end - start;
          if (groups.isNotEmpty) {
            groups.add(const SliverToBoxAdapter(child: SizedBox(height: 12)));
          }
          groups.add(wide
              ? SliverList.separated(
                  itemCount: count,
                  itemBuilder: (context, index) =>
                      itemBuilder(context, offset + index, false),
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                )
              : grid(offset, count));
          start = end;
        }
        return SliverMainAxisGroup(slivers: groups);
      },
    );
  }
}

class AnimatedCreditProgressBar extends StatelessWidget {
  const AnimatedCreditProgressBar({
    super.key,
    required this.ratio,
    required this.activeColor,
  });

  final double ratio;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: ratio),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 400),
      curve: Curves.easeOut,
      builder: (context, value, child) {
        return LinearProgressIndicator(
          value: value,
          minHeight: 6,
          borderRadius: BorderRadius.circular(6),
          backgroundColor: colors.onSurface.withValues(alpha: 0.12),
          color: activeColor,
        );
      },
    );
  }
}
