import 'package:csv/csv.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;

import '../../models/transaction.dart';
import '../database/category_rules.dart';
import '../database/daos/transaction_dao.dart';
import '../utils/csv_safe.dart';
import 'ledger_rules.dart';

/// The transactions-page CSV: writing it (#38) and reading it back (#39).
class LedgerCsv {
  LedgerCsv._();

  static const header = [
    'Date', 'Title', 'Amount', 'Type', 'Category', 'Account', 'Note',
    'Recurrence', 'Recurrence End Date', 'Is Private',
    'Destination Account', 'Deduct from Budget', 'Balance change',
  ];
  static const _arrow = ' ➔ ';

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  static String money(int minor) {
    final digits = minor.abs().toString().padLeft(3, '0');
    final split = digits.length - 2;
    return '${minor < 0 ? '-' : ''}${digits.substring(0, split)}.${digits.substring(split)}';
  }

  /// Opening balance plus the Balance change column equals the closing balance,
  /// for one account, for the [accountIds] together, or (with neither) for all
  /// accounts together.
  static Future<String> build(
    DatabaseExecutor db, {
    int? accountId,
    Set<int>? accountIds,
    DateTime? from,
    DateTime? to,
    String? rangeLabel,
  }) async {
    final accounts = await db.query('account');
    final names = {for (final a in accounts) a['id'] as int: a['name'] as String};
    final categories = {
      for (final c in await db.query('category')) c['id'] as int: c['name'] as String
    };
    final chosen = accountIds != null && accountIds.isNotEmpty
        ? accountIds
        : (accountId == null ? null : {accountId});
    bool inScope(int? id) =>
        id != null && (chosen == null ? names.containsKey(id) : chosen.contains(id));

    var stored = 0;
    for (final a in accounts) {
      if (!inScope(a['id'] as int)) continue;
      stored += (a['balance_minor'] as int?) ?? ((a['balance'] as num).toDouble() * 100).round();
    }

    // Split parts move no money; their parent carries the amount.
    final rows = [
      for (final map in await db.query('transaction_log',
          where: 'parent_id IS NULL', orderBy: 'date DESC, id DESC'))
        Transaction.fromMap(map)
    ];

    final start = from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day, 23, 59, 59, 999);
    var after = 0;
    var during = 0;
    final lines = <List<dynamic>>[];
    for (final tx in rows) {
      final destination = LedgerRules.destinationOf(tx.type, tx.transferToAccountId, tx.note);
      final out = inScope(tx.accountId);
      final into = inScope(destination);
      if (!out && !into) continue;
      final amount = tx.amountMinorUnits;
      var change = 0;
      if (out) change += tx.type == 'income' ? amount : -amount;
      if (into) change += amount;

      if (end != null && tx.date.isAfter(end)) {
        after += change;
        continue;
      }
      if (start != null && tx.date.isBefore(start)) continue;
      during += change;

      final incoming = chosen != null && !out && into;
      final source = names[tx.accountId] ?? 'Account';
      final target = destination == null ? null : names[destination];
      lines.add([
        _day(tx.date),
        csvText(tx.title),
        money(tx.type == 'income' || incoming ? amount : -amount),
        tx.type,
        csvText(categories[tx.categoryId] ?? 'Other'),
        csvText(tx.type == 'transfer' && target != null ? '$source$_arrow$target' : source),
        csvText(tx.note ?? ''),
        tx.recurrence,
        tx.recurrenceEndDate == null ? '' : _day(tx.recurrenceEndDate!),
        tx.isPrivate ? 'yes' : 'no',
        csvText(target ?? ''),
        tx.isBudgetIncluded ? 'yes' : 'no',
        money(change),
      ]);
    }

    final closing = stored - after;
    return const ListToCsvConverter().convert([
      ['Report:', 'Transactions Export'],
      ['Date Range:', rangeLabel ?? 'All-Time'],
      ['Opening Balance:', money(closing - during)],
      ['Closing Balance:', money(closing)],
      [],
      header,
      ...lines,
    ]);
  }

  /// Adds the rows of an exported file to the ledger in one database
  /// transaction. Every row that is not added is returned with its file row
  /// number and the reason.
  static Future<LedgerCsvImport> import(Database db, String csv, TransactionDao dao) async {
    final rows = const CsvToListConverter(shouldParseNumbers: false)
        .convert(csv.replaceAll('\r\n', '\n'), eol: '\n');
    String cell(List<dynamic> row, int i) => i < row.length ? row[i].toString().trim() : '';
    final headerIndex = rows.indexWhere((row) =>
        row.length >= 6 &&
        cell(row, 0).toLowerCase() == 'date' &&
        cell(row, 1).toLowerCase() == 'title');
    if (headerIndex < 0) {
      throw const FormatException(
          'Could not locate the transaction header row (Date, Title, ...) in this CSV file.');
    }
    final hasDestinationColumn =
        cell(rows[headerIndex], 10).toLowerCase() == 'destination account';

    var imported = 0;
    final skipped = <String>[];
    await db.transaction((txn) async {
      final categoryIds = {
        for (final c in await txn.query('category'))
          (c['name'] as String).toLowerCase().trim(): c['id'] as int
      };
      final accountIds = {
        for (final a in await txn.query('account'))
          (a['name'] as String).toLowerCase().trim(): a['id'] as int
      };
      Future<int> account(String name, [String type = 'Bank']) async =>
          accountIds[name.toLowerCase()] ??= await txn.insert('account', {
            'name': name,
            'type': type,
            'balance': 0.0,
            'balance_minor': 0,
            'initial_balance': 0.0,
            'initial_balance_minor': 0,
            'icon': 'account_balance',
            'color': '1E88E5',
            'is_shared': 0,
            'created_at': DateTime.now().toIso8601String(),
          });
      String key(String date, String title, int minor, String type, int accountId, String note) =>
          [date, title.toLowerCase(), minor, type, accountId, note.toLowerCase()].join('\u0000');

      // Counted, not a set: two identical coffees on one day are two rows.
      final existing = <String, int>{};
      for (final row in await txn.query('transaction_log', where: 'parent_id IS NULL')) {
        final tx = Transaction.fromMap(row);
        final k = key(_day(tx.date), tx.title.trim(), tx.amountMinorUnits, tx.type,
            tx.accountId, tx.note?.trim() ?? '');
        existing[k] = (existing[k] ?? 0) + 1;
      }

      for (var i = headerIndex + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.every((c) => c.toString().trim().isEmpty)) continue;
        void skip(String reason) => skipped.add('Row ${i + 1}: $reason');
        if (row.length < 6) {
          skip('incomplete row.');
          continue;
        }
        String text(int column) => csvUntext(cell(row, column)).trim();
        final dateText = cell(row, 0);
        final title = text(1);
        final type = cell(row, 3).toLowerCase();
        final note = text(6);
        final signed = double.tryParse(cell(row, 2));
        final minor = signed == null || !signed.isFinite ? 0 : (signed.abs() * 100).round();

        if (title.isEmpty) {
          skip('no title.');
          continue;
        }
        if (minor == 0) {
          skip('"$title" has no valid amount.');
          continue;
        }
        if (!const {'income', 'expense', 'transfer'}.contains(type)) {
          skip('"$title" has an unknown type.');
          continue;
        }
        final date = DateTime.tryParse(dateText);
        if (date == null ||
            (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateText) && _day(date) != dateText)) {
          skip('"$title" has an unreadable date.');
          continue;
        }
        if (!hasDestinationColumn && title.endsWith(' (Split)') && note.startsWith('Split from ')) {
          skip('"$title" is a part of a split; its full amount is on the main row.');
          continue;
        }

        var sourceName = text(5);
        var targetName = hasDestinationColumn ? text(10) : '';
        if (type == 'transfer') {
          final at = sourceName.indexOf(_arrow);
          if (at >= 0) {
            if (targetName.isEmpty) targetName = sourceName.substring(at + _arrow.length).trim();
            sourceName = sourceName.substring(0, at).trim();
          }
          if (targetName.isEmpty || targetName.toLowerCase() == sourceName.toLowerCase()) {
            skip('"$title" is a transfer without a destination account.');
            continue;
          }
        }
        if (sourceName.isEmpty) {
          skip('"$title" has no account.');
          continue;
        }
        final categoryName = text(4);
        if (type == 'expense' &&
            targetName.isEmpty &&
            categoryName.toLowerCase() == CategoryRules.cardPaymentName.toLowerCase()) {
          skip('"$title" is a card payment and the file does not name the card.');
          continue;
        }

        final accountId = await account(sourceName);
        final destinationId = targetName.isEmpty ? null : await account(targetName, type == 'expense' ? 'Credit Card' : 'Bank');
        // A note from another database can name an account id that means something else here.
        if (destinationId == null && LedgerRules.destinationOf(type, null, note) != null) {
          skip('"$title" refers to a destination account the file does not name.');
          continue;
        }
        final k = key(_day(date), title, minor, type, accountId, note);
        if ((existing[k] ?? 0) > 0) {
          existing[k] = existing[k]! - 1;
          skip('"$title" is already in the ledger.');
          continue;
        }

        final recurrence = cell(row, 7).toLowerCase();
        final categoryId = categoryIds[categoryName.toLowerCase()] ??
            await CategoryRules.existingOrUncategorized(
                txn, categoryIds['other'] ?? 0, type);
        try {
          await dao.insertInTransaction(txn, Transaction(
            accountId: accountId,
            categoryId: categoryId,
            title: title,
            amount: minor / 100,
            type: type,
            date: date,
            note: note.isEmpty ? null : note,
            recurrence: recurrence.isEmpty ? 'none' : recurrence,
            recurrenceEndDate: DateTime.tryParse(cell(row, 8)),
            isPrivate: const {'yes', 'true', '1'}.contains(cell(row, 9).toLowerCase()),
            transferToAccountId: destinationId,
            isBudgetIncluded: !hasDestinationColumn || cell(row, 11).toLowerCase() != 'no',
            createdAt: DateTime.now(),
          ));
          imported++;
        } on StateError catch (error) {
          skip('"$title": ${error.message}');
        }
      }
    });
    return LedgerCsvImport(imported, skipped);
  }
}

class LedgerCsvImport {
  const LedgerCsvImport(this.imported, this.skipped);
  final int imported;
  final List<String> skipped;
}
