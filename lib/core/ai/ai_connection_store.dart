import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ai_connection.dart';

class AiConnectionNotifier extends StateNotifier<AiConnection?> {
  static const _storageKey = 'ai_connection_v1';
  final FlutterSecureStorage _storage;

  AiConnectionNotifier([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage(),
        super(null) {
    load();
  }

  Future<void> load() async {
    try {
      state = AiConnection.fromJson(await _storage.read(key: _storageKey));
    } catch (_) {
      state = null;
    }
  }

  Future<void> save(AiConnection connection) async {
    await _storage.write(key: _storageKey, value: connection.toJson());
    state = connection;
  }

  Future<void> disconnect() async {
    await _storage.delete(key: _storageKey);
    state = null;
  }
}

final aiConnectionProvider =
    StateNotifierProvider<AiConnectionNotifier, AiConnection?>((ref) => AiConnectionNotifier());
