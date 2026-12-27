import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
      // Only the Flash models Gemini lists with minimal thinking are asked for it; 2.5 reads it as low.
      expect(await effort(AiProvider.gemini, 'gemini-3.6-flash'), 'minimal');
      expect(await effort(AiProvider.gemini, 'gemini-3-flash-preview'), 'minimal');
      expect(await effort(AiProvider.gemini, 'gemini-2.5-flash'), 'low');
      expect(await effort(AiProvider.gemini, 'gemini-3.1-pro-preview'), 'low');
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

      for (final plain in ['openai/uat-5.4-mini', 'google/uat-flash-lite', 'openai/uat-pro', 'openai/uat-4.1']) {
        expect(await reasoning(plain), isNull, reason: plain);
      }
      // An entry that does not say reasoning is off keeps low, so it does not fall back to a deeper default.
      expect(await reasoning('anthropic/uat-haiku'), {'effort': 'low'});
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

  test('a request that takes too long is cancelled, so it stops running on the service', () async {
    final sent = <http.BaseRequest>[];
    final client = AiClient(conn(AiProvider.claude, 'claude-sonnet-5-5'),
        httpClient: MockClient.streaming((request, _) {
          sent.add(request);
          return Completer<http.StreamedResponse>().future; // never answers
        }),
        timeout: const Duration(milliseconds: 20));
    final slow = isA<AiException>()
        .having((e) => e.status, 'status', 408)
        .having((e) => e.message, 'message', 'The AI took too long to answer. Try again, or pick a faster model.')
        .having((e) => e.network, 'network', true);
    await expectLater(client.complete(system: 'S', user: 'U'), throwsA(slow));
    await expectLater(client.complete(system: 'S', user: 'U', onText: (_) {}), throwsA(slow));
    await expectLater(client.listModels(), throwsA(slow));
    expect(sent, hasLength(3));
    for (final request in sent) {
      await (request as http.Abortable).abortTrigger!.timeout(const Duration(seconds: 1));
    }
  });

  test('Stop aborts the request itself, streamed or not, and a busy server is not asked again after it', () async {
    final sent = <http.BaseRequest>[];
    // Like the real client, the request ends with RequestAbortedException once its trigger completes.
    final client = AiClient(conn(AiProvider.claude, 'claude-sonnet-5-5'),
        httpClient: MockClient.streaming((request, _) async {
          sent.add(request);
          await (request as http.Abortable).abortTrigger;
          throw http.RequestAbortedException(request.url);
        }));
    for (final onText in [null, (String _) {}]) {
      final stop = Completer<void>();
      final answer = client.complete(system: 'S', user: 'U', onText: onText, cancel: stop.future);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      stop.complete();
      await expectLater(answer, throwsA(isA<AiException>().having((e) => e.network, 'network', false)));
    }
    expect(sent, hasLength(2));

    var asked = 0;
    final stop = Completer<void>();
    final busy = AiClient(conn(AiProvider.gemini, 'gemini-3.8-flash'), httpClient: MockClient((_) async {
      asked++;
      stop.complete(); // tapped while the busy reply comes back
      return http.Response('{}', 503);
    }));
    await expectLater(busy.complete(system: 'S', user: 'U', cancel: stop.future),
        throwsA(isA<AiException>().having((e) => e.status, 'status', 503)));
    expect(asked, 1);
  });

  test('a busy Gemini model hands the question to Flash-Lite once, only where the caller allows it', () async {
    // Each case below asks the chosen model first.
    AiClient.restFor = Duration.zero;
    addTearDown(() => AiClient.restFor = const Duration(minutes: 5));
    AiClient.retryDelay = Duration.zero;
    // Every request to [busyModel] gets [status]; any other model answers "OK".
    (AiClient, List<String>) client(String model, {String busyModel = 'gemini-4-helium', int status = 503}) {
      final asked = <String>[];
      return (
        AiClient(conn(AiProvider.gemini, model), httpClient: MockClient((r) async {
          final m = (jsonDecode(r.body) as Map<String, dynamic>)['model'] as String;
          asked.add(m);
          return m == busyModel ? http.Response('{}', status) : http.Response(jsonEncode(openAiReply('OK')), 200);
        })),
        asked
      );
    }

    final (busy, asked) = client('gemini-4-helium');
    expect(await busy.complete(system: 'S', user: 'U', lighterWhenBusy: true), 'OK');
    expect(asked, ['gemini-4-helium', AiClient.geminiLighter],
        reason: 'with a lighter model to hand to, the busy one is not asked again first');
    expect((busy.answeredBy, busy.atLimit), (AiClient.geminiLighter, false));

    // Over the chosen model's own rate limit: the lighter model has limits of its own.
    final (limited, _) = client('gemini-4-helium', status: 429);
    expect(await limited.complete(system: 'S', user: 'U', lighterWhenBusy: true), 'OK');
    expect(limited.atLimit, isTrue, reason: 'the note tells a used-up limit from a busy service');

    // The connection check tests the chosen model only.
    final (check, checkAsked) = client('gemini-4-helium');
    await expectLater(check.complete(system: 'S', user: 'U'), throwsA(isA<AiException>()));
    expect(checkAsked, ['gemini-4-helium', 'gemini-4-helium'], reason: 'it still asks a busy model once more');

    // A Flash-Lite model has nothing lighter to hand to.
    final (lite, liteAsked) = client('gemini-3.1-flash-lite', busyModel: 'gemini-3.1-flash-lite');
    await expectLater(lite.complete(system: 'S', user: 'U', lighterWhenBusy: true), throwsA(isA<AiException>()));
    expect(liteAsked.toSet(), {'gemini-3.1-flash-lite'});

    // When the lighter model fails too, the chosen model's own failure is told.
    final allBusy = AiClient(conn(AiProvider.gemini, 'gemini-4-helium'),
        httpClient: MockClient((r) async => http.Response('{}',
            (jsonDecode(r.body) as Map<String, dynamic>)['model'] == AiClient.geminiLighter ? 404 : 503)));
    await expectLater(allBusy.complete(system: 'S', user: 'U', lighterWhenBusy: true),
        throwsA(isA<AiException>().having((e) => e.status, 'status', 503)));
    expect(allBusy.answeredBy, isNull);

    // A chosen model that does not start in time hands over too, instead of the full wait and no AI answer.
    AiClient.handOverAfter = const Duration(milliseconds: 20);
    addTearDown(() => AiClient.handOverAfter = const Duration(seconds: 8));
    final slowAsked = <String>[];
    AiClient slowOn(String model) => AiClient(conn(AiProvider.gemini, model), httpClient: MockClient((r) async {
          final asked = (jsonDecode(r.body) as Map<String, dynamic>)['model'] as String;
          slowAsked.add(asked);
          if (asked == 'gemini-4-helium') await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response(jsonEncode(openAiReply('OK')), 200);
        }));
    final slow = slowOn('gemini-4-helium');
    expect(await slow.complete(system: 'S', user: 'U', onText: (_) {}, lighterWhenBusy: true), 'OK');
    expect(slowAsked, ['gemini-4-helium', AiClient.geminiLighter]);
    expect((slow.answeredBy, slow.atLimit), (AiClient.geminiLighter, false));
    // Without a hand-over the chosen model keeps its full wait.
    expect(await slowOn('gemini-4-helium').complete(system: 'S', user: 'U'), 'OK');
    expect(slowAsked.last, 'gemini-4-helium');

    // For the next minutes the slow model is not waited for again; then it gets its turn back.
    AiClient.restFor = const Duration(minutes: 5);
    await slowOn('gemini-4-helium').complete(system: 'S', user: 'U', lighterWhenBusy: true);
    slowAsked.clear();
    final resting = slowOn('gemini-4-helium');
    expect(await resting.complete(system: 'S', user: 'U', lighterWhenBusy: true), 'OK');
    expect(slowAsked, isNot(contains('gemini-4-helium')));
    expect(resting.answeredBy, AiClient.geminiLighter);
  });

  test('no connection is marked as a network failure; a refused or empty reply is not', () async {
    Future<AiException> failure(Future<http.Response> Function() reply,
        {AiProvider provider = AiProvider.gemini, String model = 'gemini-3.8-flash'}) async {
      final client = AiClient(conn(provider, model), httpClient: MockClient((_) => reply()));
      try {
        await client.complete(system: 'S', user: 'U');
      } on AiException catch (e) {
        return e;
      }
      fail('no failure');
    }

    expect((await failure(() => throw const SocketException('UAT offline'))).network, isTrue);
    expect((await failure(() => throw http.ClientException('UAT reset'))).network, isTrue);
    final refused = await failure(
        () async => http.Response(jsonEncode({'stop_reason': 'refusal', 'content': <Object>[]}), 200),
        provider: AiProvider.claude,
        model: 'claude-haiku-5-5');
    expect(refused.message, 'The AI declined to answer this.');
    expect((refused.network, refused.status), (false, null));
    expect((await failure(() async => http.Response(jsonEncode(openAiReply('')), 200))).network, isFalse);
  });

  group('the key', () {
    test('a pasted key loses what copying added: line breaks, invisible marks, soft hyphens, curly quotes', () {
      expect(AiProvider.cleanKey(' sk-ant-uat\n123\u200B\u200E\u00AD\r\n'), 'sk-ant-uat123');
      expect(AiProvider.cleanKey('\u201Csk-or-v1-uat\u201D'), 'sk-or-v1-uat');
      expect(AiProvider.detect(AiProvider.cleanKey('\uFEFFnvapi-uat\u2060')), AiProvider.nvidia);
    });

    test('a wrong Gemini key is told as a key problem, at once', () async {
      var calls = 0;
      final client = AiClient(conn(AiProvider.gemini, 'gemini-uat-flash'), httpClient: MockClient((_) async {
        calls++;
        return http.Response(
            '[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]',
            400);
      }));
      await expectLater(
          client.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.message, 'message', startsWith('This API key was not accepted.'))
              .having((e) => e.message, 'message', contains('The service said: "API key not valid.'))));
      expect(calls, 1, reason: 'a key problem is not asked again without the speed field');
    });
  });

  group('the model Connect picks', () {
    test('models that cannot chat are left out, and NVIDIA starts from its fast chat models', () async {
      final (nvidia, _) = fake(conn(AiProvider.nvidia, ''), list: {
        'data': [
          {'id': 'nvidia/riva-translate-4b-instruct-v2'},
          {'id': 'bigcode/starcoder2-15b'},
          {'id': 'fastino/gliner2-pii'},
          {'id': 'nvidia/nvclip'},
          {'id': 'nvidia/uat-decision-8b', 'supported_endpoints': ['/v1/decisions', '/v1/systemone']},
          {'id': 'nvidia/uat-chat', 'supported_endpoints': ['/v1/chat/completions']},
          {'id': 'nvidia/uat-unlisted', 'supported_endpoints': <String>[]},
          {'id': 'z-ai/glm-5.3-flash'},
          {'id': 'minimaxai/minimax-m3.1-flash'},
          {'id': 'thinkingmachines/inkling-2-mini'},
        ]
      });
      final models = await nvidia.listModels();
      expect(models, ['minimaxai/minimax-m3.1-flash', 'nvidia/uat-chat', 'nvidia/uat-unlisted',
          'thinkingmachines/inkling-2-mini', 'z-ai/glm-5.3-flash']);
      expect(AiClient.rankModels(AiProvider.nvidia, models).take(3),
          ['z-ai/glm-5.3-flash', 'minimaxai/minimax-m3.1-flash', 'thinkingmachines/inkling-2-mini']);

      final (router, _) = fake(conn(AiProvider.openRouter, ''), list: {
        'data': [
          {'id': 'amazon/uat-1.0:batch', 'endpoints': ['/api/v1/batches']},
          {'id': 'amazon/uat-1.0', 'endpoints': ['/api/v1/chat/completions', '/api/v1/responses']},
        ]
      });
      expect(await router.listModels(), ['amazon/uat-1.0']);

      final (openCode, _) = fake(conn(AiProvider.openCode, ''), list: {
        'data': [
          {'id': 'uat-luna-decision', 'type': 'decision'},
          {'id': 'uat-omni-flash', 'type': 'video'},
          {'id': 'uat-haiku', 'type': 'chat'},
        ]
      });
      expect(await openCode.listModels(), ['uat-haiku']);

      // Claude marks every entry "model"; all of them chat.
      final (claude, _) = fake(conn(AiProvider.claude, ''), list: {
        'data': [
          {'id': 'claude-sonnet-5-5', 'type': 'model'},
        ]
      });
      expect(await claude.listModels(), ['claude-sonnet-5-5']);
    });

    test('a dated snapshot is the same version as its alias, so the alias comes first', () {
      expect(AiClient.rankModels(AiProvider.openAi, ['gpt-5-mini-2025-08-07', 'gpt-5.4-mini-2026-03-17', 'gpt-5.4-mini', 'gpt-5.1-mini', 'gpt-5-mini']),
          ['gpt-5.4-mini', 'gpt-5.4-mini-2026-03-17', 'gpt-5.1-mini', 'gpt-5-mini', 'gpt-5-mini-2025-08-07']);
      const haiku = AiProvider('t', 'T', AiFormat.anthropic, '', preferred: ['haiku']);
      expect(AiClient.rankModels(haiku, ['claude-3-5-haiku-20241022', 'claude-haiku-4-5-20251001', 'claude-haiku-4-5']),
          ['claude-haiku-4-5', 'claude-haiku-4-5-20251001', 'claude-3-5-haiku-20241022']);
    });
  });
}
