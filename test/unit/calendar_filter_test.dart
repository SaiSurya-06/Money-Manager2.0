import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/budgets/widgets/daily_spending_calendar.dart';

/// MAP-3: the spending calendar filter leaves out the system Total Budget and
/// archived categories with no entries in the month shown. Invented INR data.
void main() {
  Category cat(int id, String name,
          {String type = 'expense', bool archived = false, bool system = false, bool isDefault = false}) =>
      Category(id: id, name: name, icon: 'x', color: '000000', isDefault: isDefault,
          type: type, isArchived: archived, isSystem: system);
  Transaction spend(int category, DateTime date) => Transaction(
      accountId: 1, categoryId: category, title: 'UAT_spend', amount: 500, type: 'expense',
      date: date, isPrivate: false, createdAt: date);

  test('Total Budget and unused archived categories get no chip', () {
    final categories = [
      cat(1, 'UAT_Food'),
      cat(2, 'Total Budget', system: true, isDefault: true),
      cat(3, 'UAT_Swiggy', archived: true),
      cat(4, 'UAT_OldGym', archived: true),
      cat(5, 'UAT_Salary', type: 'income'),
      cat(6, 'Uncategorized', system: true),
    ];
    final rows = [spend(3, DateTime(2026, 10, 12)), spend(4, DateTime(2026, 9, 2))];
    expect(calendarFilterCategories(categories, rows, DateTime(2026, 10)).map((c) => c.id).toList(),
        [1, 3, 6], reason: 'Swiggy has October entries, OldGym only September ones');
    expect(calendarFilterCategories(categories, rows, DateTime(2026, 9)).map((c) => c.id).toList(), [1, 4, 6]);
  });
}
