import 'csv_safe.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:csv/csv.dart';
import '../../models/transaction.dart';
import '../finance/ledger_rules.dart';
import '../../models/budget.dart';
import '../../models/category.dart';
import 'currency_formatter.dart';

/// Font bytes are read on the main isolate, where assets are available, and can be
/// handed to an isolate that builds the document (#70).
typedef ReportFonts = (ByteData regular, ByteData bold);

class PdfReportHelper {
  /// The bundled Noto Sans: unlike the PDF default Helvetica it draws the rupee and euro
  /// signs, dashes and curly quotes.
  static Future<ReportFonts> loadFonts() async => (
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
        await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
      );

  static pw.Document document(ReportFonts fonts) => pw.Document(
        theme: pw.ThemeData.withFont(
            base: pw.Font.ttf(fonts.$1), bold: pw.Font.ttf(fonts.$2)),
      );

  /// Free text cut to 200 characters for a PDF cell: a row taller than a page never
  /// finishes laying out.
  static String clip(String text) =>
      text.runes.length <= 200 ? text : '${String.fromCharCodes(text.runes.take(197))}...';

  static Future<void> generateAndShareReport({
    required List<Transaction> transactions,
    required Map<int, String> categoryNames,
    required Map<int, String> accountNames,
    required String currency,
    required String dateRangeStr,
    String themeName = 'classic',
  }) async {
    final bytes = await buildReport(
      transactions: transactions,
      categoryNames: categoryNames,
      accountNames: accountNames,
      currency: currency,
      dateRangeStr: dateRangeStr,
      themeName: themeName,
    );

    // Save and Share
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/money_manager_report_$themeName.pdf');
    await file.writeAsBytes(bytes);

    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/pdf')],
      subject: 'Financial Summary Report ($dateRangeStr)',
    );
  }

  /// The Financial Summary document that [generateAndShareReport] shares.
  static Future<Uint8List> buildReport({
    required List<Transaction> transactions,
    required Map<int, String> categoryNames,
    required Map<int, String> accountNames,
    required String currency,
    required String dateRangeStr,
    String themeName = 'classic',
  }) async {
    final pdf = document(await loadFonts());

    // Theme definition
    PdfColor primaryColor;
    PdfColor cardBg;
    switch (themeName.toLowerCase()) {
      case 'modern_blue':
        primaryColor = PdfColors.indigo900;
        cardBg = PdfColors.indigo50;
        break;
      case 'minimalist':
        primaryColor = PdfColors.grey900;
        cardBg = PdfColors.grey100;
        break;
      case 'premium_gold':
        primaryColor = PdfColors.orange900;
        cardBg = PdfColors.orange50;
        break;
      case 'classic':
      default:
        primaryColor = PdfColors.red900;
        cardBg = PdfColors.grey50;
        break;
    }

    // Totals and categories follow the shared ledger rules here, so every caller
    // gets the figures the screen shows (Audit v2 #7).
    final figures = summarize(transactions, categoryNames);
    final double totalIncome = figures.incomeMinor / 100;
    final double totalExpense = figures.expenseMinor / 100;
    final Map<String, double> categorySpends = {
      for (final e in figures.categoryMinor.entries) e.key: e.value / 100,
    };
    final double savings = (figures.incomeMinor - figures.expenseMinor) / 100;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return [
            // Title Header
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'MONEY MANAGER',
                      style: pw.TextStyle(
                        fontSize: 22,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                    pw.Text(
                      'Financial Summary Report - ${themeName.toUpperCase()} STYLE',
                      style: const pw.TextStyle(
                        fontSize: 10,
                        color: PdfColors.grey,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Date Range: $dateRangeStr', style: const pw.TextStyle(fontSize: 10)),
                    pw.Text('Generated: ${DateTime.now().toIso8601String().substring(0, 10)}', style: const pw.TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
            pw.Divider(thickness: 1, color: primaryColor),
            pw.SizedBox(height: 16),

            // Summary Stats Cards Row
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _buildStatCard('TOTAL INFLOW', _formatPdfCurrency(totalIncome, currency), PdfColors.green900, cardBg),
                _buildStatCard('TOTAL OUTFLOW', _formatPdfCurrency(totalExpense, currency), PdfColors.red900, cardBg),
                _buildStatCard('NET SAVINGS', _formatPdfCurrency(savings, currency), savings >= 0 ? PdfColors.blue900 : PdfColors.red900, cardBg),
              ],
            ),
            pw.SizedBox(height: 24),

            // Spend By Category
            pw.Text(
              'EXPENSE BY CATEGORY',
              style: pw.TextStyle(
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey800,
              ),
            ),
            pw.SizedBox(height: 8),
            if (categorySpends.isEmpty)
              pw.Text('No expenses logged in this period.', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey))
            else
              pw.Table(
                border: const pw.TableBorder(
                  bottom: pw.BorderSide(color: PdfColors.grey200, width: 0.5),
                  horizontalInside: pw.BorderSide(color: PdfColors.grey200, width: 0.5),
                ),
                children: categorySpends.entries.map((entry) {
                  final percent = totalExpense > 0 ? (entry.value / totalExpense) * 100 : 0.0;
                  return pw.TableRow(
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(vertical: 6),
                        child: pw.Text(clip(entry.key), style: const pw.TextStyle(fontSize: 10)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(vertical: 6),
                        child: pw.Text('${percent.toStringAsFixed(1)}%', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(vertical: 6),
                        child: pw.Align(
                          alignment: pw.Alignment.centerRight,
                          child: pw.Text(_formatPdfCurrency(entry.value, currency), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            pw.SizedBox(height: 24),

            // Transactions Table
            pw.Text(
              'TRANSACTION LEDGER',
              style: pw.TextStyle(
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey800,
              ),
            ),
            pw.SizedBox(height: 8),
            // One table per 40 rows: a single long table is laid out again for every page
            // and stops the export past about 20 pages.
            for (var start = 0; start == 0 || start < figures.rows.length; start += 40) pw.Table(
              border: pw.TableBorder(
                bottom: pw.BorderSide(
                    color: start + 40 >= figures.rows.length ? PdfColors.grey300 : PdfColors.grey100,
                    width: 0.5),
                horizontalInside: const pw.BorderSide(color: PdfColors.grey100, width: 0.5),
              ),
              columnWidths: const {
                0: pw.FixedColumnWidth(60),
                1: pw.FlexColumnWidth(3),
                2: pw.FlexColumnWidth(2),
                3: pw.FlexColumnWidth(2),
                4: pw.FixedColumnWidth(60),
              },
              children: [
                // Table Header Row
                if (start == 0) pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.grey100),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('DATE', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('TITLE', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('CATEGORY', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('ACCOUNT', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Align(
                        alignment: pw.Alignment.centerRight,
                        child: pw.Text('AMOUNT', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
                // Data Rows
                ...figures.rows.skip(start).take(40).map((tx) {
                  final catName = clip(categoryNames[tx.categoryId] ?? 'Other');
                  final accName = clip(accountNames[tx.accountId] ?? 'Account');
                  // Transfers, card payments and goal moves only move money; they are not income or spending.
                  final internal = tx.isInternal;
                  final sign = internal ? '' : (tx.type == 'income' ? '+' : '-');
                  final color = internal
                      ? PdfColors.grey700
                      : (tx.type == 'income' ? PdfColors.green900 : PdfColors.red900);

                  return pw.TableRow(
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(tx.date.toIso8601String().substring(0, 10), style: const pw.TextStyle(fontSize: 10)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(clip(tx.title), style: const pw.TextStyle(fontSize: 10)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(catName, style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(accName, style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Align(
                          alignment: pw.Alignment.centerRight,
                          child: pw.Text(
                            '$sign${_formatPdfCurrency(tx.amount, currency)}',
                            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: color),
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ];
        },
      ),
    );

    return pdf.save();
  }

  /// Figures the Financial Summary prints, in paise. Rows may include split
  /// parts and internal moves; income and spending count top-level, non-internal
  /// rows once, and categories use split parts in place of their parent.
  static ({int incomeMinor, int expenseMinor, Map<String, int> categoryMinor, List<Transaction> rows}) summarize(
    List<Transaction> transactions,
    Map<int, String> categoryNames,
  ) {
    var income = 0, expense = 0;
    for (final tx in LedgerRules.totalTransactions(transactions)) {
      if (tx.type == 'income') {
        income += tx.amountMinorUnits;
      } else if (tx.type == 'expense') {
        expense += tx.amountMinorUnits;
      }
    }
    final categories = <String, int>{};
    for (final tx in LedgerRules.categoryTransactions(transactions)) {
      if (tx.type != 'expense') continue;
      final name = categoryNames[tx.categoryId] ?? 'Other';
      categories[name] = (categories[name] ?? 0) + tx.amountMinorUnits;
    }
    return (
      incomeMinor: income,
      expenseMinor: expense,
      categoryMinor: categories,
      rows: [for (final tx in transactions) if (tx.parentId == null) tx],
    );
  }

  /// [exported] plus the split parts in [all] whose parent was exported, so
  /// [summarize] can list a split under its parts' categories.
  static List<Transaction> withParts(List<Transaction> exported, List<Transaction> all) {
    final ids = {for (final t in exported) t.id};
    return [
      ...exported,
      ...all.where((t) => t.parentId != null && ids.contains(t.parentId) && !ids.contains(t.id)),
    ];
  }

  static pw.Widget _buildStatCard(String title, String value, PdfColor color, PdfColor bg) {
    return pw.Container(
      width: 150,
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
        color: bg,
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            value,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }

  static String _formatPdfCurrency(double amount, String currencyCode) {
    return CurrencyFormatter.format(amount, currencyCode);
  }

  static Future<void> generateAndShareBudgetReport({
    required List<Budget> budgets,
    required Map<int, double> spendings,
    required List<Category> categories,
    required String monthStr,
    required String currency,
  }) async {
    final pdf = document(await loadFonts());
    
    // Theme definition (Modern Blue look)
    const primaryColor = PdfColors.indigo900;
    const cardBg = PdfColors.indigo50;

    // Calculate totals
    double totalPlanned = 0.0;
    double totalActual = 0.0;
    
    for (var b in budgets) {
      totalPlanned += b.limitAmount;
      totalActual += spendings[b.categoryId] ?? 0.0;
    }
    
    final double remainingTotal = totalPlanned - totalActual;
    final isOverTotal = remainingTotal < 0;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return [
            // Title Header
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'MONEY PLANNER',
                      style: pw.TextStyle(
                        fontSize: 22,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                    pw.Text(
                      'Monthly Budget Performance Report',
                      style: const pw.TextStyle(
                        fontSize: 10,
                        color: PdfColors.grey,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Month: $monthStr', style: const pw.TextStyle(fontSize: 10)),
                    pw.Text('Generated: ${DateTime.now().toIso8601String().substring(0, 10)}', style: const pw.TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
            pw.Divider(thickness: 1, color: primaryColor),
            pw.SizedBox(height: 16),

            // Overview Summary Cards
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _buildStatCard(
                  'TOTAL BUDGET LIMIT',
                  _formatPdfCurrency(totalPlanned, currency),
                  primaryColor,
                  cardBg,
                ),
                _buildStatCard(
                  'TOTAL ACTUAL SPENT',
                  _formatPdfCurrency(totalActual, currency),
                  isOverTotal ? PdfColors.red900 : PdfColors.green900,
                  isOverTotal ? PdfColors.red50 : PdfColors.green50,
                ),
                _buildStatCard(
                  isOverTotal ? 'OVER BUDGET BY' : 'REMAINING BUDGET',
                  _formatPdfCurrency(remainingTotal.abs(), currency),
                  isOverTotal ? PdfColors.red900 : PdfColors.green900,
                  isOverTotal ? PdfColors.red50 : PdfColors.green50,
                ),
              ],
            ),
            pw.SizedBox(height: 24),

            pw.Text(
              'BUDGET BREAKDOWN BY CATEGORY',
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: primaryColor),
            ),
            pw.SizedBox(height: 8),

            // Budget performance table
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              columnWidths: const {
                0: pw.FlexColumnWidth(3),
                1: pw.FlexColumnWidth(2),
                2: pw.FlexColumnWidth(2),
                3: pw.FlexColumnWidth(2),
                4: pw.FlexColumnWidth(2.5),
              },
              children: [
                // Table Header Row
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.grey100),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('CATEGORY', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Align(
                        alignment: pw.Alignment.centerRight,
                        child: pw.Text('PLANNED', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Align(
                        alignment: pw.Alignment.centerRight,
                        child: pw.Text('ACTUAL', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Align(
                        alignment: pw.Alignment.centerRight,
                        child: pw.Text('REMAINING', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Align(
                        alignment: pw.Alignment.center,
                        child: pw.Text('STATUS', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
                // Table Data Rows
                ...budgets.map((b) {
                  final cat = categories.firstWhere(
                    (c) => c.id == b.categoryId,
                    orElse: () => const Category(id: -99, name: 'Other', icon: '', color: '', isDefault: true),
                  );
                  final actual = spendings[b.categoryId] ?? 0.0;
                  final limit = b.limitAmount;
                  final diff = limit - actual;
                  final isOver = diff < 0;
                  final statusText = isOver ? 'OVER BUDGET' : 'WITHIN BUDGET';
                  final statusColor = isOver ? PdfColors.red900 : PdfColors.green900;
                  
                  return pw.TableRow(
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(clip(cat.name), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Align(
                          alignment: pw.Alignment.centerRight,
                          child: pw.Text(_formatPdfCurrency(limit, currency), style: const pw.TextStyle(fontSize: 10)),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Align(
                          alignment: pw.Alignment.centerRight,
                          child: pw.Text(_formatPdfCurrency(actual, currency), style: const pw.TextStyle(fontSize: 10)),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Align(
                          alignment: pw.Alignment.centerRight,
                          child: pw.Text(_formatPdfCurrency(diff.abs(), currency), style: pw.TextStyle(fontSize: 10, color: statusColor, fontWeight: pw.FontWeight.bold)),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Align(
                          alignment: pw.Alignment.center,
                          child: pw.Text(statusText, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: statusColor)),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ];
        },
      ),
    );

    // Save and Share
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/budget_report_$monthStr.pdf');
    await file.writeAsBytes(await pdf.save());

    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/pdf')],
      subject: 'Monthly Budget Report ($monthStr)',
    );
  }

  static Future<void> generateAndShareBudgetCsv({
    required List<Budget> budgets,
    required Map<int, double> spendings,
    required List<Category> categories,
    required String monthStr,
    required String currency,
  }) async {
    final List<List<dynamic>> csvRows = [
      ['Category Name', 'Group Name', 'Planned Limit', 'Actual Spent', 'Remaining Amount', 'Status']
    ];

    for (var b in budgets) {
      final cat = categories.firstWhere(
        (c) => c.id == b.categoryId,
        orElse: () => const Category(id: -99, name: 'Other', icon: '', color: '', isDefault: true),
      );
      final actual = spendings[b.categoryId] ?? 0.0;
      final limit = b.limitAmount;
      final diff = limit - actual;
      final status = diff < 0 ? 'OVER BUDGET' : 'WITHIN BUDGET';

      csvRows.add([
        csvText(cat.name),
        csvText(b.groupName ?? 'General'),
        limit.toStringAsFixed(2),
        actual.toStringAsFixed(2),
        diff.toStringAsFixed(2),
        status,
      ]);
    }

    final csvString = const ListToCsvConverter().convert(csvRows);
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/budget_report_$monthStr.csv');
    await file.writeAsString(csvString);

    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'text/csv')],
      subject: 'Monthly Budget CSV Report ($monthStr)',
    );
  }
}
