import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/services/monthly_pdf_report_service.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Automated Monthly PDF Reports (F07)', () {
    late List<Transaction> transactions;
    late List<Account> accounts;
    late List<Category> categories;
    late List<Budget> budgets;

    setUp(() {
      final now = DateTime(2026, 3, 1);
      accounts = [
        Account(
          id: 1,
          name: 'Salary Account',
          type: 'Bank',
          balance: 50000.0,
          icon: 'account_balance',
          color: '4CAF50',
          isShared: false,
          createdAt: now,
        ),
        Account(
          id: 2,
          name: 'Cash',
          type: 'Cash',
          balance: 4000.0,
          icon: 'payments',
          color: '2196F3',
          isShared: false,
          createdAt: now,
        ),
      ];

      categories = [
        const Category(id: 1, name: 'Salary', icon: 'payments', color: '4CAF50', isDefault: true, type: 'income'),
        const Category(id: 2, name: 'Groceries', icon: 'shopping', color: 'FF9800', isDefault: true, type: 'expense'),
        const Category(id: 3, name: 'Rent', icon: 'home', color: '2196F3', isDefault: true, type: 'expense'),
        const Category(id: 4, name: 'Client Dinner (Reimbursable)', icon: 'fastfood', color: '9C27B0', isDefault: false, type: 'expense'),
      ];

      budgets = [
        const Budget(id: 1, categoryId: 2, limitAmount: 500.0, month: '2026-03'),
        const Budget(id: 2, categoryId: 3, limitAmount: 1500.0, month: '2026-03'),
      ];

      transactions = [
        // Income
        Transaction(
          id: 1,
          accountId: 1,
          categoryId: 1,
          title: 'Monthly Salary',
          amount: 5000.0,
          type: 'income',
          date: DateTime(2026, 3, 1, 9, 0),
          isPrivate: false,
          createdAt: now,
          isBudgetIncluded: true,
        ),
        // Budget-eligible expense 1
        Transaction(
          id: 2,
          accountId: 1,
          categoryId: 2,
          title: 'Supermarket Groceries',
          amount: 350.0,
          type: 'expense',
          date: DateTime(2026, 3, 5, 14, 0),
          isPrivate: false,
          createdAt: now,
          isBudgetIncluded: true,
        ),
        // Budget-eligible expense 2
        Transaction(
          id: 3,
          accountId: 1,
          categoryId: 3,
          title: 'Apartment Rent',
          amount: 1500.0,
          type: 'expense',
          date: DateTime(2026, 3, 2, 10, 0),
          isPrivate: false,
          createdAt: now,
          isBudgetIncluded: true,
        ),
        // Excluded reimbursable expense
        Transaction(
          id: 4,
          accountId: 1,
          categoryId: 4,
          title: 'Company Dinner (Reimbursable)',
          amount: 200.0,
          type: 'expense',
          date: DateTime(2026, 3, 10, 20, 0),
          isPrivate: false,
          createdAt: now,
          isBudgetIncluded: false, // NOT budget included
        ),
      ];
    });

    test('Report 1 (Income & Expense) produces valid PDF bytes with magic header %PDF-', () async {
      final bytes = await MonthlyPdfReportService.instance.buildIncomeExpenseReportPdf(
        monthStr: '2026-03',
        transactions: transactions,
        accounts: accounts,
        categories: categories,
        currency: 'INR',
      );

      expect(bytes, isNotEmpty);
      expect(bytes.length, greaterThan(1000));

      // Verify PDF magic bytes header: %PDF- (0x25, 0x50, 0x44, 0x46, 0x2D)
      final header = utf8.decode(bytes.sublist(0, 5));
      expect(header, '%PDF-');
    });

    test('Report 2 (Budget Performance) produces valid PDF bytes with magic header %PDF-', () async {
      final bytes = await MonthlyPdfReportService.instance.buildBudgetPerformanceReportPdf(
        monthStr: '2026-03',
        transactions: transactions,
        budgets: budgets,
        categories: categories,
        currency: 'INR',
      );

      expect(bytes, isNotEmpty);
      expect(bytes.length, greaterThan(1000));

      final header = utf8.decode(bytes.sublist(0, 5));
      expect(header, '%PDF-');
    });

    test('both reports are complete documents: catalog, at least one page, cross-reference table and end marker', () async {
      final reports = [
        await MonthlyPdfReportService.instance.buildIncomeExpenseReportPdf(
          monthStr: '2026-03',
          transactions: transactions,
          accounts: accounts,
          categories: categories,
          currency: 'INR',
        ),
        await MonthlyPdfReportService.instance.buildBudgetPerformanceReportPdf(
          monthStr: '2026-03',
          transactions: transactions,
          budgets: budgets,
          categories: categories,
          currency: 'INR',
        ),
      ];
      for (final bytes in reports) {
        final text = latin1.decode(bytes);
        expect(RegExp(r'/Type\s*/Catalog').hasMatch(text), isTrue);
        expect(RegExp(r'/Type\s*/Page(?![a-z])').allMatches(text), isNotEmpty);
        expect(text, contains('startxref'));
        expect(text.trimRight(), endsWith('%%EOF'));
        // Stored reports are checked against this digest when they are opened again.
        expect(MonthlyPdfReportService.calculateChecksum(bytes), hasLength(64));
      }
      expect(MonthlyPdfReportService.calculateChecksum(reports[0]),
          isNot(MonthlyPdfReportService.calculateChecksum(reports[1])),
          reason: 'the two reports are different documents');
    });

    group('the figures printed in the income and expense report', () {
      test('are the ledger totals to the paisa, with the largest expenses first', () {
        final figures = IncomeExpenseFigures.compute(transactions);

        expect(figures.totalIncomeMinor, 500000);
        expect(figures.incomeCount, 1);
        // 350.00 + 1,500.00 + 200.00: an expense left out of the budget still counts here.
        expect(figures.totalExpenseMinor, 205000);
        expect(figures.expenseCount, 3);
        expect(figures.totalIncomeMinor - figures.totalExpenseMinor, 295000);
        expect(figures.incomeByCatMinor, {1: 500000});
        // Printed under the income categories as the account breakdown (MR-V4).
        expect(figures.incomeByAccMinor, {1: 500000});
        expect(figures.expenseByCatMinor, {2: 35000, 3: 150000, 4: 20000});
        expect(figures.expenseByCatCount, {2: 1, 3: 1, 4: 1});
        expect(figures.topExpenses.map((t) => t.title),
            ['Apartment Rent', 'Supermarket Groceries', 'Company Dinner (Reimbursable)']);
      });

      test('count a split once in the totals and by part in the categories', () {
        final now = DateTime(2026, 3, 1);
        Transaction row(int id, double amount, int category, {int? parent}) => Transaction(
              id: id, accountId: 1, categoryId: category, title: 'Split $id', amount: amount,
              type: 'expense', date: DateTime(2026, 3, 8), isPrivate: false, createdAt: now,
              parentId: parent,
            );

        final figures = IncomeExpenseFigures.compute([
          row(10, 1000.0, 2),
          row(11, 600.0, 2, parent: 10),
          row(12, 400.0, 3, parent: 10),
        ]);

        expect(figures.totalExpenseMinor, 100000);
        expect(figures.expenseCount, 1);
        expect(figures.expenseByCatMinor, {2: 60000, 3: 40000});
        expect(figures.topExpenses.map((t) => t.id), [10]);
      });

      test('leave the parts of an old split card payment out of the categories (MR-14)', () {
        final now = DateTime(2026, 3, 1);
        Transaction row(int id, double amount, int category, {int? parent, int? card}) => Transaction(
              id: id, accountId: 1, categoryId: category, title: 'UAT_Split $id', amount: amount,
              type: 'expense', date: DateTime(2026, 3, 8), isPrivate: false, createdAt: now,
              parentId: parent, transferToAccountId: card,
            );

        final figures = IncomeExpenseFigures.compute([
          row(20, 10000.0, 2, card: 9),
          row(21, 6000.0, 2, parent: 20),
          row(22, 4000.0, 3, parent: 20),
          row(23, 500.0, 4),
        ]);

        expect(figures.totalExpenseMinor, 50000);
        expect(figures.expenseByCatMinor, {4: 50000});
      });

      test('leave out transfers and card payments, which only move money', () {
        final now = DateTime(2026, 3, 1);
        final figures = IncomeExpenseFigures.compute([
          Transaction(
            id: 1, accountId: 1, categoryId: 2, title: 'To savings', amount: 700.0, type: 'transfer',
            date: DateTime(2026, 3, 3), isPrivate: false, createdAt: now, transferToAccountId: 2,
          ),
          Transaction(
            id: 2, accountId: 1, categoryId: 2, title: 'Card bill', amount: 900.0, type: 'expense',
            date: DateTime(2026, 3, 4), isPrivate: false, createdAt: now, transferToAccountId: 2,
          ),
          Transaction(
            id: 3, accountId: 1, categoryId: 2, title: 'Lunch', amount: 120.5, type: 'expense',
            date: DateTime(2026, 3, 5), isPrivate: false, createdAt: now,
          ),
        ]);

        expect(figures.totalExpenseMinor, 12050);
        expect(figures.expenseCount, 1);
        expect(figures.totalIncomeMinor, 0);
      });

      test('give no savings rate when no income was recorded (MR-09)', () {
        final rent = Transaction(
          id: 1, accountId: 1, categoryId: 3, title: 'UAT_Rent', amount: 30000.0, type: 'expense',
          date: DateTime(2026, 3, 3), isPrivate: false, createdAt: DateTime(2026, 3, 1),
        );

        expect(IncomeExpenseFigures.compute([rent]).noIncomeNote, startsWith('Deficit'));
        expect(IncomeExpenseFigures.compute([]).noIncomeNote,
            'No income or spending was recorded this month.');
        expect(IncomeExpenseFigures.compute(transactions).noIncomeNote, isNull);
      });
    });

    test('SHA-256 checksum calculation is deterministic', () {
      final sampleBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9]);
      final hash1 = MonthlyPdfReportService.calculateChecksum(sampleBytes);
      final hash2 = MonthlyPdfReportService.calculateChecksum(sampleBytes);

      expect(hash1, equals(hash2));
      expect(hash1.length, 64); // SHA-256 hex string length
    });

    test('MonthlyReportRecord serializes and deserializes correctly', () {
      final now = DateTime.now();
      final record = MonthlyReportRecord(
        id: 1,
        reportType: 'income_expense',
        reportingMonth: '2026-03',
        generatedAt: now,
        filePath: '/data/reports/monthly/report.pdf',
        fileSizeBytes: 20480,
        checksum: 'abc123def456',
        isAutoGenerated: true,
      );

      final map = record.toMap();
      expect(map['id'], 1);
      expect(map['report_type'], 'income_expense');
      expect(map['reporting_month'], '2026-03');
      expect(map['file_size_bytes'], 20480);
      expect(map['checksum'], 'abc123def456');
      expect(map['is_auto_generated'], 1);

      final fromMap = MonthlyReportRecord.fromMap(map);
      expect(fromMap.id, 1);
      expect(fromMap.reportType, 'income_expense');
      expect(fromMap.reportingMonth, '2026-03');
      expect(fromMap.fileSizeBytes, 20480);
      expect(fromMap.checksum, 'abc123def456');
      expect(fromMap.isAutoGenerated, isTrue);
    });
  });
}
