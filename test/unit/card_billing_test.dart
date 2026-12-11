import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/credit_cards/card_billing.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/transaction.dart';

DateTime day(int month, int day) => DateTime.utc(2026, month, day);

BillingConfiguration setup({int statementDay = 15, int dueDay = 5}) =>
    BillingConfiguration(
      enabled: true,
      initialOutstanding: 2000000,
      initialBilled: 1000000,
      initialDue: day(12, 5),
      rules: [BillingRule(day(11, 30), statementDay, dueDay)],
    );

Account card(int current, {BillingConfiguration? config, int id = 2}) =>
    Account(
      id: id,
      name: 'Card',
      type: 'Credit Card',
      balance: current / 100,
      openingBalanceMinor: -2000000,
      icon: 'credit_card',
      color: '#D4AF37',
      isShared: false,
      createdAt: day(11, 1),
      limitAmount: 100000,
      billingConfiguration: (config ?? setup()).encode(),
    );

Transaction entry(int id, String type, int amount, DateTime date,
        {int account = 2, int? to, int? parent, String? note}) =>
    Transaction(
      id: id,
      accountId: account,
      categoryId: 1,
      title: 'Fixture',
      type: type,
      amount: amount / 100,
      date: date,
      isPrivate: false,
      createdAt: date,
      transferToAccountId: to,
      parentId: parent,
      note: note,
    );

void main() {
  test(
      'statement closure and payments reconcile the requested fixture to zero paise',
      () {
    final before = CardBilling.calculate(card(-2000000), [], day(12, 14));
    expect((before.billed, before.unbilled, before.nextClose),
        (1000000, 1000000, day(12, 15)));
    final closed = CardBilling.calculate(card(-2000000), [], day(12, 15));
    expect((
      closed.billed,
      closed.unbilled,
      closed.oldestDue,
      closed.latestStatementAmount
    ), (
      2000000,
      0,
      day(12, 5),
      2000000
    ));
    final payment = entry(1, 'transfer', 400000, day(12, 1), account: 1, to: 2);
    final partial =
        CardBilling.calculate(card(-1600000), [payment], day(12, 1));
    expect((partial.billed, partial.unbilled, partial.partiallyPaid),
        (600000, 1000000, true));
    final purchase = entry(2, 'expense', 300000, day(12, 2));
    final extra =
        CardBilling.calculate(card(-1900000), [purchase, payment], day(12, 2));
    expect((extra.billed, extra.unbilled), (600000, 1300000));
    final advance =
        entry(3, 'transfer', 1000000, day(12, 3), account: 1, to: 2);
    final paid = CardBilling.calculate(
        card(-900000), [advance, purchase, payment], day(12, 3));
    expect((paid.billed, paid.unbilled, paid.oldestDue), (0, 900000, null));
    final excess = entry(4, 'transfer', 2100001, day(12, 1), account: 1, to: 2);
    final credit = CardBilling.calculate(card(100001), [excess], day(12, 1));
    expect((credit.billed, credit.unbilled, credit.credit), (0, 0, 100001));
  });

  test(
      'close is inclusive, due dates carry forward, repeated reads are idempotent',
      () {
    final onClose = entry(1, 'expense', 12345, day(12, 15));
    final afterClose = entry(2, 'expense', 9000, day(12, 16));
    final records = [onClose, afterClose];
    final summary = CardBilling.calculate(card(-2021345), records, day(12, 16));
    expect((summary.billed, summary.unbilled, summary.periodStart),
        (2012345, 9000, day(12, 16)));
    expect(summary.nextClose, DateTime.utc(2027, 1, 15));
    expect(summary.nextDue, DateTime.utc(2027, 2, 5));
    final later = CardBilling.calculate(
        card(-2021345), records, DateTime.utc(2027, 3, 4));
    final restarted = CardBilling.calculate(
        card(-2021345), records, DateTime.utc(2027, 3, 4));
    expect((later.billed, later.unbilled, later.oldestDue),
        (2021345, 0, day(12, 5)));
    expect((restarted.billed, restarted.oldestDue),
        (later.billed, later.oldestDue));
  });

  test('short months, leap years and following-month due rule', () {
    final rule = BillingRule(day(1, 1), 31, 31);
    expect(rule.closeInMonth(day(2, 1)), day(2, 28));
    expect(
        rule.closeInMonth(DateTime.utc(2028, 2, 1)), DateTime.utc(2028, 2, 29));
    expect(rule.closeInMonth(day(4, 1)), day(4, 30));
    expect(rule.closeInMonth(day(5, 1)), day(5, 31));
    expect(rule.dueFor(day(12, 31)), DateTime.utc(2027, 1, 31));
    expect(rule.dueFor(day(1, 31)), day(2, 28));
  });

  test('credits, corrections, transfers, split children and independent cards',
      () {
    final refund = entry(1, 'income', 250000, day(12, 1));
    final specialPayment = entry(2, 'expense', 750000, day(12, 16),
        account: 1, note: 'Credit Card Payment to target account ID: 2');
    final split = entry(3, 'expense', 800000, day(12, 16), parent: 10);
    final otherCard = entry(4, 'expense', 300000, day(12, 2), account: 3);
    final before = CardBilling.calculate(card(-1750000), [refund], day(12, 2));
    expect((before.billed, before.unbilled), (750000, 1000000));
    final after = CardBilling.calculate(card(-1000000),
        [split, otherCard, refund, specialPayment], day(12, 16));
    expect((after.billed, after.unbilled, after.oldestDue),
        (1000000, 0, DateTime.utc(2027, 1, 5)));
    final other = CardBilling.calculate(
        card(-2300000, id: 3), [refund, otherCard], day(12, 2));
    expect((other.billed, other.unbilled), (1000000, 1300000));

    final backdated = entry(5, 'expense', 99, day(11, 27));
    final corrected =
        CardBilling.calculate(card(-2000099), [backdated], day(12, 2));
    expect((corrected.billed, corrected.unbilled), (1000000, 1000099));
    final edited = CardBilling.calculate(card(-2000101),
        [backdated.copyWith(amount: 1.01, date: day(12, 3))], day(12, 3));
    expect(edited.unbilled, 1000101);
    final deleted = CardBilling.calculate(card(-2000000), [], day(12, 3));
    expect(deleted.unbilled, 1000000);
    expect(() => CardBilling.calculate(card(-2000001), [], day(12, 3)),
        throwsFormatException);
  });

  test(
      'new rules apply prospectively within a month and preserve earlier due dates',
      () {
    final changed = setup()
        .edit(enabled: true, today: day(12, 16), statementDay: 20, dueDay: 10);
    final transaction = entry(1, 'expense', 8000, day(12, 20));
    final summary = CardBilling.calculate(
        card(-2008000, config: changed), [transaction], day(12, 20));
    expect((summary.billed, summary.unbilled, summary.oldestDue),
        (2008000, 0, day(12, 5)));
    expect(summary.nextClose, DateTime.utc(2027, 1, 20));
    expect(summary.nextDue, DateTime.utc(2027, 2, 10));
    final clearInitial =
        entry(2, 'transfer', 1000000, day(12, 21), account: 1, to: 2);
    expect(
        CardBilling.calculate(card(-1008000, config: changed),
                [transaction, clearInitial], day(12, 21))
            .oldestDue,
        DateTime.utc(2027, 1, 5));
    final saved = BillingConfiguration.decode(changed.encode());
    expect(saved.rules.map((rule) => rule.statementDay), [15, 20]);
    expect(
        () => changed.edit(
            enabled: true, today: day(12, 14), statementDay: 1, dueDay: 1),
        throwsFormatException);
  });

  test('invalid initial reconciliation is rejected', () {
    expect(
        () => BillingConfiguration(
            enabled: true,
            initialOutstanding: 100,
            initialBilled: 101,
            initialDue: day(12, 5),
            rules: setup().rules),
        throwsFormatException);
    expect(
        () => BillingConfiguration(
            enabled: true,
            initialOutstanding: 100,
            initialBilled: 100,
            initialDue: null,
            rules: setup().rules),
        throwsFormatException);
  });

  test('four independent cards with 10,000 recorded transactions', () {
    final records = List.generate(
        10000,
        (index) => entry(
            index, 'expense', 1, DateTime.utc(2026, 12, 1 + index % 30),
            account: 2 + index % 4));
    final watch = Stopwatch()..start();
    for (var id = 2; id < 6; id++) {
      final value =
          CardBilling.calculate(card(-2002500, id: id), records, day(12, 31));
      expect(value.billed + value.unbilled - value.credit, 2002500);
    }
    watch.stop();
    // Report the measured elapsed time without a host-dependent timing assertion.
    // ignore: avoid_print
    print(
        'Four-card billing calculation with 10,000 rows: ${watch.elapsedMicroseconds} µs');
  });
}
