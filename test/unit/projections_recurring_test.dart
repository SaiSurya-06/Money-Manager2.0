import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/widgets/projections_tab.dart';

/// AN-13: Committed Recurring on the Projections tab counts only the repeating expense rules
/// still running today, not ended rules, card bills, transfers or split parts.
/// Fixed dates and disposable INR data, in rupees.
void main() {
  final today = DateTime(2026, 12, 24, 15, 30);
  final created = DateTime(2026, 1, 1);

  Transaction rule(int id, double amount,
          {String type = 'expense', DateTime? endDate, int? parentId, int? toAccount, String? kind}) =>
      Transaction(
          id: id, accountId: 1, categoryId: 1, title: 'UAT_Rule$id', amount: amount, type: type,
          date: DateTime(2026, 1, 5), recurrence: 'monthly', recurrenceEndDate: endDate,
          isPrivate: false, createdAt: created, parentId: parentId, transferToAccountId: toAccount,
          entryKind: kind);

  test('ended rules, card bills, transfers and split parts are not committed spending', () {
    final rows = [
      rule(1, 999), // a streaming plan, still running
      rule(2, 2000, endDate: DateTime(2026, 8, 31)), // gym that ended in August
      rule(3, 30000, toAccount: 9), // card bill from savings to the card
      rule(4, 5000, type: 'transfer', toAccount: 2),
      rule(5, 400, parentId: 1),
      rule(8, 2500, kind: 'goal_contribution'), // monthly move into a goal
      rule(6, 1500, endDate: DateTime(2026, 12, 24)), // ends today: still counts today
      Transaction(
          id: 7, accountId: 1, categoryId: 1, title: 'UAT_Groceries', amount: 3000, type: 'expense',
          date: DateTime(2026, 12, 2), isPrivate: false, createdAt: created),
    ];
    final kept = activeRecurringExpenses(rows, today).map((t) => t.id).toList();
    expect(kept, [1, 6]);
  });
}
