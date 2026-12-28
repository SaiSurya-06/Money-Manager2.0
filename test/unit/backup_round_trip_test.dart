import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/database/category_rules.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/daos/user_profile_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

/// Audit v2 No. 4, 5, 17, 24, 25, 87, 90, 116: SQLite, JSON and CSV round trips through the
/// real BackupService entry points, on an empty and on a populated ledger. Disposable INR
/// data; the figures are added up by hand in paise.
///
/// Opening: bank 50,000.00, card -3,000.25, cash 2,000.50.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Database db;
  late TransactionDao dao;
  late int bank, card, cash, food, other;
  const verifier = 'verifier-not-a-real-hash-123';
  const cardConfiguration = '{"enabled":true,"outstanding":100001,"billed":50000,'
      '"due":"2026-12-05","rules":[["2026-11-30",15,5]]}';
  const header = 'Date,Title,Amount,Type,Category,Account,Note,Recurrence,'
      'Recurrence End Date,Is Private,Destination Account,Deduct from Budget';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> live() => AppDatabase.instance.database;

  Future<int> account(String name, String type, int openingMinor, {String? config, int? limit}) =>
      db.insert('account', {
        'name': name, 'type': type,
        'balance': openingMinor / 100, 'balance_minor': openingMinor,
        'initial_balance': openingMinor / 100, 'initial_balance_minor': openingMinor,
        'limit_amount': limit == null ? null : limit / 100, 'limit_amount_minor': limit,
        'billing_configuration': config,
        'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
      });

  Future<int> category(String name) async =>
      (await db.query('category', where: 'name = ?', whereArgs: [name])).first['id'] as int;

  Transaction entry(String title, double amount, String type, DateTime date,
          {int? from, int? to, int? cat, String? note, String recurrence = 'none'}) =>
      Transaction(
        accountId: from ?? bank, categoryId: cat ?? food, title: title, amount: amount,
        type: type, date: date, transferToAccountId: to, recurrence: recurrence, note: note,
        isPrivate: false, createdAt: DateTime(2026, 12, 17),
      );

  Future<void> seed() async {
    final payment = await category('Credit Card Payment');
    await dao.insertTransaction(
        entry('Salary', 30000, 'income', DateTime(2026, 10, 5), cat: await category('Salary')));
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
        entry('Card bill', 2000.40, 'expense', DateTime(2026, 11, 20), to: card, cat: payment));
    await dao.insertTransaction(entry('To cash', 300.30, 'transfer', DateTime(2026, 12, 2), to: cash));
  }

  Future<void> addProfileAndContactDetails() async {
    final id = await UserProfileDao().insertProfile(
      UserProfile(
        name: 'UAT', preferredCurrency: 'INR', pinHash: verifier,
        biometricEnabled: false, themePreference: 'dark',
        reminderEnabled: false, reminderTime: '20:00',
      ),
      saveCredentials: (_) async {},
    );
    await db.insert('diagnostic_profile', {
      'user_profile_id': id, 'created_at': '2026-12-01', 'updated_at': '2026-12-01',
      'profile_json': jsonEncode({
        'getHelp': {
          'name': 'Asha Verma', 'email': 'asha@example.invalid', 'phone': '9999900000',
          'preferredContactMethod': 'email', 'message': 'please call after six',
        },
        'you': {'age': 34},
      }),
    });
  }

  /// Every stored column that identifies money, ids included.
  Future<List<Object?>> everything() async {
    final d = await live();
    return [
      for (final r in await d.query('account', orderBy: 'id'))
        [r['id'], r['name'], r['type'], r['initial_balance_minor'], r['balance_minor'],
          r['limit_amount_minor'], r['billing_configuration'], r['is_archived']],
      for (final r in await d.query('transaction_log', orderBy: 'id'))
        [r['id'], r['account_id'], r['category_id'], r['title'], r['amount_minor'], r['type'],
          r['date'], r['note'], r['recurrence'], r['recurrence_end_date'], r['is_private'],
          r['parent_id'], r['transfer_to_account_id'], r['is_budget_included'],
          r['recurrence_template_id'], r['recurrence_scheduled_date'], r['recurrence_resume_after']],
    ];
  }

  /// What a CSV file can carry: top-level rows by name, not by id.
  Future<List<Object?>> csvView() async {
    final d = await live();
    return [
      for (final r in await d.rawQuery('''
        SELECT t.title, t.amount_minor, t.type, t.date, a.name AS account, x.name AS destination,
               c.name AS category, t.recurrence, t.is_private, t.is_budget_included
        FROM transaction_log t JOIN account a ON a.id = t.account_id
        LEFT JOIN account x ON x.id = t.transfer_to_account_id
        JOIN category c ON c.id = t.category_id
        WHERE t.parent_id IS NULL ORDER BY t.date, t.title'''))
        r.values.toList(),
    ];
  }

  Future<Map<String, int>> balances() async => {
        for (final row in await (await live()).query('account'))
          row['name'] as String: row['balance_minor'] as int
      };
  const closing = {'UAT_Bank': 7554845, 'UAT_Card': -399995, 'UAT_Cash': 230080};

  Future<void> wipeLedger({bool accounts = true}) async {
    final d = await live();
    await d.delete('transaction_log');
    if (accounts) await d.delete('account');
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup_round_trip_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    db = await AppDatabase.instance.database;
    await db.delete('transaction_log');
    await db.delete('account');
    dao = TransactionDao();
    food = await category('Food');
    other = await category('Other');
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<void> populate() async {
    bank = await account('UAT_Bank', 'Bank', 5000000);
    card = await account('UAT_Card', 'Credit Card', -300025, config: cardConfiguration, limit: 500000);
    cash = await account('UAT_Cash', 'Cash', 200050);
    await seed();
  }

  group('SQLite', () {
    test('a populated ledger comes back exactly, and the device keeps its own PIN (#17)', () async {
      await populate();
      await addProfileAndContactDetails();
      final before = await everything();
      expect(await balances(), closing);

      final file = File('${dir.path}/backup.db');
      await BackupService.instance.createSqliteSnapshot(file);
      final copy = await databaseFactory.openDatabase(file.path, options: OpenDatabaseOptions(readOnly: true));
      final copiedPins = (await copy.query('user_profile')).map((r) => r['pin_hash']);
      final copiedDetails = (await copy.query('diagnostic_profile')).single['profile_json'] as String;
      await copy.close();
      expect(copiedPins, ['']);
      expect(copiedDetails, isNot(contains('asha@example.invalid')));
      expect(copiedDetails, isNot(contains('9999900000')));
      expect((await db.query('user_profile')).single['pin_hash'], verifier, reason: 'the live ledger is untouched');

      await wipeLedger();
      final result = await BackupService.instance.restoreFromFile(file);
      expect(result.success, isTrue, reason: result.errorMessage);

      expect(await everything(), before);
      expect(await balances(), closing);
      expect((await (await live()).query('user_profile')).single['pin_hash'], verifier);
    });

    test('an empty ledger round trips', () async {
      final file = File('${dir.path}/empty.db');
      await BackupService.instance.createSqliteSnapshot(file);
      final result = await BackupService.instance.restoreFromFile(file);
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(await everything(), isEmpty);
    });

    test('the report list is rebuilt, not copied from the source device (#90)', () async {
      await populate();
      await db.insert('report_history', {
        'report_type': 'income_expense', 'reporting_month': '2026-11',
        'generated_at': '2026-12-01', 'file_path': '/data/user/0/other.device/reports/a.pdf',
        'file_size_bytes': 10, 'checksum': 'x', 'is_auto_generated': 1,
      });
      await db.insert('monthly_report_catalog', {
        'profile_id': 42, 'reporting_month': '2026-11', 'assets_json': '[]',
      });
      final file = File('${dir.path}/with_reports.db');
      await BackupService.instance.createSqliteSnapshot(file);

      final result = await BackupService.instance.restoreFromFile(file);

      expect(result.success, isTrue, reason: result.errorMessage);
      final restored = await live();
      expect(await restored.query('report_history'), isEmpty);
      expect(await restored.query('monthly_report_catalog'), isEmpty);
    });
  });

  group('JSON', () {
    test('a populated ledger comes back exactly, with no PIN verifier or contact details (#17, #116)', () async {
      await populate();
      await addProfileAndContactDetails();
      await db.insert('report_history', {
        'report_type': 'income_expense', 'reporting_month': '2026-11',
        'generated_at': '2026-12-01', 'file_path': '/this/device/a.pdf',
        'file_size_bytes': 10, 'checksum': 'x', 'is_auto_generated': 1,
      });
      final before = await everything();
      final json = await BackupService.instance.exportDataToJson();

      expect(json, isNot(contains(verifier)));
      expect(json, isNot(contains('pin_hash')));
      expect(json, isNot(contains('asha@example.invalid')));
      expect(json, isNot(contains('9999900000')));
      expect(json, isNot(contains('please call after six')));
      expect(jsonDecode(json), isNot(contains('report_history')), reason: 'file paths stay on their device');
      final kept = ((jsonDecode(json) as Map<String, dynamic>)['diagnostic_profile'] as List<dynamic>).single
          as Map<String, dynamic>;
      expect(kept['profile_json'], contains('"age":34'), reason: 'the answers stay, only contact details go');

      await wipeLedger();
      await BackupService.instance.importDataFromJson(json);

      expect(await everything(), before);
      expect(await balances(), closing);
      expect((await db.query('user_profile')).single['pin_hash'], verifier);
      expect(await db.query('report_history'), hasLength(1), reason: 'this device keeps its own reports');
    });

    test('an empty ledger round trips', () async {
      final json = await BackupService.instance.exportDataToJson();
      await BackupService.instance.importDataFromJson(json);
      expect(await everything(), isEmpty);
    });

    test('records the backup does not carry stay in place while it is imported (#87)', () async {
      await populate();
      final budget = await db.insert('budget', {
        'category_id': food, 'month': '2026-12', 'limit_amount': 5000.0,
        'limit_amount_minor': 500000, 'recurrence': 'monthly',
      });
      final template = await db.insert('transaction_template', {
        'title': 'Tea', 'amount': 20.0, 'amount_minor': 2000, 'type': 'expense',
        'category_id': food, 'account_id': bank,
      });
      final data = jsonDecode(await BackupService.instance.exportDataToJson()) as Map<String, dynamic>;
      data.remove('budget');
      data.remove('transaction_template');

      await BackupService.instance.importDataFromJson(jsonEncode(data));

      expect((await db.query('budget')).single['id'], budget);
      expect((await db.query('transaction_template')).single['id'], template);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      expect((await db.rawQuery('PRAGMA foreign_keys')).single.values.single, 1, reason: 'switched back on');
    });

    test('an older backup with two budgets for one month restores and keeps the first (#92)', () async {
      await populate();
      final first = {
        'category_id': food, 'month': '2026-12', 'limit_amount': 8000.0, 'limit_amount_minor': 800000,
        'recurrence': 'monthly',
      };
      final data = jsonDecode(await BackupService.instance.exportDataToJson()) as Map<String, dynamic>;
      data['budget'] = [
        {'id': 1, ...first},
        {'id': 2, ...first, 'limit_amount': 9500.0, 'limit_amount_minor': 950000},
      ];

      await BackupService.instance.importDataFromJson(jsonEncode(data));

      final budgets = await db.query('budget');
      expect(budgets, hasLength(1));
      expect(budgets.single['limit_amount_minor'], 800000);
    });

    test('a backup that would orphan records is refused and nothing changes (#87)', () async {
      await populate();
      await db.insert('budget', {
        'category_id': food, 'month': '2026-12', 'limit_amount': 5000.0,
        'limit_amount_minor': 500000, 'recurrence': 'monthly',
      });
      final before = await everything();
      final budgets = await db.query('budget');
      final categories = await db.query('category', orderBy: 'id');

      await expectLater(
        BackupService.instance.importDataFromJson(jsonEncode({'category': <Object>[]})),
        throwsA(isA<BackupRestoreException>()),
      );

      expect(await everything(), before);
      expect(await db.query('budget'), budgets);
      expect(await db.query('category', orderBy: 'id'), categories);
      expect((await db.rawQuery('PRAGMA foreign_keys')).single.values.single, 1);
    });
  });

  group('CSV', () {
    test('a populated ledger comes back with every figure, once', () async {
      await populate();
      final before = await csvView();
      final csv = await BackupService.instance.exportDataToCsv();

      await wipeLedger(accounts: false);
      await BackupService.instance.importDataFromCsv(csv);

      expect(await csvView(), before);
      expect(await balances(), closing);
      expect((await db.query('account', orderBy: 'id')).map((r) => r['type']), ['Bank', 'Credit Card', 'Cash']);
    });

    test('an empty ledger round trips', () async {
      final csv = await BackupService.instance.exportDataToCsv();
      await BackupService.instance.importDataFromCsv(csv);
      expect(await everything(), isEmpty);
    });

    test('accounts the device does not have are never invented, and the ledger is untouched (#5)', () async {
      await populate();
      final csv = await BackupService.instance.exportDataToCsv();
      await db.update('account', {'name': 'Renamed'}, where: 'id = ?', whereArgs: [cash]);
      final before = await everything();

      await expectLater(
        BackupService.instance.importDataFromCsv(csv),
        throwsA(isA<BackupRestoreException>().having(
            (e) => e.message, 'message', allOf(contains('UAT_Cash'), contains('SQLite or JSON')))),
      );

      expect(await everything(), before);
      expect(await db.query('account'), hasLength(3), reason: 'no Bank account was created');
    });

    test('a CSV restore from a new phone is refused with a pointer to a full backup (#5)', () async {
      await populate();
      final csv = await BackupService.instance.exportDataToCsv();
      final file = File('${dir.path}/ledger.csv')..writeAsStringSync(csv);
      await wipeLedger();

      final result = await BackupService.instance.restoreFromFile(file, format: 'csv');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('SQLite or JSON backup'));
      expect(result.errorMessage, isNot(contains('Exception')));
      expect(await db.query('account'), isEmpty, reason: 'nothing was created');
      expect(await db.query('transaction_log'), isEmpty);
    });

    test('recurring entries a rule already posted are not posted again (#4)', () async {
      await populate();
      await dao.insertTransaction(entry('Flat rent', 8000, 'expense', DateTime(2026, 9, 15),
          note: 'paid to landlord', recurrence: 'monthly'));
      final restoreDay = DateTime(2026, 12, 20);
      await dao.postDueRecurrences(restoreDay);
      final rows = (await db.query('transaction_log', where: 'parent_id IS NULL')).length;
      final balancesBefore = await balances();
      expect(rows, greaterThan(7), reason: 'the rule has posted occurrences');
      final csv = await BackupService.instance.exportDataToCsv();

      await wipeLedger(accounts: false);
      await BackupService.instance.importDataFromCsv(csv, today: restoreDay);

      expect(await dao.postDueRecurrences(restoreDay), isFalse, reason: 'nothing is due twice');
      expect((await db.query('transaction_log', where: 'parent_id IS NULL')).length, rows);
      expect(await balances(), balancesBefore);

      expect(await dao.postDueRecurrences(DateTime(2027, 1, 16)), isTrue, reason: 'the rule still runs');
      expect((await db.query('transaction_log', where: 'parent_id IS NULL')).length, rows + 1);
    });

    test('categories are found by name and type, and never fall into a protected one (#24)', () async {
      await populate();
      final expenseUncategorized = await CategoryRules.ensureUncategorized(db, 'expense');
      final incomeUncategorized = await CategoryRules.ensureUncategorized(db, 'income');
      const csv = '$header\r\n'
          '2026-12-01,Bonus,100,income,Uncategorized,UAT_Bank,,none,,no,,yes\r\n'
          '2026-12-01,Chai,10,expense,Uncategorized,UAT_Bank,,none,,no,,yes\r\n'
          '2026-12-02,Mystery,20,expense,No Such Category,UAT_Bank,,none,,no,,yes\r\n'
          '2026-12-03,Refund,30,income,Credit Card Payment,UAT_Bank,,none,,no,,yes';

      await BackupService.instance.importDataFromCsv(csv);

      Future<Map<String, Object?>> row(String title) async => (await db.rawQuery(
          'SELECT c.id, c.name, c.type FROM transaction_log t JOIN category c ON c.id = t.category_id '
          'WHERE t.title = ?', [title])).single;
      expect((await row('Bonus'))['id'], incomeUncategorized);
      expect((await row('Chai'))['id'], expenseUncategorized);
      expect((await row('Mystery'))['name'], 'Other');
      expect((await row('Refund'))['name'], 'Other');
      expect(
        await db.rawQuery("SELECT 1 FROM transaction_log t JOIN category c ON c.id = t.category_id "
            "WHERE c.name = 'Credit Card Payment'"),
        isEmpty,
      );
    });

    test('a card payment points at the named card, and wrong destinations are rejected (#25)', () async {
      await populate();
      const card = 'Credit Card Payment';
      await BackupService.instance.importDataFromCsv('$header\r\n'
          '2026-12-04,Card bill,500,expense,$card,UAT_Bank,,none,,no,UAT_Card,yes');
      final saved = (await db.query('transaction_log')).single;
      final cardId = (await db.query('account', where: "name = 'UAT_Card'")).single['id'];
      expect(saved['transfer_to_account_id'], cardId);
      expect((await balances())['UAT_Card'], -300025 + 50000);

      final before = await everything();
      for (final bad in [
        '2026-12-04,Bill,500,expense,Food,UAT_Bank,,none,,no,UAT_Cash,yes', // not a card
        '2026-12-04,Bill,500,expense,$card,UAT_Bank,,none,,no,,yes', // a payment with no card
        '2026-12-04,Bill,500,expense,Food,UAT_Bank,Credit Card payment to account ID: 99,none,,no,,yes',
        '2026-12-04,Move,500,transfer,Other,UAT_Bank,Transfer to target account ID: 99,none,,no,,yes',
        '2026-12-04,Self,500,transfer,Other,UAT_Bank,,none,,no,UAT_Bank,yes',
      ]) {
        await expectLater(BackupService.instance.importDataFromCsv('$header\r\n$bad'), throwsFormatException,
            reason: bad);
        expect(await everything(), before, reason: 'nothing changed after: $bad');
      }
    });
  });
}
