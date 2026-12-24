import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/finance/period_totals.dart';
import 'package:money_manager/models/transaction.dart';

/// AC-1: Account Comparison shows money moved between accounts, so income -
/// expenses + moved in - moved out is each account's real balance change.
/// Invented INR rows; figures in paise.
void main() {
  const bank = 1, cash = 2, card = 3;
  Transaction row(int account, String type, double amount, {int? to, String? kind, DateTime? date}) {
    final at = date ?? DateTime(2026, 11, 5);
    return Transaction(
        accountId: account, categoryId: 1, title: 'UAT_row', amount: amount, type: type,
        date: at, isPrivate: false, createdAt: at, transferToAccountId: to, entryKind: kind);
  }

  final rows = [
    row(bank, 'income', 50000),
    row(bank, 'expense', 3000),
    row(bank, 'transfer', 10000, to: cash),
    row(bank, 'expense', 6000, to: card), // card bill
    row(card, 'expense', 6000),
    row(cash, 'expense', 8000),
    row(cash, 'income', 4000, kind: 'goal_withdrawal'),
    row(bank, 'expense', 2000, kind: 'goal_contribution'),
    row(bank, 'transfer', 999, to: cash, date: DateTime(2026, 10, 31)), // before the range
  ];
  final from = DateTime(2026, 11, 1), to = DateTime(2026, 11, 30);

  for (final (account, movedIn, movedOut, change) in [
    (bank, 0, 1800000, 2900000),
    (cash, 1400000, 0, 600000),
    (card, 600000, 0, 0),
  ]) {
    test('account $account: moves reconcile with the balance change', () {
      final totals = PeriodTotals.of(rows, from: from, to: to, accountIds: {account});
      final moves = PeriodTotals.movesOf(rows, from: from, to: to, accountId: account);
      expect((moves.inMinor, moves.outMinor), (movedIn, movedOut));
      expect(totals.netMinor + moves.inMinor - moves.outMinor, change);
    });
  }
}
