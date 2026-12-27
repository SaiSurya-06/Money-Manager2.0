import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'ai_connection.dart';

/// A failed call, worded for the person using the app. It never holds the key
/// or the provider's raw response body (some providers echo part of the key).
class AiException implements Exception {
  final String message;
  final int? status;

  /// The provider's own reason, shortened and with anything key-like removed.
  final String? detail;

  /// Whether the service could not be reached in time (no connection, or a timeout), as opposed to a
  /// reply about this one message (a refusal, an empty or unreadable answer).
  final bool network;
  const AiException(this.message, [this.status, this.detail]) : network = false;
  const AiException.network(this.message, [this.status])
      : detail = null,
        network = true;
  @override
  String toString() => message;
}

/// One request, one reply, to the model the user connected. It sends only the
/// text it is given: callers pass a fixed instruction and the user's own words.
class AiClient {
  final AiConnection connection;
  final http.Client _http;

  /// The longest wait for a reply to start, and between parts of a streamed reply.
  final Duration timeout;

  // One client for the app, so a call reuses a warm connection instead of a new handshake.
  static final http.Client _shared = IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 15));

  AiClient(this.connection, {http.Client? httpClient, this.timeout = const Duration(seconds: 45)})
      : _http = httpClient ?? _shared;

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
    'claude-opus-4-8', 'claude-opus-4-7', 'claude-opus-4-6', 'claude-sonnet-4-6', 'claude-opus-4-5',
  ];
  // Every model with a permitted fallback in Claude's refusal docs; Haiku 5.5 has none.
  static const _fallbackModels = {
    'claude-opus-5-6', 'claude-opus-5-5', 'claude-opus-5', 'claude-sonnet-5-6', 'claude-sonnet-5-5',
    'claude-fable-5', 'claude-fable-5-1', 'claude-fable-5-2',
  };
  bool get _claudeEffort => _effortModels.any(connection.model.startsWith);
  bool get _claudeFallbacks => _fallbackModels.contains(connection.model);

  /// Less reasoning for a quicker reply, in the form each service documents, only for models that
  /// reason more than that by default: the field must never turn reasoning on. A model that
  /// refuses the field is asked again without it (see [complete]).
  Map<String, Object> get _reasoning {
    final model = connection.model.toLowerCase();
    return switch (connection.providerId) {
      // Flash-Lite already thinks at minimal, or not at all.
      'gemini' when model.contains('lite') => const {},
      // Gemini's thinking docs list minimal ("near-off thinking, lowest latency") only for these; it
      // cannot be asked of others, and 2.5 models read it as low.
      'gemini' when _geminiMinimal.any(model.contains) => const {'reasoning_effort': 'minimal'},
      'gemini' => const {'reasoning_effort': 'low'},
      // GPT-5.1 to 5.4 do not reason unless asked.
      'openai' when RegExp(r'^(?:gpt-5(?!\.[1-4])|gpt-[6-9]|o\d)').hasMatch(model) => const {'reasoning_effort': 'low'},
      'groq' when model.contains('gpt-oss') => const {'reasoning_effort': 'low'},
      'openrouter' => const {
          'reasoning': {'effort': 'low'}
        },
      _ => const {},
    };
  }

  static const _geminiMinimal = ['gemini-3.6-flash', 'gemini-3-flash-preview'];

  // Models asked without the speed fields: ones that refused them, and OpenRouter models whose
  // list entry says low effort would not lower their default (see [listModels]).
  static final _plain = <String>{};

  /// The model's text reply to [user] under the instruction [system]. With [onText] the reply
  /// streams, and [onText] gets the text so far each time more arrives. [allowEmpty] takes an
  /// empty reply as an answer: the connection check needs only a reply. When [cancel] completes, the
  /// request is aborted, so the service stops working (and billing) on it, and it is not tried again.
  /// With [lighterWhenBusy], a busy or rate-limited Gemini model, or one that has not started within
  /// [handOverAfter], is asked once more on [geminiLighter] if it has shown no words; [answeredBy] then names it. The connection check leaves it off, as
  /// it checks the chosen model.
  Future<String> complete(
      {required String system,
      required String user,
      void Function(String soFar)? onText,
      bool allowEmpty = false,
      Future<void>? cancel,
      bool lighterWhenBusy = false}) async {
    answeredBy = null;
    atLimit = false;
    var shown = false;
    var cancelled = false;
    cancel?.then((_) => cancelled = true);
    final show = onText == null
        ? null
        : (String text) {
            if (text.isNotEmpty) shown = true;
            onText(text);
          };
    final lighter = lighterWhenBusy && connection.providerId == 'gemini' && !connection.model.toLowerCase().contains('lite')
        ? geminiLighter
        : null;
    // With a lighter model to hand to, a busy chosen model is not asked again first: that wait is ~1.5 s plus
    // a second busy reply, often 6-8 s in all.
    _retryBusy = lighter == null;
    final id = '$_base ${connection.model}';
    try {
      // Failed or slow a moment ago: go straight to the lighter model, without that wait again.
      if (_resting[id] case (final failure, final until) when lighter != null && DateTime.now().isBefore(until)) {
        throw failure;
      }
      final text = await _completeOnModel(system, user, show, allowEmpty, cancel);
      _resting.remove(id);
      return text;
    } on AiException catch (e) {
      if (lighter == null || shown || cancelled || !(_overloaded.contains(e.status) || e.status == 408)) rethrow;
      final other = AiClient(connection.withModel(lighter), httpClient: _http, timeout: timeout);
      try {
        final text = await other.complete(
            system: system, user: user, onText: onText, allowEmpty: allowEmpty, cancel: cancel);
        answeredBy = lighter;
        atLimit = e.status == 429;
        if (!identical(_resting[id]?.$1, e)) _resting[id] = (e, DateTime.now().add(restFor));
        return text;
      } on AiException {
        // The chosen model's own failure is the one worth telling.
        throw e;
      } finally {
        tries += other.tries;
        headersAfter = other.headersAfter ?? headersAfter;
      }
    }
  }

  /// Gemini's lighter Flash model, which has its own free-tier limits and is seldom as busy.
  // shortcut: a fixed id from Gemini's model docs; a key without it gets the chosen model's failure, as
  // before. Pick it from the key's model list once Connect keeps that list.
  static const geminiLighter = 'gemini-3.5-flash-lite';

  /// The model that wrote the last reply when it was not the chosen one; null when it was.
  String? answeredBy;

  /// With [answeredBy]: whether the chosen model was over its rate limit (the user's to wait out or raise),
  /// not busy on the service's side.
  bool atLimit = false;

  /// How long the chosen model may take to start while a lighter one can answer instead. A healthy
  /// gemini-4-helium started in 3-8 s on a phone.
  static Duration handOverAfter = const Duration(seconds: 8);

  /// How long a chosen model that was busy or slow is not asked again while a lighter one answers.
  static Duration restFor = const Duration(minutes: 5);
  static final _resting = <String, (AiException, DateTime)>{};

  Duration get _startWait => _retryBusy || timeout < handOverAfter ? timeout : handOverAfter;

  /// Whether a busy reply is asked once more on the same model (see [complete]).
  bool _retryBusy = true;

  Future<String> _completeOnModel(
      String system, String user, void Function(String)? onText, bool allowEmpty, Future<void>? cancel) async {
    final id = '$_base ${connection.model}';
    final extras = !_plain.contains(id) && (_isClaude ? _claudeEffort || _claudeFallbacks : _reasoning.isNotEmpty);
    final stop = cancel == null ? null : Completer<void>();
    cancel?.then((_) {
      if (!stop!.isCompleted) stop.complete();
    });
    try {
      return await _complete(system, user, onText, allowEmpty, extras: extras, stop: stop);
    } on AiException catch (e) {
      // A model that does not take a speed field answers 400 or 422; it is asked once more without.
      if (!extras || !const {400, 422}.contains(e.status) || (stop?.isCompleted ?? false)) rethrow;
      final text = await _complete(system, user, onText, allowEmpty, extras: false, stop: stop);
      _plain.add(id);
      return text;
    }
  }

  Future<String> _complete(String system, String user, void Function(String)? onText, bool allowEmpty,
      {required bool extras, Completer<void>? stop}) async {
    final stream = onText != null;
    final body = jsonEncode(_isClaude
        ? {
            'model': connection.model,
            'max_tokens': 4096,
            'system': system,
            'messages': [
              {'role': 'user', 'content': user}
            ],
            if (stream) 'stream': true,
            if (extras && _claudeEffort) 'output_config': {'effort': 'low'},
            if (extras && _claudeFallbacks) 'fallbacks': 'default',
          }
        : {
            'model': connection.model,
            'messages': [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
            // Said both ways: some NVIDIA models stream unless told not to.
            'stream': stream,
            if (extras) ..._reasoning,
          });
    final url = Uri.parse(_isClaude ? '$_base/messages' : '$_base/chat/completions');
    final text = withoutThinking(stream
            ? await _stream(url, body, onText, stop)
            : _replyText(await _send('POST', url, body, stop)) ?? '')
        .trim();
    if (text.isEmpty && !allowEmpty) {
      throw const AiException('The AI sent an empty reply. Try again, or pick another model.');
    }
    return text;
  }

  /// [text] without the `<think>…</think>` reasoning some models (DeepSeek, Qwen) write before
  /// their answer; while that reasoning is still being written, nothing after it.
  static String withoutThinking(String text) {
    final done = text.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '');
    final open = done.indexOf('<think>');
    return open < 0 ? done : done.substring(0, open);
  }

  String? _replyText(Map<String, dynamic> json) => _isClaude ? _claudeText(json) : _openAiText(json);

  /// Sends a streaming request; [onText] gets the text so far as it arrives. A completed [stop] aborts it.
  Future<String> _stream(Uri url, String body, void Function(String) onText, Completer<void>? stop) async {
    var shown = '';
    void show(String text) {
      shown = text;
      onText(text);
    }

    tries = 0;
    thinkingTokens = null;
    _sent = Stopwatch()..start();

    try {
      return await _streamOnce(url, body, show, stop);
    } on AiException catch (e) {
      // A busy server is asked once more, as in [_send], unless words were already shown or it was stopped.
      if (shown.isNotEmpty || !_busy.contains(e.status) || !_retryBusy || (stop?.isCompleted ?? false)) rethrow;
      await Future<void>.delayed(retryDelay);
      if (stop?.isCompleted ?? false) rethrow;
      return _streamOnce(url, body, show, stop);
    }
  }

  /// For the test builds' timing line: how many times the last streamed answer was sent, and when the
  /// reply's headers came after it was first sent.
  int tries = 0;
  Duration? headersAfter;
  /// The reasoning tokens the last streamed answer used, when the service reports them.
  int? thinkingTokens;
  Stopwatch? _sent;

  Future<String> _streamOnce(Uri url, String body, void Function(String) onText, Completer<void>? stop) {
    final abort = _abortOn(stop);
    tries++;
    return _guard(() async {
        final request = http.AbortableRequest('POST', url, abortTrigger: abort.future)
          ..headers.addAll(_headers)
          ..body = body;
        final response = await _http.send(request).timeout(_startWait);
        headersAfter = _sent?.elapsed;
        if (response.statusCode != 200) {
          throw _failure(response.statusCode, await response.stream.toBytes().timeout(timeout));
        }
        // A server that does not stream sends the whole reply at once.
        if (!(response.headers['content-type'] ?? '').contains('text/event-stream')) {
          final text = _replyText(_decode(await response.stream.toBytes().timeout(timeout))) ?? '';
          onText(text);
          return text;
        }
        final text = StringBuffer();
        var done = false;
        String? cut;
        // One "data:" line of the stream: a JSON object, or [DONE]. Every listed service sends
        // each object on one line, and some leave out the blank line between events.
        void handle(String payload) {
          if (payload == '[DONE]') {
            done = true;
            return;
          }
          Object? json;
          try {
            json = jsonDecode(payload);
          } catch (_) {
            return;
          }
          if (json is! Map<String, dynamic>) return;
          if (json['error'] != null) throw _failure(_errorCode(json['error']), utf8.encode(payload));
          void add(Object? part) {
            if (part is! String || part.isEmpty) return;
            text.write(part);
            onText(text.toString());
          }

          if (_isClaude) {
            final delta = json['delta'];
            switch (json['type']) {
              case 'content_block_delta' when delta is Map && delta['type'] == 'text_delta':
                add(delta['text']);
              case 'message_delta' when delta is Map:
                if (delta['stop_reason'] == 'refusal') {
                  onText(''); // a declined answer is not kept, even in part
                  throw const AiException('The AI declined to answer this.');
                }
                if (delta['stop_reason'] == 'max_tokens') cut = _tooLong;
              case 'message_stop':
                done = true;
            }
            return;
          }
          final usage = json['usage'];
          if (usage is Map && usage['completion_tokens_details'] is Map) {
            final r = (usage['completion_tokens_details'] as Map)['reasoning_tokens'];
            if (r is int) thinkingTokens = r;
          }
          final choices = json['choices'];
          if (choices is! List || choices.isEmpty || choices.first is! Map) return;
          final choice = choices.first as Map;
          if (choice['delta'] is Map) add((choice['delta'] as Map)['content']);
          switch (choice['finish_reason']) {
            case null:
              break;
            case 'content_filter':
              onText('');
              throw const AiException('The AI declined to answer this.');
            case 'length':
              cut = _tooLong;
              done = true;
            default:
              done = true;
          }
        }

        final lines = response.stream.transform(utf8.decoder).transform(const LineSplitter()).timeout(timeout);
        await for (final line in lines) {
          // "event:" names are also inside each JSON object; ":" lines only keep the connection open.
          if (line.startsWith('data:')) handle(line.substring(5).trim());
        }
        if (cut != null || !done) throw AiException(cut ?? 'The answer was cut off. Ask again to get all of it.');
        return text.toString();
      }, abort);
  }

  static const _tooLong = 'The answer was longer than the AI may write at once. Ask for a shorter answer.';

  // 408 marks a timeout, so connecting can move on to a quicker model.
  static const _tooSlow = AiException.network('The AI took too long to answer. Try again, or pick a faster model.', 408);

  /// Model ids the key can use, for the model picker.
  Future<List<String>> listModels() async {
    // Claude lists 20 models a page unless asked for more.
    final url = connection.provider.modelsUrl ?? (_isClaude ? '$_base/models?limit=1000' : '$_base/models');
    final json = await _send('GET', Uri.parse(url));
    final data = json['data'] ?? json['models'];
    if (data is! List) return [];
    final ids = <String>[];
    for (final m in data) {
      if (m is! Map || m['id'] is! String) continue;
      // NVIDIA and OpenRouter name the paths a model answers on, and OpenCode its kind: some
      // models take only decisions, batches, images or speech.
      final listed = m['supported_endpoints'] ?? m['endpoints'];
      final paths = listed is List ? listed.whereType<String>() : const <String>[];
      if (paths.isNotEmpty && !paths.any((p) => p.endsWith('/chat/completions'))) continue;
      if (const ['embedding', 'image', 'video', 'speech', 'transcription', 'realtime', 'decision'].contains(m['type'])) {
        continue;
      }
      // Gemini lists ids as "models/<id>" but takes the bare id in requests.
      final id = (m['id'] as String).replaceFirst(RegExp(r'^models/'), '');
      // shortcut: kept in memory, so after a restart these get low effort again until Connect your
      // AI reads the list; save the flag with the connection if that matters.
      if (connection.providerId == 'openrouter' && !_lowEffortHelps(m['reasoning'])) _plain.add('$_base $id');
      ids.add(id);
    }
    // Image, speech, embedding, translation, code-completion and extraction models cannot answer
    // text questions.
    const notChat = ['embed', 'image', 'tts', 'whisper', 'audio', 'speech', 'moderation', 'video',
        'dall-e', 'transcri', 'rerank', 'guard', 'translate', 'starcoder', 'gliner', 'clip'];
    return ids.where((id) => !notChat.any(id.toLowerCase().contains)).toList()..sort();
  }

  /// Whether an OpenRouter list entry's [reasoning] leaves the model reasoning by default (it does
  /// not say reasoning is off), deeper than low, and takes low: only then does low effort make it
  /// quicker instead of switching reasoning on.
  static bool _lowEffortHelps(Object? reasoning) =>
      reasoning is Map &&
      (reasoning['mandatory'] == true || reasoning['default_enabled'] != false) &&
      !const ['none', 'minimal', 'low'].contains(reasoning['default_effort']) &&
      reasoning['supported_efforts'] is List &&
      (reasoning['supported_efforts'] as List).contains('low');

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
    // Every number in the id, so "sonnet-5-6" is newer than "sonnet-5-5" and "sonnet-5". A trailing
    // date marks a snapshot of that version, not a newer one, so "gpt-5-mini-2025-08-07" reads as 5.
    List<int> version(String id) => [
          for (final m in RegExp(r'\d+').allMatches(id.replaceFirst(RegExp(r'-?\d{4}-?\d{2}-?\d{2}$'), '')))
            int.tryParse(m[0]!) ?? 0
        ];
    int newer(List<int> a, List<int> b) {
      for (var i = 0; i < a.length && i < b.length; i++) {
        if (a[i] != b[i]) return b[i].compareTo(a[i]);
      }
      return b.length.compareTo(a.length);
    }

    // OpenCode's free models answer only inside OpenCode itself.
    int special(String id) =>
        _special.any(id.toLowerCase().contains) || (provider == AiProvider.openCode && id.endsWith('-free')) ? 1 : 0;
    final ranked = <String>[];
    for (final want in provider.preferred) {
      final matches = models.where((m) => !ranked.contains(m) && m.toLowerCase().contains(want)).toList()
        ..sort((a, b) {
          if ((a == want) != (b == want)) return a == want ? -1 : 1;
          final s = special(a).compareTo(special(b));
          if (s != 0) return s;
          final v = newer(version(a), version(b));
          return v != 0 ? v : a.length.compareTo(b.length);
        });
      ranked.addAll(matches);
    }
    return [...ranked, ...models.where((m) => !ranked.contains(m))];
  }

  /// Wait before the one retry of a busy-server answer.
  static Duration retryDelay = const Duration(milliseconds: 1500);

  // A busy or briefly failing server (Gemini's "model is overloaded" is a 503, Claude's 529) often
  // answers a moment later.
  static const _busy = {500, 502, 503, 504, 529};
  // Busy, or over this model's own rate limit: another model may still answer.
  static const _overloaded = {429, ..._busy};

  /// An abort trigger for one request, completed by a timeout or by [stop].
  static Completer<void> _abortOn(Completer<void>? stop) {
    final abort = Completer<void>();
    stop?.future.then((_) {
      if (!abort.isCompleted) abort.complete();
    });
    return abort;
  }

  Future<Map<String, dynamic>> _send(String method, Uri url, [String? body, Completer<void>? stop]) async {
    // A sent request cannot be sent again, so each try builds its own.
    Future<http.Response> once() {
      final abort = _abortOn(stop);
      final request = http.AbortableRequest(method, url, abortTrigger: abort.future)..headers.addAll(_headers);
      if (body != null) request.body = body;
      return _guard(() => _http.send(request).then(http.Response.fromStream).timeout(_startWait), abort);
    }

    var response = await once();
    if (_busy.contains(response.statusCode) && _retryBusy && !(stop?.isCompleted ?? false)) {
      await Future<void>.delayed(retryDelay);
      if (!(stop?.isCompleted ?? false)) response = await once();
    }
    if (response.statusCode != 200) throw _failure(response.statusCode, response.bodyBytes);
    return _decode(response.bodyBytes);
  }

  /// A reply body as JSON. Some gateways (OpenRouter) send a failure with status 200.
  Map<String, dynamic> _decode(List<int> bytes) {
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {}
    if (decoded is! Map<String, dynamic>) throw const AiException('The AI service sent a reply the app cannot read.');
    if (decoded['error'] != null) throw _failure(_errorCode(decoded['error']), bytes);
    return decoded;
  }

  /// The error for a failed reply with [status] and [bytes] as its body.
  AiException _failure(int status, List<int> bytes) {
    // Key errors stay generic: their bodies are where providers echo the key.
    final said = const {401, 403}.contains(status) ? null : _serviceSaid(bytes);
    // Claude reports an empty credit balance as 400, and Google a wrong key: no other model on the
    // key will answer either.
    final code = switch (said) {
      final s? when status == 400 && RegExp('credit|billing', caseSensitive: false).hasMatch(s) => 402,
      final s? when status == 400 && RegExp(r'api[ _-]?key', caseSensitive: false).hasMatch(s) => 401,
      _ => status,
    };
    return AiException(
        '${_statusMessage(code)} (error $status)${said == null ? '' : ' The service said: "$said"'}', code, said);
  }

  /// The status that matches an error sent inside a reply.
  static int _errorCode(Object? error) => switch (error) {
        {'code': int code} when code >= 400 => code,
        {'type': 'overloaded_error'} => 529,
        {'type': 'rate_limit_error'} => 429,
        {'type': 'api_error'} => 500,
        _ => 502,
      };

  /// [call], with its failures worded for the user. On a timeout [abort] cancels the request, so
  /// the service stops working (and billing) on an answer the app no longer waits for.
  Future<T> _guard<T>(Future<T> Function() call, [Completer<void>? abort]) async {
    try {
      return await call();
    } on TimeoutException {
      if (abort != null && !abort.isCompleted) abort.complete();
      throw _tooSlow;
    } on SocketException {
      throw const AiException.network('No internet connection. Your data is safe; the AI just could not be reached.');
    } on http.RequestAbortedException {
      // A timeout is caught above, so only the caller's cancel aborts a request this way.
      throw const AiException('The answer was stopped.');
    } on http.ClientException {
      throw const AiException.network('Could not reach the AI service. Check your connection and try again.');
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
