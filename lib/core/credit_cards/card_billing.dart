import 'dart:convert';
import 'dart:math' as math;

import '../../models/account.dart';
import '../../models/transaction.dart';
import '../database/database.dart';

// UTC is used only as a timezone-independent representation of a calendar day.
// The input's local calendar components are preserved.
DateTime billingDate(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

DateTime nextBillingDay(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day + 1);

String billingDateKey(DateTime value) =>
    value.toIso8601String().split('T').first;

class BillingRule {
  BillingRule(this.effective, this.statementDay, this.dueDay) {
    if (statementDay < 1 || statementDay > 31 || dueDay < 1 || dueDay > 31) {
      throw const FormatException('Billing days must be between 1 and 31.');
    }
  }

  final DateTime effective;
  final int statementDay;
  final int dueDay;

  DateTime closeInMonth(DateTime date) =>
      _monthDay(date.year, date.month, statementDay);
  DateTime dueFor(DateTime close) =>
      _monthDay(close.year, close.month + 1, dueDay);

  static DateTime _monthDay(int year, int month, int day) => DateTime.utc(
      year, month, math.min(day, DateTime.utc(year, month + 1, 0).day));
}

class BillingConfiguration {
  BillingConfiguration({
    required this.enabled,
    required this.initialOutstanding,
    required this.initialBilled,
    required this.initialDue,
    required List<BillingRule> rules,
  }) : rules = List.unmodifiable(rules) {
    if (rules.isEmpty ||
        initialBilled < 0 ||
        initialBilled > math.max(0, initialOutstanding) ||
        (initialBilled > 0 && initialDue == null)) {
      throw const FormatException(
          'The initial billing split or due date is invalid.');
    }
    for (var i = 1; i < rules.length; i++) {
      if (!rules[i].effective.isAfter(rules[i - 1].effective)) {
        throw const FormatException('Billing schedule dates must increase.');
      }
    }
  }

  final bool enabled;
  final int initialOutstanding;
  final int initialBilled;
  final DateTime? initialDue;
  final List<BillingRule> rules;

  DateTime get opened => rules.first.effective;

  factory BillingConfiguration.decode(String source) {
    final map = jsonDecode(source) as Map<String, dynamic>;
    final due = map['due'] as String?;
    return BillingConfiguration(
      enabled: map['enabled'] as bool,
      initialOutstanding: map['outstanding'] as int,
      initialBilled: map['billed'] as int,
      initialDue: due == null ? null : billingDate(DateTime.parse(due)),
      rules: (map['rules'] as List).map((raw) {
        final rule = raw as List;
        return BillingRule(billingDate(DateTime.parse(rule[0] as String)),
            rule[1] as int, rule[2] as int);
      }).toList(),
    );
  }

  String encode() => jsonEncode({
        'enabled': enabled,
        'outstanding': initialOutstanding,
        'billed': initialBilled,
        'due': initialDue == null ? null : billingDateKey(initialDue!),
        'rules': [
          for (final rule in rules)
            [billingDateKey(rule.effective), rule.statementDay, rule.dueDay],
        ],
      });

  BillingConfiguration edit({
    required bool enabled,
    required DateTime today,
    required int statementDay,
    required int dueDay,
  }) {
    final effective = nextBillingDay(billingDate(today));
    if (rules.last.effective.isAfter(effective)) {
      throw const FormatException(
          'Check the device date before editing the schedule.');
    }
    final schedule =
        rules.where((rule) => rule.effective.isBefore(effective)).toList();
    if (schedule.isEmpty) {
      throw const FormatException(
          'Check the device date before editing the schedule.');
    }
    final last = schedule.last;
    if (last.statementDay != statementDay || last.dueDay != dueDay) {
      schedule.add(BillingRule(effective, statementDay, dueDay));
    }
    return BillingConfiguration(
      enabled: enabled,
      initialOutstanding: initialOutstanding,
      initialBilled: initialBilled,
      initialDue: initialDue,
      rules: schedule,
    );
  }
}

class CardBillingSummary {
  const CardBillingSummary({
    required this.billed,
    required this.unbilled,
    required this.credit,
    required this.periodStart,
    required this.nextClose,
    required this.nextDue,
    this.oldestDue,
    this.latestStatementAmount,
    this.partiallyPaid = false,
  });

  final int billed;
  final int unbilled;
  final int credit;
  final DateTime periodStart;
  final DateTime nextClose;
  final DateTime nextDue;
  final DateTime? oldestDue;
  final int? latestStatementAmount;
  final bool partiallyPaid;
}

class _Due {
  _Due(this.date, this.remaining) : original = remaining;
  final DateTime date;
  final int original;
  int remaining;
}

class _Allocation {
  final List<_Due> dues = [];
  int firstUnpaid = 0;
  int billed = 0;
  int open = 0;

  void close(DateTime due) {
    if (open <= 0) return;
    dues.add(_Due(due, open));
    billed += open;
    open = 0;
  }

  void adjust(int outstandingDelta) {
    if (outstandingDelta >= 0) {
      open += outstandingDelta;
      return;
    }
    var credit = -outstandingDelta;
    while (credit > 0 && firstUnpaid < dues.length) {
      final due = dues[firstUnpaid];
      final applied = math.min(credit, due.remaining);
      credit -= applied;
      billed -= applied;
      due.remaining -= applied;
      if (due.remaining == 0) firstUnpaid++;
    }
    open -= credit;
  }
}

class CardBilling {
  static int balanceEffect(Transaction transaction, int accountId) {
    if (transaction.parentId != null) return 0;
    final own = transaction.accountId == accountId;
    if (transaction.type == 'income') {
      return own ? transaction.amountMinorUnits : 0;
    }
    if (transaction.type != 'expense' && transaction.type != 'transfer')
      return 0;
    final destination = transaction.transferToAccountId ??
        (transaction.type == 'expense'
            ? AppDatabase.parseCreditCardTargetAccountId(transaction.note)
            : AppDatabase.parseDestAccountId(transaction.note));
    final multiplier = (destination == accountId ? 1 : 0) - (own ? 1 : 0);
    return multiplier == 0 ? 0 : transaction.amountMinorUnits * multiplier;
  }

  static int initialOutstanding(
      Account account, Iterable<Transaction> records, DateTime today) {
    final cutoff = billingDate(today);
    var amount = -account.balanceMinorUnits;
    for (final transaction in records) {
      if (billingDate(transaction.date).isAfter(cutoff)) {
        amount += balanceEffect(transaction, account.id!);
      }
    }
    return amount;
  }

  static CardBillingSummary calculate(
      Account account, List<Transaction> records, DateTime date) {
    final config = BillingConfiguration.decode(account.billingConfiguration!);
    final today = billingDate(date);
    if (today.isBefore(config.opened)) {
      throw const FormatException(
          'Check the device date. Billing starts after this date.');
    }
    final opening = account.openingBalanceMinor;
    if (opening == null || account.id == null) {
      throw const FormatException(
          'The opening balance is unavailable. Reopen the ledger and retry.');
    }

    var atActivation = -opening;
    var afterToday = 0;
    final activity = <DateTime, List<(int, int)>>{};
    for (final transaction in records) {
      final delta = -balanceEffect(transaction, account.id!);
      if (delta == 0) continue;
      final day = billingDate(transaction.date);
      if (!day.isAfter(config.opened)) {
        atActivation += delta;
      } else if (day.isAfter(today)) {
        afterToday += delta;
      } else {
        activity.putIfAbsent(day, () => []).add((transaction.id ?? 0, delta));
      }
    }

    final allocation = _Allocation()..open = config.initialBilled;
    if (config.initialDue != null) allocation.close(config.initialDue!);
    allocation.open = config.initialOutstanding - config.initialBilled;
    allocation.adjust(atActivation - config.initialOutstanding);

    final closes = <DateTime, DateTime>{};
    for (var index = 0; index < config.rules.length; index++) {
      final rule = config.rules[index];
      final stop = index + 1 < config.rules.length
          ? config.rules[index + 1].effective
          : nextBillingDay(today);
      var cursor = index == 0 ? nextBillingDay(config.opened) : rule.effective;
      while (cursor.isBefore(stop) && !cursor.isAfter(today)) {
        final close = rule.closeInMonth(cursor);
        if (!close.isBefore(cursor) &&
            close.isBefore(stop) &&
            !close.isAfter(today)) {
          closes[close] = rule.dueFor(close);
        }
        cursor = DateTime.utc(cursor.year, cursor.month + 1);
      }
    }

    var start = nextBillingDay(config.opened);
    int? latestStatement;
    final eventDays = {...activity.keys, ...closes.keys}.toList()..sort();
    for (final day in eventDays) {
      final entries = activity[day];
      if (entries != null) {
        // Same-day ledger edits preserve the original insertion order.
        entries.sort((a, b) => a.$1.compareTo(b.$1));
        for (final entry in entries) {
          allocation.adjust(entry.$2);
        }
      }
      final due = closes[day];
      if (due != null) {
        latestStatement = allocation.billed + math.max(0, allocation.open);
        allocation.close(due);
        start = nextBillingDay(day);
      }
    }

    // Future-recorded amounts are already included in the ledger balance.
    // They affect today's unbilled/credit estimate after the last closed statement.
    allocation.adjust(afterToday);
    if (allocation.billed + allocation.open != -account.balanceMinorUnits) {
      throw const FormatException(
          'The card ledger does not reconcile. Review its opening balance and transactions.');
    }

    final first = allocation.firstUnpaid < allocation.dues.length
        ? allocation.dues[allocation.firstUnpaid]
        : null;
    DateTime? oldestDue;
    for (final due in allocation.dues.skip(allocation.firstUnpaid)) {
      if (oldestDue == null || due.date.isBefore(oldestDue))
        oldestDue = due.date;
    }
    var next = nextBillingDay(today);
    var ruleIndex =
        config.rules.lastIndexWhere((rule) => !rule.effective.isAfter(next));
    while (true) {
      final rule = config.rules[ruleIndex];
      var close = rule.closeInMonth(next);
      if (close.isBefore(next)) {
        close = rule.closeInMonth(DateTime.utc(next.year, next.month + 1));
      }
      if (ruleIndex + 1 < config.rules.length &&
          !config.rules[ruleIndex + 1].effective.isAfter(close)) {
        ruleIndex++;
        next = config.rules[ruleIndex].effective;
        continue;
      }
      return CardBillingSummary(
        billed: allocation.billed,
        unbilled: math.max(0, allocation.open),
        credit: math.max(0, -allocation.open),
        periodStart: start,
        nextClose: close,
        nextDue: rule.dueFor(close),
        oldestDue: oldestDue,
        latestStatementAmount: latestStatement,
        partiallyPaid: first != null && first.remaining < first.original,
      );
    }
  }
}
