import 'dart:async';
import 'dart:math' as math;
import 'widgets/chat_history_drawer.dart';
import 'widgets/chat_text.dart';
import 'widgets/chat_widgets.dart';
import 'widgets/health_score_component.dart';
import '../../providers/analytics_provider.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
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
import '../../widgets/common/toast_notification.dart';
import '../../core/utils/currency_formatter.dart';
import '../../providers/auth_provider.dart';
import '../../core/utils/app_logger.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import '../../core/ai/ai_assistant.dart';
import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_connection_store.dart';
import '../../core/ai/assistant_address.dart';
import '../../core/ai/assistant_name.dart';
import '../../core/ai/chat_sessions.dart';
import '../../core/ai/entry_parser.dart';
import '../../core/ai/ai_connection.dart';
import '../../core/ai/finance_facts.dart';
import '../../core/ai/finance_facts_loader.dart';
import '../../core/finance/ledger_rules.dart';
import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;
import '../../providers/accounts_provider.dart';
import '../transactions/quick_add_sheet.dart';
import 'widgets/assistant_name_dialog.dart';

/// Whether [text] is a record and nothing else ("spent 100 on pani puri"), which the chat sends to Quick add.
/// False for a record in a question or remark ("i spent 5000 on swiggy this month is that too much"), which
/// is answered, with the Quick add hint after it. Null when it holds no record, or only an amount bound
/// ("spent above 500 last month"). [title] is what the record was for, as the phone or the AI read it.
bool? chatBareRecord(String text, String? title) {
  if (RulePlanner.hasAmountBound(text) || (title == null && !EntryParser.looksLikeEntry(text))) return null;
  int words(String s) => s.trim().split(RegExp(r'\s+')).where((w) => RegExp('[a-z]', caseSensitive: false).hasMatch(w)).length;
  // Read only in part (a second amount, a month but no day), it has no title: the whole message is then held
  // to seven words, a money word, a two-word time and four for the title.
  return (title == null ? words(text) <= 7 : words(title) <= 4) &&
      !EntryParser.asksSomething(text) &&
      // A comma between clauses, not one in an amount ("1,500") or a date ("5 nov, 2025").
      !RegExp(r'(?<!\d),|,(?!\d)').hasMatch(EntryParser.readDate(text)?.rest ?? text);
}

/// Until when the chat answers on the phone without asking the AI, after the AI failed with [status] at
/// [now]: until the connection changes for a key or model the service refuses, two minutes for a timeout,
/// rate limit, outage or a [network] failure (no internet, service not reached), and null, not at all, for
/// any other failure, such as a reply about one message (a refusal, an empty or unreadable answer).
DateTime? chatAiPausedUntil(int? status, DateTime now, {bool network = false}) => switch (status) {
      401 || 402 || 403 || 404 => DateTime(9999),
      null when network => now.add(const Duration(minutes: 2)),
      408 || 429 => now.add(const Duration(minutes: 2)),
      int s when s >= 500 => now.add(const Duration(minutes: 2)),
      _ => null,
    };

/// Thrown when the user taps Stop while the AI is asked.
class ChatStopped implements Exception {
  const ChatStopped();
}

/// [work]'s result, or [ChatStopped] at once when [stop] completes first. [work]'s late result or error is
/// then dropped.
Future<T> chatUnlessStopped<T>(Future<T> work, Future<void> stop) =>
    Future.any([work, stop.then<T>((_) => throw const ChatStopped())]);

/// The waiting line while the AI is asked: a step of the work every few seconds, then, once the service is
/// slow, its name and the seconds waited. Without [figures] the AI gets only the typed message, so the steps
/// do not speak of the records.
String chatAskingLine(String service, Duration waited, {bool figures = true}) {
  const withFigures = [
    (3, 'Reading your transactions…'),
    (8, 'Analyzing your spending…'),
    (15, 'Checking your budgets and bills…'),
    (25, 'Working out your answer…'),
  ];
  const messageOnly = [(3, 'Reading your message…'), (25, 'Working out your answer…')];
  for (final (until, line) in figures ? withFigures : messageOnly) {
    if (waited.inSeconds < until) return line;
  }
  return '$service is busy, still working on it… ${waited.inSeconds} s';
}

/// The figures the AI is given for a question read as [plan], with asked_about for the merchant, category or
/// older month it names. A day or week has no month, so a merchant or category is not totalled over all dates.
/// A purchase [question] with a price also gets the app's yes or no. The records that mean something like
/// [question] are added too; [earlier] is the questions before it, oldest first, for a follow-up that names nothing.
Future<Map<String, Object?>> chatFacts(DatabaseExecutor db, ExecutionPlan plan,
    {DateTime? today, String? question, List<String> earlier = const []}) {
  final named = plan.timeFilter == null;
  final days = named ? null : RulePlanner.days(plan.timeFilter, today ?? DateTime.now());
  final price = plan.responseType == 'affordability' && question != null ? AssistantAmounts.price(question) : null;
  return FinanceFactsLoader.load(db,
      // Not for a filter that is no span of days (weekends): the matching totals would cover other days too.
      question: named || days != null ? question : null,
      earlier: earlier,
      days: days,
      // "Spent more than 2,000 on petrol?" asks about the whole; "payments above 2,000" about some of them.
      filtered: plan.paymentMethod != null ||
          ((plan.minAmount != null || plan.maxAmount != null) &&
              !RegExp(r'\b(?:spend|spent|spending|cost|total)\b[^.?]*?(?:more|less|greater|above|below|over|under)', caseSensitive: false)
                  .hasMatch(question ?? '')),
      purchaseMinor: price == null || price <= 0 ? null : (price * 100).round(),
      today: today,
      currency: CurrencyFormatter.displayCurrency,
      merchant: named || days != null ? plan.merchant : null,
      category: named || days != null ? plan.category : null,
      month: plan.targetMonth,
      year: plan.targetYear,
      otherMonth: plan.comparisonMonth,
      otherYear: plan.comparisonYear);
}

/// The full months before [today]'s month that hold income or spending, from the first full month of records:
/// the months an offline answer rests on, counted as the AI's months_averaged is. A month with only moves
/// between the user's own accounts does not count. Only the months the AI averages count, so both
/// confidence lines name the same months.
Future<int> chatFullMonths(DatabaseExecutor db, DateTime today) async {
  final first = (await db.rawQuery('SELECT MIN(date) AS d FROM transaction_log')).first['d'] as String?;
  final firstRecord = first == null || first.length < 10 ? null : DateTime.tryParse(first.substring(0, 10));
  if (firstRecord == null) return 0;
  final window = DateTime(today.year, today.month - FinanceFactsLoader.monthsBack);
  final started = DateTime(firstRecord.year, firstRecord.month + (firstRecord.day == 1 ? 0 : 1));
  final firstFull = started.isAfter(window) ? started : window;
  final row = (await db.rawQuery('''
    SELECT COUNT(DISTINCT strftime('%Y-%m', r.date)) AS n FROM ${LedgerRules.totalRows} r
    WHERE (${LedgerRules.income('r')} OR ${LedgerRules.spending('r')}) AND r.amount_minor != 0
      AND r.date >= ? AND r.date < ?
  ''', [FinanceFacts.monthKey(firstFull), FinanceFacts.monthKey(today)])).first;
  return row['n'] as int? ?? 0;
}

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

  /// Questions offered as chips after a plain answer, such as one the AI wrote. Not saved.
  final List<String>? followUps;

  ChatMessage({
    required this.text,
    required this.isMe,
    required this.timestamp,
    this.isSystemError = false,
    this.chartWidget,
    this.uiComponents,
    this.scores,
    this.followUps,
  });

  ChatMessage withChart(Widget chart) => ChatMessage(
        text: text,
        isMe: isMe,
        timestamp: timestamp,
        isSystemError: isSystemError,
        chartWidget: chart,
        uiComponents: uiComponents,
        scores: scores,
        followUps: followUps,
      );
}

/// Null for the app's own connection to the AI; a test puts a stand-in service here.
@visibleForTesting
final chatHttpClientProvider = Provider<http.Client?>((_) => null);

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

  /// The saved chat on the screen; null for a new one, which is saved with its first question. The messages,
  /// the memory and an answer being written all belong to it, so it never changes while [_isTyping].
  int? _sessionId;

  /// Answers still being worked out, by chat, each done once it is saved. Shared by every opening of the
  /// screen: a chat closed and opened again meanwhile waits for its answer instead of taking another question.
  static final Map<int, Future<void>> _writing = {};

  /// Goes up with each chat shown, so rows or figures read for an earlier one are dropped.
  int _visit = 0;

  /// While a saved chat is being read; a question sent then would be lost when its messages arrive.
  bool _loading = true;

  /// This month's figures for an empty chat, and whether they were read or could not be.
  ({String period, List<({String label, String value})> lines})? _figures;
  bool _greetingReady = false;

  /// The AI's answer while it is being written; null when none is.
  String? _streaming;

  /// The AI service being asked, and since when.
  String? _asking;
  DateTime _askedAt = DateTime.now();
  bool _askingFigures = true;

  /// Completed by the Stop button; set only while the AI is asked.
  Completer<void>? _stop;

  /// [call] as the AI's request, which the user can stop: then [ChatStopped] is thrown at once and the late
  /// reply is dropped. [call] gets whether Stop was tapped, so a late streamed part is not shown, and the Stop
  /// future, which it passes to AiClient so the request itself is aborted and stops using the key.
  Future<T> _askAi<T>(AiConnection connection, Future<T> Function(bool Function() stopped, Future<void> cancel) call,
      {bool figures = true}) async {
    final stop = _stop = Completer<void>();
    _askedAt = DateTime.now();
    _askingFigures = figures;
    if (mounted) setState(() => _asking = connection.provider.label);
    try {
      return await chatUnlessStopped(call(() => stop.isCompleted, stop.future), stop.future);
    } finally {
      if (identical(_stop, stop)) _stop = null;
      if (mounted) setState(() => _asking = null);
    }
  }

  void _stopAi() {
    final stop = _stop;
    if (stop != null && !stop.isCompleted) stop.complete();
  }

  /// The connection whose AI failed, and until when it is not asked. Saving a connection makes a new
  /// object, so a changed key or model is asked again at once.
  ({AiConnection connection, DateTime until})? _aiPause;

  /// Whether [_understand] found, by the AI's reading only, a record inside a question ([chatBareRecord] false).
  bool _aiReadRecordInQuestion = false;

  /// Whether the plan [_understand] returned is already merged into [_conversationMemory].
  bool _planMerged = false;

  void _pauseAi(AiConnection connection, AiException e) {
    final until = chatAiPausedUntil(e.status, DateTime.now(), network: e.network);
    if (until != null) _aiPause = (connection: connection, until: until);
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(assistantNameProvider, (_, name) => _name = name, fireImmediately: true);
    _nameNeverAsked = ref.read(assistantNameProvider.notifier).neverAsked;
    unawaited(_start().whenComplete(_askName));
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    _moreBelow.dispose();
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        if (MediaQuery.disableAnimationsOf(context)) return _jumpToBottom();
        final end = _scrollController.position.maxScrollExtent;
        _scrollController
            .animateTo(end, duration: const Duration(milliseconds: 300), curve: Curves.easeOut)
            .then((_) {
          // The end is estimated from the messages laid out so far, so taller newer ones leave it short.
          // Not when the user scrolled away meanwhile.
          if (mounted && _scrollController.hasClients && (_scrollController.position.pixels - end).abs() < 1) {
            _jumpToBottom();
          }
        });
      }
    });
  }

  /// Whether the newest message is in view, so a growing answer may keep it there.
  bool get _atBottom =>
      !_scrollController.hasClients ||
      !_scrollController.position.hasContentDimensions ||
      _scrollController.position.extentAfter < 120;

  /// Whether newer messages are out of view, for the button that goes to them.
  final ValueNotifier<bool> _moreBelow = ValueNotifier(false);

  /// Jumps to the end, and again on the next frames while laying out the newest messages moves it.
  void _jumpToBottom([int tries = 3]) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final position = _scrollController.position;
        if (position.pixels >= position.maxScrollExtent) return;
        position.jumpTo(position.maxScrollExtent);
        if (tries > 1) _jumpToBottom(tries - 1);
      });

  Future<void> _saveMessageToDb(String text, bool isMe, String? chartType, {Map<String, dynamic>? structuredData}) async {
    try {
      final db = await AppDatabase.instance.database;
      final savedText = structuredData != null ? jsonEncode(structuredData) : text;
      final session = _sessionId ??= await ChatSessions.create(db, ChatSessions.titleFrom(text));
      await ChatSessions.addMessage(db, session, text: savedText, isMe: isMe, chartType: chartType);
    } catch (e) {
      // The error type only: the message and its SQL hold the user's figures.
      AppLogger.w('Chat message could not be saved: ${e.runtimeType}', tag: 'ChatbotPage');
    }
  }

  static const int _historyPage = 60;
  bool _hasEarlier = false;

  /// How many of [_messages] were added by Show earlier messages. They grow upwards from the first one shown,
  /// so the message the reader is at stays where it is.
  int _above = 0;
  final _shownFirst = UniqueKey();
  int? _oldestShownId;

  Future<void> _loadEarlier() async {
    final oldest = _oldestShownId;
    final session = _sessionId;
    final visit = _visit;
    if (oldest == null || session == null) return;
    final db = await AppDatabase.instance.database;
    final recent = await ChatSessions.messages(db, session, beforeId: oldest, limit: _historyPage + 1);
    // Another chat was opened, or a second tap already added these.
    if (recent.isEmpty || !mounted || visit != _visit || oldest != _oldestShownId) return;
    final rows = recent.reversed.toList();
    final hasEarlier = rows.length > _historyPage;
    final start = hasEarlier ? 1 : 0;
    final built = _messagesFromRows(rows, start);
    setState(() {
      _messages.insertAll(0, built.messages);
      _above += built.messages.length;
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
      final follow = _atBottom; // a taller answer must not push the newest one out of view
      setState(() => _messages[index] = item.message.withChart(chart));
      if (follow) _jumpToBottom();
    }
  }

  Future<Widget?> _rebuildChart(String chartType, String userQuery, String currencySymbol) async {
    Widget? chartWidget;
    userQuery = _plain(userQuery);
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
              // The same figures as a live answer: a running month is set against the same days of the other.
              final compared = await InvestigationEngine().execute(
                  await MetricsEngine().execute(FinancialContext.initial(userQuery, plan, fetched)));
              final totalAmount = (compared.metrics['totalExpense'] as num).toDouble();
              final comparisonTotal =
                  plan.comparisonMonth == null ? 0.0 : totalAmount - compared.investigation.absoluteIncrease;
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

  /// The assistant's name. Kept here too, as an answer goes on being worked out after the screen is closed.
  String? _name;

  /// Done once the name was read.
  late final Future<bool> _nameNeverAsked;

  /// [text] without the assistant's name where it only calls it, as the name would be read as a shop or a month.
  String _plain(String text) => AssistantAddress.withoutName(text, _name);

  /// Asks what the assistant is to be called, once: "Not now" and closing the question are answers too.
  Future<void> _askName() async {
    if (!await _nameNeverAsked) return;
    // Not over a question already sent, or a page opened meanwhile: then the next visit asks.
    if (!mounted || _isTyping || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    await _changeName(first: true);
  }

  Future<void> _changeName({bool first = false}) async {
    final names = ref.read(assistantNameProvider.notifier);
    final name = await askAssistantName(context, current: _name, first: first) ?? (first && mounted ? '' : null);
    if (name == null) return;
    try {
      await names.save(name);
    } catch (e) {
      AppLogger.w('The assistant name could not be saved: ${e.runtimeType}', tag: 'ChatbotPage');
      if (mounted) ToastNotification.show(context, 'The name could not be saved. Please try again.', isError: true);
    }
  }

  /// The title as the button that changes the assistant's name.
  Widget _nameButton(Widget title) => Semantics(
        button: true,
        child: Tooltip(
          message: 'Change my name',
          child: InkWell(
            onTap: _changeName,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: title),
                  const SizedBox(width: 8),
                  Icon(Icons.edit_outlined, size: 16, color: chatMuted(context)),
                ],
              ),
            ),
          ),
        ),
      );

  /// Goes on with the latest chat when it was used lately, and otherwise starts a new one.
  Future<void> _start() async {
    try {
      final db = await AppDatabase.instance.database;
      await ChatSessions.ensure(db);
      final latest = (await ChatSessions.list(db)).firstOrNull;
      await _nameNeverAsked; // the chat that is opened may call the assistant by its name
      if (latest != null && resumesChat(latest.updatedAt, DateTime.now())) return await _openSession(latest.id);
    } catch (e) {
      // The error type only: a message can hold the user's figures.
      AppLogger.w('Saved chats could not be opened: ${e.runtimeType}', tag: 'ChatbotPage');
    }
    _newChat();
  }

  /// Leaves the chat on the screen for [session], or for a new one. False while an answer is being worked out:
  /// it is saved and shown in the chat it was asked in.
  bool _leaveChatFor(int? session) {
    if (_isTyping || !mounted) return false;
    setState(() {
      _visit++;
      _sessionId = session;
      _loading = session != null;
      _messages.clear();
      _conversationMemory.clear();
      _hasEarlier = false;
      _above = 0;
      _oldestShownId = null;
      _figures = null;
      _greetingReady = false;
    });
    return true;
  }

  void _newChat() {
    if (_leaveChatFor(null)) unawaited(_loadFigures());
  }

  Future<void> _openSession(int id) async {
    if (!_leaveChatFor(id)) return;
    final visit = _visit;
    // Taken before the messages are read, so an answer saved meanwhile is not missed.
    final writing = _writing[id];
    try {
      if (!await _showSaved(id, visit)) return;
      if (writing != null) {
        setState(() => _isTyping = true);
        _jumpToBottom(10);
        await writing;
        if (!mounted || !await _showSaved(id, visit)) return;
      }
      // What the chat is about, so a follow-up goes on from it. Records and general advice were never planned.
      for (final m in _messages.toList()) {
        final text = _plain(m.text);
        if (!m.isMe || AssistantAddress.onlyCalls(text, _name) ||
            AiAssistant.looksLikeGeneralAdvice(text) || _bareRecord(text) == true) {
          continue;
        }
        final plan = await RulePlanner().plan(text, _conversationMemory);
        if (!mounted || visit != _visit) return;
        _conversationMemory.mergeNewPlan(plan, query: text);
      }
    } catch (e) {
      AppLogger.w('A saved chat could not be opened: ${e.runtimeType}', tag: 'ChatbotPage');
      if (mounted && visit == _visit) {
        setState(() => _messages.add(ChatMessage(
            text: _openFailed, isMe: false, timestamp: DateTime.now(), isSystemError: true)));
      }
    } finally {
      if (mounted && visit == _visit) {
        setState(() {
          _loading = false;
          if (writing != null) _isTyping = false;
        });
      }
    }
  }

  /// Shows the newest messages of the chat [id] as saved now. False when it holds none, or was left meanwhile.
  Future<bool> _showSaved(int id, int visit) async {
    final db = await AppDatabase.instance.database;
    // Newest messages first, so the history appears at once however long it is (#73).
    final recent = await ChatSessions.messages(db, id, limit: _historyPage + 1);
    if (!mounted || visit != _visit) return false;
    if (recent.isEmpty) {
      unawaited(_loadFigures());
      return false;
    }
    final rows = recent.reversed.toList();
    final hasEarlier = rows.length > _historyPage;
    final start = hasEarlier ? 1 : 0; // the extra row only gives the next question its context
    final built = _messagesFromRows(rows, start);
    setState(() {
      _messages
        ..clear()
        ..addAll(built.messages);
      _above = 0;
      _hasEarlier = hasEarlier;
      _oldestShownId = rows[start]['id'] as int;
    });
    _jumpToBottom(10);
    final currencyCode = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
    unawaited(_fillOlderCharts(built.pending, CurrencyFormatter.getSymbol(currencyCode)));
    return true;
  }

  /// Reads this month's figures, then shows the greeting: with them, or without when they could not be read.
  Future<void> _loadFigures() async {
    final visit = _visit;
    ({String period, List<({String label, String value})> lines})? figures;
    try {
      figures = await _monthFigures();
    } catch (e) {
      // The error type only: the message holds the user's figures.
      AppLogger.w('The figures of this month could not be shown: ${e.runtimeType}', tag: 'ChatbotPage');
    }
    if (!mounted || visit != _visit) return;
    setState(() {
      _figures = figures;
      _greetingReady = true;
    });
  }

  /// This month's figures, worked out now and never saved, so they are always as the records are.
  Future<({String period, List<({String label, String value})> lines})> _monthFigures() async {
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
    final fetched = await DatabaseRetriever.retrieve(currentMonthPlan);
    final worked = await AgentOrchestrator(engines: [MetricsEngine(), InsightEngine()])
        .orchestrate(FinancialContext.initial('dashboard', currentMonthPlan, fetched));
    return (
      period: fetched.period,
      lines: figureLines('${welcomeFigures(fetched.netWorth, worked.metrics)}\n${welcomeHighlights(worked.metrics)}'),
    );
  }

  Future<void> _handleSubmitted(String text) async {
    // One question gives one answer: while an answer is being worked out, a
    // second send is ignored.
    if (_isTyping || _loading || text.trim().isEmpty || !mounted) return;
    if (text == _textController.text) _textController.clear(); // a tapped suggestion keeps the typed draft
    FocusManager.instance.primaryFocus?.unfocus(); // the keyboard makes room for the answer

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

    final saved = Completer<void>();
    try {
      await _saveMessageToDb(text, true, null);
      if (_sessionId case final session?) _writing[session] = saved.future;
      if (!mounted) return;

      text = _plain(text); // shown and saved as typed, and answered without the call
      final bare = _bareRecord(text);
      final parsedPlan = await _understand(text, bare);
      if (parsedPlan == null || !mounted) return;
      final mergedPlan = _planMerged ? parsedPlan : _conversationMemory.mergeNewPlan(parsedPlan, query: text);
      final finalContext = await _workOut(text, mergedPlan);
      if (finalContext == null || !mounted) return;

      final currencyCode = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
      final currencySymbol = CurrencyFormatter.getSymbol(currencyCode);

      // 4. Transform to declarative UI Presentation Components (Task 5.2)
      final uiComponents = UIAdapter.adapt(finalContext);
      final confidenceLine = await _offlineConfidence(text, mergedPlan);
      for (final c in uiComponents) {
        if (c.type == UiComponentType.scopeCard) c.data['confidenceLine'] = confidenceLine;
      }

      // The chart values are saved with the answer, so history shows what was said then (#73).
      final chartSpec = _chartSpec(finalContext);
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
      if (bare == false || _aiReadRecordInQuestion) await _addBotText(_notRecorded);
    } catch (e, stack) {
      AppLogger.e('Assistant could not answer', error: e, stackTrace: stack, tag: 'ChatbotPage');
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text: _failed,
            isMe: false,
            timestamp: DateTime.now(),
            isSystemError: true,
          ));
        });
      }
    } finally {
      _writing.remove(_sessionId);
      saved.complete();
      if (mounted) {
        setState(() => _isTyping = false);
        _scrollToBottom();
      }
    }
  }

  /// [chatBareRecord] of [text] as the phone reads it.
  bool? _bareRecord(String text) =>
      chatBareRecord(text, EntryParser.parse(text, ref.read(accountsProvider).orderedActiveAccounts)?.title);

  /// The phone's own answer to [text] read as [plan]: the records, then every engine. Null when the
  /// screen closed meanwhile.
  Future<FinancialContext?> _workOut(String text, ExecutionPlan plan) async {
    final fetched = await DatabaseRetriever.retrieve(plan);
    if (!mounted) return null;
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
    return orchestrator.orchestrate(FinancialContext.initial(text, plan, fetched));
  }

  /// The values of the chart a worked-out answer shows, or null when it shows none.
  Map<String, dynamic>? _chartSpec(FinancialContext c) {
    if (c.coaching.chartType == 'PIE' && c.metrics['categoryShares'] != null) {
      return {
        'type': 'pie',
        'shares': Map<String, double>.from(c.metrics['categoryShares'] as Map),
      };
    }
    if (c.coaching.chartType == 'BAR' && c.plan.comparisonMonth != null) {
      return {
        'type': 'bar',
        'val1': (c.metrics['totalExpense'] as num).toDouble(),
        'val2': (c.metrics['totalExpense'] as num).toDouble() - c.investigation.absoluteIncrease,
        'label1': _getMonthName(c.plan.targetMonth ?? DateTime.now().month),
        'label2': _getMonthName(c.plan.comparisonMonth!),
      };
    }
    return null;
  }

  /// The chart and follow-up questions the phone's own answer to [text] has, for an answer the AI wrote.
  /// Null when they could not be worked out: the AI's answer is then shown alone.
  Future<({Widget? chart, String? type, List<String> followUps})?> _phoneExtras(String text, ExecutionPlan plan) async {
    try {
      final c = await _workOut(text, plan);
      if (c == null || !mounted) return null;
      final spec = _chartSpec(c);
      final symbol = CurrencyFormatter.getSymbol(ref.read(authProvider).profile?.preferredCurrency ?? 'USD');
      final chart = chatChartFromSaved(spec, symbol);
      return (chart: chart, type: chart == null ? null : spec!['type'] as String, followUps: c.coaching.followUps);
    } catch (e) {
      // The error type only: the message can hold the user's figures.
      AppLogger.w('Chart and follow-ups for an AI answer could not be worked out: ${e.runtimeType}', tag: 'ChatbotPage');
      return null;
    }
  }

  /// Works out what a question asks. Returns null when the message needs no
  /// ledger answer (a record to add, or a question about something other than
  /// the user's own money), after replying. [bare] is [chatBareRecord] of [text].
  Future<ExecutionPlan?> _understand(String text, bool? bare) async {
    _aiReadRecordInQuestion = false;
    _planMerged = false;
    if (AssistantAddress.onlyCalls(text, _name)) {
      await _addBotText('${AssistantAddress.intro(_name)}. Ask me anything about your spending, accounts, budgets and '
          'savings. To ${_name == null ? 'give me a name, tap the title' : 'change my name, tap it'} at the top.');
      return null;
    }
    // Records are added in Quick add; checked here before any AI call.
    if (bare == true) {
      await _sendToQuickAdd(text);
      return null;
    }
    if (AiAssistant.looksLikeGeneralAdvice(text)) {
      await _addBotText(_ownDataOnly);
      return null;
    }
    await ref.read(aiConnectionProvider.notifier).ready;
    final connection = ref.read(aiConnectionProvider);
    final pause = _aiPause;
    if (connection != null && pause != null && identical(pause.connection, connection) &&
        DateTime.now().isBefore(pause.until)) {
      // The AI failed just now: answer at once, without the wait and the long notice again.
      await _addBotText(_aiPausedNote);
      return RulePlanner().plan(text, _conversationMemory);
    }
    if (connection != null && connection.shareFigures) {
      // Planned and merged once: the AI gets the totals for what it names, and the phone answers from it if the AI fails.
      final plan = _conversationMemory.mergeNewPlan(await RulePlanner().plan(text, _conversationMemory), query: text);
      _planMerged = true;
      if (await _answerWithAi(text, connection, plan)) {
        if (bare == false) await _addBotText(_notRecorded);
        return null;
      }
      return plan;
    }
    if (connection != null) {
      try {
        final intent = await _askAi(
            connection,
            (_, cancel) => AiAssistant(AiClient(connection, httpClient: ref.read(chatHttpClientProvider)))
                .understand(text, cancel: cancel),
            figures: false);
        switch (intent) {
          case QuestionIntent():
            if (intent.notice != null) await _addBotText(intent.notice!);
            return intent.plan;
          case OffTopicIntent():
            await _addBotText(_ownDataOnly);
            return null;
          case AiEntryIntent():
            // The same gate as the phone's, with the AI's reading of a record the phone could not read.
            if (bare == null) {
              final aiBare = chatBareRecord(text, intent.title);
              if (aiBare == true) {
                await _sendToQuickAdd(text);
                return null;
              }
              // A record in a question: answered, with the Quick add hint after it.
              _aiReadRecordInQuestion = aiBare == false;
            }
            return RulePlanner().plan(text, _conversationMemory);
        }
      } on AiException catch (e) {
        _pauseAi(connection, e);
        await _addBotText('${e.message} $_onPhone');
      } on ChatStopped {
        await _addBotText(_stoppedNote);
      } catch (e) {
        AppLogger.w('AI assistant reply could not be used', error: e, tag: 'ChatbotPage');
        await _addBotText("The AI couldn't make sense of this message. $_onPhone");
      }
    }
    return RulePlanner().plan(text, _conversationMemory);
  }

  /// The user's AI answers from their figures, worked out on the phone. False
  /// when it could not answer, so the phone answers instead. [plan] is the phone's reading of [text].
  Future<bool> _answerWithAi(String text, AiConnection connection, ExecutionPlan plan) async {
    final started = DateTime.now();
    Map<String, Object?> facts = const {};
    var shown = '';
    String confidence(String answer, int? aiRating) => AnswerConfidence.rate(
          fullMonths: (facts['summary'] as Map<String, Object?>?)?['full_months_of_records'] as int? ?? 0,
          answer: answer,
          facts: facts,
          aiRating: aiRating,
        ).line;
    // Test builds show which model answered, how long the figures took to read, when its first words came
    // and how long it took in all; then how many times it was sent, when the reply's headers came after
    // sending, and the size of the figures sent.
    Duration? factsTook;
    Duration? firstWords;
    final client = AiClient(connection, httpClient: ref.read(chatHttpClientProvider));
    String secs(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(1);
    String timing() => kDebugMode
        ? '\n${client.answeredBy ?? connection.model}${factsTook == null ? '' : ' · facts ${secs(factsTook!)} s'}'
            '${firstWords == null ? '' : ' · first words ${secs(firstWords!)} s'}'
            ' · ${secs(DateTime.now().difference(started))} s'
            ' · tries ${client.tries}${client.headersAfter == null ? '' : ' · headers ${secs(client.headersAfter!)} s'}'
            '${client.thinkingTokens == null ? '' : ' · thinking ${client.thinkingTokens} tokens'}'
            ' · data ${jsonEncode(facts).length} chars'
        : '';
    try {
      final reply = await _askAi(connection, (stopped, cancel) async {
        final db = await AppDatabase.instance.database;
        final recent = await FinanceFactsLoader.withoutPrivate(db, _recentExchanges());
        // Every question before this one, also those the phone answered, so a follow-up keeps its topic. They
        // are only searched with, on this phone.
        final asked = [for (final m in _messages) if (m.isMe) _plain(m.text)];
        facts = await chatFacts(db, plan, question: text, earlier: [
          for (final q in asked.take(asked.length - 1)) if (!AssistantAddress.onlyCalls(q, _name)) q,
        ]);
        factsTook = DateTime.now().difference(started);
        // Stopped while the figures were read: they are never sent.
        if (stopped()) throw const ChatStopped();
        return AiAssistant(client).answer(text, facts, recent: recent, cancel: cancel,
            onText: (soFar) {
          final visible = AiAssistant.visibleText(soFar);
          if (stopped() || visible == shown || !mounted) return;
          firstWords ??= DateTime.now().difference(started);
          final follow = _atBottom;
          shown = visible;
          setState(() => _streaming = visible.isEmpty ? null : visible);
          if (follow) _jumpToBottom();
        });
      });
      // The phone's chart for the question stays under the AI's words, and is redrawn when the chat reopens.
      // Its follow-up questions are offered as chips; they are not saved.
      final extras = await _phoneExtras(text, plan);
      // Said in every build: a lighter model may answer less fully than the one the user chose.
      final lighter = client.answeredBy == null
          ? ''
          : '\n${client.answeredBy} answered, as ${connection.model} '
              '${client.atLimit ? 'has reached its usage limit for now' : 'was busy or slow'}.';
      await _addBotText('${reply.text}\n\n${confidence(reply.text, reply.rating)}$lighter${timing()}',
          chart: extras?.chart, chartType: extras?.type, followUps: extras?.followUps);
      return true;
    } on ChatStopped {
      if (shown.isNotEmpty) {
        // The words already shown stay, marked as stopped.
        await _addBotText('$shown …\n\n(You stopped this answer.)\n\n${confidence(shown, null)}${timing()}');
        return true;
      }
      await _addBotText(_stoppedNote);
    } on AiException catch (e) {
      if (shown.isNotEmpty) {
        // The words already shown stay, marked as unfinished.
        await _addBotText('$shown …\n\n(${e.message})\n\n${confidence(shown, null)}${timing()}');
        return true;
      }
      _pauseAi(connection, e);
      await _addBotText('${e.message} $_onPhone${timing()}');
    } catch (e) {
      // The error only, never the request or the reply: they hold the user's figures.
      AppLogger.w('AI answer could not be used: ${e.runtimeType}', tag: 'ChatbotPage');
      await _addBotText("The AI couldn't answer this one. $_onPhone");
    } finally {
      if (mounted) {
        setState(() {
          _streaming = null;
          _asking = null;
        });
      }
    }
    return false;
  }

  /// The plain questions and answers of this chat, oldest first, without their confidence lines.
  /// Answers worked out on the phone are left out: they can name records marked
  /// Private, which the AI is never given.
  List<({String question, String answer})> _recentExchanges() {
    final out = <({String question, String answer})>[];
    // The newest message is the question being asked now.
    for (var i = _messages.length - 2; i > 0; i--) {
      final a = _messages[i];
      final q = _messages[i - 1];
      if (a.isMe || !q.isMe || a.uiComponents != null || a.text.trim().isEmpty) continue;
      if (_messages[i + 1].uiComponents != null) continue; // a note before the phone's own answer
      out.insert(0, (question: _plain(q.text), answer: splitAnswer(a.text).body));
      i--;
    }
    return out;
  }

  /// How far an answer worked out on the phone can be trusted.
  Future<String> _offlineConfidence(String question, ExecutionPlan plan) async {
    final db = await AppDatabase.instance.database;
    return AnswerConfidence.rate(
      fullMonths: await chatFullMonths(db, DateTime.now()),
      unmatchedQuestion: RulePlanner.unmatched(question, plan),
    ).line;
  }

  String get _ownDataOnly => '${AssistantAddress.intro(_name)} for your own money, so I can only speak from your '
      'records: your spending, income, budgets, bills, goals and savings. General tax, investment or legal questions '
      'are outside what I can advise on.';

  static const _failed = "Sorry, I couldn't answer that just now. Please try asking me again.";
  static const _openFailed = "Sorry, I couldn't open this chat just now. Please try again from Chat history.";

  static const _onPhone = "Here's the answer worked out on this phone instead.";
  static const _stoppedNote = 'No problem, you stopped the AI. $_onPhone';

  static const _aiPausedNote = "The AI failed just now, so I've worked this answer out on this phone. "
      'To check the AI, tap AI connection at the top.';

  static const _recordReply = "That looks like a record to add, so I've opened Quick add with your words. Please check "
      'them and tap send. You can also use the Quick add button on the Dashboard for this. Here in the chat, I answer '
      'questions about your money.';
  static const _notRecorded = "Just so you know, I haven't recorded anything from this message. To add it as a "
      'record, use the Quick add button on the Dashboard.';

  /// Replies to a typed record and opens Quick add with its words in the box. Nothing is saved until the
  /// user taps send there, so a remark read as a record is never saved by itself.
  Future<void> _sendToQuickAdd(String text) async {
    await _addBotText(_recordReply);
    if (mounted) unawaited(showQuickAddSheet(context, text: text));
  }

  /// An assistant line that is kept in the history, with the [chart] of [chartType] under it.
  Future<void> _addBotText(String text, {Widget? chart, String? chartType, List<String>? followUps}) async {
    await _saveMessageToDb(text, false, chartType);
    if (!mounted) return;
    setState(() {
      _streaming = null; // a finished answer takes the place of the one being written
      _messages.add(ChatMessage(
          text: text, isMe: false, timestamp: DateTime.now(), chartWidget: chart, followUps: followUps));
    });
    _scrollToBottom();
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

  /// Money that came in or is fine, and money that needs a look, readable on both backgrounds.
  Color get _good => Theme.of(context).brightness == Brightness.dark ? Colors.tealAccent : const Color(0xFF00796B);
  Color get _caution => Theme.of(context).brightness == Brightness.dark ? Colors.orangeAccent : const Color(0xFFB45309);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ai = ref.watch(aiConnectionProvider);
    final waiting = _isTyping && _streaming == null;
    final name = ref.watch(assistantNameProvider);

    return Scaffold(
      // Opened only from its button: a swipe from the edge is the phone's own way back.
      drawerEnableOpenDragGesture: false,
      drawer: ChatHistoryDrawer(current: _sessionId, onOpen: _openSession, onNew: _newChat),
      appBar: AppBar(
        leading: const BackButton(), // the drawer would put its own button here
        titleSpacing: 0,
        title: _nameButton(Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name ?? 'Finance Advisor',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16, color: colors.onSurface),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: ai == null ? _caution : _good, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    ai == null ? 'On this phone' : 'AI: ${ai.provider.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: chatMuted(context)),
                  ),
                ),
              ],
            ),
          ],
        )),
        actions: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.history),
              tooltip: 'Chat history',
              onPressed: _isTyping || _loading ? null : () => Scaffold.of(context).openDrawer(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_square),
            tooltip: 'New chat',
            onPressed: _isTyping || _loading ? null : _newChat,
          ),
          IconButton(
            icon: Icon(ai == null ? Icons.key : Icons.auto_awesome),
            tooltip: ai == null ? 'Connect your AI' : 'AI connection',
            onPressed: () => context.push('/ai-connection'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _messages.isEmpty
                  ? (_greetingReady
                      ? ChatGreeting(name: name, figures: _figures, questions: _starters, onAsk: _handleSubmitted)
                      : const SizedBox.expand())
                  : Stack(
                      children: [
                        // Every scroll, and every change of the messages' height without one.
                        NotificationListener<Notification>(
                          onNotification: (n) {
                            if (n is ScrollNotification || n is ScrollMetricsNotification) _moreBelow.value = !_atBottom;
                            return false;
                          },
                          child: CustomScrollView(
                            controller: _scrollController,
                            center: _shownFirst,
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                sliver: SliverList.builder(
                                  itemCount: _above + (_hasEarlier ? 1 : 0),
                                  itemBuilder: (context, index) => index < _above
                                      ? _buildMessage(_above - 1 - index)
                                      : Center(
                                          child: TextButton(
                                            onPressed: _loadEarlier,
                                            child: const Text('Show earlier messages'),
                                          ),
                                        ),
                                ),
                              ),
                              SliverPadding(
                                key: _shownFirst,
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                                sliver: SliverList.builder(
                                  itemCount: _messages.length - _above + (waiting || _streaming != null ? 1 : 0),
                                  itemBuilder: (context, index) {
                                    final i = _above + index;
                                    if (i < _messages.length) return _buildMessage(i);
                                    return waiting ? _buildWaiting() : _answer([ChatAnswerText(_streaming!)], first: true);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 4,
                          child: ValueListenableBuilder(
                            valueListenable: _moreBelow,
                            builder: (context, moreBelow, _) => !moreBelow
                                ? const SizedBox.shrink()
                                : Center(
                                    child: IconButton.outlined(
                                      tooltip: 'Scroll to latest',
                                      style: IconButton.styleFrom(
                                        backgroundColor: colors.surface,
                                        foregroundColor: colors.onSurface,
                                        side: BorderSide(color: colors.outline),
                                      ),
                                      icon: const Icon(Icons.arrow_downward_rounded, size: 20),
                                      onPressed: _scrollToBottom,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
            ),
            // Not beside the keyboard: on a small phone with large text there is no room for both.
            if (_messages.isNotEmpty && MediaQuery.viewInsetsOf(context).bottom == 0) _buildSuggestionsRow(),
            ChatComposer(
              controller: _textController,
              onSend: _handleSubmitted,
              enabled: !_isTyping && !_loading,
              onStop: _stop == null ? null : _stopAi,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessage(int i) {
    final msg = _messages[i];
    if (msg.isMe) {
      final colors = Theme.of(context).colorScheme;
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: 12, bottom: 12, left: 40),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(msg.text, style: TextStyle(fontSize: 15, height: 1.4, color: colors.onSurface)),
        ),
      );
    }

    // The words come first, then the cards, and what the answer rests on last.
    const order = {
      UiComponentType.summary: 0,
      UiComponentType.evidenceCard: 2,
      UiComponentType.scopeCard: 3,
    };
    final comps = msg.uiComponents;
    final newest = i == _messages.length - 1;
    final question = _messages.where((m) => m.isMe).lastOrNull?.text;
    return _answer(
      first: i == 0 || _messages[i - 1].isMe,
      [
        if (comps != null)
          for (var place = 0; place <= 3; place++)
            for (final c in comps)
              if ((order[c.type] ?? 1) == place) _renderUiComponent(c, msg.chartWidget),
        if (comps == null) ChatAnswerText(msg.text),
        if (comps == null && msg.chartWidget != null) ...[
          const SizedBox(height: 12),
          _renderUiComponent(UiComponent(type: UiComponentType.chart, data: {}), msg.chartWidget),
        ],
        // Under the last message of an exchange, once it is finished.
        if (newest ? !_isTyping : _messages[i + 1].isMe)
          Row(
            children: [
              IconButton(
                tooltip: 'Copy answer',
                icon: Icon(identical(_copied, msg) ? Icons.check_rounded : Icons.copy_rounded,
                    size: 18, color: chatMuted(context)),
                onPressed: () => _copyAnswer(i),
              ),
              if (newest && question != null)
                IconButton(
                  tooltip: 'Ask again',
                  icon: Icon(Icons.refresh_rounded, size: 20, color: chatMuted(context)),
                  onPressed: () => _handleSubmitted(question),
                ),
            ],
          ),
      ],
    );
  }

  /// [children] as the advisor speaking, over the full width, with its mark above the [first] of an exchange.
  Widget _answer(List<Widget> children, {required bool first}) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (first) const Padding(padding: EdgeInsets.only(bottom: 8), child: AdvisorMark()),
            ...children,
          ],
        ),
      );

  /// Copies the answer of the exchange that ends at message [end], not a note shown before or after it.
  Future<void> _copyAnswer(int end) async {
    var answer = _messages[end];
    for (var i = end; i >= 0 && !_messages[i].isMe; i--) {
      final m = _messages[i];
      if (m.uiComponents == null && splitAnswer(m.text).notes.isEmpty) continue;
      answer = m;
      break;
    }
    final lists = [
      for (final c in answer.uiComponents ?? const <UiComponent>[])
        if (c.type != UiComponentType.followUps && c.data['list'] is List)
          for (final line in c.data['list'] as List) '- $line',
    ];
    final text = [splitAnswer(answer.text).body, if (lists.isNotEmpty) lists.join('\n')].join('\n\n');
    await Clipboard.setData(ClipboardData(text: text.replaceAll('**', '')));
    if (!mounted) return;
    // On the button itself: a message at the bottom would cover the question box.
    final copied = _messages[end];
    setState(() => _copied = copied);
    unawaited(SemanticsService.announce('Answer copied.', Directionality.of(context)));
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () => setState(() => _copied = null));
  }

  /// The message whose answer was copied just now.
  ChatMessage? _copied;
  Timer? _copiedTimer;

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
                    child: chatEnds(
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
                            flex: 3,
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
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: Text(
                              "${type == 'income' ? '+' : '-'}${CoachingEngine.money(amount)}",
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: type == 'income' ? _good : _caution,
                              ),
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
                          Text(CoachingEngine.money(income), style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: _good)),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_rounded, color: Colors.white24, size: 16),
                    Expanded(
                      child: Column(
                        children: [
                          const Text("Outflow", style: TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(height: 4),
                          Text(CoachingEngine.money(expense), style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: _caution)),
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
                    Color statusColor = _good;
                    if (percent >= 1.0) {
                      statusText = "Over Budget";
                      statusColor = Colors.redAccent;
                    } else if (percent >= 0.8) {
                      statusText = "Almost Full";
                      statusColor = _caution;
                    }

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          chatEnds(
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
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: percent.clamp(0.0, 1.0),
                            backgroundColor: Colors.white10,
                            valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "${CoachingEngine.money(spent)} / ${CoachingEngine.money(limit)}",
                            style: const TextStyle(fontSize: 10, color: Colors.grey),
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
        if (cardType == 'win') accentColor = _good;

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
                chatEnds(
                  Text(
                    title,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87),
                  ),
                  Text(
                    CoachingEngine.money(amount),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: _good),
                  ),
                ),
                const SizedBox(height: 6),
                chatEnds(
                  Text("Date: $date", style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  Text("Category: $category", style: const TextStyle(fontSize: 11, color: Colors.grey)),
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
        final period = comp.data['period'] ?? 'the month asked about';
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
                      ? "Spending in $period was the same as in $other."
                      : "Spending in $period ${abs > 0 ? 'increased' : 'decreased'} by ${CoachingEngine.money(abs.abs())}${pct == 0 ? '' : ' (${pct.abs().toStringAsFixed(1)}%)'} compared to $other.",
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
                          chatEnds(
                            Text(name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                            Text("${CoachingEngine.money(spent)} / ${CoachingEngine.money(limit)}", style: const TextStyle(fontSize: 11, color: Colors.grey)),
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
                          chatEnds(
                            Text(name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                            Text("${CoachingEngine.money(current)} / ${CoachingEngine.money(target)}", style: const TextStyle(fontSize: 11, color: Colors.grey)),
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
                      color: isAffordable ? _good : _caution,
                      size: 24,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isAffordable ? "Comfortably Affordable (${CoachingEngine.money(price)})" : "Budget Risk Detected (${CoachingEngine.money(price)})",
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87),
                      ),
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
          padding: const EdgeInsets.only(top: 2.0),
          child: Text(
            [
              if (comp.data['confidenceLine'] is String) comp.data['confidenceLine'] as String,
              'Based on: $txs Transactions | $accs Accounts | $dates',
            ].join('\n'),
            style: TextStyle(fontSize: 12, height: 1.4, color: chatMuted(context)),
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
        return Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: ChatAnswerText(comp.data['text']?.toString() ?? ''),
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
                        child: assistantText(
                          i,
                          TextStyle(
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

  /// The advisor at work: what it does now, while the answer has no words yet.
  Widget _buildWaiting() {
    final style = TextStyle(fontSize: 14, height: 1.4, color: chatMuted(context));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const AdvisorMark(),
          const SizedBox(width: 10),
          _ThinkingDots(color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          // Flexible: the longest waiting line wraps on narrow phones.
          Flexible(
            child: _asking == null
                ? Text(_lookingLine, style: style)
                // Ticks each second only while the AI is asked; each new step fades in.
                : StreamBuilder<void>(
                    stream: Stream<void>.periodic(const Duration(seconds: 1)),
                    builder: (context, _) {
                      final line = chatAskingLine(_asking ?? '', DateTime.now().difference(_askedAt),
                          figures: _askingFigures);
                      return AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        // Keyed by the words before the seconds, so only a new step fades in.
                        child: Text(line, key: ValueKey(line.split('…').first), style: style),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  static const _lookingLine = 'Looking through your records…';

  static const _starters = [
    'Why did expenses increase?',
    'Account balances',
    'How to save more?',
    'Recent transactions',
  ];

  Widget _buildSuggestionsRow() {
    var chips = _starters;

    // The newest answer's follow-ups, also when a note came after it.
    final lastMsg = _messages.reversed
        .takeWhile((m) => !m.isMe)
        .where((m) => m.uiComponents != null || m.followUps != null)
        .firstOrNull;
    if (lastMsg != null) {
      final fComp = lastMsg.uiComponents?.firstWhere(
        (c) => c.type == UiComponentType.followUps,
        orElse: () => UiComponent(type: UiComponentType.followUps, data: {'list': <String>[]})
      );
      final list = lastMsg.followUps ?? List<String>.from(fComp?.data['list'] as List? ?? []);
      if (list.isNotEmpty) {
        chips = list;
      }
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: chips.map((c) {
          return Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: ActionChip(
              label: Text(c, style: const TextStyle(fontSize: 13)),
              onPressed: _isTyping ? null : () => _handleSubmitted(c),
              backgroundColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: Theme.of(context).colorScheme.outline),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// Three dots that pulse in turn while the AI works; still when the system asks for less motion.
class _ThinkingDots extends StatefulWidget {
  const _ThinkingDots({required this.color});
  final Color color;

  @override
  State<_ThinkingDots> createState() => _ThinkingDotsState();
}

class _ThinkingDotsState extends State<_ThinkingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // No ticking behind still dots.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Widget _dot(double strength) => Container(
        width: 6,
        height: 6,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
            color: widget.color.withValues(alpha: 0.35 + 0.65 * strength), shape: BoxShape.circle),
      );

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return ExcludeSemantics(
      child: still
          ? Row(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 3; i++) _dot(1)])
          : AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
                // Each dot peaks a third of a cycle after the one before it.
                for (var i = 0; i < 3; i++) _dot(0.5 + 0.5 * math.sin(2 * math.pi * (_pulse.value - i / 3))),
              ]),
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
