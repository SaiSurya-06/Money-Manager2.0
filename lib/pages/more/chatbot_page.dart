import 'dart:async';
import 'widgets/health_score_component.dart';
import '../../providers/analytics_provider.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../core/database/database.dart';
import '../../core/agent/financial_brain.dart';
import '../../core/agent/execution_plan.dart';
import '../../core/agent/planner.dart';
import '../../core/agent/retriever.dart';
import '../../core/agent/metrics_engine.dart';
import '../../core/agent/insight_engine.dart';
import '../../core/agent/score_engine.dart';
import '../../core/agent/investigation_engine.dart';
import '../../core/agent/prediction_engine.dart';
import '../../core/agent/decision_engine.dart';
import '../../core/agent/evaluation_engine.dart';
import '../../core/agent/coaching_engine.dart';
import '../../core/agent/ui_adapter.dart';
import '../../core/agent/analytics_engine.dart';
import '../../core/agent/assistant_history.dart';
import '../../core/agent/scenario_engine.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/premium_background.dart';
import '../../core/utils/currency_formatter.dart';
import '../../providers/auth_provider.dart';
import '../../core/utils/app_logger.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/ai/ai_assistant.dart';
import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_connection_store.dart';
import '../../core/ai/entry_parser.dart';
import '../../core/utils/ai_categorization_helper.dart';
import '../../core/utils/category_icon_helper.dart';
import '../../models/account.dart';
import '../../models/category.dart';
import '../../models/transaction.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/transactions_provider.dart';

/// A chart from the values saved with the answer, so it matches what was shown then.
Widget? chatChartFromSaved(Object? saved, String currencySymbol) {
  if (saved is! Map) return null;
  try {
    if (saved['type'] == 'pie') {
      final shares = {
        for (final e in (saved['shares'] as Map).entries) e.key.toString(): (e.value as num).toDouble(),
      };
      return shares.isEmpty ? null : ChatPieChart(categoryShares: shares, currencySymbol: currencySymbol);
    }
    if (saved['type'] == 'bar') {
      return ChatBarChart(
        val1: (saved['val1'] as num).toDouble(),
        val2: (saved['val2'] as num).toDouble(),
        label1: saved['label1'] as String,
        label2: saved['label2'] as String,
        currencySymbol: currencySymbol,
      );
    }
  } catch (e) {
    AppLogger.w('Failed reading saved chatbot chart', error: e, tag: 'ChatbotPage');
  }
  return null;
}

class ChatMessage {
  final String text; // Conversational fallback or user text
  final bool isMe;
  final DateTime timestamp;
  final bool isSystemError;
  final Widget? chartWidget;
  final List<UiComponent>? uiComponents;
  final FinancialScores? scores;

  ChatMessage({
    required this.text,
    required this.isMe,
    required this.timestamp,
    this.isSystemError = false,
    this.chartWidget,
    this.uiComponents,
    this.scores,
  });

  ChatMessage withChart(Widget chart) => ChatMessage(
        text: text,
        isMe: isMe,
        timestamp: timestamp,
        isSystemError: isSystemError,
        chartWidget: chart,
        uiComponents: uiComponents,
        scores: scores,
      );
}

class ChatbotPage extends ConsumerStatefulWidget {
  const ChatbotPage({super.key});

  @override
  ConsumerState<ChatbotPage> createState() => _ChatbotPageState();
}

class _ChatbotPageState extends ConsumerState<ChatbotPage> {
  final List<ChatMessage> _messages = [];
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ConversationMemory _conversationMemory = ConversationMemory();
  bool _isTyping = false;

  @override
  void initState() {
    super.initState();
    _loadWelcomeDashboard();
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _saveMessageToDb(String text, bool isMe, String? chartType, {Map<String, dynamic>? structuredData}) async {
    try {
      final db = await AppDatabase.instance.database;
      final savedText = structuredData != null ? jsonEncode(structuredData) : text;
      await db.insert('chatbot_message', {
        'text': savedText,
        'is_me': isMe ? 1 : 0,
        'timestamp': DateTime.now().toIso8601String(),
        'chart_type': chartType,
      });
    } catch (e) {
      debugPrint("Error saving chatbot message: $e");
    }
  }

  static const int _historyPage = 60;
  bool _hasEarlier = false;
  int? _oldestShownId;

  Future<void> _loadEarlier() async {
    final oldest = _oldestShownId;
    if (oldest == null) return;
    final db = await AppDatabase.instance.database;
    final recent = await db.query('chatbot_message',
        where: 'id < ?', whereArgs: [oldest], orderBy: 'id DESC', limit: _historyPage + 1);
    if (recent.isEmpty || !mounted) return;
    final rows = recent.reversed.toList();
    final hasEarlier = rows.length > _historyPage;
    final start = hasEarlier ? 1 : 0;
    final built = _messagesFromRows(rows, start);
    if (!mounted) return;
    setState(() {
      _messages.insertAll(0, built.messages);
      _hasEarlier = hasEarlier;
      _oldestShownId = rows[start]['id'] as int;
    });
    final currencyCode = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
    unawaited(_fillOlderCharts(built.pending, CurrencyFormatter.getSymbol(currencyCode)));
  }

  /// Text and saved charts only: nothing here queries the ledger.
  ({List<ChatMessage> messages, List<({ChatMessage message, String query, String chartType})> pending})
      _messagesFromRows(List<Map<String, dynamic>> rows, int start) {
    final currencyCode = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
    final currencySymbol = CurrencyFormatter.getSymbol(currencyCode);
    final loaded = <ChatMessage>[];
    final pending = <({ChatMessage message, String query, String chartType})>[];
    for (int i = start; i < rows.length; i++) {
      final r = rows[i];
      final rawText = r['text'] as String;
      final isMe = (r['is_me'] as int) == 1;
      final timestamp = DateTime.parse(r['timestamp'] as String);
      final chartType = r['chart_type'] as String?;

      List<UiComponent>? uiComponents;
      Object? savedChart;
      String displayText = rawText;
      if (!isMe && isOutdatedAssistantAnswer(rawText)) {
        loaded.add(ChatMessage(text: outdatedAnswerNote, isMe: false, timestamp: timestamp));
        continue;
      }

      try {
        if (rawText.startsWith('{') && rawText.endsWith('}')) {
          final decoded = jsonDecode(rawText) as Map<String, dynamic>;
          if (decoded['isStructured'] == true) {
            final widgetsArray = decoded['widgets'] as List;
            uiComponents = widgetsArray.map(componentFromSaved).whereType<UiComponent>().toList();
            final summaryComp = uiComponents.firstWhere(
              (c) => c.type == UiComponentType.summary,
              orElse: () => UiComponent(type: UiComponentType.summary, data: {'text': ''})
            );
            displayText = summaryComp.data['text']?.toString() ?? "";
            savedChart = decoded['chart'];
          }
        }
      } catch (e) {
        AppLogger.w('Failed parsing chatbot UI components', error: e, tag: 'ChatbotPage');
      }

      // Messages saved by older builds carry scores from other formulas.
      if (!isMe && !(r.toString().contains(financialHealthSource))) {
        displayText = withoutLegacyScores(displayText);
        for (final comp in uiComponents ?? const <UiComponent>[]) {
          comp.data.updateAll((key, value) => value is String
              ? withoutLegacyScores(value)
              : value is List
                  ? [for (final v in value) v is String ? withoutLegacyScores(v) : v]
                  : value);
        }
      }

      final message = ChatMessage(
        text: displayText,
        isMe: isMe,
        timestamp: timestamp,
        chartWidget: chatChartFromSaved(savedChart, currencySymbol),
        uiComponents: uiComponents,
      );
      loaded.add(message);
      // Answers saved before charts were stored are rebuilt afterwards, from current data.
      if (message.chartWidget == null && savedChart == null && chartType != null &&
          chartType != 'NONE' && chartType != 'none' && i > 0) {
        pending.add((message: message, query: rows[i - 1]['text'] as String, chartType: chartType));
      }
    }
    return (messages: loaded, pending: pending);
  }

  Future<void> _fillOlderCharts(
      List<({ChatMessage message, String query, String chartType})> pending, String currencySymbol) async {
    for (final item in pending.reversed) {
      if (!mounted) return;
      final chart = await _rebuildChart(item.chartType, item.query, currencySymbol);
      if (chart == null || !mounted) continue;
      final index = _messages.indexOf(item.message);
      if (index < 0) continue;
      setState(() => _messages[index] = item.message.withChart(chart));
    }
  }

  Future<Widget?> _rebuildChart(String chartType, String userQuery, String currencySymbol) async {
    Widget? chartWidget;
    try {
            final planner = RulePlanner();
            final plan = await planner.plan(userQuery, _conversationMemory);
            final fetched = await DatabaseRetriever.retrieve(plan);
            if (chartType == 'pie' || chartType == 'PIE') {
              final shares = (await MetricsEngine().execute(
                      FinancialContext.initial(userQuery, plan, fetched)))
                  .metrics['categoryShares'] as Map<String, double>;
              if (shares.isNotEmpty) {
                chartWidget = ChatPieChart(categoryShares: shares, currencySymbol: currencySymbol);
              }
            } else if (chartType == 'bar' || chartType == 'BAR') {
              final totalAmount = (await MetricsEngine().execute(
                      FinancialContext.initial(userQuery, plan, fetched)))
                  .metrics['totalExpense'] as double;
              double comparisonTotal = 0.0;
              if (plan.comparisonMonth != null) {
                final compContext = ExecutionPlan(
                  intent: plan.intent,
                  responseType: plan.responseType,
                  merchant: plan.merchant,
                  category: plan.category,
                  minAmount: plan.minAmount,
                  maxAmount: plan.maxAmount,
                  targetMonth: plan.comparisonMonth,
                  targetYear: plan.comparisonYear,
                  paymentMethod: plan.paymentMethod,
                  timeFilter: plan.timeFilter,
                  targetType: plan.targetType,
                  requiredTools: plan.requiredTools,
                  requiredStrategies: plan.requiredStrategies,
                  needsForecast: plan.needsForecast,
                  needsDecision: plan.needsDecision,
                  needsCoaching: plan.needsCoaching,
                  confidence: plan.confidence,
                );
                final compRows = await DatabaseRetriever.retrieve(compContext);
                comparisonTotal = (await MetricsEngine().execute(
                        FinancialContext.initial(userQuery, compContext, compRows)))
                    .metrics['totalExpense'] as double;
              }
              chartWidget = ChatBarChart(
                val1: totalAmount,
                val2: comparisonTotal,
                label1: _getMonthName(plan.targetMonth ?? DateTime.now().month),
                label2: _getMonthName(plan.comparisonMonth ?? (DateTime.now().month - 1)),
                currencySymbol: currencySymbol,
              );
            }
    } catch (e) {
      AppLogger.w('Failed rendering chatbot chart widget', error: e, tag: 'ChatbotPage');
    }
    return chartWidget;
  }

  Future<void> _loadWelcomeDashboard() async {
    final db = await AppDatabase.instance.database;
    if (!mounted) return;

    await db.execute('''
      CREATE TABLE IF NOT EXISTS chatbot_message (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        text TEXT NOT NULL,
        is_me INTEGER NOT NULL,
        timestamp TEXT NOT NULL,
        chart_type TEXT
      )
    ''');
    if (!mounted) return;

    final currencyCode = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
    final currencySymbol = CurrencyFormatter.getSymbol(currencyCode);

    // Newest messages first, so the history appears at once however long it is (#73).
    final recent = await db.query('chatbot_message', orderBy: 'id DESC', limit: _historyPage + 1);
    if (!mounted) return;
    final rows = recent.reversed.toList();

    if (rows.isNotEmpty) {
      final hasEarlier = rows.length > _historyPage;
      final start = hasEarlier ? 1 : 0; // the extra row only gives the next question its context
      final built = _messagesFromRows(rows, start);
      if (!mounted) return;
      setState(() {
        _messages.clear();
        _messages.addAll(built.messages);
        _hasEarlier = hasEarlier;
        _oldestShownId = rows[start]['id'] as int;
      });
      _scrollToBottom();
      unawaited(_fillOlderCharts(built.pending, currencySymbol));
      return;
    }

    final now = DateTime.now();
    final currentMonthPlan = ExecutionPlan(
      intent: 'search',
      responseType: 'financial_review',
      targetMonth: now.month,
      targetYear: now.year,
      requiredTools: ['transaction', 'budget', 'goal', 'account', 'subscription'],
      requiredStrategies: ['comparison', 'anomaly'],
      needsForecast: true,
      needsDecision: false,
      needsCoaching: true,
      confidence: 1.0,
    );

    try {
      final fetched = await DatabaseRetriever.retrieve(currentMonthPlan);
      if (!mounted) return;

      final orchestrator = AgentOrchestrator(
        engines: [
          MetricsEngine(),
          InsightEngine(),
          ScoreEngine(healthScore: await ref.read(analyticsProvider.notifier).loadHealthScore()),
        ],
      );
      final initialContext = FinancialContext.initial("dashboard", currentMonthPlan, fetched);
      final finalContext = await orchestrator.orchestrate(initialContext);

      final buffer = StringBuffer();
      buffer.writeln("Hi! I am your Financial Assistant. Here is **${fetched.period}** so far:\n");
      buffer.writeln("📊 **Financial Health Summary**:");
      buffer.writeln(welcomeFigures(fetched.netWorth, finalContext.metrics));

      buffer.write(welcomeHighlights(finalContext.metrics));
      buffer.writeln("\nAsk me anything! You can ask: *'why did expenses increase?'*, *'UPI payments above 500'*, *'compare June vs May'*.");

      final welcomeText = buffer.toString();
      await _saveMessageToDb(welcomeText, false, null);

      if (!mounted) return;
      setState(() {
        _messages.clear();
        _messages.add(
          ChatMessage(
            text: welcomeText,
            isMe: false,
            timestamp: DateTime.now(),
          ),
        );
      });
    } catch (e) {
      const welcomeText = "Hi! I am your AI Financial Assistant. Ask me anything about your spending, accounts, budgets, and savings.";
      await _saveMessageToDb(welcomeText, false, null);
      if (!mounted) return;
      setState(() {
        _messages.clear();
        _messages.add(
          ChatMessage(
            text: welcomeText,
            isMe: false,
            timestamp: DateTime.now(),
          ),
        );
      });
    }
  }

  Future<void> _handleSubmitted(String text) async {
    // One question gives one answer: while an answer is being worked out, a
    // second send is ignored.
    if (_isTyping || text.trim().isEmpty || !mounted) return;
    _textController.clear();

    final userMessage = ChatMessage(
      text: text,
      isMe: true,
      timestamp: DateTime.now(),
    );

    setState(() {
      _messages.add(userMessage);
      _isTyping = true;
    });
    _scrollToBottom();

    try {
      await _saveMessageToDb(text, true, null);

      final parsedPlan = await _understand(text);
      if (parsedPlan == null || !mounted) return;
      final mergedPlan = _conversationMemory.mergeNewPlan(parsedPlan, query: text);

      // 2. safe SQL tool registry data fetch
      final fetched = await DatabaseRetriever.retrieve(mergedPlan);
      if (!mounted) return;

      // 3. Orchestrated Engine Pipeline (with Scenario Engine added)
      final healthScore = await ref.read(analyticsProvider.notifier).loadHealthScore();
      final orchestrator = AgentOrchestrator(
        engines: [
          MetricsEngine(),
          InsightEngine(),
          ScoreEngine(healthScore: healthScore),
          InvestigationEngine(),
          PredictionEngine(),
          DecisionEngine(),
          ScenarioEngine(),
          EvaluationEngine(),
          CoachingEngine(),
        ],
      );

      final initialContext = FinancialContext.initial(text, mergedPlan, fetched);
      final finalContext = await orchestrator.orchestrate(initialContext);
      if (!mounted) return;

      final currencyCode = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
      final currencySymbol = CurrencyFormatter.getSymbol(currencyCode);

      // 4. Transform to declarative UI Presentation Components (Task 5.2)
      final uiComponents = UIAdapter.adapt(finalContext);

      // The chart values are saved with the answer, so history shows what was said then (#73).
      Map<String, dynamic>? chartSpec;
      if (finalContext.coaching.chartType == 'PIE' && finalContext.metrics['categoryShares'] != null) {
        chartSpec = {
          'type': 'pie',
          'shares': Map<String, double>.from(finalContext.metrics['categoryShares'] as Map),
        };
      } else if (finalContext.coaching.chartType == 'BAR' && mergedPlan.comparisonMonth != null) {
        chartSpec = {
          'type': 'bar',
          'val1': (finalContext.metrics['totalExpense'] as num).toDouble(),
          'val2': (finalContext.metrics['totalExpense'] as num).toDouble() - finalContext.investigation.absoluteIncrease,
          'label1': _getMonthName(mergedPlan.targetMonth ?? DateTime.now().month),
          'label2': _getMonthName(mergedPlan.comparisonMonth!),
        };
      }
      final Widget? chartWidget = chatChartFromSaved(chartSpec, currencySymbol);

      // Persist structured widget package
      final structuredPacket = {
        'isStructured': true,
        'answerVersion': assistantAnswerVersion,
        'scoreSource': financialHealthSource,
        'widgets': uiComponents.map(savedComponent).toList(),
        'coaching': finalContext.coaching.toJson(),
        if (chartSpec != null) 'chart': chartSpec,
        'scores': {
          'savingsScore': finalContext.scores.savingsScore,
          'budgetScore': finalContext.scores.budgetScore,
          'spendingScore': finalContext.scores.spendingScore,
          'emergencyScore': finalContext.scores.emergencyScore,
          'overallScore': finalContext.scores.overallScore,
        }
      };

      await _saveMessageToDb('', false, finalContext.coaching.chartType.toLowerCase(), structuredData: structuredPacket);

      if (mounted) {
        setState(() {
          _messages.add(
            ChatMessage(
              text: finalContext.coaching.summary,
              isMe: false,
              timestamp: DateTime.now(),
              chartWidget: chartWidget,
              uiComponents: uiComponents,
              scores: finalContext.scores,
            ),
          );
        });
      }
    } catch (e, stack) {
      AppLogger.e('Assistant could not answer', error: e, stackTrace: stack, tag: 'ChatbotPage');
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text: "I couldn't answer that just now. Please try again.",
            isMe: false,
            timestamp: DateTime.now(),
            isSystemError: true,
          ));
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isTyping = false);
        _scrollToBottom();
      }
    }
  }

  /// Saves a typed record, or works out what a question asks. Returns null
  /// when the message was a record (saved, or explained why not), so there is
  /// no question to answer.
  Future<ExecutionPlan?> _understand(String text) async {
    // These lists load in the background the first time they are read; a record needs them now.
    if (ref.read(categoriesProvider).categories.isEmpty) {
      await ref.read(categoriesProvider.notifier).loadCategories();
    }
    if (ref.read(accountsProvider).accounts.isEmpty) await ref.read(accountsProvider.notifier).loadAccounts();
    if (ref.read(transactionsProvider).isLoading) await ref.read(transactionsProvider.notifier).loadTransactions();
    final accounts = ref.read(accountsProvider).orderedActiveAccounts;
    final local = EntryParser.parse(text, accounts);
    if (local != null) {
      await _recordEntry(local);
      return null;
    }
    final connection = ref.read(aiConnectionProvider);
    if (connection != null) {
      try {
        final intent = await AiAssistant(AiClient(connection)).understand(text);
        switch (intent) {
          case AiEntryIntent():
            await _recordEntry(_entryFromAi(intent, accounts));
            return null;
          case QuestionIntent():
            if (intent.notice != null) await _addBotText(intent.notice!);
            return intent.plan;
        }
      } on AiException catch (e) {
        await _addBotText('${e.message} I answered on this phone instead.');
      } catch (e) {
        AppLogger.w('AI assistant reply could not be used', error: e, tag: 'ChatbotPage');
        await _addBotText('The AI could not read this message, so I answered on this phone instead.');
      }
    }
    if (EntryParser.looksLikeEntry(text)) {
      await _addBotText('I could not read that record exactly, so nothing was saved. '
          'Try "spent 100 on lunch", "got 50000 salary" or "moved 2000 from HDFC to Cash".');
      return null;
    }
    return RulePlanner().plan(text, _conversationMemory);
  }

  /// An assistant line that is kept in the history. [actions] are shown only now.
  Future<void> _addBotText(String text, {Widget? actions}) async {
    await _saveMessageToDb(text, false, null);
    if (!mounted) return;
    setState(() => _messages.add(
        ChatMessage(text: text, isMe: false, timestamp: DateTime.now(), chartWidget: actions)));
    _scrollToBottom();
  }

  ParsedEntry _entryFromAi(AiEntryIntent e, List<Account> accounts) {
    final from = EntryParser.matchAccount(e.fromAccount, accounts);
    final to = EntryParser.matchAccount(e.toAccount, accounts);
    final now = DateTime.now();
    return ParsedEntry(
      type: e.type,
      amount: e.amount,
      title: e.title,
      date: e.date ?? DateTime(now.year, now.month, now.day),
      accountId: e.type == 'income' ? (to ?? from) : from,
      toAccountId: e.type == 'transfer' ? to : null,
    );
  }

  /// The account used most recently for [type], else the first account.
  int? _usualAccount(String type, List<Account> accounts) {
    final ids = {for (final a in accounts) a.id};
    Transaction? latest;
    for (final t in ref.read(transactionsProvider).transactions) {
      if (t.type != type || t.parentId != null || !ids.contains(t.accountId)) continue;
      if (latest == null || t.date.isAfter(latest.date)) latest = t;
    }
    return latest?.accountId ?? accounts.first.id;
  }

  List<Category> _categoriesFor(String type) => ref
      .read(categoriesProvider)
      .selectableCategories
      .where((c) => type == 'income'
          ? const {'income', 'both', 'person'}.contains(c.type)
          : const {'expense', 'both', 'person'}.contains(c.type))
      .toList();

  Transaction? _findTransaction(int id) {
    for (final t in ref.read(transactionsProvider).transactions) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Saves [entry] through the same path as the Add Transaction form, so
  /// balances, budgets, alerts and the duplicate check all apply.
  Future<void> _recordEntry(ParsedEntry entry) async {
    final accounts = ref.read(accountsProvider).orderedActiveAccounts;
    if (accounts.isEmpty) return _addBotText('Add an account first, then I can record this.');
    final accountId = entry.accountId ?? _usualAccount(entry.type, accounts);
    var toAccountId = entry.toAccountId;
    if (entry.type == 'transfer' && (toAccountId == null || toAccountId == accountId)) {
      toAccountId = await _pickAccount(
          'Which account did ${CoachingEngine.money(entry.amount)} go to?',
          accounts.where((a) => a.id != accountId).toList());
      if (toAccountId == null) return _addBotText('Not saved. Nothing was added.');
    }

    int? categoryId;
    if (entry.type == 'transfer') {
      // Any id: a transfer is always filed under the protected Transfer category when saved.
      categoryId = ref.read(categoriesProvider).categories.where((c) => c.id != null).firstOrNull?.id;
    } else {
      final options = _categoriesFor(entry.type);
      if (options.isEmpty) return _addBotText('Add a category first, then I can record this.');
      final guess = AiCategorizationHelper.guess(
          entry.title, entry.type, ref.read(transactionsProvider).transactions, options);
      categoryId = guess.categoryId ??
          await _pickCategory(entry.title, entry.amount, guess.candidates, options);
    }
    if (categoryId == null || accountId == null) return _addBotText('Not saved. Nothing was added.');

    final id = await ref.read(transactionsProvider.notifier).addTransactionAndReturnId(
          accountId: accountId,
          categoryId: categoryId,
          title: entry.title,
          amount: entry.amount,
          type: entry.type,
          date: entry.date,
          recurrence: 'none',
          isPrivate: false,
          transferToAccountId: entry.type == 'transfer' ? toAccountId : null,
        );
    final saved = id == null ? null : _findTransaction(id);
    if (saved == null) {
      return _addBotText(ref.read(transactionsProvider).errorMessage ?? 'Could not save this record.');
    }
    final done = ValueNotifier(false);
    await _addBotText(_describe(saved),
        actions: _EntryActions(
          done: done,
          canChangeCategory: saved.type != 'transfer',
          onUndo: () => _undoEntry(saved.id!, done),
          onChangeCategory: () => _changeEntryCategory(saved.id!),
        ));
  }

  String _describe(Transaction tx) {
    final accounts = ref.read(accountsProvider).accounts;
    String account(int? id) => accounts.where((a) => a.id == id).firstOrNull?.name ?? 'account';
    final category = ref.read(categoriesProvider).categories.where((c) => c.id == tx.categoryId).firstOrNull?.name;
    final today = DateTime.now();
    final day = DateTime(tx.date.year, tx.date.month, tx.date.day);
    final diff = DateTime(today.year, today.month, today.day).difference(day).inDays;
    final when = diff == 0 ? 'today' : diff == 1 ? 'yesterday' : DateFormat('d MMM').format(tx.date);
    final amount = CoachingEngine.money(tx.amount);
    return switch (tx.type) {
      'transfer' => 'Saved: $amount moved from ${account(tx.accountId)} to ${account(tx.transferToAccountId)}, $when.',
      'income' => 'Saved: $amount income, ${tx.title}, in ${category ?? 'a category'}, to ${account(tx.accountId)}, $when.',
      _ => 'Saved: $amount for ${tx.title}, in ${category ?? 'a category'}, from ${account(tx.accountId)}, $when.',
    };
  }

  Future<void> _undoEntry(int id, ValueNotifier<bool> done) async {
    final tx = _findTransaction(id);
    if (tx == null) return _addBotText('That record is no longer in your ledger.');
    if (await ref.read(transactionsProvider.notifier).deleteTransaction(tx)) {
      done.value = true;
      await _addBotText('Removed ${CoachingEngine.money(tx.amount)} ${tx.title}.');
    }
  }

  Future<void> _changeEntryCategory(int id) async {
    final tx = _findTransaction(id);
    if (tx == null) return _addBotText('That record is no longer in your ledger.');
    final options = _categoriesFor(tx.type);
    final guess = AiCategorizationHelper.guess(
        tx.title, tx.type, ref.read(transactionsProvider).transactions, options);
    final picked = await _pickCategory(tx.title, tx.amount, guess.candidates, options);
    if (picked == null || picked == tx.categoryId) return;
    if (await ref.read(transactionsProvider.notifier).updateTransaction(tx.copyWith(categoryId: picked), tx)) {
      final name = options.where((c) => c.id == picked).firstOrNull?.name ?? 'the new category';
      await _addBotText('Moved ${tx.title} to $name. I will use $name for it next time.');
    }
  }

  /// Asks which category a record belongs to. Null when the user does not pick one.
  Future<int?> _pickCategory(String title, double amount, List<int> candidates, List<Category> options) {
    return showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        var showAll = false;
        return StatefulBuilder(builder: (sheetContext, setSheet) {
          final byId = {for (final c in options) c.id: c};
          final top = [for (final id in candidates) if (byId[id] != null) byId[id]!];
          final shown = showAll || top.isEmpty ? options : top;
          final theme = Theme.of(sheetContext);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Which category is this?', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text('$title · ${CoachingEngine.money(amount)}', style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 2),
                  Text("I'll remember your choice for next time.", style: theme.textTheme.bodySmall),
                  const SizedBox(height: 16),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final c in shown)
                          ActionChip(
                            avatar: Icon(CategoryIconHelper.getIcon(c.icon), size: 18),
                            label: Text(c.name),
                            onPressed: () => Navigator.pop(sheetContext, c.id),
                          ),
                      ]),
                    ),
                  ),
                  if (shown.length < options.length)
                    TextButton.icon(
                      onPressed: () => setSheet(() => showAll = true),
                      icon: const Icon(Icons.expand_more),
                      label: const Text('More categories'),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text("Don't save"),
                    ),
                  ),
                ],
              ),
            ),
          );
        });
      },
    );
  }

  Future<int?> _pickAccount(String question, List<Account> options) {
    if (options.isEmpty) return Future.value(null);
    return showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(question, style: Theme.of(sheetContext).textTheme.titleMedium),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final a in options)
                ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(a.name),
                  onTap: () => Navigator.pop(sheetContext, a.id),
                ),
            ]),
          ),
          TextButton(onPressed: () => Navigator.pop(sheetContext), child: const Text("Don't save")),
        ]),
      ),
    );
  }

  String _getMonthName(int month) {
    const names = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    if (month >= 1 && month <= 12) {
      return names[month - 1];
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF1F2833);
    final ai = ref.watch(aiConnectionProvider);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF0B0C10) : Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Financial Assistant",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: textColor,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: ai == null ? Colors.orangeAccent : Colors.greenAccent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  ai == null ? 'Works on this phone' : 'AI: ${ai.provider.label}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Colors.grey,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(ai == null ? Icons.key : Icons.auto_awesome, color: Colors.grey),
            tooltip: ai == null ? 'Connect your AI' : 'AI connection',
            onPressed: () => context.push('/ai-connection'),
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep, color: Colors.grey),
            tooltip: "Clear Conversation History",
            onPressed: _isTyping ? null : () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Clear conversation history?'),
                  content: const Text('Every saved question and answer will be deleted. This cannot be undone.'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !mounted) return;
              final db = await AppDatabase.instance.database;
              await db.delete('chatbot_message');
              _conversationMemory.clear();
              await _loadWelcomeDashboard();
            },
          ),
        ],
      ),
      body: PremiumBackground(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: _messages.length + (_hasEarlier ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (_hasEarlier && index == 0) {
                      return Center(
                        child: TextButton(
                          onPressed: _loadEarlier,
                          child: const Text('Show earlier messages'),
                        ),
                      );
                    }
                    final msg = _messages[_hasEarlier ? index - 1 : index];
                    return _buildMessageBubble(msg);
                  },
                ),
              ),
              if (_isTyping) _buildTypingIndicator(),
              _buildSuggestionsRow(),
              _buildInputArea(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (msg.isMe) {
      return Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6.0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: GlassmorphismCard(
                  borderRadius: 12,
                  blur: 15,
                  color: isDark ? Colors.tealAccent.withValues(alpha: 0.1) : Colors.teal.withValues(alpha: 0.05),
                  borderColor: isDark ? Colors.tealAccent.withValues(alpha: 0.2) : Colors.teal.withValues(alpha: 0.2),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Text(
                    msg.text,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white : Colors.black87,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                radius: 14,
                backgroundColor: isDark ? const Color(0xFF1F2833) : Colors.grey[200],
                child: Icon(Icons.person, size: 14, color: isDark ? Colors.tealAccent : Colors.teal),
              ),
            ],
          ),
        ),
      );
    }

    final comps = msg.uiComponents;

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: isDark ? const Color(0xFF1F2833) : Colors.grey[200],
              child: Icon(Icons.psychology, size: 14, color: isDark ? Colors.tealAccent : Colors.teal),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: comps != null
                    ? comps.map((c) => _renderUiComponent(c, msg.chartWidget)).toList()
                    : [
                        GlassmorphismCard(
                          borderRadius: 12,
                          blur: 15,
                          color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                msg.text,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isDark ? Colors.white.withValues(alpha: 0.9) : Colors.black87,
                                  height: 1.4,
                                ),
                              ),
                              if (msg.chartWidget != null) msg.chartWidget!,
                            ],
                          ),
                        ),
                      ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _renderUiComponent(UiComponent comp, Widget? chartWidget) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    switch (comp.type) {
      case UiComponentType.accountBalanceCard:
        final total = (comp.data['totalBalance'] as num? ?? 0.0).toDouble();
        final list = comp.data['accounts'] as List? ?? [];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: GlassmorphismCard(
            borderRadius: 16,
            blur: 20,
            color: isDark ? Colors.white.withValues(alpha: 0.03) : Colors.black.withValues(alpha: 0.015),
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "💰 Net worth",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black54,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  CoachingEngine.money(total),
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w900,
                    color: isDark ? Colors.tealAccent : const Color(0xFF008080),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "Across ${list.length} accounts",
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                const Divider(color: Colors.white10, height: 1),
                const SizedBox(height: 14),
                ...list.map((item) {
                  final name = item['name']?.toString() ?? 'Account';
                  final balance = (item['balance'] as num? ?? 0.0).toDouble();
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                        ),
                        Text(
                          CoachingEngine.money(balance),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        );

      case UiComponentType.recentTransactionsCard:
        final txs = comp.data['transactions'] as List? ?? [];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: GlassmorphismCard(
            borderRadius: 16,
            blur: 20,
            color: isDark ? Colors.white.withValues(alpha: 0.03) : Colors.black.withValues(alpha: 0.015),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "📑 Recent Activity",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black54,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 12),
                if (txs.isEmpty)
                  const Text("No recent transactions found.", style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  ...txs.map((tx) {
                    final title = tx['title']?.toString() ?? 'Transaction';
                    final amount = (tx['amount'] as num? ?? 0.0).toDouble();
                    final date = tx['date']?.toString() ?? '';
                    final category = tx['category']?.toString() ?? 'Other';
                    final type = tx['type']?.toString() ?? 'expense';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6.0),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: type == 'income' ? Colors.teal.withValues(alpha: 0.2) : Colors.orange.withValues(alpha: 0.2),
                            child: Icon(
                              type == 'income' ? Icons.arrow_downward : Icons.arrow_upward,
                              size: 14,
                              color: type == 'income' ? Colors.tealAccent : Colors.orangeAccent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.white : Colors.black87,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  "$date · $category",
                                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            "${type == 'income' ? '+' : '-'}${CoachingEngine.money(amount)}",
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: type == 'income' ? Colors.tealAccent : Colors.orangeAccent,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        );

      case UiComponentType.budgetBlueprintCard:
        final income = (comp.data['income'] as num? ?? 0.0).toDouble();
        final expense = (comp.data['expense'] as num? ?? 0.0).toDouble();
        final savings = (comp.data['savings'] as num? ?? 0.0).toDouble();
        final list = comp.data['budgets'] as List? ?? [];

        return Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: GlassmorphismCard(
            borderRadius: 16,
            blur: 20,
            color: isDark ? Colors.white.withValues(alpha: 0.03) : Colors.black.withValues(alpha: 0.015),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "🗺️ Monthly Money Blueprint",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black54,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          const Text("Money In", style: TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(height: 4),
                          Text(CoachingEngine.money(income), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.tealAccent)),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_rounded, color: Colors.white24, size: 16),
                    Expanded(
                      child: Column(
                        children: [
                          const Text("Outflow", style: TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(height: 4),
                          Text(CoachingEngine.money(expense), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.orangeAccent)),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_rounded, color: Colors.white24, size: 16),
                    Expanded(
                      child: Column(
                        children: [
                          const Text("Money Saved", style: TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(height: 4),
                          Text(CoachingEngine.money(savings), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: Colors.white10, height: 1),
                const SizedBox(height: 12),
                const Text(
                  "Meters of Budget Spent",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                if (list.isEmpty)
                  const Text("No active category budgets found.", style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  ...list.map((item) {
                    final name = item['name']?.toString() ?? 'Other';
                    final limit = (item['limit'] as num? ?? 0.0).toDouble();
                    final spent = (item['spent'] as num? ?? 0.0).toDouble();
                    final percent = (item['percent'] as num? ?? 0.0).toDouble();

                    String statusText = "Safe";
                    Color statusColor = Colors.tealAccent;
                    if (percent >= 1.0) {
                      statusText = "Over Budget";
                      statusColor = Colors.redAccent;
                    } else if (percent >= 0.8) {
                      statusText = "Almost Full";
                      statusColor = Colors.orangeAccent;
                    }

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  statusText,
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: statusColor),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: LinearProgressIndicator(
                                  value: percent.clamp(0.0, 1.0),
                                  backgroundColor: Colors.white10,
                                  valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                "${CoachingEngine.money(spent)} / ${CoachingEngine.money(limit)}",
                                style: const TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        );

      case UiComponentType.aiInsightCard:
        final title = comp.data['title']?.toString() ?? '💡 Best Insight';
        final detail = comp.data['detail']?.toString() ?? '';
        final cardType = comp.data['cardType']?.toString() ?? 'insight';
        
        Color accentColor = Colors.blueAccent;
        if (cardType == 'habit') accentColor = Colors.purpleAccent;
        if (cardType == 'risk') accentColor = Colors.redAccent;
        if (cardType == 'win') accentColor = Colors.tealAccent;

        return Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: accentColor, width: 4)),
            ),
            child: GlassmorphismCard(
              borderRadius: 12,
              blur: 15,
              color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: accentColor,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white : Colors.black87,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

      case UiComponentType.largestTransactionCard:
        final title = comp.data['title']?.toString() ?? 'Purchase';
        final amount = (comp.data['amount'] as num? ?? 0.0).toDouble();
        final date = comp.data['date']?.toString() ?? '';
        final category = comp.data['category']?.toString() ?? 'Other';
        final pct = (comp.data['pctOfMonthly'] as num? ?? 0.0).toDouble();
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("🏆 Largest Transaction", style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87),
                    ),
                    Text(
                      CoachingEngine.money(amount),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.tealAccent),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text("Date: $date", style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    Text("Category: $category", style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  ],
                ),
                if (pct > 0) ...[
                  const SizedBox(height: 8),
                  const Divider(color: Colors.white10),
                  const SizedBox(height: 4),
                  Text(
                    "This represents ${pct.toStringAsFixed(0)}% of the spending in this answer.",
                    style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),
        );

      case UiComponentType.comparisonTableCard:
        final abs = (comp.data['absoluteIncrease'] as num? ?? 0.0).toDouble();
        final pct = (comp.data['percentageIncrease'] as num? ?? 0.0).toDouble();
        final causes = List<String>.from(comp.data['causes'] as List? ?? []);
        final other = comp.data['comparisonPeriod'] ?? 'the comparison month';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("⚖️ Period Comparison Summary", style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(
                  abs == 0
                      ? "Spending was the same as in $other."
                      : "Spending ${abs > 0 ? 'increased' : 'decreased'} by ${CoachingEngine.money(abs.abs())}${pct == 0 ? '' : ' (${pct.abs().toStringAsFixed(1)}%)'} compared to $other.",
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87),
                ),
                if (causes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text("Main Causes of Increase:", style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.grey)),
                  const SizedBox(height: 4),
                  ...causes.map((c) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.0),
                        child: Text("• $c", style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87)),
                      )),
                ],
              ],
            ),
          ),
        );

      case UiComponentType.budgetProgressCard:
        final list = comp.data['budgets'] as List? ?? [];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("📊 Category Budgets Progress", style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (list.isEmpty)
                  const Text("No active category budgets found.", style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  ...list.map((item) {
                    final name = item['name']?.toString() ?? 'Other';
                    final limit = (item['limit'] as num? ?? 0.0).toDouble();
                    final spent = (item['spent'] as num? ?? 0.0).toDouble();
                    final percent = (item['percent'] as num? ?? 0.0).toDouble();
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                              Text("${CoachingEngine.money(spent)} / ${CoachingEngine.money(limit)}", style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: percent.clamp(0.0, 1.0),
                            backgroundColor: Colors.white10,
                            valueColor: AlwaysStoppedAnimation<Color>(percent >= 1.0 ? Colors.redAccent : Colors.orangeAccent),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        );

      case UiComponentType.goalProgressCard:
        final list = comp.data['goals'] as List? ?? [];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("🎯 Savings Goals Progress", style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (list.isEmpty)
                  const Text("No active savings goals found.", style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  ...list.map((item) {
                    final name = item['name']?.toString() ?? 'Goal';
                    final target = (item['target'] as num? ?? 1.0).toDouble();
                    final current = (item['current'] as num? ?? 0.0).toDouble();
                    final percent = (item['percent'] as num? ?? 0.0).toDouble();
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                              Text("${CoachingEngine.money(current)} / ${CoachingEngine.money(target)}", style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: percent.clamp(0.0, 1.0),
                            backgroundColor: Colors.white10,
                            valueColor: const AlwaysStoppedAnimation<Color>(Colors.tealAccent),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        );

      case UiComponentType.decisionCard:
        final isAffordable = comp.data['isAffordable'] == true;
        final price = (comp.data['price'] as num? ?? 0.0).toDouble();
        final decisionText = comp.data['decisionText']?.toString() ?? '';
        final recommendationText = comp.data['recommendationText']?.toString() ?? '';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isAffordable ? Icons.check_circle : Icons.warning_rounded,
                      color: isAffordable ? Colors.tealAccent : Colors.orangeAccent,
                      size: 24,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isAffordable ? "Comfortably Affordable (${CoachingEngine.money(price)})" : "Budget Risk Detected (${CoachingEngine.money(price)})",
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  decisionText,
                  style: TextStyle(fontSize: 13, color: isDark ? Colors.white : Colors.black87),
                ),
                if (recommendationText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Divider(color: Colors.white10),
                  const SizedBox(height: 4),
                  Text(
                    recommendationText,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),
        );

      case UiComponentType.scopeCard:
        final txs = comp.data['transactions'] ?? 0;
        final accs = comp.data['accounts'] ?? 0;
        final dates = comp.data['dateRange'] ?? '';
        return Padding(
          padding: const EdgeInsets.only(bottom: 6.0, top: 2.0),
          child: Center(
            child: Text(
              "Based on: $txs Transactions | $accs Accounts | $dates",
              style: const TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.w600),
            ),
          ),
        );

      case UiComponentType.evidenceCard:
        final checklist = List<String>.from(comp.data['checklist'] as List? ?? []);
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 10,
            blur: 10,
            color: isDark ? Colors.white.withValues(alpha: 0.01) : Colors.black.withValues(alpha: 0.005),
            padding: EdgeInsets.zero,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                title: const Text(
                  "🔍 Reasoning & Calculation Evidence",
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey),
                ),
                dense: true,
                childrenPadding: const EdgeInsets.only(left: 12, right: 12, bottom: 8),
                children: checklist.map((item) => Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.0),
                    child: Text(
                      item,
                      style: const TextStyle(fontSize: 10, color: Colors.grey),
                    ),
                  ),
                )).toList(),
              ),
            ),
          ),
        );

      case UiComponentType.healthScore:
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(12),
            child: Center(child: HealthScoreComponent(data: comp.data)),
          ),
        );
      case UiComponentType.summary:
        final text = comp.data['text']?.toString() ?? "";
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: GlassmorphismCard(
            borderRadius: 12,
            blur: 15,
            color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
            padding: const EdgeInsets.all(12),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white : Colors.black87,
                height: 1.4,
              ),
            ),
          ),
        );
      case UiComponentType.insights:
        final list = List<String>.from(comp.data['list'] as List? ?? []);
        return _buildBulletSection("💡 Insights", list, Colors.blueAccent);
      case UiComponentType.warnings:
        final list = List<String>.from(comp.data['list'] as List? ?? []);
        return _buildBulletSection("⚠️ Alerts", list, Colors.orangeAccent);
      case UiComponentType.recommendations:
        final list = List<String>.from(comp.data['list'] as List? ?? []);
        return _buildBulletSection("🎯 Recommendations", list, Colors.tealAccent);
      case UiComponentType.nextActions:
        final list = List<String>.from(comp.data['list'] as List? ?? []);
        return _buildBulletSection("✅ Actions", list, Colors.purpleAccent);
      case UiComponentType.chart:
        if (chartWidget != null) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8.0),
            child: GlassmorphismCard(
              borderRadius: 12,
              blur: 15,
              color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
              padding: const EdgeInsets.all(12),
              child: chartWidget,
            ),
          );
        }
        return const SizedBox.shrink();
      case UiComponentType.motivationalMessage:
        final text = comp.data['text']?.toString() ?? "";
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Center(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey),
            ),
          ),
        );
      case UiComponentType.followUps:
        return const SizedBox.shrink(); // follow-up chips are rendered floating at screen bottom instead
    }
  }

  Widget _buildBulletSection(String title, List<String> items, Color accentColor) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: GlassmorphismCard(
        borderRadius: 12,
        blur: 15,
        color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.grey,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 6),
            ...items.map((i) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 5.0, right: 6.0),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            color: accentColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          i,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white.withValues(alpha: 0.9) : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }

  Widget _buildTypingIndicator() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        child: Row(
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: isDark ? const Color(0xFF1F2833) : Colors.grey[200],
              child: Icon(Icons.psychology, size: 14, color: isDark ? Colors.tealAccent : Colors.teal),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.grey.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text("Investigating...", style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionsRow() {
    List<String> chips = [
      "Why did expenses increase?",
      "Account balances",
      "How to save more?",
      "Recent transactions",
    ];

    if (_messages.isNotEmpty) {
      final lastMsg = _messages.last;
      if (!lastMsg.isMe && lastMsg.uiComponents != null) {
        final fComp = lastMsg.uiComponents!.firstWhere(
          (c) => c.type == UiComponentType.followUps,
          orElse: () => UiComponent(type: UiComponentType.followUps, data: {'list': <String>[]})
        );
        final list = List<String>.from(fComp.data['list'] as List? ?? []);
        if (list.isNotEmpty) {
          chips = list;
        }
      }
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: chips.map((c) {
          return Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: ActionChip(
              label: Text(c, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
              onPressed: _isTyping ? null : () => _handleSubmitted(c),
              backgroundColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildInputArea() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _textController,
              onSubmitted: _handleSubmitted,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: "Ask, or type e.g. spent 100 on pani puri",
                hintStyle: const TextStyle(fontSize: 13, color: Colors.grey),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                filled: true,
                fillColor: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(
            radius: 20,
            backgroundColor: isDark ? const Color(0xFF1F2833) : Colors.teal,
            child: IconButton(tooltip: 'Send', 
              icon: Icon(Icons.send, color: isDark ? Colors.tealAccent : Colors.white, size: 16),
              onPressed: _isTyping ? null : () => _handleSubmitted(_textController.text),
            ),
          ),
        ],
      ),
    );
  }
}

class ChatPieChart extends StatelessWidget {
  final Map<String, double> categoryShares;
  final String currencySymbol;

  const ChatPieChart({
    super.key,
    required this.categoryShares,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context) {
    final colors = [
      Colors.blueAccent,
      Colors.orangeAccent,
      Colors.greenAccent,
      Colors.purpleAccent,
      Colors.redAccent,
      Colors.tealAccent,
      Colors.pinkAccent,
    ];

    int colorIdx = 0;
    final sections = categoryShares.entries.map((e) {
      final color = colors[colorIdx % colors.length];
      colorIdx++;
      return PieChartSectionData(
        value: e.value,
        color: color,
        title: '${e.key}\n$currencySymbol${e.value.toStringAsFixed(0)}',
        radius: 45,
        titleStyle: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      );
    }).toList();

    return Container(
      height: 140,
      width: 260,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: PieChart(
        PieChartData(
          sections: sections,
          centerSpaceRadius: 25,
          sectionsSpace: 2,
          borderData: FlBorderData(show: false),
        ),
      ),
    );
  }
}

class ChatBarChart extends StatelessWidget {
  final double val1;
  final double val2;
  final String label1;
  final String label2;
  final String currencySymbol;

  const ChatBarChart({
    super.key,
    required this.val1,
    required this.val2,
    required this.label1,
    required this.label2,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 140,
      width: 260,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.only(right: 16, top: 16),
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceEvenly,
          maxY: (val1 > val2 ? val1 : val2) * 1.2,
          barGroups: [
            BarChartGroupData(
              x: 0,
              barRods: [
                BarChartRodData(
                  toY: val1,
                  color: Colors.blueAccent,
                  width: 20,
                  borderRadius: BorderRadius.circular(4),
                ),
              ],
            ),
            BarChartGroupData(
              x: 1,
              barRods: [
                BarChartRodData(
                  toY: val2,
                  color: Colors.orangeAccent,
                  width: 20,
                  borderRadius: BorderRadius.circular(4),
                ),
              ],
            ),
          ],
          titlesData: FlTitlesData(
            show: true,
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) {
                  if (value.toInt() == 0) return Text(label1, style: const TextStyle(fontSize: 10, color: Colors.grey));
                  if (value.toInt() == 1) return Text(label2, style: const TextStyle(fontSize: 10, color: Colors.grey));
                  return const Text('');
                },
              ),
            ),
            leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          ),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
        ),
      ),
    );
  }
}

/// Undo and Change category for a record the assistant just saved.
class _EntryActions extends StatelessWidget {
  final ValueNotifier<bool> done;
  final bool canChangeCategory;
  final VoidCallback onUndo;
  final VoidCallback onChangeCategory;

  const _EntryActions({
    required this.done,
    required this.canChangeCategory,
    required this.onUndo,
    required this.onChangeCategory,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: done,
        builder: (context, isDone, _) => isDone
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(spacing: 8, children: [
                  if (canChangeCategory)
                    OutlinedButton.icon(
                      onPressed: onChangeCategory,
                      icon: const Icon(Icons.category_outlined, size: 16),
                      label: const Text('Change category'),
                    ),
                  OutlinedButton.icon(
                    onPressed: onUndo,
                    icon: const Icon(Icons.undo, size: 16),
                    label: const Text('Undo'),
                  ),
                ]),
              ),
      );
}
