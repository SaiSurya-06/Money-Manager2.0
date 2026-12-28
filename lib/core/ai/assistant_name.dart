import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'assistant_address.dart';

/// The name the user gave the assistant, kept on this phone only. Null when there is none.
class AssistantNameNotifier extends StateNotifier<String?> {
  static const _storageKey = 'assistant_name_v1';
  final FlutterSecureStorage _storage;

  late final Future<void> _ready;
  bool _neverAsked = false;

  AssistantNameNotifier([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage(),
        super(null) {
    _ready = _load();
  }

  /// Whether the user was never asked: true only when the phone could be read and holds no answer, not even
  /// "Not now", so a failed read does not ask.
  Future<bool> get neverAsked async {
    await _ready;
    return _neverAsked;
  }

  Future<void> _load() async {
    try {
      final saved = await _storage.read(key: _storageKey);
      final name = AssistantAddress.clean(saved ?? '');
      if (mounted) state = name.isEmpty ? null : name;
      _neverAsked = saved == null;
    } catch (_) {
      // Goes by its usual title.
    }
  }

  /// Keeps [name]; an empty one means no name, and the question is not asked again.
  Future<void> save(String name) async {
    await _ready; // a late first read must not overwrite this
    final clean = AssistantAddress.clean(name);
    await _storage.write(key: _storageKey, value: clean);
    _neverAsked = false;
    if (mounted) state = clean.isEmpty ? null : clean;
  }
}

final assistantNameProvider = StateNotifierProvider<AssistantNameNotifier, String?>((ref) => AssistantNameNotifier());
