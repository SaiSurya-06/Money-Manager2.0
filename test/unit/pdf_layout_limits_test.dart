import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/services/monthly_pdf_report_service.dart';
import 'package:money_manager/core/utils/pdf_report_helper.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';

/// Long exports and very long free text still make a PDF (MR-03, MR-06). Tests run with
/// asserts on, where the PDF package stops a document that one widget stretches past 20
/// pages. Disposable INR data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // About 9,000 characters that wrap over many lines: taller than an A4 page in any cell.
  final longTitle = List.filled(1000, 'UAT_word').join(' ');
  Transaction row(int id, {String? title}) => Transaction(
        id: id, accountId: 1, categoryId: 2, title: title ?? 'UAT_Entry $id',
        amount: 100.0 + id, type: 'expense', date: DateTime(2026, 11, 1 + id % 28),
        isPrivate: false, createdAt: DateTime(2026, 11, 1),
      );
  Future<List<int>> summary(List<Transaction> rows) => PdfReportHelper.buildReport(
        transactions: rows, categoryNames: {2: 'UAT_Groceries'}, accountNames: {1: 'UAT_Bank'},
        currency: 'INR', dateRangeStr: 'All Transactions',
      );

  test('free text is cut to 200 characters and short text is kept', () {
    expect(PdfReportHelper.clip('UAT_Lunch'), 'UAT_Lunch');
    final cut = PdfReportHelper.clip(longTitle);
    expect(cut, hasLength(200));
    expect(cut, endsWith('...'));
  });

  test('the Financial Summary uses the bundled Noto Sans, which draws the rupee sign (MR-10)', () async {
    final text = latin1.decode(await summary([row(1, title: 'UAT_Domino’s – Delivery')]));
    expect(text, contains('NotoSans'));
    expect(text, isNot(contains('Helvetica')));
  });

  test('a Financial Summary of 600 entries is made', () async {
    final bytes = await summary([for (var i = 1; i <= 600; i++) row(i)]);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  test('a title taller than a page still makes the Financial Summary and the monthly report', () async {
    expect(String.fromCharCodes((await summary([row(1, title: longTitle), row(2)])).take(5)), '%PDF-');

    final monthly = await MonthlyPdfReportService.instance.buildIncomeExpenseReportPdf(
      monthStr: '2026-11',
      transactions: [row(1, title: longTitle), row(2)],
      accounts: [
        Account(id: 1, name: 'UAT_Bank', type: 'Bank', balance: 50000, icon: 'x', color: '000000',
            isShared: false, createdAt: DateTime(2026, 1, 1)),
      ],
      categories: const [
        Category(id: 2, name: 'UAT_Groceries', icon: 'x', color: '000000', isDefault: true, type: 'expense'),
      ],
      currency: 'INR',
    );
    expect(String.fromCharCodes(monthly.take(5)), '%PDF-');
  });
}
