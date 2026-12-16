import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/database/category_rules.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// #24: the v22 upgrade, on a disposable INR ledger. Titles and notes are the
/// literal formats written by the first imported build (commit 83d3df3).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late int bank, card, cardCategory;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('refile_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<int> add(Database db, String title, String? note,
          {String type = 'expense', int? category, int? to, int? parent, int? subcategory}) =>
      db.insert('transaction_log', {
        'account_id': bank, 'category_id': category ?? cardCategory, 'title': title,
        'amount': 1234.56, 'amount_minor': 123456, 'type': type, 'date': '2026-05-01',
        'note': note, 'transfer_to_account_id': to, 'parent_id': parent,
        'subcategory_id': subcategory, 'created_at': '2026-05-01',
      });

  Future<int> account(Database db, String name, String type, int minor) => db.insert('account', {
        'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
        'icon': 'x', 'color': '000000', 'created_at': '2026-01-01',
      });

  Future<Map<int, Map<String, Object?>>> ledger(Database db) async => {
        for (final row in await db.query('transaction_log'))
          row['id'] as int: Map.of(row)..remove('category_id'),
      };
  Future<Map<int, int>> categories(Database db) async => {
        for (final row in await db.query('transaction_log'))
          row['id'] as int: row['category_id'] as int,
      };
  Future<List<Map<String, Object?>>> balances(Database db) =>
      db.query('account', columns: ['id', 'balance', 'balance_minor'], orderBy: 'id');

  for (final from in [15, 21]) {
    test('upgrading from v$from moves only confident matches to Other', () async {
      var db = await AppDatabase.instance.database;
      bank = await account(db, 'UAT_Bank', 'Bank', 5000000);
      card = await account(db, 'UAT_Card', 'Credit Card', -600000);
      cardCategory = (await db.query('category',
              where: 'name = ?', whereArgs: ['Credit Card Payment']))
          .single['id'] as int;
      final other =
          (await db.query('category', where: 'name = ?', whereArgs: ['Other'])).single['id'] as int;
      final food = (await db.insert('category',
          {'name': 'UAT_Food', 'icon': 'x', 'color': '000000', 'type': 'expense'}));

      const contribution = 'Contribution to savings goal "Goa trip".';
      const payment = 'Payment towards debt/loan "Car loan".';
      final move = [
        await add(db, 'Savings: Goa trip', contribution),
        await add(db, 'Withdrawal: Goa trip', 'Withdrawal from savings goal "Goa trip".',
            type: 'income'),
        await add(db, 'Debt Payment: Car loan', payment),
        await add(db, 'Savings: Dad\'s "bike"', 'Contribution to savings goal "Dad\'s "bike"".'),
      ];
      await add(db, 'Card bill', null, to: card);
      await add(db, 'Card bill', 'Credit Card payment to account ID: $card');
      await add(db, 'Debt Payment: Car loan', payment, to: card);
      await add(db, 'Typed by hand', null);
      await add(db, 'Savings: Goa trip', '$contribution Paid in cash.');
      await add(db, 'Savings: Goa trip', 'contribution to savings goal "Goa trip".');
      await add(db, 'My trip money', contribution);
      await add(db, 'Debt Payment: Home loan', payment);
      await add(db, 'Withdrawal: Goa trip', 'Withdrawal from savings goal "Goa trip".');
      await add(db, 'Savings: Goa trip', contribution, subcategory: food);
      final split = await add(db, 'Savings: Goa trip', contribution);
      await add(db, 'Savings: Goa trip', contribution, parent: split);
      await add(db, 'Debt Payment: Car loan', payment, category: food);

      final rowsBefore = await ledger(db);
      final categoriesBefore = await categories(db);
      final balancesBefore = await balances(db);

      // An older install: not yet at v22, and the card category not yet protected.
      if (from == 15) {
        await db.update('category', {'is_system': 0}, where: 'id = ?', whereArgs: [cardCategory]);
      }
      await db.setVersion(from);
      await AppDatabase.instance.close();
      db = await AppDatabase.instance.database;
      expect(await db.getVersion(), AppDatabase.schemaVersion);

      expect(await categories(db), {
        for (final e in categoriesBefore.entries) e.key: move.contains(e.key) ? other : e.value,
      });
      expect(await ledger(db), rowsBefore, reason: 'only category_id may change');
      expect(await balances(db), balancesBefore);

      final after = await categories(db);
      expect(await CategoryRules.refileGoalAndDebtEntries(db), 0);
      expect(await categories(db), after);

      await db.setVersion(21);
      await AppDatabase.instance.close();
      db = await AppDatabase.instance.database;
      expect(await categories(db), after, reason: 'running the whole upgrade again');
      expect(await balances(db), balancesBefore);
    });
  }

  final unavailable = <String, Map<String, Object?>>{
    'archived': {'is_archived': 1},
    'renamed': {'name': 'Miscellaneous'},
    'expense-only': {'type': 'expense'},
  };
  for (final entry in unavailable.entries) {
    test('rows stay unchanged when Other is ${entry.key}', () async {
      var db = await AppDatabase.instance.database;
      bank = await account(db, 'UAT_Bank', 'Bank', 5000000);
      cardCategory =
          (await db.query('category', where: 'name = ?', whereArgs: ['Credit Card Payment']))
              .single['id'] as int;
      final other =
          (await db.query('category', where: 'name = ?', whereArgs: ['Other'])).single['id'] as int;
      final contribution =
          await add(db, 'Savings: Goa trip', 'Contribution to savings goal "Goa trip".');
      final payment = await add(db, 'Debt Payment: Car loan', 'Payment towards debt/loan "Car loan".');
      final withdrawal = await add(
          db, 'Withdrawal: Goa trip', 'Withdrawal from savings goal "Goa trip".',
          type: 'income');
      await db.update('category', entry.value, where: 'id = ?', whereArgs: [other]);
      final rowsBefore = await ledger(db);
      final balancesBefore = await balances(db);

      await db.setVersion(21);
      await AppDatabase.instance.close();
      db = await AppDatabase.instance.database;
      expect(await db.getVersion(), AppDatabase.schemaVersion);

      // An expense-only Other still takes the two expenses, but not the withdrawal.
      final expenseTarget = entry.key == 'expense-only' ? other : cardCategory;
      expect(await categories(db),
          {contribution: expenseTarget, payment: expenseTarget, withdrawal: cardCategory});
      expect(await ledger(db), rowsBefore);
      expect(await balances(db), balancesBefore);
      expect(await CategoryRules.refileGoalAndDebtEntries(db), 0);
    });
  }

  group('#66 debt account link', () {
    test('the v23 upgrade leaves existing debts unlinked and balances unchanged', () async {
      var db = await AppDatabase.instance.database;
      await account(db, 'UAT_Card', 'Credit Card', -600000);
      await db.execute('DROP TABLE debt_loan');
      await db.execute('''CREATE TABLE debt_loan (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, type TEXT NOT NULL,
        balance REAL NOT NULL, balance_minor INTEGER NOT NULL DEFAULT 0,
        original_amount REAL NOT NULL, original_amount_minor INTEGER NOT NULL DEFAULT 0,
        interest_rate REAL NOT NULL, monthly_payment REAL NOT NULL,
        monthly_payment_minor INTEGER NOT NULL DEFAULT 0, start_date TEXT NOT NULL,
        created_at TEXT NOT NULL)''');
      final row = {
        'id': 1, 'name': 'UAT_Card', 'type': 'credit_card', 'balance': 6000.0,
        'balance_minor': 600000, 'original_amount': 6000.0, 'original_amount_minor': 600000,
        'interest_rate': 36.0, 'monthly_payment': 500.0, 'monthly_payment_minor': 50000,
        'start_date': '2026-01-01', 'created_at': '2026-01-01',
      };
      await db.insert('debt_loan', row);
      final balancesBefore = await balances(db);

      await db.setVersion(22);
      await AppDatabase.instance.close();
      db = await AppDatabase.instance.database;

      expect(await db.query('debt_loan'), [{...row, 'linked_account_id': null}]);
      expect(await balances(db), balancesBefore);
    });

    test('a JSON backup keeps the link, outside the rows older builds read', () async {
      final db = await AppDatabase.instance.database;
      final linked = await account(db, 'UAT_Card', 'Credit Card', -600000);
      for (final link in [linked, null]) {
        await db.insert('debt_loan', {
          'name': 'UAT_Debt', 'type': 'credit_card', 'balance': 6000.0, 'balance_minor': 600000,
          'original_amount': 6000.0, 'interest_rate': 36.0, 'monthly_payment': 500.0,
          'start_date': '2026-01-01', 'created_at': '2026-01-01', 'linked_account_id': link,
        });
      }
      Future<List<Object?>> links() async => [
            for (final r in await db.query('debt_loan', orderBy: 'id')) r['linked_account_id'],
          ];

      final json = await BackupService.instance.exportDataToJson();
      final data = jsonDecode(json) as Map<String, dynamic>;
      expect((data['debt_loan'] as List).any((r) => (r as Map).containsKey('linked_account_id')),
          isFalse);
      expect(data['debt_account_links'], hasLength(1));

      await db.update('debt_loan', {'linked_account_id': null});
      await BackupService.instance.importDataFromJson(json);
      expect(await links(), [linked, null]);

      // A backup from an older build has no links.
      data.remove('debt_account_links');
      await BackupService.instance.importDataFromJson(jsonEncode(data));
      expect(await links(), [null, null]);

      // Accounts replaced without their debts: ids may now mean other accounts.
      await BackupService.instance.importDataFromJson(json);
      data.remove('debt_loan');
      await BackupService.instance.importDataFromJson(jsonEncode(data));
      expect(await links(), [null, null]);
    });
  });
}
