import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:money_manager/pages/debts/debts_page.dart';

/// Payoff figures on the Debts page. Disposable INR data.
void main() {
  DebtLoan loan(String name, double balance, double rate, double payment) => DebtLoan(
      name: name, type: 'loan', balance: balance, originalAmount: balance, interestRate: rate,
      monthlyPayment: payment, startDate: DateTime(2026), createdAt: DateTime(2026));

  test('DEBT-4 a remainder of paise joins the last EMI instead of adding a month', () {
    expect(loan('UAT_Phone', 100000, 0, 3333.33).monthsToPayoff, 30);
    expect(loan('UAT_Home', 500000, 10, 10623.52).monthsToPayoff, 60);
    expect(loan('UAT_Home', 500000, 10, 10623).monthsToPayoff, 60);
    expect(loan('UAT_Home', 493543.15, 10, 10623.52).monthsToPayoff, 59);
    // 900 left after ten payments of 1,00,000 is a month more, not a rounding.
    expect(loan('UAT_Family', 1000900, 0, 100000).monthsToPayoff, 11);
    expect(loan('UAT_Bike', 1000, 12, 600).monthsToPayoff, 2);
    expect(loan('UAT_Bike', 1000, 0, 300).monthsToPayoff, 4);
    expect(loan('UAT_Card', 100000, 24, 500).monthsToPayoff, -1);
  });

  testWidgets('DEBT-3 the schedule says why it has no rows', (tester) async {
    Future<void> show(DebtLoan debt) => tester.pumpWidget(MaterialApp(
        home: Scaffold(body: AmortizationScheduleWidget(debt: debt, currency: 'INR'))));
    await show(loan('UAT_Family', 50000, 0, 0));
    expect(find.text('No monthly payment is set.'), findsOneWidget);
    await show(loan('UAT_Card', 100000, 24, 2000));
    expect(find.text('The payment only covers the interest, so the balance stays the same.'),
        findsOneWidget);
    await show(loan('UAT_Card', 100000, 24, 500));
    expect(find.textContaining('does not cover the interest'), findsOneWidget);
    await show(loan('UAT_Home', 500000, 10, 10623.52));
    expect(find.textContaining('Amortization Schedule'), findsOneWidget);
  });

  test('DEBT-5 snowball and avalanche pass a finished EMI on to the next debt', () {
    final gold = loan('UAT_Gold loan', 20000, 9, 2000);
    final card = loan('UAT_Credit card', 150000, 42, 6000);
    final personal = loan('UAT_Personal loan', 100000, 14, 3000);
    final snowball = DebtLoan.payoffPlan([gold, personal, card]);
    expect((snowball.months, snowball.interestMinor, snowball.stuck), (42, 18567508, null));
    final avalanche = DebtLoan.payoffPlan([card, personal, gold]);
    expect((avalanche.months, avalanche.interestMinor, avalanche.stuck), (40, 16306966, null));
    // The card's own payment only covers its interest, but the payments passed on clear it.
    expect(DebtLoan.payoffPlan([loan('UAT_Credit card', 150000, 42, 5250), personal, gold]).stuck,
        isNull);
    final hopeless = loan('UAT_Credit card', 150000, 42, 1000);
    expect(DebtLoan.payoffPlan([hopeless, loan('UAT_Gold loan', 20000, 9, 1000)]).stuck,
        same(hopeless));
    // 5% a month compounds past the paise range within 600 months: still stuck, never "debt-free".
    final informal = loan('UAT_Informal loan', 500000, 60, 1000);
    final plan = DebtLoan.payoffPlan([informal, loan('UAT_Gold loan', 20000, 9, 1000)]);
    expect(plan.stuck, same(informal));
    expect(plan.interestMinor, greaterThan(0));
    // Interest above the pool at first is not stuck once the dear debt is cleared.
    expect(DebtLoan.payoffPlan([loan('UAT_Chit', 10000, 120, 1500), loan('UAT_Family', 100000, 12, 0)]),
        (months: 150, interestMinor: 11494758, stuck: null));
    // One debt alone agrees with its own timeline.
    final home = loan('UAT_Home', 500000, 10, 10623.52);
    expect(DebtLoan.payoffPlan([home]).months, home.monthsToPayoff);
  });
}
