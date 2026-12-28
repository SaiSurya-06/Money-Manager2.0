import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/utils/pdf_report_helper.dart';
import 'package:money_manager/models/transaction.dart';

/// The Transactions page export adds the parts of each exported split, so the Financial
/// Summary lists the parts' categories (MR-V2). Disposable INR data.
void main() {
  Transaction tx(int id, int categoryId, double amount, {int? parentId}) => Transaction(
        id: id, accountId: 1, categoryId: categoryId, title: 'UAT_Entry $id',
        amount: amount, type: 'expense', date: DateTime(2026, 11, 5),
        isPrivate: false, parentId: parentId, createdAt: DateTime(2026, 11, 5),
      );
  const names = {3: 'UAT_Shopping', 4: 'UAT_Groceries', 5: 'UAT_Rent', 6: 'UAT_Fuel'};

  test('a split bill is listed under its parts and counted once', () {
    final bill = tx(10, 3, 10000);
    final all = [
      bill, tx(11, 4, 6000, parentId: 10), tx(12, 5, 4000, parentId: 10),
      tx(20, 3, 900), tx(21, 6, 900, parentId: 20), // not exported
    ];
    final exported = PdfReportHelper.withParts([bill], all);
    expect(exported.map((t) => t.id), [10, 11, 12]);
    expect(PdfReportHelper.withParts(exported, all), hasLength(3), reason: 'parts are not added twice');

    final s = PdfReportHelper.summarize(exported, names);
    expect(s.categoryMinor, {'UAT_Groceries': 600000, 'UAT_Rent': 400000});
    expect(s.expenseMinor, 1000000);
    expect(s.rows.map((t) => t.id), [10]);
  });
}
