import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_manager/core/ai/ai_client.dart';
import 'package:money_manager/core/ai/ai_connection.dart';

/// How the app talks to the user's own AI service: what each request carries, which model
/// Connect picks, and how a failure is told. Invented data only; no key is real.
void main() {
  const key = 'test-key-not-real-0000';

  AiConnection conn(AiProvider p, String model) =>
      AiConnection(providerId: p.id, apiKey: key, model: model, baseUrl: p.baseUrl);

  Map<String, dynamic> openAiReply(String text) => {
        'choices': [
          {'message': {'content': text}}
        ]
      };

  /// A client that answers a model list with [list] and every question with "OK", and keeps
  /// the body of each question it was sent.
  (AiClient, List<Map<String, dynamic>>) fake(AiConnection c, {Object list = const {'data': <Object>[]}}) {
    final bodies = <Map<String, dynamic>>[];
    final client = AiClient(c, httpClient: MockClient((r) async {
      if (r.method == 'GET') return http.Response(jsonEncode(list), 200);
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      return http.Response(jsonEncode(openAiReply('OK')), 200);
    }));
    return (client, bodies);
  }

  group('less reasoning, only where it makes the answer quicker', () {
    test('low effort goes only to models that reason more than that by default', () async {
      Future<Object?> effort(AiProvider p, String model) async {
        final (client, bodies) = fake(conn(p, model));
        await client.complete(system: 'S', user: 'U');
        return bodies.single['reasoning_effort'];
      }

      // GPT-5.1 to 5.4 answer without reasoning unless asked; GPT-5, 6 and the o models always reason.
      expect(await effort(AiProvider.openAi, 'gpt-5.4-mini'), isNull);
      expect(await effort(AiProvider.openAi, 'gpt-5.1'), isNull);
      expect(await effort(AiProvider.openAi, 'gpt-4.1-mini'), isNull);
      expect(await effort(AiProvider.openAi, 'gpt-5-mini'), 'low');
      expect(await effort(AiProvider.openAi, 'gpt-6-luna'), 'low');
      expect(await effort(AiProvider.openAi, 'o4-mini'), 'low');
      // Gemini Flash-Lite already thinks at minimal, or not at all.
      expect(await effort(AiProvider.gemini, 'gemini-3.5-flash-lite'), isNull);
      expect(await effort(AiProvider.gemini, 'gemini-3.8-flash'), 'low');
    });

    test('OpenRouter: once its list is read, a model whose reasoning is off by default, or no deeper than low, '
        'is asked without the field', () async {
      Map<String, Object> entry(String id, [Map<String, Object>? reasoning]) =>
          {'id': id, 'endpoints': ['/api/v1/chat/completions'], if (reasoning != null) 'reasoning': reasoning};
      final list = {
        'data': [
          entry('openai/uat-5.4-mini', {'mandatory': false, 'default_enabled': false, 'supported_efforts': ['medium', 'low', 'none'], 'default_effort': 'medium'}),
          entry('google/uat-flash-lite', {'mandatory': true, 'default_enabled': true, 'supported_efforts': ['medium', 'low', 'minimal'], 'default_effort': 'minimal'}),
          entry('openai/uat-pro', {'mandatory': true, 'supported_efforts': ['high', 'medium'], 'default_effort': 'medium'}),
          entry('anthropic/uat-haiku', {'mandatory': false, 'supported_efforts': ['medium', 'low', 'none'], 'default_effort': 'medium'}),
          entry('openai/uat-4.1'),
          entry('z-ai/uat-flash', {'mandatory': true, 'default_enabled': true, 'supported_efforts': ['max', 'high', 'low'], 'default_effort': 'max'}),
        ]
      };
      final (lister, _) = fake(conn(AiProvider.openRouter, ''), list: list);
      expect(await lister.listModels(), hasLength(6));

      Future<Object?> reasoning(String model) async {
        final (client, bodies) = fake(conn(AiProvider.openRouter, model));
        await client.complete(system: 'S', user: 'U');
        return bodies.single['reasoning'];
      }

      for (final plain in ['openai/uat-5.4-mini', 'google/uat-flash-lite', 'openai/uat-pro', 'anthropic/uat-haiku', 'openai/uat-4.1']) {
        expect(await reasoning(plain), isNull, reason: plain);
      }
      expect(await reasoning('z-ai/uat-flash'), {'effort': 'low'});
    });
  });

  test('Claude Sonnet 5.6, Opus 5.6 and Fable 5 ask for another model\'s answer when they decline; Haiku 5.5 has none',
      () async {
    for (final (model, fallback) in [
      ('claude-sonnet-5-6', true),
      ('claude-opus-5-6', true),
      ('claude-fable-5', true),
      ('claude-haiku-5-5', false),
    ]) {
      final seen = <http.Request>[];
      final client = AiClient(conn(AiProvider.claude, model), httpClient: MockClient((r) async {
        seen.add(r);
        return http.Response(
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'text', 'text': 'OK'}
              ]
            }),
            200);
      }));
      expect(await client.complete(system: 'S', user: 'U'), 'OK');
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect(body['fallbacks'], fallback ? 'default' : isNull, reason: model);
      expect(seen.single.headers['anthropic-beta'], fallback ? 'server-side-fallback-2026-07-01' : isNull, reason: model);
      expect(body['output_config'], {'effort': 'low'}, reason: model);
    }
  });

  group('the model Connect picks', () {
    test('a dated snapshot is the same version as its alias, so the alias comes first', () {
      expect(AiClient.rankModels(AiProvider.openAi, ['gpt-5-mini-2025-08-07', 'gpt-5.4-mini-2026-03-17', 'gpt-5.4-mini', 'gpt-5.1-mini', 'gpt-5-mini']),
          ['gpt-5.4-mini', 'gpt-5.4-mini-2026-03-17', 'gpt-5.1-mini', 'gpt-5-mini', 'gpt-5-mini-2025-08-07']);
      const haiku = AiProvider('t', 'T', AiFormat.anthropic, '', preferred: ['haiku']);
      expect(AiClient.rankModels(haiku, ['claude-3-5-haiku-20241022', 'claude-haiku-4-5-20251001', 'claude-haiku-4-5']),
          ['claude-haiku-4-5', 'claude-haiku-4-5-20251001', 'claude-3-5-haiku-20241022']);
    });
  });
}
