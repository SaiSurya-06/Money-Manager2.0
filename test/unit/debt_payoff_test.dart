import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/debt_loan.dart';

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
}
