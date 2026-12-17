import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/account.dart';
import '../models/transaction.dart';
import '../models/category.dart';
import '../models/user_profile.dart';
import '../core/utils/share_code_encoder.dart';
import '../core/utils/encryption_service.dart';
import '../core/database/database.dart';
import '../core/finance/ledger_rules.dart';
import 'accounts_provider.dart';
import 'transactions_provider.dart';
import 'categories_provider.dart';
import 'auth_provider.dart';
import '../core/sync/sync_client.dart';
import '../core/sync/snapshot_transport.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../core/utils/app_logger.dart';

String _encryptSnapshot((String, String, String) input) =>
    EncryptionService.instance.encrypt(input.$1, input.$2, input.$3);

String _decryptSnapshot((String, String, String) input) =>
    EncryptionService.instance.decrypt(input.$1, input.$2, input.$3);

class PartnerTransaction {
  final String title;
  final double amount;
  final String type;
  final DateTime date;
  final String? note;
  final String recurrence;
  final String accountName;
  final String categoryName;
  final String categoryIcon;
  final String categoryColor;

  PartnerTransaction({
    required this.title,
    required this.amount,
    required this.type,
    required this.date,
    this.note,
    required this.recurrence,
    required this.accountName,
    required this.categoryName,
    required this.categoryIcon,
    required this.categoryColor,
  });

  Map<String, dynamic> toMap() {
    return {
      'title': title,
      'amount': amount,
      'type': type,
      'date': date.toIso8601String(),
      'note': note,
      'recurrence': recurrence,
      'accountName': accountName,
      'categoryName': categoryName,
      'categoryIcon': categoryIcon,
      'categoryColor': categoryColor,
    };
  }

  factory PartnerTransaction.fromMap(Map<String, dynamic> map) {
    String txType = map['type'] as String? ?? 'expense';
    if (map['y'] != null) {
      final y = map['y'] as String;
      txType = y == 'i' ? 'income' : (y == 'e' ? 'expense' : 'transfer');
    }
    
    String rec = map['recurrence'] as String? ?? 'none';
    if (map['r'] != null) {
      final r = map['r'] as String;
      rec = r == 'n' ? 'none' : (r == 'd' ? 'daily' : (r == 'w' ? 'weekly' : (r == 'm' ? 'monthly' : (r == 'y' ? 'yearly' : 'none'))));
    }

    double rawAmount = (map['a'] as num?)?.toDouble() ?? (map['amount'] as num?)?.toDouble() ?? 0.0;
    // Validate amount bounds
    if (rawAmount.isNaN || rawAmount.isInfinite || rawAmount < 0) {
      rawAmount = 0.0;
    }

    DateTime parsedDate = DateTime.now();
    try {
      final dateStr = map['d'] as String? ?? map['date'] as String?;
      if (dateStr != null && dateStr.isNotEmpty) {
        parsedDate = DateTime.parse(dateStr);
      }
    } catch (_) {
      parsedDate = DateTime.now();
    }

    return PartnerTransaction(
      title: (map['t'] as String? ?? map['title'] as String? ?? '').trim(),
      amount: rawAmount,
      type: txType,
      date: parsedDate,
      note: map['n'] as String? ?? map['note'] as String?,
      recurrence: rec,
      accountName: (map['ac'] as String? ?? map['accountName'] as String? ?? 'Account').trim(),
      categoryName: (map['c'] as String? ?? map['categoryName'] as String? ?? 'Other').trim(),
      categoryIcon: map['categoryIcon'] as String? ?? 'category',
      categoryColor: map['categoryColor'] as String? ?? '757575',
    );
  }
}

class ConflictRecord {
  final String type; // 'account' or 'transaction'
  final String name;
  final Map<String, dynamic> localData;
  final Map<String, dynamic> partnerData;

  ConflictRecord({
    required this.type,
    required this.name,
    required this.localData,
    required this.partnerData,
  });

  Map<String, dynamic> toMap() {
    return {
      'type': type,
      'name': name,
      'localData': localData,
      'partnerData': partnerData,
    };
  }

  factory ConflictRecord.fromMap(Map<String, dynamic> map) {
    return ConflictRecord(
      type: map['type'] as String,
      name: map['name'] as String,
      localData: Map<String, dynamic>.from(map['localData'] as Map),
      partnerData: Map<String, dynamic>.from(map['partnerData'] as Map),
    );
  }
}

class PartnerSyncState {
  final bool isConnected;
  final String roomCode;
  final String mySlot; // 'A' or 'B'
  final String webAppUrl;
  final String partnerName;
  final String partnerCurrency;
  final String partnerTheme;
  final List<Account> partnerAccounts;
  final List<PartnerTransaction> partnerTransactions;
  final bool isSyncing;
  final DateTime? lastSyncTime;
  final String? errorMessage;
  final String? syncPassword;
  final String? syncSalt;
  final bool partnerAuthenticated;
  final List<ConflictRecord> conflicts;
  final int partnerVersion; // For incremental sync
  /// "room:milliseconds" of the newest dated snapshot accepted from the partner.
  final String? partnerSnapshotStamp;
  final double syncProgress; // 0.0 to 1.0
  final String? syncStatusMessage;

  PartnerSyncState({
    required this.isConnected,
    required this.roomCode,
    required this.mySlot,
    required this.webAppUrl,
    required this.partnerName,
    required this.partnerCurrency,
    this.partnerTheme = 'dark',
    required this.partnerAccounts,
    required this.partnerTransactions,
    this.isSyncing = false,
    this.lastSyncTime,
    this.errorMessage,
    this.syncPassword,
    this.syncSalt,
    this.partnerAuthenticated = false,
    this.conflicts = const [],
    this.partnerVersion = 0,
    this.partnerSnapshotStamp,
    this.syncProgress = 0.0,
    this.syncStatusMessage,
  });

  PartnerSyncState copyWith({
    bool? isConnected,
    String? roomCode,
    String? mySlot,
    String? webAppUrl,
    String? partnerName,
    String? partnerCurrency,
    String? partnerTheme,
    List<Account>? partnerAccounts,
    List<PartnerTransaction>? partnerTransactions,
    bool? isSyncing,
    DateTime? lastSyncTime,
    String? errorMessage,
    String? syncPassword,
    String? syncSalt,
    bool? partnerAuthenticated,
    List<ConflictRecord>? conflicts,
    int? partnerVersion,
    String? partnerSnapshotStamp,
    double? syncProgress,
    String? syncStatusMessage,
  }) {
    return PartnerSyncState(
      isConnected: isConnected ?? this.isConnected,
      roomCode: roomCode ?? this.roomCode,
      mySlot: mySlot ?? this.mySlot,
      webAppUrl: webAppUrl ?? this.webAppUrl,
      partnerName: partnerName ?? this.partnerName,
      partnerCurrency: partnerCurrency ?? this.partnerCurrency,
      partnerTheme: partnerTheme ?? this.partnerTheme,
      partnerAccounts: partnerAccounts ?? this.partnerAccounts,
      partnerTransactions: partnerTransactions ?? this.partnerTransactions,
      isSyncing: isSyncing ?? this.isSyncing,
      lastSyncTime: lastSyncTime ?? this.lastSyncTime,
      errorMessage: errorMessage,
      syncPassword: syncPassword ?? this.syncPassword,
      syncSalt: syncSalt ?? this.syncSalt,
      partnerAuthenticated: partnerAuthenticated ?? this.partnerAuthenticated,
      conflicts: conflicts ?? this.conflicts,
      partnerVersion: partnerVersion ?? this.partnerVersion,
      partnerSnapshotStamp: partnerSnapshotStamp ?? this.partnerSnapshotStamp,
      syncProgress: syncProgress ?? this.syncProgress,
      syncStatusMessage: syncStatusMessage ?? this.syncStatusMessage,
    );
  }
}

/// Everything a partner receives, before it is encrypted. Only shared accounts,
/// and only their transactions that are not private (nor part of a private split).
@visibleForTesting
Map<String, dynamic> buildPartnerPayload({
  required UserProfile? profile,
  required List<Account> accounts,
  required List<Transaction> transactions,
  required List<Category> categories,
  required DateTime sentAt,
}) {
  final sharedAccounts = accounts.where((account) => account.isShared && !account.isArchived).toList();
  final sharedAccountIds = sharedAccounts.map((a) => a.id).toSet();
  final categoryMap = {for (var c in categories) c.id: c};
  final accountNames = {for (var a in accounts) a.id: a.name};
  final privateIds = {for (final tx in transactions) if (tx.isPrivate) tx.id};

  // Shared ledger rules: a split parent is replaced by its parts (same total,
  // right categories) and a card payment travels as an internal move.
  final splitParents = LedgerRules.splitParentIds(transactions.map((t) => t.parentId));
  final sharedTxs = (List<Transaction>.from(transactions)
        ..sort((a, b) => b.date.compareTo(a.date)))
      .where((tx) {
    final destination = tx.effectiveDestinationAccountId;
    return !splitParents.contains(tx.id) &&
        !tx.isPrivate &&
        !(tx.parentId != null && privateIds.contains(tx.parentId)) &&
        sharedAccountIds.contains(tx.accountId) &&
        (destination == null || sharedAccountIds.contains(destination));
  });

  return {
    'sent_at': sentAt.millisecondsSinceEpoch,
    'profile': {
      'name': profile?.name ?? 'Partner',
      'currency': profile?.preferredCurrency ?? 'USD',
      'theme_preference': profile?.themePreference ?? 'dark',
    },
    'accounts': sharedAccounts.map((a) => a.toMap()..['pending_payment'] = a.pendingPayment).toList(),
    'transactions': [
      for (final tx in sharedTxs)
        {
          't': tx.title,
          'a': tx.amount,
          'y': tx.type == 'income' ? 'i' : (tx.type == 'expense' && tx.effectiveDestinationAccountId == null ? 'e' : 'f'),
          'd': tx.date.toIso8601String().substring(0, 10),
          'n': tx.note,
          'r': tx.recurrence == 'none' ? 'n' : (tx.recurrence == 'daily' ? 'd' : (tx.recurrence == 'weekly' ? 'w' : (tx.recurrence == 'monthly' ? 'm' : 'y'))),
          'ac': accountNames[tx.accountId] ?? 'Account',
          'c': categoryMap[tx.categoryId]?.name ?? 'Other',
        },
    ],
  };
}

/// The send time travels inside the encrypted snapshot, so the server cannot
/// change it. Returns the stamp to remember, or throws if [sentAt] is older
/// than what this room has already shown. Undated snapshots from older app
/// versions are accepted until the partner has sent a dated one.
@visibleForTesting
String? acceptPartnerSnapshotStamp(String? stored, String room, Object? sentAt) {
  final prefix = '$room:';
  final last = stored != null && stored.startsWith(prefix)
      ? int.tryParse(stored.substring(prefix.length))
      : null;
  if (sentAt is! int) {
    if (last == null) return null;
    throw const FormatException(
        'This partner snapshot has no send time, but newer ones have been received. It was not applied. Ask your partner to update the app and sync again.');
  }
  if (last != null && sentAt < last) {
    throw const FormatException(
        'This partner snapshot is older than the one already received, so it was not applied. Ask your partner to sync again, and check the date on both phones.');
  }
  return '$prefix$sentAt';
}

/// A self-hosted sync server needs a token on every read and write of a room.
/// Both partners must derive the same one: the first request carrying it, which
/// may be the host polling for the guest, registers it for that key.
@visibleForTesting
Uri selfHostedSyncEndpoint(String webAppUrl, String room, String? password) {
  final uri = Uri.parse(webAppUrl);
  if (uri.host == 'script.google.com' || password == null || password.isEmpty) {
    return uri;
  }
  final token = Hmac(sha256, utf8.encode(password))
      .convert(utf8.encode('money-manager:self-hosted-v1:$room'))
      .toString();
  return uri.replace(queryParameters: {...uri.queryParameters, 'auth_token': token});
}

class PartnerSyncNotifier extends StateNotifier<PartnerSyncState> {
  final Ref _ref;
  Timer? _syncTimer;
  final _credentials = const FlutterSecureStorage();
  bool get _usesSnapshotV3 => state.roomCode.length == 24;
  SnapshotTransport get _snapshotTransport => SnapshotTransport(
    Uri.parse(state.webAppUrl), state.roomCode, state.syncPassword!,
  );

  String _cleanExceptionMessage(dynamic error) {
    final msg = error.toString();
    return msg.replaceFirst(RegExp(r'^([a-zA-Z]*Exception|[a-zA-Z]*Error):\s*'), '');
  }

  PartnerSyncNotifier(this._ref)
      : super(PartnerSyncState(
          isConnected: false,
          roomCode: '',
          mySlot: '',
          webAppUrl: '',
          partnerName: '',
          partnerCurrency: 'USD',
          partnerAccounts: [],
          partnerTransactions: [],
        )) {
    _loadStateLocally();
  }

  Future<File> get _stateFile async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/partner_sync_state.json');
  }

  Future<void> _saveStateLocally() async {
    try {
      final file = await _stateFile;
      final jsonStr = jsonEncode({
        'isConnected': state.isConnected,
        'roomCode': state.roomCode,
        'mySlot': state.mySlot,
        'webAppUrl': state.webAppUrl,
        'partnerName': state.partnerName,
        'partnerCurrency': state.partnerCurrency,
        'partnerTheme': state.partnerTheme,
        'partnerAccounts': state.partnerAccounts.map((a) => a.toMap()..['pending_payment'] = a.pendingPayment).toList(),
        'partnerTransactions': state.partnerTransactions.map((t) => t.toMap()).toList(),
        'lastSyncTime': state.lastSyncTime?.toIso8601String(),
        'partnerAuthenticated': state.partnerAuthenticated,
        'conflicts': state.conflicts.map((c) => c.toMap()).toList(),
        'partnerVersion': state.partnerVersion,
        'partnerSnapshotStamp': state.partnerSnapshotStamp,
      });
      if (state.syncPassword != null && state.syncPassword!.isNotEmpty) {
        await _credentials.write(key: 'partner-room-${state.roomCode}',
          value: jsonEncode([state.syncPassword, state.syncSalt]));
      }
      final pending = await File('${file.path}.tmp').writeAsString(jsonStr, flush: true);
      await pending.rename(file.path);
    } catch (e) {
      AppLogger.w('Could not save partner sync state.', tag: 'PartnerSync');
    }
  }

  Future<void> _loadStateLocally() async {
    try {
      final file = await _stateFile;
      if (await file.exists()) {
        final jsonStr = await file.readAsString();
        final data = jsonDecode(jsonStr) as Map<String, dynamic>;

        final accountsList = (data['partnerAccounts'] as List? ?? [])
            .map((a) => Account.fromMap(a as Map<String, dynamic>))
            .toList();

        final txList = (data['partnerTransactions'] as List? ?? [])
            .map((t) => PartnerTransaction.fromMap(t as Map<String, dynamic>))
            .toList();

        final room = data['roomCode'] as String? ?? '';
        final stored = room.isEmpty ? null : await _credentials.read(key: 'partner-room-$room');
        final credentials = stored == null ? null : jsonDecode(stored) as List<dynamic>;
        if (!mounted || state.isConnected || state.isSyncing) return;
        state = PartnerSyncState(
          isConnected: data['isConnected'] as bool? ?? false,
          roomCode: data['roomCode'] as String? ?? '',
          mySlot: data['mySlot'] as String? ?? '',
          webAppUrl: data['webAppUrl'] as String? ?? '',
          partnerName: data['partnerName'] as String? ?? '',
          partnerCurrency: data['partnerCurrency'] as String? ?? 'USD',
          partnerTheme: data['partnerTheme'] as String? ?? 'dark',
          partnerAccounts: accountsList.where((account) => !account.isArchived).toList(),
          partnerTransactions: txList,
          lastSyncTime: data['lastSyncTime'] != null
              ? DateTime.tryParse(data['lastSyncTime'] as String)
              : null,
          syncPassword: (credentials?[0] ?? data['syncPassword']) as String?,
          syncSalt: (credentials?[1] ?? data['syncSalt']) as String?,
          partnerAuthenticated: data['partnerAuthenticated'] == true,
          partnerVersion: data['partnerVersion'] as int? ?? 0,
          partnerSnapshotStamp: data['partnerSnapshotStamp'] as String?,
        );

        if (state.isConnected) {
          _startSyncTimer();
          if (stored == null && data['syncPassword'] != null) await _saveStateLocally();
        }
      }
    } catch (e) {
      AppLogger.w('Could not load partner sync state.', tag: 'PartnerSync');
    }
  }

  void _startSyncTimer() {
    _syncTimer?.cancel();
    if (!state.isConnected) return;

    // HOST (slot A) waiting for partner: start a lightweight polling timer.
    // Every 10 seconds, make ONE GET request to check if partner's data key
    // exists on GAS. No uploading — host data was already uploaded once.
    // When partner's data appears, trigger a full sync and transition to dashboard.
    if (state.mySlot == 'A' && state.partnerName == 'Waiting...') {
      AppLogger.i('Host waiting — polling every 10s for partner join.', tag: 'PartnerSync');
      var checking = false;
      _syncTimer = Timer.periodic(const Duration(seconds: 10), (timer) async {
        if (!state.isConnected) { timer.cancel(); return; }
        if (state.partnerName != 'Waiting...') { timer.cancel(); return; }
        if (checking || state.isSyncing) return;
        checking = true;
        try {
          final snapshot = await _pollPartnerSnapshot();
          if (snapshot != null && mounted && timer.isActive && !state.isSyncing) {
            await _sync(partnerSnapshot: snapshot);
          }
        } finally {
          checking = false;
        }
      });
      return;
    }

    // Both connected — manual sync only (no auto-polling floods GAS).
    AppLogger.i('Both partners connected — manual sync available.', tag: 'PartnerSync');
  }

  Future<String?> _pollPartnerSnapshot() async {
    try {
      if (_usesSnapshotV3) return await _snapshotTransport.download('B');
      final response = await http.get(_snapshotUri(state.mySlot == 'A' ? 'B' : 'A')).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return _parsePartnerResponse(response.body);
    } on FormatException catch (error) {
      if (mounted && state.isConnected && !state.isSyncing) {
        _stopSyncTimer();
        state = state.copyWith(errorMessage: error.message,
          syncStatusMessage: 'Retry required');
      }
    } catch (_) {
      AppLogger.w('Could not check for partner data. Will retry.', tag: 'PartnerSync');
    }
    return null;
  }

  void _stopSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<bool> _hasSnapshotV3(Uri endpoint) async =>
      await getPartnerCapability(endpoint, '3') == 'ok:snapshot-v3';

  Uri _setupEndpoint(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasFragment) {
      throw const FormatException('Enter a valid HTTPS Web App URL.');
    }
    if (uri.host == 'script.google.com' &&
        (uri.port != 443 ||
         !RegExp(r'^/(?:a/[^/]+/)?macros/s/[A-Za-z0-9_-]+/exec$').hasMatch(uri.path))) {
      throw const FormatException(
          'Copy the deployed Web App URL ending in /exec from Manage deployments.');
    }
    return uri;
  }

  Future<bool> _verifyCapability(Uri endpoint) async {
    final body = await getPartnerCapability(endpoint, '3');
    if (body == 'ok:snapshot-v3') return true;
    if (body == 'ok' || body == 'ok:post-v1') return false;
    throw const FormatException(
        'Unsupported or unexpected server response. Deploy the current Apps Script and retry.');
  }

  Future<bool> testConnection(String url) async {
    try {
      await _verifyCapability(_setupEndpoint(url));
      state = state.copyWith(errorMessage: null);
      return true;
    } catch (error) {
      final message = partnerDeploymentError(error);
      state = state.copyWith(errorMessage: 'Connection check — $message');
      return false;
    }
  }

  String _generateRandomKey(int length) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final rnd = Random.secure();
    return List.generate(length, (index) => chars[rnd.nextInt(chars.length)]).join();
  }

  Future<String?> generateInviteCode(String url) async {
    final previousState = state;
    final Uri endpoint;
    final bool version3;
    try {
      endpoint = _setupEndpoint(url);
      version3 = await _verifyCapability(endpoint);
    } catch (error) {
      final message = partnerDeploymentError(error);
      state = state.copyWith(errorMessage: 'Connection check — $message');
      return null;
    }
    final code = _generateRandomKey(version3 ? 24 : 6);
    final secretPassword = _generateRandomKey(16);
    final secretSalt = _generateRandomKey(16);
    if (version3) {
      try {
        await SnapshotTransport(endpoint, code, secretPassword).verifyHostSetup();
      } catch (error) {
        state = state.copyWith(errorMessage: partnerDeploymentError(error));
        return null;
      }
    }

    final invitePayload = {
      'url': url.trim(),
      'room': code,
      'slot': 'A',
      'password': secretPassword,
      'salt': secretSalt,
    };

    final inviteCode = ShareCodeEncoder.encode(invitePayload);

    state = PartnerSyncState(
      isConnected: true,
      roomCode: code,
      mySlot: 'A',
      webAppUrl: url.trim(),
      partnerName: 'Waiting...',
      partnerCurrency: 'USD',
      partnerAccounts: [],
      partnerTransactions: [],
      syncPassword: secretPassword,
      syncSalt: secretSalt,
    );

    // Publish the invite after the host snapshot is ready to download.
    if (!await syncNow()) {
      final error = state.errorMessage ?? 'Could not upload the first snapshot.';
      state = previousState.copyWith(errorMessage: error);
      return null;
    }

    _startSyncTimer();
    return inviteCode;
  }

  Future<bool> joinWithInviteCode(String inviteCode) async {
    if (state.isSyncing || state.isConnected) return false;
    try {
      if (inviteCode.length > 8192) throw const FormatException('Invitation code is too large.');
      state = state.copyWith(isSyncing: true, errorMessage: null);

      final invitePayload = ShareCodeEncoder.decode(inviteCode);
      final url = invitePayload['url'] as String? ?? '';
      final room = invitePayload['room'] as String? ?? '';
      final parentSlot = invitePayload['slot'] as String? ?? 'A';
      final syncPassword = invitePayload['password'] as String? ?? '';
      final syncSalt = invitePayload['salt'] as String? ?? '';

      if (url.isEmpty || !RegExp(r'^(?:[A-Za-z0-9]{6}|[A-Za-z0-9]{24})$').hasMatch(room) ||
          parentSlot != 'A' || syncPassword.isEmpty || syncSalt.isEmpty) {
        throw Exception('Invalid invite code parameters.');
      }

      // Guest joins as the opposite of the host's slot (e.g. if host is 'A', guest is 'B')
      final mySlot = parentSlot == 'A' ? 'B' : 'A';

      final isValid = await testConnection(url);
      if (!isValid) {
        throw Exception('Could not connect to the host spreadsheet script.');
      }

      if (room.length == 24 && !await _hasSnapshotV3(Uri.parse(url))) {
        throw StateError('The host must deploy the current Apps Script before this room can sync.');
      }

      state = PartnerSyncState(
        isConnected: true,
        roomCode: room,
        mySlot: mySlot,
        webAppUrl: url,
        partnerName: 'Connecting...',
        partnerCurrency: 'USD',
        partnerAccounts: [],
        partnerTransactions: [],
        syncPassword: syncPassword,
        syncSalt: syncSalt,
      );

      _startSyncTimer();
      // Keep the verified room attached even if transfer fails. The existing
      // Sync action can retry without asking the host to create a new room.
      await _saveStateLocally();
      return await syncNow();
    } catch (e) {
      final errorMsg = e is FormatException ? 'Invalid invitation or deployment response.' : _cleanExceptionMessage(e);
      state = state.copyWith(
        isSyncing: false,
        isConnected: false,
        errorMessage: errorMsg,
      );
      _stopSyncTimer();
      return false;
    }
  }

  Future<bool> syncNow({bool partnerJustJoined = false}) =>
      _sync(partnerJustJoined: partnerJustJoined);

  Future<bool> _sync({bool partnerJustJoined = false, String? partnerSnapshot}) async {
    if (!state.isConnected) return false;
    if (state.isSyncing) {
      debugPrint('[PartnerSync] Already syncing, skipping duplicate syncNow execution.');
      return false;
    }

    try {
      state = state.copyWith(
        isSyncing: true,
        errorMessage: null,
        syncProgress: 0.0,
        syncStatusMessage: 'Preparing sync payload...',
      );

      // An invite is published after the first host upload. The join poll only
      // needs to apply the guest snapshot it just fetched.
      final joining = state.mySlot == 'B' && state.lastSyncTime == null;
      // A guest must validate the host before publishing guest data.
      final initialHostPayload = joining ? await _downloadData() : null;
      if (joining && initialHostPayload == null) {
        throw StateError('The host snapshot is unavailable. Ask the host to sync, then retry.');
      }
      if (partnerSnapshot == null && !joining) {
        final localPayload = await _generateLocalPayload();
        await _uploadData(localPayload);
        await AppDatabase.clearSyncQueue();
      }

      // HOST waiting for partner: upload-only guard.
      // Skip if partnerJustJoined=true (called by polling timer after detecting partner data).
      if (partnerSnapshot == null && !partnerJustJoined && state.mySlot == 'A' && state.partnerName == 'Waiting...') {
        AppLogger.i('Host upload complete — waiting for partner to join.', tag: 'PartnerSync');
        state = state.copyWith(
          isSyncing: false,
          syncProgress: 1.0,
          syncStatusMessage: 'Your data is ready — waiting for partner to connect...',
        );
        await _saveStateLocally();
        if (mounted && !(_syncTimer?.isActive ?? false)) _startSyncTimer();
        return true;
      }

      // 2. Import partner data (supports incremental sync)
      final partnerDataStr = initialHostPayload ?? partnerSnapshot ?? await _downloadData();
      if (partnerDataStr != null) {
        state = state.copyWith(
          syncProgress: 0.75,
          syncStatusMessage: 'Verifying partner snapshot…',
        );

        final Map<String, dynamic> decodedEnvelope;
        try {
          decodedEnvelope = ShareCodeEncoder.decode(partnerDataStr);
        } catch (_) {
          throw const FormatException('Partner snapshot format is incomplete or corrupt. Ask your partner to sync again.');
        }
        var decoded = decodedEnvelope;
        final signature = decoded['signature'];
        final ciphertext = decoded['encrypted'];
        final password = state.syncPassword;
        final salt = state.syncSalt ?? 'default_salt';
        final partnerSlot = state.mySlot == 'A' ? 'B' : 'A';
        final sender = '${state.roomCode}__${partnerSlot}_data';
        final encryption = EncryptionService.instance;
        if (signature != null || state.partnerAuthenticated || password?.isNotEmpty == true || _usesSnapshotV3) {
          if (signature is! String ||
              ciphertext is! String ||
              password == null ||
              password.isEmpty ||
              !encryption.verifySyncSnapshot(ciphertext, password, sender, signature)) {
            throw const FormatException('Partner snapshot authentication failed.');
          }
        }
        if (ciphertext != null) {
          if (ciphertext is! String || password == null || password.isEmpty) {
            throw const FormatException('Missing keys to decrypt partner snapshot.');
          }
          final json = await compute(_decryptSnapshot, (ciphertext, password, salt));
          decoded = jsonDecode(json) as Map<String, dynamic>;
        }

        if (decoded['profile'] is! Map || decoded['accounts'] is! List || decoded['transactions'] is! List) {
          throw const FormatException('The partner snapshot is missing its required fields.');
        }
        final snapshotStamp = ciphertext == null
            ? null
            : acceptPartnerSnapshotStamp(state.partnerSnapshotStamp, state.roomCode, decoded['sent_at']);
        final profile = decoded['profile'] as Map<String, dynamic>? ?? {};
        final name = profile['name'] as String? ?? 'Partner';
        final currency = profile['currency'] as String? ?? 'USD';
        final partnerThemePref = profile['theme_preference'] as String? ?? 'dark';

        final accountsList = (decoded['accounts'] as List? ?? [])
            .map((a) => Account.fromMap(a as Map<String, dynamic>))
            .where((account) => !account.isArchived)
            .toList();

        final txList = (decoded['transactions'] as List? ?? [])
            .map((t) => PartnerTransaction.fromMap(t as Map<String, dynamic>))
            .toList();

        final partnerBudgets = (decoded['budgets'] as List?)
            ?.map((b) => Map<String, dynamic>.from(b as Map))
            .toList();

        final partnerPlanningMeta = (decoded['planning_meta'] as List?)
            ?.map((pm) => Map<String, dynamic>.from(pm as Map))
            .toList();

        state = state.copyWith(
          syncProgress: 0.85,
          syncStatusMessage: 'Applying verified partner data…',
        );

        if (joining) {
          final localPayload = await _generateLocalPayload();
          await _uploadData(localPayload);
          await AppDatabase.clearSyncQueue();
        }

        // 3. Apply verified data to the isolated partner view
        final oldPartnerTxs = state.partnerTransactions;
        final syncClient = SyncClient(_ref);
        await syncClient.reconcile(
          newPartnerAccounts: accountsList,
          newPartnerTransactions: txList,
          oldPartnerTransactions: oldPartnerTxs,
          partnerBudgets: partnerBudgets,
          partnerPlanningMeta: partnerPlanningMeta,
        );

        state = state.copyWith(
          partnerName: name,
          partnerCurrency: currency,
          partnerTheme: partnerThemePref,
          partnerAccounts: accountsList,
          partnerTransactions: txList,
          isSyncing: false,
          lastSyncTime: DateTime.now(),
          conflicts: const [],
          partnerVersion: state.partnerVersion + 1,
          partnerSnapshotStamp: snapshotStamp,
          partnerAuthenticated: signature != null,
          syncProgress: 1.0,
          syncStatusMessage: 'Sync completed successfully!',
        );
        if (state.partnerName != 'Waiting...') {
          _stopSyncTimer();
        }
      } else {
        throw StateError('No partner snapshot is available. Ask your partner to sync and retry.');
      }

      await _saveStateLocally();
      return true;
    } catch (e) {
      if (!mounted) return false;
      final errorMsg = e is FormatException ? e.message
          : e is StateError ? e.message : 'Partner transfer failed. Retry Sync.';
      state = state.copyWith(
        isSyncing: false,
        syncProgress: 0.0,
        syncStatusMessage: 'Retry required',
        errorMessage: 'Sync failed: $errorMsg',
      );
      return false;
    }
  }

  Future<void> resolveConflict(ConflictRecord conflict, bool keepLocal) async {
    // Legacy conflict records are display-only. Never copy a partner account
    // into the personal ledger, even when two names happen to match.
    state = state.copyWith(conflicts: const []);
    await _saveStateLocally();
  }

  Future<String> _generateLocalPayload() async {
    final payloadMap = buildPartnerPayload(
      profile: _ref.read(authProvider).profile,
      accounts: _ref.read(accountsProvider).accounts,
      transactions: _ref.read(transactionsProvider).transactions,
      categories: _ref.read(categoriesProvider).categories,
      sentAt: DateTime.now(),
    );

    final rawJson = jsonEncode(payloadMap);

    final password = state.syncPassword;
    final salt = state.syncSalt ?? 'default_salt';
    if (password == null || password.isEmpty) {
      throw StateError('This room has obsolete credentials. Reconnect with a current encrypted invitation.');
    }

    final sender = '${state.roomCode}__${state.mySlot}_data';
    final ciphertext = await compute(_encryptSnapshot, (rawJson, password, salt));
    final signature = EncryptionService.instance.signSyncSnapshot(
      ciphertext, password, sender,
    );
    return _compressPayload(jsonEncode({
      'encrypted': ciphertext,
      'signature': signature,
    }));
  }

  /// Gzip-compress text and return URL-safe base64 string
  String _compressPayload(String text) {
    final bytes = utf8.encode(text);
    final gzipped = GZipCodec().encode(bytes);
    // Use URL-safe base64 (no +/= chars that break URL query params)
    return base64Url.encode(gzipped);
  }

  List<String> _splitIntoChunks(String text, int chunkSize) {
    final List<String> chunks = [];
    int i = 0;
    while (i < text.length) {
      int end = i + chunkSize;
      if (end >= text.length) {
        end = text.length;
      }
      chunks.add(text.substring(i, end));
      i = end;
    }
    return chunks;
  }

  Future<bool> _supportsPostUploads(Uri endpoint) async {
    final response = await http.get(endpoint.replace(queryParameters: {
      ...endpoint.queryParameters,
      'action': 'test',
      'client': '2',
    })).timeout(const Duration(seconds: 10));
    final responseText = response.body.trim();
    if (response.statusCode == 200) {
      if (responseText == 'ok:post-v1') return true;
      if (responseText == 'ok') return false;
    }
    throw StateError('Could not verify the partner server upload protocol.');
  }

  Future<void> _uploadSnapshot(Uri endpoint, String key, String payload) async {
    final uri = endpoint.replace(queryParameters: {
      ...endpoint.queryParameters,
      'action': 'set_snapshot',
      'key': key,
    });
    if (await postSnapshot(uri, payload) != 'assembled') {
      throw StateError('The partner server did not confirm the snapshot upload.');
    }
  }

  Future<void> _verifyLegacyUpload(String payload) async {
    state = state.copyWith(syncStatusMessage: 'Verifying uploaded data…');
    final response = await http.get(_snapshotUri(state.mySlot))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200 || _parsePartnerResponse(response.body) != payload) {
      throw StateError('The deployed script did not return the complete upload. Deploy the current Apps Script and retry.');
    }
  }

  Future<void> _uploadData(String payload) async {
    final key = '${state.roomCode}__${state.mySlot}_data';
    final endpoint = Uri.parse(state.webAppUrl);
    if (_usesSnapshotV3) {
      try {
        if (state.syncPassword == null || !await _hasSnapshotV3(endpoint)) {
          throw StateError('This room requires the current Apps Script deployment. Update the Web App and retry.');
        }
      } catch (error) {
        throw StateError('Connection check — ${partnerDeploymentError(error)}');
      }
      await _snapshotTransport.upload(state.mySlot, payload, (message, progress) {
        state = state.copyWith(syncStatusMessage: message, syncProgress: progress);
      });
      return;
    }
    if (await _supportsPostUploads(endpoint)) {
      state = state.copyWith(syncStatusMessage: 'Uploading partner snapshot...');
      await _uploadSnapshot(
          selfHostedSyncEndpoint(state.webAppUrl, state.roomCode, state.syncPassword), key, payload);
      await _verifyLegacyUpload(payload);
      return;
    }

    // Older Apps Script deployments acknowledge only GET chunk uploads.
    // Payload is already base64url-encoded (URL-safe, no special chars).
    // GAS GET URL limit ~8192 chars; key+params ~100 chars, so 3000 chars/chunk is safe and cuts HTTP requests in half.
    final chunks = _splitIntoChunks(payload, 3000);
    final total = chunks.length;

    for (int i = 0; i < total; i++) {
      final chunk = chunks[i];
      final baseUri = Uri.parse(state.webAppUrl);

      state = state.copyWith(
        syncProgress: (i / total) * 0.5,
        syncStatusMessage: 'Uploading: Chunk ${i + 1} of $total...',
      );

      bool success = false;
      int attempts = 0;
      String lastError = '';

      // Final chunk triggers GAS payload assembly, so give it a 60s timeout window
      final isFinalChunk = i == total - 1;
      final timeoutSeconds = isFinalChunk ? 60 : 45;

      while (!success && attempts < 3) {
        try {
          attempts++;
          // Build GET URI with val as query param — GAS only handles doGet
          final uri = baseUri.replace(queryParameters: {
            ...Map<String, dynamic>.from(baseUri.queryParameters),
            'action': 'set_chunk',
            'key': key,
            'index': '$i',
            'total': '$total',
            'val': chunk,
          });

          final response = await http.get(uri).timeout(Duration(seconds: timeoutSeconds));

          if (response.statusCode == 200) {
            final body = response.body.trim();
            if (body == 'assembled' ||
                (!isFinalChunk && (body == 'chunk_received' || body == 'ok'))) {
              success = true;
              break;
            } else if (body.startsWith('<!DOCTYPE') || body.startsWith('<html')) {
              // GAS returned HTML error page - script may need redeployment
              lastError = 'GAS script error (HTML response). Please redeploy your Web App.';
              AppLogger.e(lastError, tag: 'PartnerSync');
              break; // Don't retry - structural error
            } else {
              lastError = isFinalChunk
                  ? 'The server did not acknowledge snapshot assembly'
                  : 'The server did not acknowledge the upload chunk';
            }
          } else {
            lastError = 'HTTP ${response.statusCode}';
          }
        } catch (e) {
          if (e is TimeoutException) {
            lastError = 'Server timed out on Chunk ${i + 1} of $total';
          } else {
            lastError = 'Connection failed while uploading chunk ${i + 1} of $total';
          }
        }
        if (!success && attempts < 3) {
          await Future.delayed(Duration(seconds: attempts * 2));
        }
      }

      if (!success && isFinalChunk) {
        // Recover an upload whose final acknowledgment was lost, including
        // older deployments that return only "ok". Compare the published
        // snapshot so an incomplete upload cannot be reported as successful.
        try {
          final receipt = await http.get(_snapshotUri(state.mySlot))
              .timeout(const Duration(seconds: 10));
          success = receipt.statusCode == 200 &&
              _parsePartnerResponse(receipt.body) == payload;
        } catch (_) {
          // The upload remains failed when the server cannot confirm it.
        }
      }

      if (!success) {
        state = state.copyWith(
          errorMessage: 'Sync failed: $lastError',
          isSyncing: false,
        );
        throw Exception('Upload chunk ${i + 1} of $total failed: $lastError');
      }
    }
    await _verifyLegacyUpload(payload);
  }

  Uri _snapshotUri(String slot) {
    final key = '${state.roomCode}__${slot}_data';
    final baseUri = selfHostedSyncEndpoint(state.webAppUrl, state.roomCode, state.syncPassword);
    final queryParams = Map<String, dynamic>.from(baseUri.queryParameters);
    queryParams['action'] = 'get';
    queryParams['key'] = key;
    queryParams.remove('since_version');
    return baseUri.replace(queryParameters: queryParams);
  }

  Future<String?> _downloadData() async {
    final uri = _snapshotUri(state.mySlot == 'A' ? 'B' : 'A');
    state = state.copyWith(
      syncProgress: 0.6,
      syncStatusMessage: 'Downloading partner changes...',
    );

    if (_usesSnapshotV3) {
      return _snapshotTransport.download(state.mySlot == 'A' ? 'B' : 'A');
    }

    bool success = false;
    int attempts = 0;
    String responseBody = '';

    while (!success && attempts < 3) {
      try {
        attempts++;
        final response = await http.get(uri).timeout(const Duration(seconds: 45));
        if (response.statusCode == 200) {
          responseBody = response.body;
          success = true;
          break;
        }
      } catch (_) {
        // Retry transient failures without exposing URLs or response data.
      }
      if (!success && attempts < 3) {
        await Future.delayed(Duration(seconds: attempts * 2));
      }
    }

    if (!success) {
      throw StateError('Could not download the partner snapshot. Check your connection and retry.');
    }
    return _parsePartnerResponse(responseBody);
  }

  String? _parsePartnerResponse(String body) {
    var payload = body.trim();
    if (payload.isEmpty || payload == '404') return null;
    if (payload.startsWith('<!DOCTYPE') || payload.startsWith('<html') ||
        payload.startsWith('error:') || payload.startsWith('Filter error') ||
        payload.startsWith('Exception') || payload.startsWith('TypeError')) {
      throw const FormatException('The partner server returned an error. Check the sharing setup and retry.');
    }

    // Older spreadsheet scripts prefix data with an apostrophe to preserve text.
    if (payload.startsWith("'")) payload = payload.substring(1);
    payload = payload.replaceAll(RegExp(r'\s+'), '');
    if (!RegExp(r'^[A-Za-z0-9_-]+={0,2}$').hasMatch(payload)) {
      throw const FormatException('The partner server returned an invalid snapshot.');
    }
    return payload;
  }

  Future<void> disconnect() async {
    if (state.isSyncing) return;
    _stopSyncTimer();
    final room = state.roomCode;

    state = PartnerSyncState(
      isConnected: false,
      roomCode: '',
      mySlot: '',
      webAppUrl: '',
      partnerName: '',
      partnerCurrency: 'USD',
      partnerAccounts: [],
      partnerTransactions: [],
    );

    try {
      final file = await _stateFile;
      if (await file.exists()) {
        await file.delete();
      }
      await _credentials.delete(key: 'partner-room-$room');
    } catch (_) {}
  }

  @override
  void dispose() {
    _stopSyncTimer();
    super.dispose();
  }
}

final partnerSyncProvider = StateNotifierProvider<PartnerSyncNotifier, PartnerSyncState>((ref) {
  return PartnerSyncNotifier(ref);
});
