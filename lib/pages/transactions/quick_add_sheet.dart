import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/agent/coaching_engine.dart';
import '../../core/ai/ai_assistant.dart';
import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_connection_store.dart';
import '../../core/ai/entry_parser.dart';
import '../../core/database/category_rules.dart';
import '../../core/utils/ai_categorization_helper.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/category_icon_helper.dart';
import '../../models/account.dart';
import '../../models/transaction.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/transactions_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glass_sheet.dart';
import '../../widgets/common/glassmorphism_card.dart';

/// Opens the box where a record is typed, such as "spent 100 on pani puri". [text] is put in the box
/// but not sent: the user checks it and taps send, so a remark is never saved as a record.
Future<void> showQuickAddSheet(BuildContext context, {String text = ''}) => showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => QuickAddSheet(text: text),
    );

/// [targets] in the order Quick add offers them as where the money in [text] went: for a card bill
/// ("paid 12000 credit card bill"), the credit cards among [accounts] first.
List<({int id, String label, IconData? icon})> quickAddTargetOrder(
    String text, List<({int id, String label, IconData? icon})> targets, List<Account> accounts) {
  if (!EntryParser.isCardBill(text)) return targets;
  final cards = {for (final a in accounts) if (a.type == 'Credit Card') a.id};
  return [...targets.where((t) => cards.contains(t.id)), ...targets.where((t) => !cards.contains(t.id))];
}

/// One question the sheet is waiting on, such as which category a record is.
class _Choice {
  final String question;
  final String? detail;
  final String cancelLabel;
  final List<({int id, String label, IconData? icon})> top;
  final List<({int id, String label, IconData? icon})> all;
  final answer = Completer<int?>();
  bool showAll = false;

  _Choice(this.question, {this.detail, required this.cancelLabel, required this.top, required this.all});
}

/// Reads a typed record on the phone, picks the category from the user's own
/// history, and saves it through the same path as the Add Transaction form.
/// The user's AI, when connected, sees only the typed words.
class QuickAddSheet extends ConsumerStatefulWidget {
  /// Words already typed elsewhere, such as a record written in the assistant chat.
  final String text;
  const QuickAddSheet({super.key, this.text = ''});

  @override
  ConsumerState<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends ConsumerState<QuickAddSheet> {
  static const _askInChat = 'That looks like a question. Ask it in the assistant chat; this box adds records.';
  static const _cannotRead = 'I could not read that, so nothing was saved. '
      'Try "spent 100 on lunch", "got 50000 salary on 1 dec" or "moved 2000 from HDFC to Cash".';

  late final _text = TextEditingController(text: widget.text);
  bool _busy = false;
  String? _note;
  bool _offerAi = false;
  _Choice? _choice;
  Transaction? _saved;

  @override
  void dispose() {
    final pending = _choice?.answer;
    if (pending != null && !pending.isCompleted) pending.complete(null); // closed mid-question: save nothing
    _text.dispose();
    super.dispose();
  }

  void _show({String? note, bool offerAi = false, Transaction? saved}) {
    if (!mounted) return;
    setState(() {
      _note = note;
      _offerAi = offerAi;
      _saved = saved;
    });
  }

  Future<void> _submit() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy || _choice != null) return;
    setState(() {
      _busy = true;
      _note = null;
      _saved = null;
      _offerAi = false;
    });
    try {
      final entry = await _read(text);
      if (entry != null && mounted) await _record(entry, text); // closed while the AI answered: save nothing
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The record in [text], or null after saying why it could not be read.
  Future<ParsedEntry?> _read(String text) async {
    // These lists load in the background the first time they are read; a record needs them now.
    if (ref.read(categoriesProvider).categories.isEmpty) {
      await ref.read(categoriesProvider.notifier).loadCategories();
    }
    if (ref.read(accountsProvider).accounts.isEmpty) await ref.read(accountsProvider.notifier).loadAccounts();
    if (ref.read(transactionsProvider).isLoading) await ref.read(transactionsProvider.notifier).loadTransactions();

    final accounts = ref.read(accountsProvider).orderedActiveAccounts;
    if (accounts.isEmpty) {
      _show(note: 'Add an account first, then you can add records here.');
      return null;
    }
    if (EntryParser.readDate(text) == null) {
      _show(note: 'That date is not a real day, or two dates are written, so nothing was saved.');
      return null;
    }
    final local = EntryParser.parse(text, accounts);
    if (local != null) return local;
    if (EntryParser.looksLikeQuestion(text)) {
      _show(note: _askInChat);
      return null;
    }
    if (EntryParser.needsDay(text)) {
      _show(note: 'Which day? Add it, for example on 5 nov.'); // not sent to the AI: it would pick a day
      return null;
    }
    // "uber 230": one amount and no money word. Asking is instant, needs no key and guesses nothing. Not
    // when it names an account ("5000 to HDFC"): neither chip is a move, and one would reverse the way.
    final spent = EntryParser.parse('spent $text', accounts);
    if (spent != null && spent.accountId == null && spent.toAccountId == null && mounted) {
      final ways = <({int id, String label, IconData? icon})>[
        (id: 0, label: 'Spent', icon: null),
        (id: 1, label: 'Received', icon: null),
      ];
      final way = await _ask(_Choice('Spent or received ${CoachingEngine.money(spent.amount)}?',
          cancelLabel: "Don't save", top: ways, all: ways));
      if (way == null) {
        _show(note: 'Not saved. Nothing was added.');
        return null;
      }
      final entry = way == 0 ? spent : EntryParser.parse('received $text', accounts);
      if (entry == null) _show(note: _cannotRead);
      return entry;
    }
    await ref.read(aiConnectionProvider.notifier).ready;
    final connection = ref.read(aiConnectionProvider);
    if (connection == null) {
      _show(note: _cannotRead, offerAi: true);
      return null;
    }
    try {
      final intent = await AiAssistant(AiClient(connection)).understand(text, accounts: accounts);
      if (intent is AiEntryIntent) return _fromAi(intent, accounts);
      _show(note: _askInChat);
    } on AiException catch (e) {
      _show(note: '${e.message} Nothing was saved.');
    } catch (e) {
      AppLogger.w('AI reply for a typed record could not be used', error: e, tag: 'QuickAdd');
      _show(note: 'The AI reply could not be used. Nothing was saved.');
    }
    return null;
  }

  ParsedEntry _fromAi(AiEntryIntent e, List<Account> accounts) {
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

  // A card bill paid is a move into the card ("paid 12000 to SBI Card"), never a category chip.
  List<({int id, String label, IconData? icon})> _categoryOptions(String type) => [
        for (final c in ref.read(categoriesProvider).selectableCategories)
          if (c.id != null &&
              !CategoryRules.isCardPayment(c) &&
              (type == 'income'
                  ? const {'income', 'both', 'person'}.contains(c.type)
                  : const {'expense', 'both', 'person'}.contains(c.type)))
            (id: c.id!, label: c.name, icon: CategoryIconHelper.getIcon(c.icon)),
      ];

  CategoryGuess _guess(String title, String type) {
    final ids = {for (final o in _categoryOptions(type)) o.id};
    return AiCategorizationHelper.guess(title, type, ref.read(transactionsProvider).transactions,
        ref.read(categoriesProvider).selectableCategories.where((c) => ids.contains(c.id)).toList());
  }

  int? _parentOf(int categoryId) =>
      ref.read(categoriesProvider).categories.where((c) => c.id == categoryId).firstOrNull?.parentId;

  Transaction? _find(int id) {
    for (final t in ref.read(transactionsProvider).transactions) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Shows a question in the sheet and waits for a tap. Null when the user cancels.
  Future<int?> _ask(_Choice choice) {
    setState(() => _choice = choice);
    return choice.answer.future;
  }

  void _answer(int? id) {
    final c = _choice;
    if (c == null) return;
    setState(() => _choice = null);
    c.answer.complete(id);
  }

  Future<int?> _askCategory(String title, double amount, String type,
      {required String cancelLabel, CategoryGuess? guess}) {
    final options = _categoryOptions(type);
    guess ??= _guess(title, type); // the history is read once per record
    final byId = {for (final o in options) o.id: o};
    return _ask(_Choice(
      'Which category is this?',
      detail: "$title · ${CoachingEngine.money(amount)}. I'll remember your choice for next time.",
      cancelLabel: cancelLabel,
      top: [for (final id in guess.candidates) if (byId[id] != null) byId[id]!],
      all: options,
    ));
  }

  /// Saves [entry], read from the typed [text], after asking what the text did not say.
  Future<void> _record(ParsedEntry entry, String text) async {
    final accounts = ref.read(accountsProvider).orderedActiveAccounts;
    var type = entry.type;
    var accountId = entry.accountId ?? _usualAccount(type, accounts);
    var toAccountId = entry.toAccountId;
    final money = CoachingEngine.money(entry.amount);
    List<({int id, String label, IconData? icon})> accountsBut(int? id) => [
          for (final a in accounts)
            if (a.id != null && a.id != id) (id: a.id!, label: a.name, icon: Icons.account_balance_wallet_outlined),
        ];
    // A card bill with no paying account typed: the latest transfer's source would only be a guess.
    final cardBill = entry.accountId == null && accounts.any((a) => a.id == toAccountId && a.type == 'Credit Card');
    if (type == 'transfer' && toAccountId != null && (toAccountId == accountId || cardBill)) {
      // The typed target is also the usual source, or a card was paid from an account not typed: ask
      // where it came from, and keep the target.
      final sources = accountsBut(toAccountId);
      if (sources.isEmpty) return _show(note: 'Add a second account to move money between accounts.');
      accountId = await _ask(_Choice('Which account did $money come from?',
          cancelLabel: "Don't save", top: sources, all: sources));
      if (accountId == null) return _show(note: 'Not saved. Nothing was added.');
    } else if (type == 'transfer' && toAccountId == null) {
      final targets = quickAddTargetOrder(text, accountsBut(accountId), accounts);
      if (targets.isEmpty) return _show(note: 'Add a second account to move money between accounts.');
      // "transferred 2000 to mom": money paid to a person is spending, not a move between own accounts.
      final options = <({int id, String label, IconData? icon})>[
        ...targets,
        (id: -1, label: 'Paid someone (spending)', icon: Icons.person_outline),
      ];
      toAccountId = await _ask(_Choice('Which account did $money go to?',
          cancelLabel: "Don't save", top: options, all: options));
      if (toAccountId == null) return _show(note: 'Not saved. Nothing was added.');
      if (toAccountId == -1) {
        type = 'expense';
        toAccountId = null;
      }
    }

    int? categoryId;
    if (type == 'transfer') {
      // Any id: a transfer is always filed under the protected Transfer category when saved.
      categoryId = ref.read(categoriesProvider).categories.where((c) => c.id != null).firstOrNull?.id;
    } else {
      final options = _categoryOptions(type);
      if (options.isEmpty) return _show(note: 'Add a category first, then you can add records here.');
      final guess = _guess(entry.title, type);
      // A fallback title names nothing, so an older record with the same title does not pick the category.
      final sure = EntryParser.fallbackTitles.contains(entry.title) ? null : guess.categoryId;
      categoryId =
          sure ?? await _askCategory(entry.title, entry.amount, type, cancelLabel: "Don't save", guess: guess);
    }
    if (categoryId == null || accountId == null) return _show(note: 'Not saved. Nothing was added.');
    // A subcategory is saved under its parent, as the Add Transaction form saves it.
    final parentId = type == 'transfer' ? null : _parentOf(categoryId);

    // Same times the Add Transaction form saves: now for today, the start of any other day.
    final today = DateUtils.dateOnly(DateTime.now());
    final id = await ref.read(transactionsProvider.notifier).addTransactionAndReturnId(
          accountId: accountId,
          categoryId: parentId ?? categoryId,
          subcategoryId: parentId == null ? null : categoryId,
          title: entry.title,
          amount: entry.amount,
          type: type,
          date: DateUtils.isSameDay(entry.date, today) ? DateTime.now() : entry.date,
          recurrence: 'none',
          isPrivate: false,
          transferToAccountId: type == 'transfer' ? toAccountId : null,
        );
    final saved = id == null ? null : _find(id);
    if (saved == null) {
      return _show(note: ref.read(transactionsProvider).errorMessage ?? 'Could not save this record.');
    }
    _text.clear();
    _show(saved: saved);
  }

  String _describe(Transaction tx) {
    final accounts = ref.read(accountsProvider).accounts;
    String account(int? id) => accounts.where((a) => a.id == id).firstOrNull?.name ?? 'account';
    String? categoryName(int? id) => ref.read(categoriesProvider).categories.where((c) => c.id == id).firstOrNull?.name;
    final category = categoryName(tx.subcategoryId) ?? categoryName(tx.categoryId);
    final today = DateUtils.dateOnly(DateTime.now());
    final diff = today.difference(DateUtils.dateOnly(tx.date)).inDays;
    // The year shows whenever it is not this year, so "30 dec" typed in January reads as last year.
    final when = diff == 0
        ? 'today'
        : diff == 1
            ? 'yesterday'
            : DateFormat(tx.date.year == today.year ? 'd MMM' : 'd MMM yyyy').format(tx.date);
    final amount = CoachingEngine.money(tx.amount);
    return switch (tx.type) {
      'transfer' => 'Saved: $amount moved from ${account(tx.accountId)} to ${account(tx.transferToAccountId)}, $when.',
      'income' => 'Saved: $amount income, ${tx.title}, in ${category ?? 'a category'}, to ${account(tx.accountId)}, $when.',
      _ => 'Saved: $amount for ${tx.title}, in ${category ?? 'a category'}, from ${account(tx.accountId)}, $when.',
    };
  }

  Future<void> _undo(Transaction tx) async {
    if (await ref.read(transactionsProvider.notifier).deleteTransaction(tx)) {
      _show(note: 'Removed ${CoachingEngine.money(tx.amount)} ${tx.title}.');
    } else {
      _show(saved: tx, note: ref.read(transactionsProvider).errorMessage ?? 'Could not remove this record.');
    }
  }

  Future<void> _changeCategory(Transaction tx) async {
    final picked = await _askCategory(tx.title, tx.amount, tx.type, cancelLabel: 'Keep it');
    if (picked == null || picked == (tx.subcategoryId ?? tx.categoryId) || tx.id == null) return;
    final parentId = _parentOf(picked);
    final moved = tx.copyWith(categoryId: parentId ?? picked, subcategoryId: parentId == null ? null : picked);
    if (await ref.read(transactionsProvider.notifier).updateTransaction(moved, tx)) {
      final name = _categoryOptions(tx.type).where((o) => o.id == picked).firstOrNull?.label ?? 'the new category';
      _show(saved: _find(tx.id!) ?? moved, note: "Moved to $name. Next time I'll offer $name first.");
    }
  }

  /// The account was guessed from the latest record when none was typed; this fixes it without Undo.
  Future<void> _changeAccount(Transaction tx) async {
    final options = <({int id, String label, IconData? icon})>[
      for (final a in ref.read(accountsProvider).orderedActiveAccounts)
        if (a.id != null && a.id != tx.transferToAccountId)
          (id: a.id!, label: a.name, icon: Icons.account_balance_wallet_outlined),
    ];
    final question = tx.type == 'income' ? 'Which account did it go into?' : 'Which account did it come from?';
    final picked = await _ask(_Choice(question, cancelLabel: 'Keep it', top: options, all: options));
    if (picked == null || picked == tx.accountId || tx.id == null) return;
    final moved = tx.copyWith(accountId: picked);
    if (await ref.read(transactionsProvider.notifier).updateTransaction(moved, tx)) {
      final name = options.where((o) => o.id == picked).firstOrNull?.label ?? 'the new account';
      _show(saved: _find(tx.id!) ?? moved, note: 'Changed the account to $name.');
    } else {
      _show(saved: tx, note: ref.read(transactionsProvider).errorMessage ?? 'Could not change the account.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accounts = ref.watch(accountsProvider).orderedActiveAccounts;
    final examples = [
      'spent 100 on pani puri',
      'got 50000 salary on 1 dec',
      accounts.length >= 2
          ? 'moved 2000 from ${accounts[0].name} to ${accounts[1].name}'
          : 'spent 250 on biryani yesterday',
    ];
    final saved = _saved;
    final choice = _choice;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Quick add', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Type what you spent, received or moved. Add the day if it was not today.',
                style: theme.textTheme.bodyMedium?.copyWith(color: AppPalette.of(context).muted)),
            const SizedBox(height: 16),
            TextField(
              controller: _text,
              autofocus: true,
              enabled: !_busy && choice == null,
              textInputAction: TextInputAction.send,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: 'e.g. spent 250 on biryani on 5 nov',
                suffixIcon: IconButton(
                  tooltip: 'Add record',
                  color: AppPalette.of(context).gold,
                  icon: const Icon(Icons.send),
                  onPressed: _busy || choice != null ? null : _submit,
                ),
              ),
            ),
            if (_busy && choice == null)
              const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
            if (choice != null) ...[
              const SizedBox(height: 24),
              Text(choice.question, style: theme.textTheme.titleMedium),
              if (choice.detail != null) ...[
                const SizedBox(height: 4),
                Text(choice.detail!, style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final o in (choice.showAll || choice.top.isEmpty ? choice.all : choice.top))
                  ActionChip(
                    avatar: o.icon == null ? null : Icon(o.icon),
                    label: Text(o.label),
                    onPressed: () => _answer(o.id),
                  ),
              ]),
              Row(children: [
                if (!choice.showAll && choice.top.isNotEmpty && choice.top.length < choice.all.length)
                  TextButton.icon(
                    onPressed: () => setState(() => choice.showAll = true),
                    icon: const Icon(Icons.expand_more),
                    label: const Text('More categories'),
                  ),
                const Spacer(),
                TextButton(onPressed: () => _answer(null), child: Text(choice.cancelLabel)),
              ]),
            ] else if (saved != null) ...[
              const SizedBox(height: 16),
              GlassmorphismCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.check_circle, color: AppPalette.of(context).income),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_describe(saved), style: theme.textTheme.bodyLarge)),
                  ]),
                  const SizedBox(height: 16),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (saved.type != 'transfer')
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _changeCategory(saved),
                        icon: const Icon(Icons.category_outlined, size: 16),
                        label: const Text('Change category'),
                      ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _changeAccount(saved),
                      icon: const Icon(Icons.account_balance_wallet_outlined, size: 16),
                      label: const Text('Change account'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _undo(saved),
                      icon: const Icon(Icons.undo, size: 16),
                      label: const Text('Undo'),
                    ),
                  ]),
                ]),
              ),
            ],
            if (_note != null) ...[
              const SizedBox(height: 16),
              Text(_note!, style: theme.textTheme.bodyMedium),
            ],
            if (_offerAi)
              TextButton.icon(
                onPressed: () {
                  final router = GoRouter.of(context);
                  Navigator.pop(context);
                  router.push('/ai-connection');
                },
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Connect your AI to read more ways of writing'),
              ),
            if (choice == null && saved == null && _note == null && !_busy) ...[
              const SizedBox(height: 16),
              Text('Tap an example to try it:', style: theme.textTheme.labelMedium),
              const SizedBox(height: 4),
              Wrap(spacing: 8, children: [
                for (final e in examples)
                  ActionChip(
                    label: Text(e, maxLines: 2, softWrap: true),
                    onPressed: () => _text.value = TextEditingValue(
                      text: e,
                      selection: TextSelection.collapsed(offset: e.length),
                    ),
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}
