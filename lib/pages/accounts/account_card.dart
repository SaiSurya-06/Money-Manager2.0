import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../providers/card_billing_provider.dart';

import '../../core/utils/currency_formatter.dart';
import '../../models/account.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/icon_tile.dart';

/// An account's own icon on a tile of its own colour.
IconTile accountIconTile(Account account) => IconTile(
      switch (account.icon) {
        'account_balance' => Icons.account_balance,
        'payments' => Icons.payments,
        'credit_card' => Icons.credit_card,
        'savings' => Icons.savings,
        'trending_up' => Icons.trending_up,
        _ => Icons.wallet,
      },
      color: Color(int.tryParse('0xFF${account.color.replaceAll('#', '')}') ?? 0xFFE53935),
    );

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

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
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
        ? palette.expense
        : utilization > 0.5
            ? AppColors.gold
            : palette.income;
    final amount = billing
        ? (hasBillingLimit ? account.availableCreditMinorUnits / 100 : 0.0)
        : (showsCreditDetails
            ? limit - account.pendingPayment
            : account.balance);

    final type = account.isArchived ? '${account.type} · Archived' : account.type;
    Widget fitted(Widget child) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: child,
        );
    final amountText = fitted(Text(
      CurrencyFormatter.format(amount, currency),
      style: text.titleLarge?.copyWith(color: amount < 0 ? palette.expense : null),
    ));
    final pending = Text(
      'Pending payment: ${CurrencyFormatter.format(account.pendingPayment, currency)}',
      style: text.bodySmall?.copyWith(color: account.pendingPayment > 0 ? palette.expense : null),
    );
    final used = Text(
      'Utilized: ${(utilization * 100).toStringAsFixed(0)}% of ${CurrencyFormatter.format(limit, currency)}',
      style: text.bodySmall,
    );
    final progress = AnimatedCreditProgressBar(
      ratio: utilization.clamp(0.0, 1.0),
      activeColor: usedColor,
    );

    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: palette.shadow),
      child: Material(
        // The glass of the other cards as one flat, opaque colour: seen through, it would tint the three parts of the
        // credit bar unevenly.
        color: Color.alphaBlend(palette.glass.first, palette.raised),
        shape: GlassEdge(BorderRadius.circular(16), dark: palette.dark),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: useCompact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          accountIconTile(account),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              type,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: text.bodySmall,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        account.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall,
                      ),
                      const Spacer(),
                      Text(showsCreditDetails ? 'Remaining limit' : 'Balance', style: text.labelMedium),
                      amountText,
                      if (showsCreditDetails) ...[
                        const SizedBox(height: 4),
                        fitted(pending),
                        const SizedBox(height: 4),
                        progress,
                        const SizedBox(height: 4),
                        fitted(used),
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
                            Text('Remaining limit', style: text.labelMedium),
                          if (billing && !hasBillingLimit)
                            Text('Unavailable', style: text.titleSmall?.copyWith(color: palette.muted))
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
                              accountIconTile(account),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(account.name, style: text.titleSmall),
                                    Text(type, style: text.bodySmall),
                                    if (stacked) ...[
                                      const SizedBox(height: 8),
                                      amountBlock,
                                    ],
                                  ],
                                ),
                              ),
                              if (!stacked) ...[
                                const SizedBox(width: 12),
                                Expanded(child: amountBlock),
                              ],
                            ],
                          ),
                          if (billing) ...[
                            const SizedBox(height: 16),
                            _BilledCreditDetails(
                              account: account,
                              day: billingDay!,
                              limitMinor: hasBillingLimit ? limitMinor : null,
                              currency: currency,
                            ),
                          ] else if (showsCreditDetails) ...[
                            const SizedBox(height: 16),
                            pending,
                            const SizedBox(height: 8),
                            progress,
                            const SizedBox(height: 8),
                            used,
                          ],
                        ],
                      );
                    },
                  ),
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
  });

  final Account account;
  final DateTime day;
  final int? limitMinor;
  final String currency;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(cardBillingProvider((account, day)));
    final outstanding = account.pendingPaymentMinorUnits;
    final limit = limitMinor;
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final lead = text.labelMedium?.copyWith(color: palette.ink);
    String money(int amount) =>
        CurrencyFormatter.format(amount / 100, currency);
    // The dot is the colour of this amount's part of the bar.
    Widget part(Color color, String line, TextStyle? style) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (limit != null)
              Container(
                width: 8,
                height: MediaQuery.textScalerOf(context).scale(16), // the line's own height
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            Expanded(child: Text(line, style: style)),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        summary.when(
          skipLoadingOnReload: false,
          loading: () => Text('Updating billing amounts…', style: text.bodySmall),
          error: (_, __) => Text(
              'Billing amounts unavailable. Open the card for details.',
              style: text.bodySmall?.copyWith(color: palette.expense)),
          data: (value) {
            final due = value.oldestDue;
            final dueLabel =
                due == null ? '' : ' — Due ${DateFormat.yMMMMd().format(due)}';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                part(AppColors.expense, 'Billed: ${money(value.billed)}$dueLabel', lead),
                const SizedBox(height: 4),
                part(AppColors.gold, 'Unbilled: ${money(value.unbilled)}', text.bodySmall),
                if (value.credit > 0) ...[
                  const SizedBox(height: 4),
                  Text('Credit balance: ${money(value.credit)}', style: text.bodySmall),
                ],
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
        const SizedBox(height: 8),
        Text('Total outstanding: ${money(outstanding)}', style: lead),
        if (limit != null) ...[
          const SizedBox(height: 4),
          Text(
              'Utilized: ${(outstanding * 100 / limit).toStringAsFixed(0)}% of ${money(limit)}',
              style: text.bodySmall),
        ],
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
        borderRadius: BorderRadius.circular(4),
        child: LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            width: constraints.maxWidth,
            height: 8,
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
            separatorBuilder: (_, __) => const SizedBox(height: 8),
          );
        }
        final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: constraints.crossAxisExtent >= 720 ? 3 : 2,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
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
            groups.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));
          }
          groups.add(wide
              ? SliverList.separated(
                  itemCount: count,
                  itemBuilder: (context, index) =>
                      itemBuilder(context, offset + index, false),
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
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
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: ratio),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 400),
      curve: Curves.easeOut,
      builder: (context, value, child) {
        return LinearProgressIndicator(
          value: value,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: activeColor,
        );
      },
    );
  }
}
