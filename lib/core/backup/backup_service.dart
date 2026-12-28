import '../utils/csv_safe.dart';
import '../utils/currency_formatter.dart';
import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:csv/csv.dart';
import 'package:sqflite/sqflite.dart';
import '../database/database.dart';
import '../constants/app_constants.dart';
import '../database/category_rules.dart';
import '../credit_cards/card_billing.dart';
import '../utils/app_logger.dart';

class GoogleAuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _client = http.Client();

  GoogleAuthClient(this._headers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _client.send(request);
  }
}

class BackupExportException implements Exception {
  final String message;
  const BackupExportException(this.message);
}

/// A restore that was refused before anything changed. [message] is written for the
/// person using the app: what is wrong and what to do instead.
class BackupRestoreException implements Exception {
  final String message;
  const BackupRestoreException(this.message);

  @override
  String toString() => message;
}

/// A CSV names accounts this device does not have. Nothing changed; they are only created
/// once the user agrees, as the file cannot say their opening balance (audit v2 No. 5).
class MissingAccountsException extends BackupRestoreException {
  final List<String> names;
  const MissingAccountsException(super.message, this.names);
}

/// Asks the user whether the accounts [names] may be created for a CSV restore.
typedef ConfirmNewAccounts = Future<bool> Function(List<String> names);

class BackupValidationResult {
  final bool isValid;
  final String? errorMessage;
  final int? schemaVersion;
  final int accountCount;
  final int transactionCount;
  final Map<String, dynamic>? metadata;

  const BackupValidationResult({
    required this.isValid,
    this.errorMessage,
    this.schemaVersion,
    this.accountCount = 0,
    this.transactionCount = 0,
    this.metadata,
  });
}

class RestoreResult {
  final bool success;
  final String message;
  final int restoredAccounts;
  final int restoredTransactions;
  final List<String> balanceSummaries;
  final String? errorMessage;

  const RestoreResult({
    required this.success,
    required this.message,
    this.restoredAccounts = 0,
    this.restoredTransactions = 0,
    this.balanceSummaries = const [],
    this.errorMessage,
  });
}

class BackupService {
  static final BackupService instance = BackupService._internal();
  BackupService._internal();

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [
      drive.DriveApi.driveAppdataScope,
    ],
  );

  GoogleSignInAccount? _currentUser;
  GoogleSignInAccount? get currentUser => _currentUser;

  bool get isSignedIn => _currentUser != null;

  // Track if we are running in simulated fallback mode
  bool isSimulatedMode = false;

  void enableSimulatedMode() {
    isSimulatedMode = true;
    _currentUser = null;
  }

  Future<bool> signIn() async {
    try {
      // The account chosen before, if there is one, without asking again.
      _currentUser = await _googleSignIn.signInSilently() ?? await _googleSignIn.signIn();
      isSimulatedMode = false;
      return _currentUser != null;
    } catch (e, stack) {
      AppLogger.e('Google sign-in error', error: e, stackTrace: stack, tag: 'BackupService');
      return false;
    }
  }

  Future<void> signOut() async {
    if (isSimulatedMode) {
      isSimulatedMode = false;
      return;
    }
    try {
      _currentUser = await _googleSignIn.signOut();
    } catch (e) {
      AppLogger.w('Google sign-out error', error: e, tag: 'BackupService');
    }
  }

  /// Drive with the account chosen before, or null when the user must sign in again.
  Future<drive.DriveApi?> driveApi() async {
    // The errors are kept, because no internet is not the same as an ended sign-in.
    final user = _currentUser ??= await _googleSignIn.signInSilently(suppressErrors: false);
    return user == null ? null : drive.DriveApi(GoogleAuthClient(await user.authHeaders));
  }

  /// Hands [use] a checked copy of the ledger, which is deleted afterwards.
  Future<T> withSqliteSnapshot<T>(Future<T> Function(File snapshot) use) =>
      _withExport((scratch) async => use(await createSqliteSnapshot(File(p.join(scratch.path, 'snapshot.db')))));

  // --- General Google Drive File Upload & Download Helpers ---

  Future<bool> backupFileToDrive(File localFile, String driveFileName) async {
    if (!await localFile.exists()) return false;

    if (isSimulatedMode) {
      final dbFolder = await getApplicationDocumentsDirectory();
      final backupPath = p.join(dbFolder.path, 'simulated_$driveFileName');
      await localFile.copy(backupPath);
      return true;
    }

    if (_currentUser == null) throw Exception('Google account is not signed in.');

    final authHeaders = await _currentUser!.authHeaders;
    final authenticateClient = GoogleAuthClient(authHeaders);
    final driveApi = drive.DriveApi(authenticateClient);

    // Search for existing file
    final fileList = await driveApi.files.list(
      q: "name = '$driveFileName' and trashed = false",
      spaces: 'appDataFolder',
    );

    final media = drive.Media(localFile.openRead(), await localFile.length());
    final driveFile = drive.File()
      ..name = driveFileName
      ..parents = ['appDataFolder'];

    if (fileList.files != null && fileList.files!.isNotEmpty) {
      final existingFileId = fileList.files!.first.id!;
      await driveApi.files.update(
        drive.File()..name = driveFileName,
        existingFileId,
        uploadMedia: media,
      );
    } else {
      await driveApi.files.create(
        driveFile,
        uploadMedia: media,
      );
    }
    return true;
  }

  Future<bool> restoreFileFromDrive(String driveFileName, File localDestinationFile) async {
    if (isSimulatedMode) {
      final dbFolder = await getApplicationDocumentsDirectory();
      final backupPath = p.join(dbFolder.path, 'simulated_$driveFileName');
      final backupFile = File(backupPath);
      if (!await backupFile.exists()) return false;
      
      await backupFile.copy(localDestinationFile.path);
      return true;
    }

    if (_currentUser == null) throw Exception('Google account is not signed in.');

    final authHeaders = await _currentUser!.authHeaders;
    final authenticateClient = GoogleAuthClient(authHeaders);
    final driveApi = drive.DriveApi(authenticateClient);

    final fileList = await driveApi.files.list(
      q: "name = '$driveFileName' and trashed = false",
      spaces: 'appDataFolder',
    );

    if (fileList.files == null || fileList.files!.isEmpty) {
      throw Exception('No backup file named "$driveFileName" found on Google Drive.');
    }

    final fileId = fileList.files!.first.id!;
    final drive.Media response = await driveApi.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;

    final List<int> dataStore = [];
    await response.stream.forEach((data) {
      dataStore.addAll(data);
    });
    await localDestinationFile.writeAsBytes(dataStore);
    return true;
  }

  // --- SQLite Legacy Wrappers ---

  Future<bool> backupDatabase() async {
    return backupToGoogleDrive('sqlite');
  }

  Future<bool> restoreDatabase() async {
    return restoreFromGoogleDrive('sqlite');
  }

  // --- Advanced Backup Formats Serializer & Deserializers ---

  Future<String> exportDataToJson() => _withReadSnapshot(_serializeJson);

  Future<String> _serializeJson(Database db) async {
    final Map<String, dynamic> data = {};
    
    final tables = [
      'user_profile',
      'account',
      'category',
      'transaction_log',
      'budget',
      'savings_goal',
      'debt_loan',
      'filter_preset',
      'diagnostic_profile',
      'transaction_template',
      'health_score_history',
      'intelligence_report_history',
      'weekly_checkins',
      'planning_meta',
      'backup_metadata',
      'balance_audit_log',
    ];

    final existing = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
        .map((row) => row['name']).toSet();
    for (final table in tables) {
      if (!existing.contains(table)) continue;
      final rows = await db.query(table);
      if (table == 'user_profile') {
        // A PIN verifier in a plain file helps anyone trying to recover the PIN (audit v2 No. 17).
        data[table] = [for (final row in rows) {...row}..remove('pin_hash')];
        continue;
      }
      if (table == 'diagnostic_profile') {
        data[table] = [
          for (final row in rows) {...row, 'profile_json': _withoutContactDetails(row['profile_json'])}
        ];
        continue;
      }
      if (table == 'debt_loan') {
        // Kept beside the rows: earlier readers would reject an unknown column.
        final links = <Map<String, Object?>>[];
        data[table] = rows.map((row) {
          final debt = Map<String, Object?>.of(row);
          final account = debt.remove('linked_account_id');
          if (account != null) links.add({'debt_id': debt['id'], 'account_id': account});
          return debt;
        }).toList();
        if (links.isNotEmpty) data['debt_account_links'] = links;
        continue;
      }
      if (table != 'account') {
        data[table] = rows;
        continue;
      }
      final billing = <Map<String, Object?>>[];
      data[table] = rows.map((row) {
        final account = Map<String, Object?>.of(row);
        final configuration = account.remove('billing_configuration');
        if (configuration != null) {
          billing.add({'account_id': account['id'], 'configuration': configuration});
        }
        return account;
      }).toList();
      // Earlier JSON readers ignore optional top-level entries.
      if (billing.isNotEmpty) data['credit_card_billing'] = billing;
    }
    return compute(jsonEncode, data);
  }

  /// The Get Help section holds a name, email, phone and message. They stay on the device
  /// and are left out of every backup file (audit v2 No. 116).
  static Object? _withoutContactDetails(Object? profileJson) {
    if (profileJson is! String) return profileJson;
    try {
      final data = jsonDecode(profileJson);
      final help = data is Map<String, dynamic> ? data['getHelp'] : null;
      if (help is Map<String, dynamic>) {
        data['getHelp'] = {...help, 'name': '', 'email': '', 'phone': '', 'message': ''};
        return jsonEncode(data);
      }
    } catch (_) {
      // Not a structured profile: nothing here this code could find.
    }
    return profileJson;
  }

  List<Map<String, dynamic>> _restoreDiagnosticOwners(
    List<Map<String, dynamic>> diagnostics,
    List<Map<String, dynamic>> sourceProfiles,
    List<Map<String, dynamic>> deviceProfiles,
  ) {
    return diagnostics.map((row) {
      final sourceId = row['user_profile_id'];
      final source = sourceProfiles.where((profile) => profile['id'] == sourceId);
      final matches = source.length == 1
          ? deviceProfiles.where((profile) => profile['name'] == source.single['name'])
          : deviceProfiles.where((profile) => profile['id'] == sourceId);
      final int targetId;
      if (sourceProfiles.length == 1 &&
          source.length == 1 &&
          deviceProfiles.length == 1) {
        // A new phone can have a different profile name and id.
        targetId = deviceProfiles.single['id'] as int;
      } else if (matches.length == 1) {
        targetId = matches.single['id'] as int;
      } else {
        throw const FormatException(
          'A backup profile with diagnostic records cannot be matched. '
          'Set up matching profile names on this device before restoring.',
        );
      }
      return {...row, 'user_profile_id': targetId};
    }).toList();
  }

  /// The currency belongs to the amounts, so it comes with them: a new phone starts on USD, and
  /// would otherwise show restored rupees as dollars.
  static Map<String, Object?> _ledgerCurrencyOf(List<Map<String, Object?>> sourceProfiles) {
    final currency = sourceProfiles.firstOrNull?['preferred_currency'];
    return AppConstants.supportedCurrencies.contains(currency) ? {'preferred_currency': currency} : const {};
  }

  /// Why the database refused a record, naming the column but never its value.
  static String _refusal(Object error) {
    final rule = RegExp(r'(NOT NULL|UNIQUE) constraint failed: \w+\.(\w+)').firstMatch(error.toString());
    return switch (rule?.group(1)) {
      'NOT NULL' => 'has no "${rule!.group(2)}"',
      'UNIQUE' => 'repeats the "${rule!.group(2)}" of another',
      _ => 'holds a value this app cannot store',
    };
  }

  /// [major] in paise, for backups written before amounts were also kept in paise.
  static int? _minorOf(Object? major) => major is num ? (major * 100).round() : null;

  static dynamic _decodeBackup(String jsonStr) {
    try {
      return jsonDecode(jsonStr);
    } on FormatException {
      throw const BackupRestoreException(
          'This file is not a complete JSON backup. It may be cut off or another kind of file. Nothing was changed.');
    }
  }

  Future<void> importDataFromJson(String jsonStr) async {
    final data = _decodeBackup(jsonStr);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('The backup must contain a JSON object.');
    }
    final db = await AppDatabase.instance.database;

    // Foreign keys cannot be switched inside a transaction. Left on, deleting a replaced
    // parent table would also cascade into child rows the backup does not carry (audit v2 No. 87).
    await _withForeignKeysOff(db, () => db.transaction((txn) async {
      final danglingBefore = await _danglingReferences(txn);
      final tables = [
        'user_profile',
        'account',
        'category',
        'transaction_log',
        'budget',
        'savings_goal',
        'debt_loan',
        'filter_preset',
        'diagnostic_profile',
        'transaction_template',
        'health_score_history',
        'intelligence_report_history',
        'weekly_checkins',
        'planning_meta',
        'backup_metadata',
        'balance_audit_log',
      ]; // report_history holds file paths of the source device, so it is never restored (No. 90)

      final imported = <String, List<Map<String, dynamic>>>{};
      for (final table in tables) {
        if (!data.containsKey(table)) continue;
        final rows = data[table];
        if (rows is! List || rows.any((row) => row is! Map<String, dynamic>)) {
          throw FormatException('Invalid rows in backup table $table.');
        }
        imported[table] = rows.cast<Map<String, dynamic>>();
      }
      final billing = data['credit_card_billing'];
      if (billing != null) {
        final accounts = imported['account'];
        if (billing is! List || accounts == null) {
          throw const FormatException('Billing metadata requires backed-up accounts.');
        }
        final accountsById = {for (final row in accounts) row['id']: row};
        final seen = <int>{};
        for (final row in billing) {
          if (row is! Map<String, dynamic>) {
            throw const FormatException('Invalid credit card billing backup entry.');
          }
          final id = row['account_id'];
          final account = accountsById[id];
          final configuration = row['configuration'];
          if (id is! int || account == null || !seen.add(id) ||
              configuration is! String) {
            throw const FormatException('Invalid credit card billing backup entry.');
          }
          try {
            BillingConfiguration.decode(configuration);
          } catch (_) {
            throw const FormatException('Invalid credit card billing configuration.');
          }
          account['billing_configuration'] = configuration;
        }
      }
      final links = data['debt_account_links'];
      if (links != null) {
        final debts = imported['debt_loan'];
        if (links is! List || debts == null) {
          throw const FormatException('Debt account links require backed-up debts.');
        }
        final debtsById = {for (final row in debts) row['id']: row};
        for (final row in links) {
          final debt = row is Map<String, dynamic> ? debtsById[row['debt_id']] : null;
          final account = row is Map<String, dynamic> ? row['account_id'] : null;
          if (debt == null || account is! int) {
            throw const FormatException('Invalid debt account link in backup.');
          }
          debt['linked_account_id'] = account;
        }
      }
      final sourceProfiles = imported.remove('user_profile') ?? const [];
      // Older backups can hold two budgets for one category and month; the first is kept.
      final backedUpBudgets = imported['budget'];
      if (backedUpBudgets != null) {
        final seenBudgets = <String>{};
        imported['budget'] = [
          for (final b in backedUpBudgets)
            if (seenBudgets.add('${b['category_id']}|${b['month']}')) b,
        ];
      }
      if (imported.isEmpty) {
        throw const FormatException('The backup contains no supported financial tables.');
      }
      final currency = _ledgerCurrencyOf(sourceProfiles);
      if (currency.isNotEmpty) await txn.update('user_profile', currency);
      final diagnostics = imported['diagnostic_profile'];
      if (diagnostics != null && diagnostics.isNotEmpty) {
        imported['diagnostic_profile'] = _restoreDiagnosticOwners(
          diagnostics,
          sourceProfiles,
          await txn.query('user_profile'),
        );
      }

      // Remove dependent rows before their parent rows, then load parents first.
      for (final table in imported.keys.toList().reversed) {
        await txn.delete(table);
      }
      // Accounts from before the opening balance was stored; their balance is what the backup knows.
      final withoutOpening = <Object?, int>{};
      for (final entry in imported.entries) {
        // Column names go into the SQL text, so only names this database has are used.
        final info = await txn.rawQuery('PRAGMA table_info(${entry.key})');
        final columns = {for (final c in info) c['name'] as String};
        // A blank here takes the column's own default instead of being refused.
        final defaulted = {
          for (final c in info)
            if (c['notnull'] == 1 && c['dflt_value'] != null) c['name']
        };
        for (final row in entry.value) {
          final known = {
            for (final cell in row.entries)
              if (columns.contains(cell.key) && !(cell.value == null && defaulted.contains(cell.key)))
                cell.key: cell.value
          };
          if (known.isEmpty) {
            throw FormatException(
                'This backup is not compatible: ${entry.key} has no columns this app recognises.');
          }
          // The upgrade of a .db backup fills these; without them every old amount would read as 0.
          for (final column in columns.where((c) => c.endsWith('_minor') && known[c] == null)) {
            final minor = _minorOf(known[column.substring(0, column.length - '_minor'.length)]);
            if (minor != null) known[column] = minor;
          }
          if (entry.key == 'account' && known['initial_balance_minor'] == null) {
            withoutOpening[known['id']] = known['balance_minor'] as int? ?? 0;
          }
          try {
            await txn.insert(entry.key, known);
          } catch (e) {
            throw BackupRestoreException(
                'A record in the "${entry.key}" part of this backup ${_refusal(e)}. Nothing was changed.');
          }
        }
      }
      // Replaced accounts can reuse ids, so links kept from this device no longer hold.
      if (imported.containsKey('account') &&
          !imported.containsKey('debt_loan') &&
          (await txn.rawQuery('PRAGMA table_info(debt_loan)'))
              .any((c) => c['name'] == 'linked_account_id')) {
        await txn.update('debt_loan', {'linked_account_id': null});
      }
      if (imported.containsKey('transaction_log')) {
        await AppDatabase.instance.repairOrphans(txn);
        // Only a backup from before goal and debt entries were tagged; later ones carry their tags.
        if (!imported['transaction_log']!.any((row) => row.containsKey('entry_kind'))) {
          await AppDatabase.instance.tagLegacyOwnedEntries(txn);
        }
      }
      if (withoutOpening.isNotEmpty) {
        final ledger = await txn.query('transaction_log');
        for (final MapEntry(key: id, value: balance) in withoutOpening.entries) {
          final opening = balance - AppDatabase.getNetTransactionsMinorForAccount(txn, id as int, ledger);
          await txn.update('account', {'initial_balance_minor': opening, 'initial_balance': opening / 100},
              where: 'id = ?', whereArgs: [id]);
        }
      }
      await AppDatabase.instance.recalculateAllBalances(txn);
      await CategoryRules.ensureSystemCategories(txn);
      await CategoryRules.repairTransferCategories(txn);
      if ((await _danglingReferences(txn)).difference(danglingBefore).isNotEmpty) {
        throw const BackupRestoreException(
            'This backup leaves records that point at accounts or categories it does not contain. '
            'Nothing was changed. Use the SQLite backup from the same device instead.');
      }
    }));
  }

  Future<T> _withForeignKeysOff<T>(Database db, Future<T> Function() work) async {
    await db.execute('PRAGMA foreign_keys = OFF');
    try {
      return await work();
    } finally {
      await db.execute('PRAGMA foreign_keys = ON');
    }
  }

  Future<Set<String>> _danglingReferences(DatabaseExecutor db) async => {
        for (final row in await db.rawQuery('PRAGMA foreign_key_check'))
          '${row['table']}:${row['rowid']}:${row['parent']}:${row['fkid']}'
      };

  Future<String> exportDataToCsv() => _withReadSnapshot(_serializeCsv);

  Future<String> _serializeCsv(Database db) async {
    final List<List<dynamic>> csvData = [
      ['Date', 'Title', 'Amount', 'Type', 'Category', 'Account', 'Note', 'Recurrence', 'Recurrence End Date', 'Is Private', 'Destination Account', 'Deduct from Budget']
    ];

    // Split parts are left out: the parent row carries the full amount, so a
    // restore keeps balances and totals (the category split itself is not kept).
    final txs = await db.query('transaction_log', where: 'parent_id IS NULL');

    final accounts = await db.query('account');
    final Map<int, String> accountMap = {
      for (var row in accounts) row['id'] as int: row['name'] as String
    };

    final categories = await db.query('category');
    final Map<int, String> categoryMap = {
      for (var row in categories) row['id'] as int: row['name'] as String
    };

    for (var tx in txs) {
      final date = tx['date'] as String;
      final title = tx['title'] as String;
      final amountMinor = tx['amount_minor'] as int?;
      final amount = amountMinor == null
          ? (tx['amount'] as num).toDouble()
          : _formatLedgerMinor(amountMinor);
      final type = tx['type'] as String;
      final categoryName = categoryMap[tx['category_id'] as int] ?? 'Other';
      final accountName = accountMap[tx['account_id'] as int] ?? 'Account';
      final note = tx['note'] as String? ?? '';
      final recurrence = tx['recurrence'] as String? ?? 'none';
      final recEnd = tx['recurrence_end_date'] as String? ?? '';
      final isPrivate = (tx['is_private'] as int? ?? 0) == 1 ? 'yes' : 'no';

      final destinationId = tx['transfer_to_account_id'] as int? ??
          AppDatabase.parseCreditCardTargetAccountId(note) ??
          AppDatabase.parseDestAccountId(note);

      csvData.add([
        date,
        csvText(title),
        amount,
        type,
        csvText(categoryName),
        csvText(accountName),
        csvText(note),
        recurrence,
        recEnd,
        isPrivate,
        csvText(accountMap[destinationId] ?? ''),
        (tx['is_budget_included'] as int? ?? 1) == 1 ? 'yes' : 'no',
      ]);
    }

    return compute(const ListToCsvConverter().convert, csvData);
  }

  String _formatLedgerMinor(int minor) {
    final negative = minor < 0;
    final digits = minor.toString().replaceFirst('-', '').padLeft(3, '0');
    final split = digits.length - 2;
    return '${negative ? '-' : ''}${digits.substring(0, split)}.${digits.substring(split)}';
  }

  /// A CSV file holds transactions only. It cannot say what an account is (type, opening
  /// balance, card limit and billing), so an account it names must already be on this device,
  /// otherwise the restore is refused and nothing changes. With [createAccounts], once the user
  /// agreed, missing ones start at 0: a card where the file pays a card, else a bank account.
  /// [today] is the restore day; recurring rules resume after it, because the occurrences up
  /// to then are already rows in the file (audit v2 No. 4, 5, 24, 25).
  Future<void> importDataFromCsv(String csvStr, {DateTime? today, bool createAccounts = false}) async {
    // Other programs save with other line endings; read as one line, the file would hold no transactions.
    final List<List<dynamic>> rows = const CsvToListConverter(shouldParseNumbers: false)
        .convert(csvStr.replaceAll(RegExp(r'\r\n?'), '\n'), eol: '\n');

    int headerRowIndex = -1;
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.length >= 6) {
        final firstCol = row[0].toString().toLowerCase().trim();
        final secondCol = row[1].toString().toLowerCase().trim();
        if (firstCol == 'date' && secondCol == 'title') {
          headerRowIndex = i;
          break;
        }
      }
    }

    if (headerRowIndex == -1) {
      throw const BackupRestoreException(
          'This is not a Money Manager CSV backup: the transaction headers are missing.');
    }
    final restoreDay = (today ?? DateTime.now()).toIso8601String().substring(0, 10);

    final db = await AppDatabase.instance.database;

    await db.transaction((txn) async {
      final categoryList = await txn.query('category');

      final accountList = await txn.query('account');
      final accountsByName = <String, List<int>>{};
      final accountTypes = <int, String>{};
      for (final row in accountList) {
        accountsByName
            .putIfAbsent((row['name'] as String).toLowerCase().trim(), () => [])
            .add(row['id'] as int);
        accountTypes[row['id'] as int] = row['type'] as String;
      }

      // Accounts first, before anything is deleted.
      final unknown = <String, String>{}; // the name in lower case, and as it is written
      final paidCards = <String>{};
      final ambiguous = <String>{};
      void checkAccount(String name) {
        final ids = accountsByName[name.toLowerCase()];
        if (ids == null && name.isNotEmpty) unknown.putIfAbsent(name.toLowerCase(), () => name);
        if (ids != null && ids.length > 1) ambiguous.add(name);
      }

      for (int i = headerRowIndex + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.length < 6 || row.every((cell) => cell.toString().trim().isEmpty)) continue;
        checkAccount(csvUntext(row[5].toString().trim()).trim());
        if (row.length > 10 && row[10].toString().trim().isNotEmpty) {
          final target = csvUntext(row[10].toString().trim()).trim();
          checkAccount(target);
          if (row[3].toString().trim().toLowerCase() == 'expense') paidCards.add(target.toLowerCase());
        }
      }
      if (unknown.isNotEmpty && createAccounts) {
        for (final MapEntry(:key, value: name) in unknown.entries) {
          final type = paidCards.contains(key) ? 'Credit Card' : 'Bank';
          final id = await txn.insert('account', {
            'name': name,
            'type': type,
            'icon': type == 'Bank' ? 'account_balance' : 'credit_card',
            'color': '1E88E5',
            'is_shared': 0,
            'created_at': DateTime.now().toIso8601String(),
          });
          accountsByName[key] = [id];
          accountTypes[id] = type;
        }
      } else if (unknown.isNotEmpty) {
        throw MissingAccountsException(
            'This CSV file uses accounts that are not on this device (${unknown.values.take(5).join(', ')}). '
            'A CSV file does not carry account types, opening balances or card settings, so it cannot '
            'create them. Restore a SQLite or JSON backup to rebuild your accounts, or add these '
            'accounts first and import the CSV again. Nothing was changed.', [...unknown.values]);
      }
      if (ambiguous.isNotEmpty) {
        throw BackupRestoreException(
            'Two accounts on this device share the name ${ambiguous.take(3).join(', ')}, so the CSV '
            'cannot tell which one it means. Rename one of them and try again. Nothing was changed.');
      }

      int accountId(String name) => accountsByName[name.toLowerCase()]!.single;

      // Name and type together: "Uncategorized" exists for expenses and for income.
      int? categoryFor(String name, String type, {required bool cardPayment}) {
        final wanted = type == 'transfer' ? null : type;
        for (final row in categoryList) {
          if ((row['name'] as String).toLowerCase().trim() != name.toLowerCase() ||
              row['is_archived'] == 1) {
            continue;
          }
          final kind = row['type'] as String;
          if (wanted == null || (kind != wanted && kind != 'both' && kind != 'person')) continue;
          final system = row['is_system'] == 1;
          if (!system || row['name'] == CategoryRules.uncategorizedName) return row['id'] as int;
          if (cardPayment && CategoryRules.cardPaymentName == row['name']) return row['id'] as int;
        }
        return null;
      }

      await txn.delete('transaction_log');

      for (int i = headerRowIndex + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.every((cell) => cell.toString().trim().isEmpty)) continue;
        if (row.length < 6) {
          throw FormatException('Incomplete transaction on CSV row ${i + 1}.');
        }

        final dateStr = row[0].toString().trim();
        final title = csvUntext(row[1].toString().trim()).trim();
        final amount = double.tryParse(row[2].toString()) ?? 0.0;
        final type = row[3].toString().trim().toLowerCase();
        final categoryName = csvUntext(row[4].toString().trim()).trim();
        final accountName = csvUntext(row[5].toString().trim()).trim();
        final note = row.length > 6 ? csvUntext(row[6].toString().trim()).trim() : '';
        final recurrence = row.length > 7 ? row[7].toString().trim().toLowerCase() : 'none';
        final recEndStr = row.length > 8 ? row[8].toString().trim() : '';
        final isPrivateStr = row.length > 9 ? row[9].toString().trim().toLowerCase() : 'no';

        if (title.isEmpty ||
            accountName.isEmpty ||
            !amount.isFinite ||
            amount <= 0 ||
            !['income', 'expense', 'transfer'].contains(type) ||
            !['none', 'daily', 'weekly', 'monthly', 'yearly'].contains(recurrence)) {
          throw FormatException('Invalid transaction on CSV row ${i + 1}.');
        }

        final sourceId = accountId(accountName);
        final destinationName = row.length > 10 ? csvUntext(row[10].toString().trim()).trim() : '';
        // Account numbers written in notes belong to the device that wrote them (No. 25).
        final foreignNumber = AppDatabase.parseCreditCardTargetAccountId(note) ??
            AppDatabase.parseDestAccountId(note);
        int? destinationId;
        if (type != 'income') {
          if (destinationName.isNotEmpty) {
            destinationId = accountId(destinationName);
          } else if (foreignNumber != null) {
            throw FormatException(
                'CSV row ${i + 1} names its destination account only by a number from another device. '
                'Restore a SQLite or JSON backup instead.');
          }
        }
        if (type == 'transfer' && destinationId == null) {
          throw FormatException('Missing or invalid transfer destination on CSV row ${i + 1}.');
        }
        if (destinationId != null) {
          if (destinationId == sourceId) {
            throw FormatException('Source and destination accounts must differ on CSV row ${i + 1}.');
          }
          if (type == 'expense' && accountTypes[destinationId] != 'Credit Card') {
            throw FormatException('The destination of a payment must be a credit card on CSV row ${i + 1}.');
          }
        }
        final cardPayment = type == 'expense' && destinationId != null;
        if (type == 'expense' &&
            destinationId == null &&
            categoryName.toLowerCase() == CategoryRules.cardPaymentName.toLowerCase()) {
          throw FormatException('A credit card payment needs a card on CSV row ${i + 1}.');
        }
        final categoryId = categoryFor(categoryName, type, cardPayment: cardPayment) ??
            await CategoryRules.otherOrUncategorized(txn, type == 'income' ? 'income' : 'expense');
        final budgetIncluded =
            row.length <= 11 || row[11].toString().trim().toLowerCase() != 'no';

        final date = DateTime.tryParse(dateStr);
        if (date == null ||
            (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateStr) &&
                date.toIso8601String().substring(0, 10) != dateStr)) {
          throw FormatException('Invalid date on CSV row ${i + 1}.');
        }
        final recurrenceEndDate = recEndStr.isEmpty
            ? null
            : DateTime.tryParse(recEndStr);
        if (recEndStr.isNotEmpty && recurrenceEndDate == null) {
          throw FormatException('Invalid recurrence end date on CSV row ${i + 1}.');
        }

        final isPrivate = isPrivateStr == 'yes' || isPrivateStr == 'true' || isPrivateStr == '1';
        final amtMinor = (amount * 100).round();

        await txn.insert('transaction_log', {
          'account_id': sourceId,
          'category_id': categoryId,
          'title': title,
          'amount': amount,
          'amount_minor': amtMinor,
          'type': type,
          'date': date.toIso8601String().substring(0, 10),
          'note': note.isEmpty ? null : note,
          'recurrence': recurrence,
          'recurrence_end_date': recurrenceEndDate?.toIso8601String().substring(0, 10),
          // The links to entries a rule already posted are not in a CSV file, but those
          // entries are rows of their own; the rule must not post them a second time.
          if (recurrence != 'none') 'recurrence_resume_after': restoreDay,
          'is_private': isPrivate ? 1 : 0,
          'transfer_to_account_id': destinationId,
          'is_budget_included': budgetIncluded ? 1 : 0,
          'created_at': DateTime.now().toIso8601String(),
        });
      }
      await AppDatabase.instance.recalculateAllBalances(txn);
      await CategoryRules.ensureSystemCategories(txn);
      await CategoryRules.repairTransferCategories(txn);
    });
  }

  // --- High-Level Local Backup & Restore Entry Points ---

  Future<T> _exportStage<T>(
    String stage,
    String failureMessage,
    Future<T> Function() action,
  ) async {
    try {
      return await action();
    } catch (error, stack) {
      AppLogger.e(
        'Backup stage $stage failed (${error.runtimeType})',
        stackTrace: stack,
        tag: 'BackupService',
      );
      if (error is BackupExportException) rethrow;
      if ((error is FileSystemException && error.osError?.errorCode == 28) ||
          (error is DatabaseException &&
              error.toString().contains('SQLITE_FULL'))) {
        throw const BackupExportException(
            'Not enough storage to create the backup.');
      }
      throw BackupExportException(failureMessage);
    }
  }

  bool _backupInProgress = false;

  Future<T> _withExport<T>(Future<T> Function(Directory) export) async {
    if (_backupInProgress) {
      throw const BackupExportException(
          'A backup is already in progress. Please wait.');
    }
    _backupInProgress = true;
    Directory? scratch;
    try {
      scratch = await _exportStage(
          'workspace',
          'Unable to prepare temporary backup storage.',
          () async => (await getTemporaryDirectory()).createTemp('mm_backup_'));
      return await export(scratch!);
    } finally {
      try {
        await scratch?.delete(recursive: true);
      } on FileSystemException {
        AppLogger.w('Could not clean up temporary backup files.',
            tag: 'BackupService');
      } finally {
        _backupInProgress = false;
      }
    }
  }

  Future<void> _copyExistingLedger(File target) async {
    await _exportStage('snapshot',
        'Unable to create a database snapshot. Reopen the app and retry.',
        () async {
      final database = AppDatabase.instance;
      final sourcePath = await database.existingDatabasePath();
      if (!await File(sourcePath).exists()) {
        throw const BackupExportException('Open the ledger before retrying the export.');
      }
      if (await target.exists()) {
        throw const BackupExportException(
            'The temporary backup file already exists. Retry the export.');
      }
      final reader = await databaseFactory.openDatabase(sourcePath,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      try {
        final versionRow = await reader.rawQuery('SELECT sqlite_version() AS version');
        final version = (versionRow.single['version'] as String)
            .split('.').map(int.parse).toList();
        if (version[0] > 3 || (version[0] == 3 && version[1] >= 27)) {
          try {
            await reader.execute('VACUUM INTO ?', [target.path]);
            return;
          } on DatabaseException catch (error, stack) {
            if (error.toString().contains('SQLITE_FULL')) rethrow;
            AppLogger.w('Read-only snapshot failed (${error.runtimeType}). Trying the locked copy.',
                tag: 'BackupService');
            AppLogger.d(stack.toString(), tag: 'BackupService');
            if (await target.exists()) await target.delete();
          }
        }
      } finally {
        await reader.close();
      }

      final db = database.currentDatabaseForSnapshot(sourcePath);
      // Android API 26–29 can ship SQLite older than VACUUM INTO. Switch
      // out of WAL so an exclusive transaction can protect a single-file copy.
      final mode =
          (await db.rawQuery('PRAGMA journal_mode')).single.values.single;
      if (mode == 'wal') {
        final result = await db.rawQuery('PRAGMA journal_mode = DELETE');
        if (result.single.values.single != 'delete') {
          throw StateError('The database is busy. Try the backup again.');
        }
      }
      try {
        await db.transaction((txn) async {
          final lockedMode =
              (await txn.rawQuery('PRAGMA journal_mode')).single.values.single;
          if (lockedMode == 'wal') {
            throw StateError('The database is busy. Try the backup again.');
          }
          await File(db.path).copy(target.path);
        }, exclusive: true);
      } finally {
        if (mode == 'wal') {
          final result = await db.rawQuery('PRAGMA journal_mode = WAL');
          if (result.single.values.single != 'wal') {
            throw const BackupExportException(
                'Unable to restore database journal mode. Reopen the app and retry.');
          }
        }
      }
    });

  }

  Future<T> _withReadSnapshot<T>(Future<T> Function(Database) read) =>
      _withExport((directory) => _readCopy(directory, read));

  Future<T> _readCopy<T>(Directory directory, Future<T> Function(Database) read) async {
    final copy = File(p.join(directory.path, 'source.db'));
    await _copyExistingLedger(copy);
    final snapshot = await databaseFactory.openDatabase(copy.path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
    try {
      return await read(snapshot);
    } finally {
      await snapshot.close();
    }
  }

  Future<File> createSqliteSnapshot(File target) async {
    await _copyExistingLedger(target);
    return _exportStage(
        'validation', 'Database backup integrity validation failed.', () async {
      final snapshot = await databaseFactory.openDatabase(target.path,
          options: OpenDatabaseOptions(singleInstance: false));
      try {
        final integrity = await snapshot.rawQuery('PRAGMA quick_check');
        if (integrity.length != 1 || integrity.single.values.single != 'ok') {
          throw const BackupExportException(
              'Database integrity validation failed. Keep the installed app and its data.');
        }
        await _recoverSnapshotCategories(snapshot);
        await _removePrivateDataFromSnapshot(snapshot);
        if ((await snapshot.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) {
          throw const BackupExportException(
              'The database has unresolved record references. Keep the installed app and its data.');
        }
        final profiles = await snapshot.query('user_profile',
            columns: ['preferred_currency'], orderBy: 'id', limit: 1);
        final metadata = {
          'backup_created_at': DateTime.now().toIso8601String(),
          'db_schema_version': AppDatabase.schemaVersion.toString(),
          'backup_format_version': '2.0',
          'preferred_currency':
              profiles.firstOrNull?['preferred_currency'] ?? 'INR',
        };
        final batch = snapshot.batch();
        for (final entry in metadata.entries) {
          batch.insert(
              'backup_metadata', {'key': entry.key, 'value': entry.value},
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      } finally {
        await snapshot.close();
      }

      final result = await validateBackupFile(target);
      if (!result.isValid ||
          result.schemaVersion != AppDatabase.schemaVersion) {
        throw StateError(
            'Could not create a valid SQLite backup. Please try again.');
      }
      final checksum = await sha256.bind(target.openRead()).single;
      AppLogger.i(
        'Validated SQLite backup, ${await target.length()} bytes, SHA-256 $checksum',
        tag: 'BackupService',
      );
      return target;
    });
  }

  Future<void> _recoverSnapshotCategories(Database snapshot) async {
    await snapshot.transaction((txn) async {
      // Restore only missing category IDs on the copy. Financial rows keep the
      // original references and amounts. Missing accounts require investigation.
      await txn.execute('''
        INSERT INTO category (id, name, icon, color)
        SELECT missing.id, 'Recovered category ' || missing.id, 'category', '757575'
        FROM (
          SELECT category_id AS id FROM transaction_log
          UNION SELECT subcategory_id FROM transaction_log WHERE subcategory_id IS NOT NULL
          UNION SELECT category_id FROM budget
        ) AS missing
        LEFT JOIN category ON category.id = missing.id
        WHERE category.id IS NULL
      ''');
    });
  }

  /// A backup file leaves the device unprotected, so on the copy only (never the live ledger)
  /// the PIN verifiers are blanked and the Get Help contact details removed. A restore keeps
  /// the PIN profiles of the device it runs on (audit v2 No. 17, 116).
  Future<void> _removePrivateDataFromSnapshot(Database snapshot) async {
    await snapshot.transaction((txn) async {
      final tables = (await txn.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
          .map((row) => row['name']).toSet();
      if (tables.contains('user_profile')) await txn.update('user_profile', {'pin_hash': ''});
      if (!tables.contains('diagnostic_profile')) return;
      for (final row in await txn.query('diagnostic_profile', columns: ['id', 'profile_json'])) {
        final scrubbed = _withoutContactDetails(row['profile_json']);
        if (scrubbed != row['profile_json']) {
          await txn.update('diagnostic_profile', {'profile_json': scrubbed},
              where: 'id = ?', whereArgs: [row['id']]);
        }
      }
    });
  }

  String _sqliteBackupName() {
    final timestamp = DateTime.now()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll('T', '_')
        .replaceAll(':', '-');
    return 'MoneyManager_Backup_$timestamp.db';
  }

  Future<bool> saveSqliteBackup() => _withExport((scratch) async {
        final name = _sqliteBackupName();
        final file =
            await createSqliteSnapshot(File(p.join(scratch.path, name)));
        final output = await _exportStage(
            'document_picker',
            'Unable to write to the selected destination. Choose another location.',
            () async => FilePicker.platform.saveFile(
                  dialogTitle: 'Save Database Backup',
                  fileName: name,
                  bytes: await file.readAsBytes(),
                ));
        return output != null;
      });

  Future<bool> backupToLocal(String format) => _withExport((scratch) async {
        final File file;
        if (format == 'sqlite') {
          file = await createSqliteSnapshot(
              File(p.join(scratch.path, _sqliteBackupName())));
        } else if (format == 'json' || format == 'csv') {
          file = File(p.join(scratch.path, 'money_manager_backup.$format'));
          await file.writeAsString(
            format == 'json'
                ? await _readCopy(scratch, _serializeJson)
                : await _readCopy(scratch, _serializeCsv),
          );
        } else {
          return false;
        }
        final result = await _exportStage(
            'share',
            'Unable to open the share sheet. Try Save File instead.',
            () => Share.shareXFiles(
                  [
                    XFile(file.path,
                        mimeType: format == 'sqlite'
                            ? 'application/vnd.sqlite3'
                            : 'text/$format')
                  ],
                  subject: 'Money Manager Backup (${format.toUpperCase()})',
                ));
        if (result.status == ShareResultStatus.unavailable) {
          throw const BackupExportException('The share result is unavailable. Use Save File to confirm an export.');
        }
        return result.status == ShareResultStatus.success;
      });

  /// Validates candidate backup file.
  Future<BackupValidationResult> validateBackupFile(File candidateFile) async {
    try {
      if (!await candidateFile.exists()) {
        return const BackupValidationResult(
          isValid: false,
          errorMessage: 'Backup file does not exist.',
        );
      }

      final fileSize = await candidateFile.length();
      if (fileSize < 100) {
        return const BackupValidationResult(
          isValid: false,
          errorMessage: 'Selected file is not a valid SQLite database (file is empty or too small).',
        );
      }

      // Check SQLite header magic bytes
      final raf = await candidateFile.open(mode: FileMode.read);
      final headerBytes = await raf.read(16);
      await raf.close();

      final magic = utf8.decode(headerBytes.sublist(0, 15), allowMalformed: true);
      if (magic != 'SQLite format 3' || headerBytes[15] != 0) {
        return const BackupValidationResult(
          isValid: false,
          errorMessage: 'Selected file is not a valid SQLite database.',
        );
      }

      // Open read-only to inspect schema and user_version
      final db = await databaseFactory.openDatabase(
        candidateFile.path,
        options: OpenDatabaseOptions(readOnly: true),
      );
      try {
        final quickCheck = await db.rawQuery('PRAGMA quick_check');
        final isOk = quickCheck.isNotEmpty && quickCheck.first.values.first == 'ok';
        if (!isOk) {
          return const BackupValidationResult(
            isValid: false,
            errorMessage: 'Database integrity check failed.',
          );
        }

        final versionResult = await db.rawQuery('PRAGMA user_version');
        final int userVersion = Sqflite.firstIntValue(versionResult) ?? 0;

        if (userVersion > AppDatabase.schemaVersion) {
          return BackupValidationResult(
            isValid: false,
            schemaVersion: userVersion,
            errorMessage: 'Backup was created by a newer version of Money Manager (v$userVersion). Current app supports up to v${AppDatabase.schemaVersion}. Please update the application.',
          );
        }

        final tablesResult = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
        final tableNames = tablesResult.map((r) => r['name'] as String).toSet();

        if (!tableNames.contains('account') || !tableNames.contains('transaction_log') || !tableNames.contains('category')) {
          return const BackupValidationResult(
            isValid: false,
            errorMessage: 'Database is missing essential financial tables (account, transaction_log, category).',
          );
        }

        final accountCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM account')) ?? 0;
        final txCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM transaction_log')) ?? 0;

        return BackupValidationResult(
          isValid: true,
          schemaVersion: userVersion,
          accountCount: accountCount,
          transactionCount: txCount,
        );
      } finally {
        await db.close();
      }
    } catch (e) {
      AppLogger.w('Backup validation failed (${e.runtimeType})', tag: 'BackupService');
      return const BackupValidationResult(
        isValid: false,
        errorMessage: 'The selected file could not be read as a Money Manager backup.',
      );
    }
  }

  /// The ledger as it was before the last successful restore.
  Future<File> preRestoreFile() async => File(p.join(
      (await getApplicationDocumentsDirectory()).path, 'pre_restore_backup.db'));

  /// The file picker shows every file, so a .db backup is often chosen under JSON, or the other
  /// way round. Both replace the same data, so the file is read as what it is.
  static Future<String> _formatOf(File file, String chosen) async {
    if (chosen == 'csv' || !await file.exists()) return chosen;
    final start = String.fromCharCodes(await file.openRead(0, 16).expand((bytes) => bytes).toList());
    if (start.startsWith('SQLite format 3')) return 'sqlite';
    return chosen == 'sqlite' && start.trimLeft().startsWith('{') ? 'json' : chosen;
  }

  /// Full 5-step restoration pipeline.
  Future<RestoreResult> restoreFromFile(File backupFile,
      {String format = 'sqlite', ConfirmNewAccounts? confirmNewAccounts}) async {
    format = await _formatOf(backupFile, format);
    if (format != 'sqlite') {
      File? pending;
      try {
        final content = await backupFile.readAsString();
        if (format != 'json' && format != 'csv') {
          throw FormatException('Unsupported backup format: $format.');
        }
        File? keep;
        final source = await AppDatabase.instance.existingDatabasePath();
        if (await File(source).exists()) {
          keep = await preRestoreFile();
          pending = File('${keep.path}.pending');
          if (await pending.exists()) await pending.delete();
          await _copyExistingLedger(pending);
        }
        if (format == 'json') {
          await importDataFromJson(content);
        } else {
          try {
            await importDataFromCsv(content);
          } on MissingAccountsException catch (e) {
            if (confirmNewAccounts == null || !await confirmNewAccounts(e.names)) rethrow;
            await importDataFromCsv(content, createAccounts: true);
          }
        }
        // Replaces the older copy only once the import has succeeded.
        if (keep != null) await pending!.rename(keep.path);
        final db = await AppDatabase.instance.database;
        Future<int> count(String table) async =>
            Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table')) ?? 0;
        return RestoreResult(
          success: true,
          message: 'Data restored successfully.',
          restoredAccounts: await count('account'),
          restoredTransactions: await count('transaction_log'),
        );
      } catch (e, stack) {
        AppLogger.w('Restore from a $format file failed (${e.runtimeType})', tag: 'BackupService');
        AppLogger.d(stack.toString(), tag: 'BackupService');
        return RestoreResult(
          success: false,
          message: 'Restore failed.',
          errorMessage: switch (e) {
            BackupRestoreException(:final message) => message,
            FormatException(:final message) => message,
            BackupExportException(:final message) => message,
            FileSystemException() =>
              'This file is not a ${format.toUpperCase()} backup, or it could not be read. Your data is unchanged.',
            _ => 'The file could not be restored. Your data is unchanged.',
          },
        );
      } finally {
        if (pending != null && await pending.exists()) await pending.delete();
      }
    }

    final dbFolder = await getApplicationDocumentsDirectory();
    final localDbPath = p.join(dbFolder.path, 'money_manager.db');
    final activeDbFile = File(localDbPath);
    final scratch = await dbFolder.createTemp('restore_');
    final safetyBackupFile = File(p.join(scratch.path, 'previous.db'));
    final stageDbFile = File(p.join(scratch.path, 'staged.db'));
    var retainRecoveryCopy = false;
    Database? staged;

    try {
      // -------------------------------------------------------------
      // Step 1: Validate the backup
      // -------------------------------------------------------------
      final validation = await validateBackupFile(backupFile);
      if (!validation.isValid) {
        return RestoreResult(
          success: false,
          message: 'Validation failed',
          errorMessage: validation.errorMessage ?? 'Invalid database file.',
        );
      }

      await backupFile.copy(stageDbFile.path);

      final stageDb = staged = await openDatabase(
        stageDbFile.path,
        version: AppDatabase.schemaVersion,
        onUpgrade: AppDatabase.instance.upgradeDatabase,
      );

      final quickCheck = await stageDb.rawQuery('PRAGMA quick_check');
      final isOk = quickCheck.isNotEmpty && quickCheck.first.values.first == 'ok';
      if (!isOk) {
        throw Exception('Integrity check failed on staged migrated database.');
      }

      // Backups carry financial data. Device-local PIN hashes and their
      // secure-storage salts must stay paired on the device doing the restore.
      final deviceDb = await AppDatabase.instance.database;
      final deviceProfiles = await deviceDb.query('user_profile');
      await stageDb.transaction((txn) async {
        final sourceProfiles = await txn.query('user_profile');
        final diagnosticTable = await txn.query(
          'sqlite_master',
          where: "type = 'table' AND name = 'diagnostic_profile'",
        );
        if (diagnosticTable.isNotEmpty) {
          final diagnostics = _restoreDiagnosticOwners(
            await txn.query('diagnostic_profile'),
            sourceProfiles,
            deviceProfiles,
          );
          for (final row in diagnostics) {
            await txn.update(
              'diagnostic_profile',
              {'user_profile_id': row['user_profile_id']},
              where: 'id = ?',
              whereArgs: [row['id']],
            );
          }
        }
        await txn.delete('user_profile');
        for (final profile in deviceProfiles) {
          await txn.insert('user_profile', {...profile, ..._ledgerCurrencyOf(sourceProfiles)});
        }
        // Report files and profile numbers belong to the device that wrote the backup. The
        // list is rebuilt here, so it shows only reports that can be opened (audit v2 No. 90).
        for (final table in const ['report_history', 'monthly_report_catalog']) {
          if ((await txn.rawQuery('PRAGMA table_info($table)')).isNotEmpty) await txn.delete(table);
        }
      });

      // Reconcile and audit all balances
      await AppDatabase.instance.recalculateAllBalances(stageDb);

      final accounts = await stageDb.query('account');
      final txCount = Sqflite.firstIntValue(await stageDb.rawQuery('SELECT COUNT(*) FROM transaction_log')) ?? 0;

      final balanceSummaries = accounts.map((acc) {
        final name = acc['name'] as String;
        final balance = (acc['balance'] as num).toDouble();
        return '$name: ${CurrencyFormatter.symbol}$balance';
      }).toList();

      final stageCheckpoint = await stageDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (stageCheckpoint.single['busy'] != 0) {
        throw StateError('Could not checkpoint the restored database.');
      }
      await stageDb.close();
      staged = null;

      await AppDatabase.instance.replaceDatabaseFile(() async {
        final wal = File('$localDbPath-wal');
        if (await wal.exists() && await wal.length() > 0) {
          throw StateError('The active database still has uncommitted WAL data.');
        }
        if (await wal.exists()) await wal.delete();
        final shm = File('$localDbPath-shm');
        if (await shm.exists()) await shm.delete();

        await activeDbFile.copy(safetyBackupFile.path);
        // Both files are on the same volume. Android replaces the file atomically.
        await stageDbFile.rename(localDbPath);
        try {
          final restored = await openDatabase(localDbPath, readOnly: true);
          try {
            if (!await AppDatabase.instance.verifyIntegrity(restored)) {
              throw StateError('The installed database failed its integrity check.');
            }
          } finally {
            await restored.close();
          }
        } catch (_) {
          retainRecoveryCopy = true;
          await safetyBackupFile.rename(localDbPath);
          retainRecoveryCopy = false;
          rethrow;
        }
      });

      try {
        await safetyBackupFile.rename((await preRestoreFile()).path);
      } catch (e) {
        retainRecoveryCopy = true;
        AppLogger.w('Previous data stays in the restore folder', error: e, tag: 'BackupService');
      }

      return RestoreResult(
        success: true,
        message: 'Database restored and balances reconciled successfully.',
        restoredAccounts: accounts.length,
        restoredTransactions: txCount,
        balanceSummaries: balanceSummaries,
      );
    } catch (e, stack) {
      AppLogger.e('Error during database restore', error: e, stackTrace: stack, tag: 'BackupService');

      return RestoreResult(
        success: false,
        message: 'Restore operation failed.',
        errorMessage: retainRecoveryCopy
            ? 'The restore stopped part-way. A copy of your data is kept on this phone. Please do not remove the app.'
            : e is FormatException
                ? e.message
                : 'The file could not be restored. Your data is unchanged.',
      );
    } finally {
      try {
        await staged?.close();
        if (!retainRecoveryCopy) await scratch.delete(recursive: true);
      } catch (e) {
        AppLogger.w('Could not clean up restore files', error: e, tag: 'BackupService');
      }
    }
  }

  Future<RestoreResult> restoreFromLocalWithResult(String format,
      {ConfirmNewAccounts? confirmNewAccounts}) async {
    try {
      final pickerResult = await FilePicker.platform.pickFiles(type: FileType.any);

      if (pickerResult == null || pickerResult.files.isEmpty) {
        return const RestoreResult(
          success: false,
          message: 'Restore cancelled',
          errorMessage: 'No file was selected.',
        );
      }

      final path = pickerResult.files.single.path;
      if (path == null) {
        return const RestoreResult(
          success: false,
          message: 'Restore failed',
          errorMessage: 'Unable to read selected file.',
        );
      }

      return await restoreFromFile(File(path), format: format, confirmNewAccounts: confirmNewAccounts);
    } catch (e) {
      AppLogger.e('Restore failed (${e.runtimeType})', tag: 'BackupService');
      return const RestoreResult(
        success: false,
        message: 'Restore error',
        errorMessage: 'The file could not be restored. Your data is unchanged.',
      );
    } finally {
      // The picker leaves a copy of the chosen file in the app cache.
      try {
        await FilePicker.platform.clearTemporaryFiles();
      } catch (e) {
        AppLogger.d('Picker cache not cleared: $e', tag: 'BackupService');
      }
    }
  }

  Future<bool> restoreFromLocal(String format) async {
    final result = await restoreFromLocalWithResult(format);
    return result.success;
  }

  // --- High-Level Google Drive Backup & Restore Entry Points ---

  Future<bool> backupToGoogleDrive(String format) =>
      _withExport((scratch) async {
        if (format == 'sqlite') {
          const name = 'money_manager_backup.db';
          final snapshot =
              await createSqliteSnapshot(File(p.join(scratch.path, name)));
          return _exportStage(
              'drive_upload',
              'Unable to upload the backup to Google Drive.',
              () => backupFileToDrive(snapshot, name));
        }
        if (format != 'json' && format != 'csv') return false;
        final name = 'money_manager_backup.$format';
        final file = File(p.join(scratch.path, name));
        await file.writeAsString(
          format == 'json' ? await _readCopy(scratch, _serializeJson) : await _readCopy(scratch, _serializeCsv),
        );
        return _exportStage(
            'drive_upload',
            'Unable to upload the backup to Google Drive.',
            () => backupFileToDrive(file, name));
      });

  Future<RestoreResult> restoreFromGoogleDriveWithResult(String format,
      {ConfirmNewAccounts? confirmNewAccounts}) async {
    if (!const ['sqlite', 'json', 'csv'].contains(format)) {
      return const RestoreResult(
        success: false,
        message: 'Invalid format',
        errorMessage: 'Unsupported backup format.',
      );
    }
    File? downloaded;
    try {
      final name = 'money_manager_backup.${format == 'sqlite' ? 'db' : format}';
      final tempDir = await getTemporaryDirectory();
      downloaded = File(p.join(tempDir.path, 'downloaded_$name'));
      if (!await restoreFileFromDrive(name, downloaded)) {
        return const RestoreResult(
          success: false,
          message: 'Restore failed',
          errorMessage: 'Could not download backup from Google Drive.',
        );
      }
      return await restoreFromFile(downloaded, format: format, confirmNewAccounts: confirmNewAccounts);
    } catch (e) {
      AppLogger.e('Restore failed (${e.runtimeType})', tag: 'BackupService');
      return const RestoreResult(
        success: false,
        message: 'Restore error',
        errorMessage: 'The file could not be restored. Your data is unchanged.',
      );
    } finally {
      if (downloaded != null && await downloaded.exists()) await downloaded.delete();
    }
  }

  Future<bool> restoreFromGoogleDrive(String format) async {
    final result = await restoreFromGoogleDriveWithResult(format);
    return result.success;
  }
}
