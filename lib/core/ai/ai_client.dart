import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'ai_connection.dart';

/// A failed call, worded for the person using the app. It never holds the key
/// or the provider's raw response body (some providers echo part of the key).
class AiException implements Exception {
  final String message;
  final int? status;

  /// The provider's own reason, shortened and with anything key-like removed.
  final String? detail;
  const AiException(this.message, [this.status, this.detail]);
  @override
  String toString() => message;
}

/// One request, one reply, to the model the user connected. It sends only the
/// text it is given: callers pass a fixed instruction and the user's own words.
class AiClient {
  final AiConnection connection;
  final http.Client _http;
  final Duration timeout;

  AiClient(this.connection, {http.Client? httpClient, this.timeout = const Duration(seconds: 45)})
      : _http = httpClient ?? http.Client();

  bool get _isClaude => connection.provider.format == AiFormat.anthropic;
  String get _base => connection.baseUrl.endsWith('/')
      ? connection.baseUrl.substring(0, connection.baseUrl.length - 1)
      : connection.baseUrl;

  Map<String, String> get _headers => _isClaude
      ? {
          'x-api-key': connection.apiKey,
          'anthropic-version': '2026-10-21',
          'content-type': 'application/json',
          if (_claudeFallbacks) 'anthropic-beta': 'server-side-fallback-2026-07-01',
        }
      : {'authorization': 'Bearer ${connection.apiKey}', 'content-type': 'application/json'};

  // Effort and refusal fallbacks exist only on newer Claude models; older ones reject the fields.
  static const _effortModels = [
    'claude-opus-5', 'claude-sonnet-5', 'claude-haiku-5', 'claude-fable-5', 'claude-mythos-5',
    'claude-opus-4-8', 'claude-opus-4-7', 'claude-opus-4-6', 'claude-sonnet-4-6',
  ];
  static const _fallbackModels = ['claude-opus-5', 'claude-fable-5', 'claude-sonnet-5-5'];
  bool get _claudeEffort => _effortModels.any(connection.model.startsWith);
  bool get _claudeFallbacks => _fallbackModels.any(connection.model.startsWith);

  /// The model's text reply to [user] under the instruction [system].
  Future<String> complete({required String system, required String user}) async {
    final body = _isClaude
        ? {
            'model': connection.model,
            'max_tokens': 4096,
            'system': system,
            'messages': [
              {'role': 'user', 'content': user}
            ],
            if (_claudeEffort) 'output_config': {'effort': 'low'},
            if (_claudeFallbacks) 'fallbacks': 'default',
          }
        : {
            'model': connection.model,
            'messages': [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
          };
    final url = _isClaude ? '$_base/messages' : '$_base/chat/completions';
    final json = await _send(() => _http.post(Uri.parse(url), headers: _headers, body: jsonEncode(body)));
    final text = _isClaude ? _claudeText(json) : _openAiText(json);
    if (text == null || text.trim().isEmpty) {
      throw const AiException('The AI sent an empty reply. Try again, or pick another model.');
    }
    return text;
  }

  /// Model ids the key can use, for the model picker.
  Future<List<String>> listModels() async {
    final url = connection.provider.modelsUrl ?? '$_base/models';
    final json = await _send(() => _http.get(Uri.parse(url), headers: _headers));
    final data = json['data'] ?? json['models'];
    if (data is! List) return [];
    // Gemini lists ids as "models/<id>" but takes the bare id in requests.
    final ids = <String>[
      for (final m in data)
        if (m is Map && m['id'] is String) (m['id'] as String).replaceFirst(RegExp(r'^models/'), '')
    ];
    // Image, speech and embedding models cannot answer text questions.
    const notChat = ['embed', 'image', 'tts', 'whisper', 'audio', 'speech', 'moderation', 'video',
        'dall-e', 'transcri', 'rerank', 'guard'];
    return ids.where((id) => !notChat.any(id.toLowerCase().contains)).toList()..sort();
  }

  /// The first id [rankModels] gives, or null when there are none.
  static String? pickDefaultModel(AiProvider provider, List<String> models) {
    final ranked = rankModels(provider, models);
    return ranked.isEmpty ? null : ranked.first;
  }

  // Test, preview and special-purpose builds: listed, but often not open to every key.
  static const _special = ['preview', 'exp', 'live', 'lite', 'thinking', 'learnlm', 'aqa', 'gemma', 'tuning',
      'computer', 'robotics', 'native', 'nano'];

  /// [models] in the order to try them: the provider's preferred kinds first,
  /// within each the newest stable version (old versions are often retired for
  /// new keys), then everything else as listed.
  static List<String> rankModels(AiProvider provider, List<String> models) {
    double version(String id) => double.tryParse(RegExp(r'\d+(?:\.\d+)?').firstMatch(id)?.group(0) ?? '') ?? 0;
    int special(String id) => _special.any(id.toLowerCase().contains) ? 1 : 0;
    final ranked = <String>[];
    for (final want in provider.preferred) {
      final matches = models.where((m) => !ranked.contains(m) && m.toLowerCase().contains(want)).toList()
        ..sort((a, b) {
          if ((a == want) != (b == want)) return a == want ? -1 : 1;
          final s = special(a).compareTo(special(b));
          if (s != 0) return s;
          final v = version(b).compareTo(version(a));
          return v != 0 ? v : a.length.compareTo(b.length);
        });
      ranked.addAll(matches);
    }
    return [...ranked, ...models.where((m) => !ranked.contains(m))];
  }

  /// Wait before the one retry of a busy-server answer.
  static Duration retryDelay = const Duration(milliseconds: 1500);

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() request) async {
    var response = await _once(request);
    // A busy or briefly failing server (Gemini's "model is overloaded" is a 503) often answers a moment later.
    if (const {500, 502, 503, 504}.contains(response.statusCode)) {
      await Future<void>.delayed(retryDelay);
      response = await _once(request);
    }
    final status = response.statusCode;
    if (status != 200) {
      // Key errors stay generic: their bodies are where providers echo the key.
      final said = const {401, 403}.contains(status) ? null : _serviceSaid(response.bodyBytes);
      // Claude reports an empty credit balance as 400; no other model on the key will answer either.
      final code = status == 400 && said != null && RegExp('credit|billing', caseSensitive: false).hasMatch(said)
          ? 402
          : status;
      throw AiException(
          '${_statusMessage(code)} (error $status)${said == null ? '' : ' The service said: "$said"'}', code, said);
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    throw const AiException('The AI service sent a reply the app cannot read.');
  }

  Future<http.Response> _once(Future<http.Response> Function() request) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      // 408 marks a timeout, so connecting can move on to a quicker model.
      throw const AiException('The AI took too long to answer. Try again, or pick a faster model.', 408);
    } on SocketException {
      throw const AiException('No internet connection. Your data is safe; the AI just could not be reached.');
    } on http.ClientException {
      throw const AiException('Could not reach the AI service. Check your connection and try again.');
    }
  }

  /// The reason in an error reply, in at most 150 characters. The key and long
  /// tokens (masked keys, ids, links) are cut out, since some providers echo part of the key.
  String? _serviceSaid(List<int> bytes) {
    Object? body;
    try {
      body = jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      return null;
    }
    // Gemini wraps its error in a list.
    if (body is List && body.isNotEmpty) body = body.first;
    final said = switch (body) {
      {'error': {'message': String m}} => m,
      {'error': String m} => m,
      {'message': String m} => m,
      {'detail': String m} => m,
      _ => null,
    };
    if (said == null) return null;
    var text = connection.apiKey.isEmpty ? said : said.replaceAll(connection.apiKey, '…');
    // 40 keeps field names such as "output_config.effort" readable.
    text = text.replaceAll(RegExp(r'\S{40,}'), '…').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    return text.length > 150 ? '${text.substring(0, 150)}…' : text;
  }

  static String _statusMessage(int status) => switch (status) {
        400 => 'The AI service refused the request. Try another model.',
        401 || 403 => 'This API key was not accepted. Check that it is complete and still active.',
        402 => 'Your AI account needs credit or billing set up. API credit is bought separately from chat '
            'plans such as Claude Pro or ChatGPT Plus.',
        404 => 'This model or address was not found. Pick another model under Connect your AI.',
        429 => 'Too many requests or the free limit is used up. Wait a little and try again.',
        _ when status >= 500 => 'The AI service is busy or having trouble right now. Try again in a minute.',
        _ => 'The AI service answered with an error ($status).',
      };

  static String? _claudeText(Map<String, dynamic> json) {
    final stop = json['stop_reason'];
    if (stop == 'refusal') throw const AiException('The AI declined to answer this.');
    final content = json['content'];
    if (content is! List) return null;
    // Thinking blocks can come first; only text blocks are the answer.
    return content
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text'])
        .whereType<String>()
        .join();
  }

  static String? _openAiText(Map<String, dynamic> json) {
    final choices = json['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) return null;
    final content = (choices.first as Map)['message']?['content'];
    if (content is String) return content;
    if (content is List) {
      return content.whereType<Map>().map((p) => p['text']).whereType<String>().join();
    }
    return null;
  }

  /// The first JSON object in [text]; models sometimes wrap it in prose or a code fence.
  static Map<String, dynamic>? jsonObject(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(text.substring(start, end + 1));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
