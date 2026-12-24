import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../utils/currency_formatter.dart';

/// The numbers on the Budgeting Blueprint report, in major units.
class BlueprintFigures {
  const BlueprintFigures({
    required this.strategy,
    required this.income,
    required this.fixedExpenses,
    required this.savingsGoal,
    required this.targetNeeds,
    required this.targetWants,
    required this.targetSavings,
    required this.actualNeedsAvg,
    required this.actualWantsAvg,
  });

  final String strategy;
  final double income, fixedExpenses, savingsGoal;
  final double targetNeeds, targetWants, targetSavings;
  final double actualNeedsAvg, actualWantsAvg;

  /// The user's own fixed costs and savings goal against this plan's shares,
  /// for the screen and the PDF alike.
  List<String> shareWarnings(String Function(double) money) => [
        if (fixedExpenses > targetNeeds)
          "Your fixed costs (${money(fixedExpenses)}) are above this plan's Needs share (${money(targetNeeds)}). "
              "Try a strategy with a larger Needs share or a Custom split.",
        if (savingsGoal > targetSavings)
          "Your savings goal (${money(savingsGoal)}) is above this plan's Savings share (${money(targetSavings)}).",
      ];
}

class BlueprintPdfService {
  BlueprintPdfService._();

  /// Builds the report in the bundled NotoSans, as the monthly reports do, because the
  /// package's default font cannot draw the rupee sign and some other currency symbols
  /// (Audit v2 #65). With [currencyCode] amounts use the app's currency format
  /// (Indian digit grouping for rupees).
  static Future<Uint8List> build(BlueprintFigures f, String currencySymbol, {String? currencyCode}) async {
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    final pdf = pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold));
    String money(double v, [int digits = 0]) => currencyCode == null
        ? '$currencySymbol${v.toStringAsFixed(digits)}'
        : CurrencyFormatter.format(v, currencyCode, locale: currencyCode == 'INR' ? 'en_IN' : null);
    pw.Widget cell(String text, {bool header = false}) => pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: pw.Text(text, style: header ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null));

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) => [
          pw.Text('MONEY MANAGER - BUDGETING BLUEPRINT REPORT',
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
          pw.Divider(thickness: 1),
          pw.SizedBox(height: 12),
          pw.Text('Budget Strategy: ${f.strategy}', style: const pw.TextStyle(fontSize: 12)),
          pw.Text('Monthly Net Income: ${money(f.income, 2)}', style: const pw.TextStyle(fontSize: 12)),
          pw.Text('Monthly Fixed Expenses: ${money(f.fixedExpenses, 2)}', style: const pw.TextStyle(fontSize: 12)),
          pw.Text('Savings Goal Target: ${money(f.savingsGoal, 2)}', style: const pw.TextStyle(fontSize: 12)),
          pw.SizedBox(height: 24),
          pw.Text('Recommended Blueprint Targets vs. actual averages:',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 8),
          pw.Table(
            border: pw.TableBorder.all(),
            children: [
              pw.TableRow(children: [
                cell('Group', header: true),
                cell('Target Allocation', header: true),
                cell('Actual Monthly Avg', header: true),
              ]),
              pw.TableRow(children: [cell('Needs'), cell(money(f.targetNeeds)), cell(money(f.actualNeedsAvg))]),
              pw.TableRow(children: [cell('Wants'), cell(money(f.targetWants)), cell(money(f.actualWantsAvg))]),
              pw.TableRow(children: [cell('Savings & Goals'), cell(money(f.targetSavings)), cell('Set aside')]),
            ],
          ),
          pw.SizedBox(height: 24),
          pw.Text('Actionable Recommendations:', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 8),
          if (f.actualNeedsAvg > f.targetNeeds)
            pw.Bullet(
                text:
                    'Your Needs spending exceeds the target by ${money(f.actualNeedsAvg - f.targetNeeds)}. Try negotiating recurring contracts or downsizing utilities.'),
          if (f.actualWantsAvg > f.targetWants)
            pw.Bullet(
                text:
                    'Your variable Wants spending is over by ${money(f.actualWantsAvg - f.targetWants)}. We suggest reducing dining out or flexible entertainment options.'),
          if (f.fixedExpenses + f.savingsGoal > f.income)
            pw.Bullet(
                text:
                    'Warning: Fixed expenses and savings goals exceed your total monthly income. Consider decreasing your savings target slightly to maintain liquidity.'),
          for (final warning in f.shareWarnings(money)) pw.Bullet(text: warning),
        ],
      ),
    );
    return pdf.save();
  }
}
