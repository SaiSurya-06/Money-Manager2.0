import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ai_connection.dart';

class AiConnectionNotifier extends StateNotifier<AiConnection?> {
  static const _storageKey = 'ai_connection_v1';
  final FlutterSecureStorage _storage;

  /// Completes once the saved connection has been read; until then the state reads as none.
  late final Future<void> ready;

  AiConnectionNotifier([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage(),
        super(null) {
    ready = load();
  }

  Future<void> load() async {
    try {
      state = AiConnection.fromJson(await _storage.read(key: _storageKey));
    } catch (_) {
      state = null;
    }
  }

  Future<void> save(AiConnection connection) async {
    await ready; // a late first read must not overwrite this
    await _storage.write(key: _storageKey, value: connection.toJson());
    state = connection;
  }

  Future<void> disconnect() async {
    await ready;
    await _storage.delete(key: _storageKey);
    state = null;
  }
}

final aiConnectionProvider =
    StateNotifierProvider<AiConnectionNotifier, AiConnection?>((ref) => AiConnectionNotifier());
