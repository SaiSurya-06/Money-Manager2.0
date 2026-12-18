import 'dart:io';
import 'package:excel/excel.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/transaction.dart';
import '../finance/ledger_rules.dart';

class ExcelExportHelper {
  static const transactionHeaders = [
    'Date', 'Title', 'Amount', 'Type', 'Category', 'Account', 'Note', 'Recurrence', 'Tags', 'Is Private',
    'Counts As Income Or Spending',
  ];

  /// One row per entry. A split's parts only allocate categories and the parent already
  /// carries the whole amount, so parts are left out (the CSV export does the same). The
  /// last column says whether the row is income or spending; transfers and card payments
  /// are not, so summing the Amount of the rows marked Yes gives the true totals (Audit v2 #60).
  static List<List<CellValue>> transactionRows(
    List<Transaction> transactions,
    Map<int, String> categoryNames,
    Map<int, String> accountNames,
  ) {
    return [
      for (final tx in transactions)
        if (tx.parentId == null)
          [
            TextCellValue(tx.date.toIso8601String().substring(0, 10)),
            TextCellValue(tx.title),
            DoubleCellValue(tx.amountMinorUnits / 100),
            TextCellValue(tx.type),
            TextCellValue(categoryNames[tx.categoryId] ?? 'Other'),
            TextCellValue(accountNames[tx.accountId] ?? 'Account'),
            TextCellValue(tx.note ?? ''),
            TextCellValue(tx.recurrence),
            TextCellValue(tx.tags),
            TextCellValue(tx.isPrivate ? 'Yes' : 'No'),
            TextCellValue(LedgerRules.isInternal(tx.type, tx.transferToAccountId, tx.note) ? 'No' : 'Yes'),
          ],
    ];
  }

  static Future<void> exportTransactionsToExcel({
    required List<Transaction> transactions,
    required Map<int, String> categoryNames,
    required Map<int, String> accountNames,
    required String currency,
    required String dateRangeStr,
  }) async {
    final excel = Excel.createExcel();
    final sheet = excel['Transactions'];
    excel.delete('Sheet1'); // Delete default sheet

    // Header cells style
    final CellStyle headerStyle = CellStyle(
      bold: true,
      fontSize: 11,
      fontFamily: getFontFamily(FontFamily.Calibri),
    );

    // Headers row
    const headers = transactionHeaders;
    for (int col = 0; col < headers.length; col++) {
      final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0));
      cell.value = TextCellValue(headers[col]);
      cell.cellStyle = headerStyle;
    }

    // Data rows
    final dataRows = transactionRows(transactions, categoryNames, accountNames);
    for (int rowIdx = 0; rowIdx < dataRows.length; rowIdx++) {
      final values = dataRows[rowIdx];
      for (int col = 0; col < values.length; col++) {
        final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIdx + 1));
        cell.value = values[col];
      }
    }

    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/money_manager_transactions.xlsx');
    
    final fileBytes = excel.save();
    if (fileBytes != null) {
      await file.writeAsBytes(fileBytes);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        subject: 'Transactions Export ($dateRangeStr)',
      );
    }
  }

  static Future<void> exportBudgetsToExcel({
    required Map<String, dynamic> budgetData,
    required String currency,
    required String dateRangeStr,
  }) async {
    final excel = Excel.createExcel();
    final sheet = excel['Budgets'];
    excel.delete('Sheet1');

    final CellStyle headerStyle = CellStyle(
      bold: true,
      fontSize: 11,
      fontFamily: getFontFamily(FontFamily.Calibri),
    );

    final headers = ['Category', 'Limit', 'Spent', 'Remaining', 'Group', 'Period'];
    for (int col = 0; col < headers.length; col++) {
      final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0));
      cell.value = TextCellValue(headers[col]);
      cell.cellStyle = headerStyle;
    }

    final List<dynamic> rows = budgetData['rows'] as List<dynamic>? ?? [];
    for (int rowIdx = 0; rowIdx < rows.length; rowIdx++) {
      final row = rows[rowIdx] as Map;
      final List<CellValue> values = [
        TextCellValue(row['category']?.toString() ?? ''),
        TextCellValue(row['limit']?.toString() ?? ''),
        TextCellValue(row['spent']?.toString() ?? ''),
        TextCellValue(row['remaining']?.toString() ?? ''),
        TextCellValue(row['group']?.toString() ?? ''),
        TextCellValue(row['period']?.toString() ?? ''),
      ];

      for (int col = 0; col < values.length; col++) {
        final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIdx + 1));
        cell.value = values[col];
      }
    }

    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/money_manager_budgets.xlsx');
    
    final fileBytes = excel.save();
    if (fileBytes != null) {
      await file.writeAsBytes(fileBytes);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        subject: 'Budgets Export ($dateRangeStr)',
      );
    }
  }
}
