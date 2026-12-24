import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../../core/database/database.dart';
import '../../core/finance/ledger_rules.dart';
import '../../core/services/blueprint_pdf_service.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/currency_formatter.dart';
import '../../providers/auth_provider.dart';
import '../../providers/budgets_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/premium_background.dart';
import '../../theme/app_theme.dart';

class BudgetBlueprintPage extends ConsumerStatefulWidget {
  const BudgetBlueprintPage({super.key});

  @override
  ConsumerState<BudgetBlueprintPage> createState() => _BudgetBlueprintPageState();
}

class _BudgetBlueprintPageState extends ConsumerState<BudgetBlueprintPage> {
  final _formKey = GlobalKey<FormState>();
  final _incomeController = TextEditingController();
  final _fixedExpensesController = TextEditingController();
  final _savingsGoalController = TextEditingController();

  // Custom Strategy percentages
  final _customNeedsController = TextEditingController(text: "50");
  final _customWantsController = TextEditingController(text: "30");
  final _customSavingsController = TextEditingController(text: "20");
  
  String _selectedStrategy = "50/30/20 Rule";
  bool _hasGenerated = false;

  // Generated Blueprint Data
  double _income = 0.0;
  double _fixedExpenses = 0.0;
  double _savingsGoal = 0.0;

  double _targetNeeds = 0.0;
  double _targetWants = 0.0;
  double _targetSavings = 0.0;

  double _actualNeedsAvg = 0.0;
  double _actualWantsAvg = 0.0;
  /// Part of [_actualWantsAvg] spent in categories the Blueprint does not list.
  double _unlistedAvg = 0.0;

  Map<int, double> _categorySpendAverages = {};
  /// Group of each spending category: 'needs', 'wants' or 'savings'. It starts
  /// from the group stored on the user's budgets and the user can change it.
  Map<int, String> _categoryTypes = {};
  Map<int, String> _categoryNames = {};

  final List<String> _strategies = [
    "50/30/20 Rule",
    "70/20/10 Rule",
    "Zero-Based Budgeting",
    "Envelope Budgeting",
    "60% Solution",
    "Custom Strategy",
  ];

  @override
  void initState() {
    super.initState();
    // Every input that feeds the targets recalculates them, so the screen and Apply agree (#68).
    for (final c in [
      _incomeController,
      _fixedExpensesController,
      _savingsGoalController,
      _customNeedsController,
      _customWantsController,
      _customSavingsController,
    ]) {
      c.addListener(_onInputChanged);
    }
  }

  void _onInputChanged() {
    // Before Generate there are no targets, but the custom badge must still follow the entry.
    _hasGenerated ? _recalculate() : setState(() {});
  }

  @override
  void dispose() {
    _incomeController.dispose();
    _fixedExpensesController.dispose();
    _savingsGoalController.dispose();
    _customNeedsController.dispose();
    _customWantsController.dispose();
    _customSavingsController.dispose();
    super.dispose();
  }

  String get _currencyCode => ref.read(authProvider).profile?.preferredCurrency ?? 'USD';

  /// An amount in the app's usual style, with Indian digit grouping for rupees.
  String _money(double v) =>
      CurrencyFormatter.format(v, _currencyCode, locale: _currencyCode == 'INR' ? 'en_IN' : null);

  int get _customTotalSum {
    final n = int.tryParse(_customNeedsController.text) ?? 0;
    final w = int.tryParse(_customWantsController.text) ?? 0;
    final s = int.tryParse(_customSavingsController.text) ?? 0;
    return n + w + s;
  }

  bool get _isCustomValid => _customTotalSum == 100;

  /// Whether the inputs describe a blueprint that can be applied.
  bool get _inputsValid =>
      _income > 0 &&
      (double.tryParse(_fixedExpensesController.text) ?? -1) >= 0 &&
      (double.tryParse(_savingsGoalController.text) ?? -1) >= 0 &&
      (_selectedStrategy != "Custom Strategy" || _isCustomValid);

  /// Recomputes everything shown from the current inputs and classification.
  void _recalculate() {
    final targets = blueprintTargets(
      _selectedStrategy,
      double.tryParse(_incomeController.text) ?? 0.0,
      customNeedsPct: double.tryParse(_customNeedsController.text) ?? 0.0,
      customWantsPct: double.tryParse(_customWantsController.text) ?? 0.0,
      customSavingsPct: double.tryParse(_customSavingsController.text) ?? 0.0,
    );
    double actual(String group) => _categoryTypes.entries
        .where((e) => e.value == group)
        .fold(0.0, (sum, e) => sum + (_categorySpendAverages[e.key] ?? 0.0));
    setState(() {
      _income = double.tryParse(_incomeController.text) ?? 0.0;
      _fixedExpenses = double.tryParse(_fixedExpensesController.text) ?? 0.0;
      _savingsGoal = double.tryParse(_savingsGoalController.text) ?? 0.0;
      _targetNeeds = targets.needs;
      _targetWants = targets.wants;
      _targetSavings = targets.savings;
      _actualNeedsAvg = actual('needs');
      _unlistedAvg = blueprintUnlistedAverage(_categorySpendAverages, _categoryTypes.keys);
      _actualWantsAvg = actual('wants') + _unlistedAvg;
    });
  }

  Future<void> _generateBlueprint() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedStrategy == "Custom Strategy" && !_isCustomValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Custom percentages must sum to exactly 100%"),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    // 2. Fetch Category data and historical spending from Database
    final db = await AppDatabase.instance.database;

    // Only categories a spending budget makes sense for (NEW-001).
    final List<Map<String, dynamic>> cats = await db.query('category',
        where: "type IN ('expense', 'both') AND is_system = 0 AND is_archived = 0 AND name != 'Total Budget'");
    final stored = await blueprintStoredGroups(db);
    final catAverages = await blueprintMonthlyAverages(db, DateTime.now());
    if (!mounted) return;

    setState(() {
      _categoryNames = {for (final c in cats) c['id'] as int: c['name'] as String};
      _categoryTypes = blueprintGroups(_categoryNames.keys, stored);
      _categorySpendAverages = catAverages;
      _hasGenerated = true;
    });
    _recalculate();
  }

  Future<void> _applyBudgets() async {
    final noNeeds = !_categoryTypes.containsValue('needs');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Apply Budgets"),
        content: Text("This will update or create category budgets for the current month based on the $_selectedStrategy blueprint."
            "${noNeeds ? ' No category is marked as Needs, so every budget comes from the Wants share.' : ''} Proceed?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            child: const Text("Apply"),
          ),
        ],
      ),
    );

    if (confirmed != true || !_inputsValid) return;

    final currentMonth = DateTime.now().toIso8601String().substring(0, 7);
    final budgetsNotifier = ref.read(budgetsProvider.notifier);

    // Needs and Wants budgets follow the groups shown on screen.
    final needsCatIds = _categoryTypes.entries
        .where((e) => e.value == 'needs')
        .map((e) => e.key)
        .toList();
    final wantsCatIds = _categoryTypes.entries
        .where((e) => e.value == 'wants')
        .map((e) => e.key)
        .toList();

    final limits = {
      ...blueprintLimitsMinor(needsCatIds, _targetNeeds, _categorySpendAverages),
      ...blueprintLimitsMinor(wantsCatIds, _targetWants, _categorySpendAverages),
    };

    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (limits.isEmpty) {
      messenger.showSnackBar(const SnackBar(
        content: Text('No spending in the last three completed months to base budgets on. Nothing was changed.'),
      ));
      return;
    }
    // A category moved to Savings keeps its limit this month but loses its old group,
    // so the Money Map stops counting it as spending money.
    final savingsRows = await blueprintStoredLimits(
        await AppDatabase.instance.database,
        currentMonth,
        _categoryTypes.entries.where((e) => e.value == 'savings').map((e) => e.key));
    final saved = await budgetsNotifier.setBudgets({...limits, ...savingsRows}, month: currentMonth, groups: {
      for (final id in needsCatIds) id: 'Needs',
      for (final id in wantsCatIds) id: 'Wants',
      for (final id in savingsRows.keys) id: 'Savings',
    });
    messenger.showSnackBar(SnackBar(
      content: Text(saved
          ? 'Blueprint applied: ${limits.length} budgets saved for $currentMonth.'
          : 'The budgets could not be saved. Nothing was changed.'),
      backgroundColor: saved ? Colors.green : Colors.redAccent,
    ));
    if (saved && mounted) Navigator.pop(context);
  }

  BlueprintFigures get _figures => BlueprintFigures(
        strategy: _selectedStrategy,
        income: _income,
        fixedExpenses: _fixedExpenses,
        savingsGoal: _savingsGoal,
        targetNeeds: _targetNeeds,
        targetWants: _targetWants,
        targetSavings: _targetSavings,
        actualNeedsAvg: _actualNeedsAvg,
        actualWantsAvg: _actualWantsAvg,
      );

  Future<void> _exportToPDF(String currencySymbol) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await BlueprintPdfService.build(_figures, currencySymbol, currencyCode: _currencyCode);
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/Budgeting_Blueprint.pdf');
      await file.writeAsBytes(bytes);

      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/pdf')],
        subject: 'My Personal Budgeting Blueprint',
      );
    } catch (e, st) {
      AppLogger.log('Blueprint PDF export failed', level: LogLevel.error, error: e, stackTrace: st, tag: 'Blueprint');
      messenger.showSnackBar(const SnackBar(content: Text('Could not export the PDF. Please try again.')));
    }
  }

  Future<void> _exportToExcel(String currencySymbol) async {
    final excel = Excel.createExcel();
    final sheet = excel['Budget Blueprint'];
    excel.delete('Sheet1');

    final CellStyle headerStyle = CellStyle(
      bold: true,
      fontSize: 11,
      fontFamily: getFontFamily(FontFamily.Calibri),
    );

    sheet.appendRow([TextCellValue('Personal Budgeting Blueprint Report')]);
    sheet.appendRow([TextCellValue('')]); // an empty list adds no row
    sheet.appendRow([TextCellValue('Property'), TextCellValue('Value')]);
    sheet.appendRow([TextCellValue('Strategy'), TextCellValue(_selectedStrategy)]);
    sheet.appendRow([TextCellValue('Monthly Net Income ($currencySymbol)'), DoubleCellValue(_income)]);
    sheet.appendRow([TextCellValue('Estimated Fixed Expenses ($currencySymbol)'), DoubleCellValue(_fixedExpenses)]);
    sheet.appendRow([TextCellValue('Savings Goal Target ($currencySymbol)'), DoubleCellValue(_savingsGoal)]);
    sheet.appendRow([TextCellValue('')]); // an empty list adds no row

    final headers = ['Group', 'Target Amount ($currencySymbol)', 'Actual Monthly Average ($currencySymbol)'];
    // Read once: each header cell written adds a row to maxRows.
    final headerRow = sheet.maxRows;
    for (int col = 0; col < headers.length; col++) {
      final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: headerRow));
      cell.value = TextCellValue(headers[col]);
      cell.cellStyle = headerStyle;
    }

    sheet.appendRow([TextCellValue('Needs'), DoubleCellValue(_targetNeeds), DoubleCellValue(_actualNeedsAvg)]);
    sheet.appendRow([TextCellValue('Wants'), DoubleCellValue(_targetWants), DoubleCellValue(_actualWantsAvg)]);
    sheet.appendRow([TextCellValue('Savings & Goals'), DoubleCellValue(_targetSavings), TextCellValue('')]);

    final messenger = ScaffoldMessenger.of(context);
    try {
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/Budgeting_Blueprint.xlsx');
      final fileBytes = excel.save();
      if (fileBytes == null) throw StateError('The spreadsheet could not be built.');
      await file.writeAsBytes(fileBytes);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        subject: 'My Personal Budgeting Blueprint',
      );
    } catch (e, st) {
      AppLogger.log('Blueprint Excel export failed', level: LogLevel.error, error: e, stackTrace: st, tag: 'Blueprint');
      messenger.showSnackBar(const SnackBar(content: Text('Could not export the spreadsheet. Please try again.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF1A1A2E);

    final currencyCode = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';
    final currencySymbol = CurrencyFormatter.getSymbol(currencyCode);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          "Budgeting Blueprint",
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: textColor,
          ),
        ),
      ),
      body: PremiumBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildInputsForm(isDark, currencySymbol),
              if (_hasGenerated) ...[
                const SizedBox(height: 24),
                _buildVisualSummaryCard(isDark),
                const SizedBox(height: 24),
                _buildBlueprintResults(isDark, currencySymbol),
                const SizedBox(height: 24),
                _buildRecommendationsCard(isDark, currencySymbol),
                const SizedBox(height: 24),
                _buildExportSection(currencySymbol),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: const LinearGradient(
                        colors: [AppColors.expense, Color(0xFFFF5252)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.expense.withValues(alpha: 0.25),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ElevatedButton.icon(
                      onPressed: _inputsValid ? _applyBudgets : null,
                      icon: const Icon(Icons.check_circle_outline, color: Colors.white),
                      label: const Text(
                        "Apply Blueprint to Budgets",
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 40),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInputsForm(bool isDark, String currencySymbol) {
    return GlassmorphismCard(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "PLAN DETAILS",
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.grey,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _incomeController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                labelText: "Monthly Net Income",
                prefixText: "$currencySymbol ",
                border: const OutlineInputBorder(),
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) return "Income is required";
                if (double.tryParse(val) == null || double.parse(val) <= 0) {
                  return "Please enter a valid amount";
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _fixedExpensesController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                labelText: "Estimated Fixed Expenses (Rent, Bills)",
                prefixText: "$currencySymbol ",
                border: const OutlineInputBorder(),
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) return "Fixed expenses required";
                if (double.tryParse(val) == null || double.parse(val) < 0) {
                  return "Please enter a valid amount";
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _savingsGoalController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                labelText: "Savings / Goal Target",
                prefixText: "$currencySymbol ",
                border: const OutlineInputBorder(),
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) return "Savings target required";
                if (double.tryParse(val) == null || double.parse(val) < 0) {
                  return "Please enter a valid amount";
                }
                return null;
              },
            ),
            const SizedBox(height: 20),
            const Text(
              "BUDGETING STRATEGY",
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: Colors.grey,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                border: Border.all(color: isDark ? Colors.white24 : Colors.black26),
                borderRadius: BorderRadius.circular(8),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedStrategy,
                  isExpanded: true,
                  items: _strategies.map((s) {
                    return DropdownMenuItem<String>(
                      value: s,
                      child: Text(s, style: const TextStyle(fontSize: 14)),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _selectedStrategy = val;
                      });
                      if (_hasGenerated) _recalculate();
                    }
                  },
                ),
              ),
            ),
            if (_selectedStrategy != "Custom Strategy") ...[
              const SizedBox(height: 6),
              Builder(builder: (context) {
                final shares = blueprintTargets(_selectedStrategy, 100);
                return Text(
                  "Needs ${shares.needs.toStringAsFixed(0)}% · Wants ${shares.wants.toStringAsFixed(0)}% · Savings ${shares.savings.toStringAsFixed(0)}% of income",
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                );
              }),
            ],
            if (_selectedStrategy == "Custom Strategy") ...[
              const SizedBox(height: 20),
              const Text(
                "CUSTOM PERCENTAGES (MUST SUM TO 100%)",
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _customNeedsController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        labelText: "Needs %",
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _customWantsController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        labelText: "Wants %",
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _customSavingsController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        labelText: "Savings %",
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Center(
                child: Badge(
                  backgroundColor: _isCustomValid ? Colors.green : Colors.red,
                  label: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      _isCustomValid ? "Valid: 100%" : "Invalid sum: $_customTotalSum% (Must be 100%)",
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF6C63FF), Color(0xFF3F51B5)],
                  ),
                ),
                child: ElevatedButton(
                  onPressed: _generateBlueprint,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    "Generate Blueprint",
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _percentOfIncome(double amount) =>
      _income > 0 ? (amount / _income * 100).toStringAsFixed(0) : '0';

  Widget _buildVisualSummaryCard(bool isDark) {
    final sections = [
      PieChartSectionData(
        value: _targetNeeds,
        color: Colors.blueAccent,
        title: 'Needs\n${_percentOfIncome(_targetNeeds)}%',
        radius: 65,
        titleStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
      ),
      PieChartSectionData(
        value: _targetWants,
        color: Colors.orangeAccent,
        title: 'Wants\n${_percentOfIncome(_targetWants)}%',
        radius: 65,
        titleStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
      ),
      PieChartSectionData(
        value: _targetSavings,
        color: Colors.greenAccent,
        title: 'Savings\n${_percentOfIncome(_targetSavings)}%',
        radius: 65,
        titleStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
      ),
    ];

    return GlassmorphismCard(
      child: Column(
        children: [
          const Text(
            "ALLOCATION BLUEPRINT CHART",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Colors.grey,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: 180,
            child: PieChart(
              PieChartData(
                sections: sections,
                centerSpaceRadius: 40,
                sectionsSpace: 3,
                borderData: FlBorderData(show: false),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBlueprintResults(bool isDark, String currencySymbol) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Blueprint Breakdown ($_selectedStrategy)",
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(height: 12),
        _buildBlueprintCard(
          title: "Needs (Fixed & Vital)",
          target: _targetNeeds,
          actual: _actualNeedsAvg,
          color: Colors.blueAccent,
          subtitle: "Categories you classify as Needs",
          currencySymbol: currencySymbol,
        ),
        const SizedBox(height: 12),
        _buildBlueprintCard(
          title: "Wants (Variable & Flexible)",
          target: _targetWants,
          actual: _actualWantsAvg,
          color: Colors.orangeAccent,
          subtitle: _unlistedAvg > 0
              ? "Categories you classify as Wants, plus ${_money(_unlistedAvg)} a month in Uncategorized or archived categories"
              : "Categories you classify as Wants",
          currencySymbol: currencySymbol,
        ),
        const SizedBox(height: 12),
        _buildClassificationCard(),
        const SizedBox(height: 12),
        _buildBlueprintCard(
          title: "Savings & Goals",
          target: _targetSavings,
          actual: 0.0,
          color: Colors.greenAccent,
          subtitle: "Savings Goals, Investments, Debt Payoff",
          currencySymbol: currencySymbol,
          hideActual: true,
        ),
      ],
    );
  }

  /// Lets the user decide which spending counts as Needs or Wants (#67).
  Widget _buildClassificationCard() {
    final ids = _categoryTypes.keys
        .where((id) => (_categorySpendAverages[id] ?? 0) > 0)
        .toList()
      ..sort((a, b) => (_categoryNames[a] ?? '').toLowerCase().compareTo((_categoryNames[b] ?? '').toLowerCase()));
    if (ids.isEmpty) return const SizedBox.shrink();
    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "CLASSIFY YOUR CATEGORIES",
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 1.0),
          ),
          const SizedBox(height: 4),
          const Text(
            "Needs and Wants follow this choice and are saved with the budgets you apply. "
            "Savings is saved only for a category that already has a budget this month.",
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
          for (final id in ids) ...[
            const SizedBox(height: 12),
            Text(_categoryNames[id] ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            SegmentedButton<String>(
              key: ValueKey('blueprint-group-$id'),
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(value: 'needs', label: Text('Needs')),
                ButtonSegment(value: 'wants', label: Text('Wants')),
                ButtonSegment(value: 'savings', label: Text('Savings')),
              ],
              selected: {_categoryTypes[id] ?? 'wants'},
              onSelectionChanged: (value) {
                _categoryTypes[id] = value.first;
                _recalculate();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBlueprintCard({
    required String title,
    required double target,
    required double actual,
    required Color color,
    required String subtitle,
    required String currencySymbol,
    bool hideActual = false,
  }) {
    final percent = target > 0 ? (actual / target) : 0.0;
    final progress = percent.clamp(0.0, 1.0);
    final statusColor = percent > 1.0 ? AppColors.expense : color;

    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                "Target: ${_money(target)}",
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey,
                ),
              ),
            ],
          ),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 10, color: Colors.grey),
          ),
          const SizedBox(height: 16),
          if (!hideActual) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "Actual Average: ${_money(actual)}",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: percent > 1.0 ? AppColors.expense : null,
                  ),
                ),
                Text(
                  "${(percent * 100).toStringAsFixed(0)}%",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                backgroundColor: Colors.grey.withValues(alpha: 0.2),
                color: statusColor,
                minHeight: 8,
              ),
            ),
          ] else ...[
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "Set this aside yourself each month",
                  style: TextStyle(fontSize: 12, color: Colors.green),
                ),
                Icon(Icons.savings_outlined, color: Colors.green),
              ],
            ),
          ]
        ],
      ),
    );
  }

  Widget _buildRecommendationsCard(bool isDark, String currencySymbol) {
    final list = <Widget>[];

    // Heuristics
    if (_actualNeedsAvg > _targetNeeds) {
      list.add(_buildRecommendationRow(
        icon: Icons.warning_amber_rounded,
        color: AppColors.expense,
        text: "Your average Needs spending (${_money(_actualNeedsAvg)}) is higher than the recommended ${_money(_targetNeeds)}. Review bills or contracts to see where you can trim fixed costs.",
      ));
    } else if (!_categoryTypes.containsValue('needs') &&
        _categoryTypes.keys.any((id) => (_categorySpendAverages[id] ?? 0) > 0)) {
      // Unmarked categories count as Wants, so a Needs total of 0 is not praise-worthy. Only
      // listed categories, as the Classify card shows only those.
      list.add(_buildRecommendationRow(
        icon: Icons.info_outline,
        color: Colors.blueAccent,
        text: "No category is marked as Needs yet. Mark rent, bills, EMIs and groceries as Needs under Classify your categories.",
      ));
    } else {
      list.add(_buildRecommendationRow(
        icon: Icons.check_circle_outline,
        color: Colors.green,
        text: "Your Needs spending is well within limits! This creates a great margin for savings.",
      ));
    }

    for (final warning in _figures.shareWarnings(_money)) {
      list.add(_buildRecommendationRow(icon: Icons.warning_amber_rounded, color: AppColors.expense, text: warning));
    }

    if (_actualWantsAvg > _targetWants) {
      final excess = _actualWantsAvg - _targetWants;
      list.add(_buildRecommendationRow(
        icon: Icons.lightbulb_outline,
        color: Colors.orangeAccent,
        text: "Your Wants spending exceeds the target by ${_money(excess)}. We recommend adding budget limits on discretionary categories (like Entertainment and Food) to save ${_money(excess)}.",
      ));
    }

    if (_fixedExpenses + _savingsGoal > _income) {
      list.add(_buildRecommendationRow(
        icon: Icons.error_outline,
        color: AppColors.expense,
        text: "Warning: Your combined fixed expenses and savings goal exceed your total income! Consider adjusting your savings target down or finding additional income sources.",
      ));
    } else {
      final leftover = _income - _fixedExpenses - _savingsGoal;
      if (leftover > 0) {
        list.add(_buildRecommendationRow(
          icon: Icons.savings_outlined,
          color: Colors.green,
          text: "You have ${_money(leftover)} left over each month after fixed expenses and savings. You can allocate this surplus to extra debt payoff or accelerate your savings goals!",
        ));
      }
    }

    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "BLUEPRINT INSIGHTS",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Colors.grey,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 16),
          ...list,
        ],
      ),
    );
  }

  Widget _buildRecommendationRow({
    required IconData icon,
    required Color color,
    required String text,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExportSection(String currencySymbol) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _exportToPDF(currencySymbol),
            icon: const Icon(Icons.picture_as_pdf, color: Colors.redAccent),
            label: const Text("Export PDF"),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _exportToExcel(currencySymbol),
            icon: const Icon(Icons.table_chart, color: Colors.green),
            label: const Text("Export Excel"),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Average budget-eligible spending per category over the three completed
/// months before [now], divided by the months that have any spending.
Future<Map<int, double>> blueprintMonthlyAverages(
    DatabaseExecutor db, DateTime now) async {
  String day(DateTime d) => d.toIso8601String().substring(0, 10);
  final rows = await db.rawQuery('''
    SELECT r.category_id AS category_id, strftime('%Y-%m', r.date) AS month,
           SUM(r.amount_minor) AS total
    FROM ${LedgerRules.categoryRows} r
    WHERE ${LedgerRules.budgetSpending('r')} AND r.date >= ? AND r.date < ?
    GROUP BY 1, 2
  ''', [day(DateTime(now.year, now.month - 3)), day(DateTime(now.year, now.month))]);
  final months = {for (final row in rows) row['month']}.length;
  final averages = <int, double>{};
  for (final row in rows) {
    final id = row['category_id'] as int;
    averages[id] = (averages[id] ?? 0) + (row['total'] as int) / 100 / months;
  }
  return averages;
}

/// Average spending in categories missing from [listed] (Uncategorized and
/// archived ones), which the Blueprint counts as Wants.
double blueprintUnlistedAverage(Map<int, double> averages, Iterable<int> listed) {
  final shown = listed.toSet();
  return averages.entries
      .where((e) => !shown.contains(e.key))
      .fold(0.0, (sum, e) => sum + e.value);
}

/// Splits [target] over [categoryIds] in proportion to their averages, rounded
/// to 10 units. Categories with no spending get no budget at all.
Map<int, int> blueprintLimitsMinor(
    List<int> categoryIds, double target, Map<int, double> averages) {
  final total = categoryIds.fold(0.0, (sum, id) => sum + (averages[id] ?? 0));
  final limits = <int, int>{};
  if (total <= 0) return limits;
  for (final id in categoryIds) {
    final units = (target * (averages[id] ?? 0) / total / 10).round() * 10;
    if (units > 0) limits[id] = units * 100;
  }
  return limits;
}

/// Needs, Wants and Savings targets of [strategy] on [income]. The shares of a
/// named strategy are fixed; "Custom Strategy" uses the percentages entered.
({double needs, double wants, double savings}) blueprintTargets(
  String strategy,
  double income, {
  double customNeedsPct = 0,
  double customWantsPct = 0,
  double customSavingsPct = 0,
}) {
  final shares = switch (strategy) {
    "50/30/20 Rule" => (50.0, 30.0, 20.0),
    "70/20/10 Rule" => (70.0, 10.0, 20.0),
    "Zero-Based Budgeting" => (60.0, 20.0, 20.0),
    "Envelope Budgeting" => (55.0, 25.0, 20.0),
    "60% Solution" => (60.0, 10.0, 30.0),
    "Custom Strategy" => (customNeedsPct, customWantsPct, customSavingsPct),
    _ => (0.0, 0.0, 0.0),
  };
  return (
    needs: income * shares.$1 / 100,
    wants: income * shares.$2 / 100,
    savings: income * shares.$3 / 100,
  );
}

/// The group each budget row last stored for a category (latest month wins).
Future<Map<int, String>> blueprintStoredGroups(DatabaseExecutor db) async {
  final rows = await db.query('budget',
      columns: ['category_id', 'group_name'],
      where: 'group_name IS NOT NULL',
      orderBy: 'month DESC, id DESC');
  final groups = <int, String>{};
  for (final row in rows) {
    groups.putIfAbsent(row['category_id'] as int, () => row['group_name'] as String);
  }
  return groups;
}

/// Limits stored for [month] on [categoryIds], keyed by category, leaving out
/// rows already set aside as Savings or Investments.
Future<Map<int, int>> blueprintStoredLimits(
    DatabaseExecutor db, String month, Iterable<int> categoryIds) async {
  final ids = categoryIds.toList();
  if (ids.isEmpty) return {};
  final rows = await db.query('budget',
      columns: ['category_id', 'limit_amount_minor'],
      where: "month = ? AND (group_name IS NULL OR group_name NOT IN ('Savings', 'Investments')) "
          "AND category_id IN (${List.filled(ids.length, '?').join(', ')})",
      whereArgs: [month, ...ids]);
  return {for (final row in rows) row['category_id'] as int: row['limit_amount_minor'] as int};
}

/// 'needs', 'wants' or 'savings' for each of [categoryIds], from the group the
/// user stored on their budgets. A category with no stored group is a Want;
/// no category name decides anything.
Map<int, String> blueprintGroups(Iterable<int> categoryIds, Map<int, String> stored) => {
      for (final id in categoryIds)
        id: switch (stored[id]) {
          'Needs' => 'needs',
          'Savings' || 'Investments' => 'savings',
          _ => 'wants',
        },
    };
