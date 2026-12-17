import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_csv.dart';
import 'package:money_manager/core/utils/csv_safe.dart';
import 'package:money_manager/core/utils/pdf_report_helper.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

/// Day 4 (#38 #39 #76 #109 #110, NEW-004). Disposable INR data; every expected
/// figure below was added up by hand in paise, independently of the app code.
///
/// Opening: bank 50,000.00, card -3,000.25, cash 2,000.50 (together 49,000.25).
/// Closing: bank 75,548.45, card -3,999.95, cash 2,240.73 (together 73,789.23).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Database db;
  late TransactionDao dao;
  late int bank, card, cash, food, other;
  const hostileTitle = '=HYPERLINK("http://example.invalid","open")';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<int> account(String name, String type, int openingMinor) => db.insert('account', {
        'name': name, 'type': type,
        'balance': openingMinor / 100, 'balance_minor': openingMinor,
        'initial_balance': openingMinor / 100, 'initial_balance_minor': openingMinor,
        'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
      });

  Future<int> category(String name) async =>
      (await db.query('category', where: 'name = ?', whereArgs: [name])).first['id'] as int;

  Transaction entry(String title, double amount, String type, DateTime date,
          {int? from, int? to, int? cat, bool private = false}) =>
      Transaction(
        accountId: from ?? bank, categoryId: cat ?? food, title: title, amount: amount,
        type: type, date: date, transferToAccountId: to, recurrence: 'none',
        isPrivate: private, createdAt: DateTime(2026, 12, 17),
      );

  Future<void> seed() async {
    final paymentCategory = await category('Credit Card Payment');
    await dao.insertTransaction(entry('Salary', 30000, 'income', DateTime(2026, 10, 5)));
    await dao.insertTransaction(entry('Groceries', 1250.75, 'expense', DateTime(2026, 11, 10)));
    await dao.insertTransaction(
      entry('Weekly shop', 900.10, 'expense', DateTime(2026, 11, 12)),
      splits: [
        {'categoryId': food, 'amount': 500.05},
        {'categoryId': other, 'amount': 400.05},
      ],
    );
    await dao.insertTransaction(entry('Phone', 3000.10, 'expense', DateTime(2026, 11, 15), from: card, cat: other));
    await dao.insertTransaction(
        entry('Card bill', 2000.40, 'expense', DateTime(2026, 11, 20), to: card, cat: paymentCategory));
    await dao.insertTransaction(entry('To cash', 300.30, 'transfer', DateTime(2026, 12, 2), to: cash));
    await dao.insertTransaction(
        entry(hostileTitle, 60.07, 'expense', DateTime(2026, 12, 5), from: cash, private: true));
  }

  Future<Map<String, int>> balances() async => {
        for (final row in await db.query('account'))
          row['name'] as String: row['balance_minor'] as int
      };
  const closing = {'UAT_Bank': 7554845, 'UAT_Card': -399995, 'UAT_Cash': 224073};

  int paise(Object? text) => (double.parse(text.toString()) * 100).round();

  /// Reads the written file the way a spreadsheet would, with nothing from the writer.
  ({int opening, int closing, int changes, List<List<dynamic>> rows}) read(String csv) {
    final rows = const CsvToListConverter(shouldParseNumbers: false).convert(csv);
    final head = rows.indexWhere((r) => r.isNotEmpty && r.first == 'Date');
    final data = rows.sublist(head + 1);
    final column = rows[head].indexOf('Balance change');
    return (
      opening: paise(rows[2][1]),
      closing: paise(rows[3][1]),
      changes: data.fold(0, (sum, r) => sum + paise(r[column])),
      rows: data,
    );
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('day4_exchange_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    db = await AppDatabase.instance.database;
    await db.delete('transaction_log');
    await db.delete('account');
    dao = TransactionDao();
    bank = await account('UAT_Bank', 'Bank', 5000000);
    card = await account('UAT_Card', 'Credit Card', -300025);
    cash = await account('UAT_Cash', 'Cash', 200050);
    food = await category('Food');
    other = await category('Other');
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  group('#38 exported balances', () {
    Future<void> check(int opening, int close, int count,
        {int? id, DateTime? from, DateTime? to}) async {
      final file = read(await LedgerCsv.build(db, accountId: id, from: from, to: to));
      expect(file.opening, opening);
      expect(file.closing, close);
      expect(file.opening + file.changes, file.closing, reason: 'the file must add up by itself');
      expect(file.rows, hasLength(count));
    }

    test('all accounts, all time: opening is the sum of the opening balances', () async {
      await seed();
      expect(await balances(), closing);
      await check(4900025, 7378923, 7);
    });

    test('all accounts, November: card payment nets to zero', () async {
      await seed();
      await check(7900025, 7384930, 4, from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 30));
    });

    test('card only: the payment into the card is listed', () async {
      await seed();
      await check(-300025, -399995, 2, id: card);
    });

    test('bank only, November', () async {
      await seed();
      await check(8000000, 7584875, 3, id: bank, from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 30));
    });

    test('cash only: an incoming transfer counts as money in', () async {
      await seed();
      await check(200050, 224073, 2, id: cash);
    });

    test('split parts are not rows of the file (NEW-004)', () async {
      await seed();
      expect(await LedgerCsv.build(db), isNot(contains('(Split)')));
    });

    test('exporting leaves every account and transaction row as it was', () async {
      await seed();
      final accounts = await db.query('account', orderBy: 'id');
      final ledger = await db.query('transaction_log', orderBy: 'id');
      await LedgerCsv.build(db);
      await BackupService.instance.exportDataToCsv();
      await BackupService.instance.exportDataToJson();
      expect(await db.query('account', orderBy: 'id'), accounts);
      expect(await db.query('transaction_log', orderBy: 'id'), ledger);
    });
  });

  group('#39 importing the exported file', () {
    test('brings back every transaction, to the paise, into accounts with the same opening balances', () async {
      await seed();
      final csv = await LedgerCsv.build(db);
      await db.delete('transaction_log');
      await AppDatabase.instance.recalculateAllBalances(db);

      final result = await LedgerCsv.import(db, csv, dao);
      expect(result.skipped, isEmpty);
      expect(result.imported, 7);
      expect(await balances(), closing);
      final private = (await db.query('transaction_log', where: 'title = ?', whereArgs: [hostileTitle])).single;
      expect(private['is_private'], 1);
    });

    test('a second import adds nothing and lists each row as already present', () async {
      await seed();
      final result = await LedgerCsv.import(db, await LedgerCsv.build(db), dao);
      expect(result.imported, 0);
      expect(result.skipped, hasLength(7));
      expect(result.skipped, everyElement(contains('already in the ledger')));
      expect(await balances(), closing);
    });

    test('two identical purchases on one day are two transactions', () async {
      await dao.insertTransaction(entry('Coffee', 120.50, 'expense', DateTime(2026, 12, 1)));
      await dao.insertTransaction(entry('Coffee', 120.50, 'expense', DateTime(2026, 12, 1)));
      final csv = await LedgerCsv.build(db);
      await db.delete('transaction_log');
      expect((await LedgerCsv.import(db, csv, dao)).imported, 2);
    });

    test('a file from the older export is read, and what cannot be read is listed by row', () async {
      final csv = const ListToCsvConverter().convert([
        ['Date', 'Title', 'Amount', 'Type', 'Category', 'Account', 'Note', 'Recurrence', 'Recurrence End Date', 'Is Private'],
        ['2026-11-10', 'Groceries', -1250.75, 'expense', 'Food', 'UAT_Bank', '', 'none', '', 'no'],
        ['2026-12-02', 'To cash', -300.30, 'transfer', 'Other', 'UAT_Bank ➔ UAT_Cash', '', 'none', '', 'no'],
        ['2026-11-20', 'Card bill', -2000.40, 'expense', 'Credit Card Payment', 'UAT_Bank', '', 'none', '', 'no'],
        ['someday', 'Lost', -10, 'expense', 'Food', 'UAT_Bank', '', 'none', '', 'no'],
        ['2026-11-12', 'Weekly shop (Split)', -500.05, 'expense', 'Food', 'UAT_Bank', 'Split from "Weekly shop".', 'none', '', 'no'],
        ['2026-11-13', 'Nothing', 0, 'expense', 'Food', 'UAT_Bank', '', 'none', '', 'no'],
      ]);
      final result = await LedgerCsv.import(db, csv, dao);
      expect(result.imported, 2);
      expect(result.skipped, [
        'Row 4: "Card bill" is a card payment and the file does not name the card.',
        'Row 5: "Lost" has an unreadable date.',
        'Row 6: "Weekly shop (Split)" is a part of a split; its full amount is on the main row.',
        'Row 7: "Nothing" has no valid amount.',
      ]);
      expect(await balances(), {
        'UAT_Bank': 5000000 - 125075 - 30030,
        'UAT_Card': -300025,
        'UAT_Cash': 200050 + 30030,
      });
      final dates = [for (final r in await db.query('transaction_log')) r['date'].toString().substring(0, 10)];
      expect(dates, unorderedEquals(['2026-11-10', '2026-12-02']));
    });

    test('a note cannot point an imported row at an account id of this device', () async {
      final csv = const ListToCsvConverter().convert([
        LedgerCsv.header,
        ['2026-11-20', 'Odd', -5, 'expense', 'Food', 'UAT_Bank', 'Credit Card payment to account ID: $card', 'none', '', 'no', '', 'yes', -5],
      ]);
      final result = await LedgerCsv.import(db, csv, dao);
      expect(result.imported, 0);
      expect(result.skipped.single, contains('does not name'));
    });
  });

  test('#76 an account created by the import is not shared with a partner', () async {
    final csv = const ListToCsvConverter().convert([
      LedgerCsv.header,
      ['2026-11-10', 'Gift', 500, 'income', 'Other', 'UAT_New', '', 'none', '', 'no', '', 'yes', 500],
    ]);
    expect((await LedgerCsv.import(db, csv, dao)).imported, 1);
    final created = (await db.query('account', where: 'name = ?', whereArgs: ['UAT_New'])).single;
    expect(created['is_shared'], 0);
  });

  group('#110 spreadsheet formulas', () {
    test('escaping is reversible for any text and leaves numbers alone', () {
      for (final text in [
        '=1+1', '+91 rent', '-gift', '@home', '\tindent', "'=kept", "''-twice", "'quoted'", 'plain', '', "O'Brien",
      ]) {
        expect(csvUntext(csvText(text)), text, reason: text);
      }
      expect(csvText('=1+1'), "'=1+1");
      expect(csvText('-500.00'), '-500.00');
      expect(csvText('plain'), 'plain');
    });

    test('the ledger CSV writes the title as text', () async {
      await seed();
      final titles = read(await LedgerCsv.build(db)).rows.map((r) => r[1]);
      expect(titles, contains("'$hostileTitle"));
      expect(titles, isNot(contains(hostileTitle)));
    });

    test('the Settings CSV backup writes text and restores the original title', () async {
      await seed();
      final csv = await BackupService.instance.exportDataToCsv();
      final rows = const CsvToListConverter(shouldParseNumbers: false).convert(csv);
      expect(rows.map((r) => r[1]), contains("'$hostileTitle"));
      await BackupService.instance.importDataFromCsv(csv);
      expect(await db.query('transaction_log', where: 'title = ?', whereArgs: [hostileTitle]), hasLength(1));
      expect(await balances(), closing);
    });

    test('the budget CSV writes category and group names as text', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        (_) async => 'ok',
      );
      await PdfReportHelper.generateAndShareBudgetCsv(
        budgets: [const Budget(categoryId: 7, month: '2026-12', limitAmount: 1000, groupName: '@group')],
        spendings: {7: 1500},
        categories: const [Category(id: 7, name: '=cmd', icon: '', color: '', isDefault: false)],
        monthStr: '2026-12',
        currency: 'INR',
      );
      final csv = await File('${dir.path}/budget_report_2026-12.csv').readAsString();
      final row = const CsvToListConverter(shouldParseNumbers: false).convert(csv)[1];
      expect(row.take(5), ["'=cmd", "'@group", '1000.00', '1500.00', '-500.00']);
    });
  });

  group('#109 JSON restore', () {
    test('a round trip reproduces every balance to the paise', () async {
      await seed();
      final json = await BackupService.instance.exportDataToJson();
      await db.delete('transaction_log');
      await BackupService.instance.importDataFromJson(json);
      expect(await balances(), closing);
    });

    test('column names this database does not have are left out', () async {
      await seed();
      final data = jsonDecode(await BackupService.instance.exportDataToJson()) as Map<String, dynamic>;
      for (final row in data['account'] as List) {
        (row as Map<String, dynamic>)['name) SELECT 1 --'] = 'x';
        row['from_a_newer_app'] = 1;
      }
      await BackupService.instance.importDataFromJson(jsonEncode(data));
      expect(await balances(), closing);
    });

    test('a table with no recognised columns is refused and nothing changes', () async {
      await seed();
      final ledger = await db.query('transaction_log', orderBy: 'id');
      final data = jsonDecode(await BackupService.instance.exportDataToJson()) as Map<String, dynamic>;
      data['transaction_log'] = [
        {'nothing_known': 1}
      ];
      await expectLater(
        BackupService.instance.importDataFromJson(jsonEncode(data)),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('not compatible'))),
      );
      expect(await db.query('transaction_log', orderBy: 'id'), ledger);
      expect(await balances(), closing);
    });
  });
}
