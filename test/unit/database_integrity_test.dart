import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/app.dart';
import 'package:money_manager/core/database/daos/category_dao.dart';
import 'package:money_manager/core/database/daos/user_profile_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/pages/settings/settings_page.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late String ledgerPath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('integrity_');
    ledgerPath = '${dir.path}/money_manager.db';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Map<String, Object?> entry(int account, int category, {int minor = 1050}) => {
        'account_id': account, 'category_id': category, 'title': 'Item',
        'amount': minor / 100, 'amount_minor': minor, 'type': 'expense',
        'date': '2026-05-01', 'created_at': '2026-05-01',
      };

  Future<int> addAccount(Database db) => db.insert('account', {
        'name': 'Bank', 'type': 'Bank', 'balance': 0.0,
        'icon': 'account_balance', 'color': '#000000', 'created_at': '2026-01-01',
      });

  Future<List<Object?>> ledgerTotals(Database db) async => (await db.rawQuery(
          'SELECT COUNT(*), TOTAL(amount_minor) FROM transaction_log'))
      .single
      .values
      .toList();

  test('bad references are refused and ledger rows cannot be cascaded away (#80)', () async {
    final db = await AppDatabase.instance.database;
    final account = await addAccount(db);
    final category = await db.insert('category',
        {'name': 'Temp', 'icon': 'category', 'color': '000000', 'type': 'expense'});
    await db.insert('transaction_log', entry(account, category));

    await expectLater(db.insert('transaction_log', entry(account, 9999)), throwsA(isA<DatabaseException>()));
    await expectLater(db.delete('category', where: 'id = ?', whereArgs: [category]),
        throwsA(isA<DatabaseException>()));
    await expectLater(db.delete('account', where: 'id = ?', whereArgs: [account]),
        throwsA(isA<DatabaseException>()));

    final before = await ledgerTotals(db);
    await CategoryDao().deleteCategory(category, action: CategoryDeleteAction.moveToUncategorized);
    expect(await ledgerTotals(db), before);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('upgrading repairs dangling references without losing ledger rows (#80)', () async {
    final old = await databaseFactory.openDatabase(ledgerPath);
    await old.execute('''CREATE TABLE account (id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL, type TEXT NOT NULL, balance REAL NOT NULL DEFAULT 0,
        balance_minor INTEGER NOT NULL DEFAULT 0, icon TEXT NOT NULL, color TEXT NOT NULL,
        is_archived INTEGER NOT NULL DEFAULT 0, archived_at TEXT, created_at TEXT NOT NULL)''');
    await old.execute('''CREATE TABLE category (id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL, icon TEXT NOT NULL, color TEXT NOT NULL,
        is_default INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL DEFAULT 'both', parent_id INTEGER,
        is_archived INTEGER NOT NULL DEFAULT 0, is_system INTEGER NOT NULL DEFAULT 0)''');
    await old.execute('''CREATE TABLE transaction_log (id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL, category_id INTEGER NOT NULL, title TEXT NOT NULL,
        amount REAL NOT NULL, amount_minor INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL,
        date TEXT NOT NULL, note TEXT, transfer_to_account_id INTEGER, created_at TEXT NOT NULL,
        subcategory_id INTEGER,
        FOREIGN KEY (account_id) REFERENCES account (id) ON DELETE CASCADE,
        FOREIGN KEY (category_id) REFERENCES category (id) ON DELETE CASCADE)''');
    await old.execute('''CREATE TABLE budget (id INTEGER PRIMARY KEY, category_id INTEGER NOT NULL,
        month TEXT NOT NULL, limit_amount REAL NOT NULL)''');
    final account = await addAccount(old);
    final category = await old.insert('category',
        {'name': 'Food', 'icon': 'category', 'color': '000000', 'type': 'expense'});
    await old.insert('transaction_log', entry(account, category));
    await old.insert('transaction_log', {...entry(account, 999, minor: 2000), 'subcategory_id': 998});
    await old.insert('transaction_log', entry(77, category, minor: 305));
    await old.insert('budget', {'category_id': 999, 'month': '2026-05', 'limit_amount': 1.0});
    final before = await ledgerTotals(old);
    await old.setVersion(20);
    await old.close();

    final db = await AppDatabase.instance.database;

    expect(await db.getVersion(), AppDatabase.schemaVersion);
    expect(await ledgerTotals(db), before);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    final recovered = (await db.query('account', where: 'id = 77')).single;
    expect(recovered['is_archived'], 1);
    expect(recovered['balance_minor'], -305);
    expect(await db.query('budget'), isEmpty);
    await expectLater(db.delete('category', where: 'id = ?', whereArgs: [category]),
        throwsA(isA<DatabaseException>()));
  });

  test('a failing old upgrade step changes nothing (#81)', () async {
    final old = await databaseFactory.openDatabase(ledgerPath);
    await old.execute('CREATE TABLE category (id INTEGER PRIMARY KEY, name TEXT)');
    await old.execute("CREATE TRIGGER fail_upgrade BEFORE UPDATE ON category BEGIN SELECT RAISE(ABORT, 'boom'); END");
    await old.insert('category', {'id': 1, 'name': 'Salary'});
    await old.setVersion(1);
    await old.close();

    await expectLater(
        AppDatabase.instance.database,
        throwsA(isA<DatabaseUpgradeException>().having((e) => e.cause, 'the step that failed', isA<DatabaseException>())));

    final after = await databaseFactory.openDatabase(ledgerPath);
    addTearDown(after.close);
    expect(await after.getVersion(), 1);
    expect((await after.rawQuery('PRAGMA table_info(category)')).map((c) => c['name']),
        isNot(contains('type')));
  });

  test('column steps can run again on a current database (#111)', () async {
    final db = await AppDatabase.instance.database;
    final account = await addAccount(db);
    await db.insert('transaction_log', entry(account, 1));
    final before = await ledgerTotals(db);
    await db.execute('PRAGMA foreign_keys = OFF');

    await AppDatabase.instance.upgradeDatabase(db, 14, AppDatabase.schemaVersion);

    expect(await ledgerTotals(db), before);
  });

  test('a newer database is refused and keeps its version (#111)', () async {
    final newer = await databaseFactory.openDatabase(ledgerPath);
    await newer.setVersion(AppDatabase.schemaVersion + 5);
    await newer.close();

    await expectLater(AppDatabase.instance.database, throwsA(isA<NewerDatabaseException>()));

    final after = await databaseFactory.openDatabase(ledgerPath);
    addTearDown(after.close);
    expect(await after.getVersion(), AppDatabase.schemaVersion + 5);
  });

  testWidgets('a newer database shows the update message and is left unchanged (#111)', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    late List<int> before;
    await tester.runAsync(() async {
      final newer = await databaseFactory.openDatabase(ledgerPath);
      await newer.setVersion(AppDatabase.schemaVersion + 1);
      await newer.close();
      before = File(ledgerPath).readAsBytesSync();
      await container.read(authProvider.notifier).checkProfile();
    });

    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const MoneyManagerApp()));

    expect(
        find.text('Your data was saved by a newer version of Money Manager. Install the latest version.'),
        findsOneWidget);
    expect(File(ledgerPath).readAsBytesSync(), before);
  });

  /// A ledger stored as schema 24 whose upgrade to 25 must fail at its last step (R-V2-7).
  Future<List<Object?>> storeLedgerThatCannotUpgrade() async {
    final fresh = await AppDatabase.instance.database;
    final account = await addAccount(fresh);
    final category = await fresh.insert('category',
        {'name': 'Temp', 'icon': 'category', 'color': '000000', 'type': 'expense'});
    await fresh.insert('transaction_log', entry(account, category));
    await AppDatabase.instance.close();
    final raw = await databaseFactory.openDatabase(ledgerPath);
    await raw.execute('CREATE TABLE migration_audit (version INTEGER PRIMARY KEY, migrated_at TEXT NOT NULL, '
        'record_counts TEXT NOT NULL, validation_result TEXT NOT NULL)');
    await raw.execute('CREATE TRIGGER block_audit BEFORE INSERT ON migration_audit '
        "BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END");
    await raw.setVersion(24);
    final totals = await ledgerTotals(raw);
    await raw.close();
    return totals;
  }

  Future<void> removeUpgradeBlock() async {
    final raw = await databaseFactory.openDatabase(ledgerPath);
    await raw.execute('DROP TRIGGER block_audit');
    await raw.close();
  }

  test('an upgrade that fails is named, rolled back and can be run again (R-V2-7)', () async {
    final before = await storeLedgerThatCannotUpgrade();

    await expectLater(AppDatabase.instance.database, throwsA(isA<DatabaseUpgradeException>()));

    final check = await databaseFactory.openDatabase(ledgerPath);
    expect(await check.getVersion(), 24, reason: 'still the old version');
    expect(await ledgerTotals(check), before);
    await check.close();

    await removeUpgradeBlock();
    final db = await AppDatabase.instance.database;
    expect(await db.getVersion(), AppDatabase.schemaVersion);
    expect(await ledgerTotals(db), before);
  });

  testWidgets('a failed upgrade shows a plain message and Retry opens the data once it can (R-V2-7)',
      (tester) async {
    late List<Object?> before;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      before = await storeLedgerThatCannotUpgrade();
      await container.read(authProvider.notifier).checkProfile();
    });

    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const MoneyManagerApp()));

    expect(find.text(startupUpgradeFailedMessage), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // The tap starts real file work, so it has to happen where real time runs.
    await tester.runAsync(() async {
      await removeUpgradeBlock();
      await tester.tap(find.text('Retry'));
      await container.read(authProvider.notifier).checkProfile();
    });
    await tester.pump();

    expect(find.text(startupUpgradeFailedMessage), findsNothing);
    final db = await tester.runAsync(() => AppDatabase.instance.database);
    expect(await tester.runAsync(() => ledgerTotals(db!)), before);
  });

  testWidgets('a wipe clears the session and closes the app on Android (#41)', (tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    final calls = <String>[];
    for (final channel in [const MethodChannel('com.saisurya.moneymanager/activity'), SystemChannels.platform]) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
    }
    final container = ProviderContainer();
    late AuthNotifier auth;
    await tester.runAsync(() async {
      await UserProfileDao().insertProfile(
        UserProfile(
          name: 'Test', preferredCurrency: 'INR',
          pinHash: sha256.convert(utf8.encode('1234')).toString(),
          biometricEnabled: false, themePreference: 'dark',
          reminderEnabled: false, reminderTime: '20:00',
        ),
        saveCredentials: (_) async {},
      );
      // Created here so its first profile load runs in real time.
      auth = container.read(authProvider.notifier);
      await auth.checkProfile();
      expect(await auth.verifyPin('1234'), isTrue);
    });

    // Real file and isolate work only advances inside runAsync.
    Future<void> settle(bool Function() done) async {
      for (var i = 0; i < 300 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pump();
      await tester.tap(finder);
      await tester.pump(); // starts the route animation
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const MaterialApp(home: SettingsPage())));
    await settle(() => find.text('Wipe & Uninstall App Data').evaluate().isNotEmpty);
    await tap(find.text('Wipe & Uninstall App Data'));
    await tap(find.text('Wipe Without Backup'));
    for (final digit in ['1', '2', '3', '4']) {
      await tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(digit)));
    }
    await settle(() => calls.contains('finishActivity'));

    expect(calls, contains('finishActivity'));
    expect(calls, isNot(contains('SystemNavigator.pop')));
    expect(auth.state.status, AuthStatus.pinSetupRequired);
    expect(auth.state.profile, isNull);
    expect(auth.state.profiles, isEmpty);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });
}
