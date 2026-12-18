import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens the shipped ledger (AppDatabase: the real CREATE TABLE statements, constraints,
/// indexes and onOpen repairs) in a temporary folder, so a test cannot pass against a
/// hand-written schema that is looser than the one users have.
/// Call [open] from setUp and [dispose] from tearDown. The test file must call
/// TestWidgetsFlutterBinding.ensureInitialized().
class RealLedger {
  RealLedger._(this._dir, this.db);
  final Directory _dir;
  final Database db;

  static Future<RealLedger> open() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('real_ledger_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    return RealLedger._(dir, await AppDatabase.instance.database);
  }

  Future<void> dispose() async {
    await AppDatabase.instance.close();
    await _dir.delete(recursive: true);
  }

  /// A first-run expense category id.
  Future<int> expenseCategory() async =>
      (await db.query('category', where: "type = 'expense'", limit: 1)).first['id']! as int;

  /// A first-run category id (the shipped defaults are seeded by onCreate).
  Future<int> anyCategory() async => (await db.query('category', limit: 1)).first['id']! as int;

  Future<int> account(String name, {String type = 'Bank'}) => db.insert('account', {
        'name': name, 'type': type, 'balance': 0.0, 'balance_minor': 0,
        'initial_balance': 0.0, 'initial_balance_minor': 0,
        'icon': 'account_balance', 'color': '#000000', 'created_at': '2026-01-01',
      });

  /// One ledger row; [minor] is paise.
  Future<int> entry(int account, int category, String type, int minor,
          {int? to, String? note, int? parent, String date = '2026-01-15', bool budgetIncluded = true}) =>
      db.insert('transaction_log', {
        'account_id': account, 'category_id': category, 'title': 'Entry', 'amount': minor / 100,
        'amount_minor': minor, 'type': type, 'date': date, 'created_at': '2026-01-01',
        'transfer_to_account_id': to, 'note': note, 'parent_id': parent,
        'is_budget_included': budgetIncluded ? 1 : 0,
      });
}
