import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The two request formats the app speaks. Every listed service except Claude
/// accepts the OpenAI chat completions format.
enum AiFormat { openAi, anthropic }

/// A service the user can connect with their own API key. Endpoints are the
/// ones each provider documents for its OpenAI-compatible (or native) API.
class AiProvider {
  final String id;
  final String label;
  final AiFormat format;
  final String baseUrl;

  /// Where the model list is read, when it is not `baseUrl/models`.
  final String? modelsUrl;

  /// Model ids are matched against these in order to pick a default.
  final List<String> preferred;

  const AiProvider(this.id, this.label, this.format, this.baseUrl,
      {this.modelsUrl, this.preferred = const []});

  static const claude = AiProvider('claude', 'Claude (Anthropic)', AiFormat.anthropic,
      'https://api.anthropic.com/v1',
      preferred: ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5']);
  static const openAi = AiProvider('openai', 'ChatGPT (OpenAI)', AiFormat.openAi,
      'https://api.openai.com/v1', preferred: ['mini', 'gpt']);
  static const gemini = AiProvider('gemini', 'Gemini (Google)', AiFormat.openAi,
      'https://generativelanguage.googleapis.com/v1beta/openai', preferred: ['flash', 'gemini']);
  static const openCode = AiProvider('opencode', 'OpenCode', AiFormat.openAi,
      'https://opencode.ai/inference/openai/v1',
      modelsUrl: 'https://opencode.ai/inference/v1/models', preferred: ['haiku', 'mini', 'flash']);
  static const nvidia = AiProvider('nvidia', 'NVIDIA', AiFormat.openAi,
      'https://integrate.api.nvidia.com/v1', preferred: ['instruct']);
  static const openRouter = AiProvider('openrouter', 'OpenRouter', AiFormat.openAi,
      'https://openrouter.ai/api/v1', preferred: ['flash', 'mini', 'haiku']);
  static const groq = AiProvider('groq', 'Groq', AiFormat.openAi,
      'https://api.groq.com/openai/v1', preferred: ['instant', 'llama']);
  static const custom = AiProvider('custom', 'Other (OpenAI-compatible)', AiFormat.openAi, '');

  static const all = [claude, gemini, openAi, openCode, nvidia, openRouter, groq, custom];

  static AiProvider byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => custom);

  /// The provider a pasted key most likely belongs to, from its prefix. Null
  /// when the prefix is shared by several services (a bare "sk-" key).
  static AiProvider? detect(String key) {
    final k = key.trim();
    if (k.startsWith('sk-ant-')) return claude;
    if (k.startsWith('AIza')) return gemini;
    if (k.startsWith('nvapi-')) return nvidia;
    if (k.startsWith('sk-or-')) return openRouter;
    if (k.startsWith('gsk_')) return groq;
    if (k.startsWith('sk-proj-')) return openAi;
    return null;
  }
}

/// What the app needs to call the user's model. Kept only in the device's
/// secure storage, which Android backup, device transfer and every backup file
/// leave out, and which "Erase all data" deletes.
class AiConnection {
  final String providerId;
  final String apiKey;
  final String model;
  final String baseUrl;

  const AiConnection(
      {required this.providerId, required this.apiKey, required this.model, required this.baseUrl});

  AiProvider get provider => AiProvider.byId(providerId);

  AiConnection withModel(String model) =>
      AiConnection(providerId: providerId, apiKey: apiKey, model: model, baseUrl: baseUrl);

  String toJson() =>
      jsonEncode({'provider': providerId, 'key': apiKey, 'model': model, 'base': baseUrl});

  static AiConnection? fromJson(String? raw) {
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final key = m['key'] as String? ?? '';
      final model = m['model'] as String? ?? '';
      final base = m['base'] as String? ?? '';
      if (key.isEmpty || model.isEmpty || base.isEmpty) return null;
      return AiConnection(
          providerId: m['provider'] as String? ?? 'custom', apiKey: key, model: model, baseUrl: base);
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => 'AiConnection($providerId, $model)'; // never the key
}

/// Only https, or plain http to this device or the emulator host (a local model server).
bool isAllowedAiBaseUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return false;
  if (uri.scheme == 'https') return true;
  return uri.scheme == 'http' && const {'localhost', '127.0.0.1', '10.0.2.2'}.contains(uri.host);
}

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
