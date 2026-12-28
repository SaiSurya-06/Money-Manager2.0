import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_manager/core/ai/ai_assistant.dart';
import 'package:money_manager/core/ai/ai_client.dart';
import 'package:money_manager/core/ai/ai_connection.dart';
import 'package:money_manager/core/ai/entry_parser.dart';
import 'package:money_manager/core/utils/ai_categorization_helper.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';

/// The bring-your-own-key assistant and typed records. Invented INR data only.
void main() {
  final today = DateTime(2026, 12, 24);
  const key = 'test-key-not-real-0000';

  AiConnection conn(AiProvider p, String model) =>
      AiConnection(providerId: p.id, apiKey: key, model: model, baseUrl: p.baseUrl);

  /// A client that answers every call with [reply] and keeps the requests it saw.
  (AiClient, List<http.Request>) fake(AiConnection c, Object reply, {int status = 200}) {
    final seen = <http.Request>[];
    final client = AiClient(c, httpClient: MockClient((request) async {
      seen.add(request);
      return http.Response(reply is String ? reply : jsonEncode(reply), status,
          headers: {'content-type': 'application/json'});
    }));
    return (client, seen);
  }

  Map<String, dynamic> openAiReply(Object json) => {
        'choices': [
          {'message': {'content': json is String ? json : jsonEncode(json)}}
        ]
      };

  group('what leaves the phone', () {
    test('reading a message (Quick add, or questions with sharing off) sends only the instruction, the date and the typed words', () async {
      final (client, seen) = fake(conn(AiProvider.gemini, 'gemini-flash'),
          openAiReply({'kind': 'question', 'answer': 'account_balance', 'period': {'kind': 'month'}}));
      await AiAssistant(client, now: () => today).understand('how much is in my accounts');

      expect(seen, hasLength(1));
      final r = seen.single;
      expect(r.url.toString(), 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions');
      expect(r.headers['authorization'], 'Bearer $key');
      expect(r.url.toString(), isNot(contains(key)));
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body.keys.toSet(), {'model', 'messages', 'stream', 'reasoning_effort'});
      expect((body['stream'], body['reasoning_effort']), (false, 'low'));
      expect(body['messages'], [
        {'role': 'system', 'content': AiAssistant.instruction},
        {'role': 'user', 'content': 'Today is 2026-12-24.\nMessage: how much is in my accounts'},
      ]);
    });

    test('Claude gets its own format: key header, version, low effort, no sampling fields', () async {
      final (client, seen) = fake(conn(AiProvider.claude, 'claude-opus-5-5'), {
        'stop_reason': 'end_turn',
        'content': [
          {'type': 'thinking', 'thinking': ''},
          {'type': 'text', 'text': '{"kind":"question","answer":"bills_due"}'},
        ],
      });
      final text = await client.complete(system: 'S', user: 'U');
      expect(text, '{"kind":"question","answer":"bills_due"}');
      final r = seen.single;
      expect(r.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(r.headers['x-api-key'], key);
      expect(r.headers['anthropic-version'], '2026-10-21');
      expect(r.headers.containsKey('authorization'), isFalse);
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body['system'], 'S');
      expect(body['messages'], [
        {'role': 'user', 'content': 'U'}
      ]);
      expect(body['output_config'], {'effort': 'low'});
      expect(body.containsKey('temperature'), isFalse);
    });

    test('an older Claude model gets no effort or fallback fields', () async {
      final (client, seen) = fake(conn(AiProvider.claude, 'claude-haiku-4-5'), {
        'stop_reason': 'end_turn',
        'content': [
          {'type': 'text', 'text': 'OK'}
        ],
      });
      await client.complete(system: 'S', user: 'U');
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect(body.containsKey('output_config'), isFalse);
      expect(body.containsKey('fallbacks'), isFalse);
      expect(seen.single.headers.containsKey('anthropic-beta'), isFalse);
    });

    test('a key error never repeats the key or the provider reply', () async {
      final (client, _) = fake(conn(AiProvider.openAi, 'gpt-mini'),
          '{"error":"Incorrect API key provided: $key"}', status: 401);
      await expectLater(
          client.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>()
              .having((e) => e.message, 'message', isNot(contains('Incorrect')))
              .having((e) => e.status, 'status', 401)));
      expect(conn(AiProvider.openAi, 'gpt-mini').toString(), isNot(contains(key)));
    });

    test("other errors show the provider's reason, without the key", () async {
      final (client, _) = fake(conn(AiProvider.openAi, 'gpt-mini'),
          '{"error":{"message":"Bad request for $key at https://example.com/a-very-long-link-to-docs"}}', status: 400);
      await expectLater(
          client.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>()
              .having((e) => e.message, 'message', contains('The service said: "Bad request for'))
              .having((e) => e.message, 'message', isNot(contains(key)))
              .having((e) => e.message, 'message', isNot(contains('example.com')))
              .having((e) => e.status, 'status', 400)));

      // Gemini wraps its error in a list.
      final (gemini, _) = fake(conn(AiProvider.gemini, 'gemini-2.5-flash'),
          '[{"error":{"code":400,"message":"User location is not supported for the API use.","status":"FAILED_PRECONDITION"}}]',
          status: 400);
      await expectLater(gemini.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>().having((e) => e.detail, 'detail', 'User location is not supported for the API use.')));

      // A rejected field keeps its name.
      final (claude, _) = fake(conn(AiProvider.claude, 'claude-opus-5-5'),
          '{"type":"error","error":{"type":"invalid_request_error","message":"output_config.effort: Extra inputs are not permitted"}}',
          status: 400);
      await expectLater(claude.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>().having((e) => e.detail, 'detail', 'output_config.effort: Extra inputs are not permitted')));
    });

    test('a Claude account without credit is reported as such, after one request', () async {
      var calls = 0;
      final client = AiClient(conn(AiProvider.claude, 'claude-opus-5-5'), httpClient: MockClient((_) async {
        calls++;
        return http.Response(
            '{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low '
            'to access the Anthropic API. Please go to Plans & Billing to upgrade or purchase credits."}}',
            400);
      }));
      await expectLater(
          client.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>()
              .having((e) => e.status, 'status', 402)
              .having((e) => e.message, 'message', contains('needs credit or billing'))
              .having((e) => e.message, 'message', contains('credit balance is too low'))
              .having((e) => e.message, 'message', contains('(error 400)'))));
      expect(calls, 1);
    });

    test('a busy server is asked once more, then its code is shown', () async {
      AiClient.retryDelay = Duration.zero;
      var calls = 0;
      final ok = AiClient(conn(AiProvider.gemini, 'gemini-2.5-flash'), httpClient: MockClient((_) async {
        calls++;
        return calls == 1
            ? http.Response('{"error":"overloaded"}', 503)
            : http.Response(jsonEncode({'choices': [{'message': {'content': 'OK'}}]}), 200);
      }));
      expect(await ok.complete(system: 'S', user: 'U'), 'OK');
      expect(calls, 2);

      calls = 0;
      final busy = AiClient(conn(AiProvider.gemini, 'gemini-2.5-flash'), httpClient: MockClient((_) async {
        calls++;
        return http.Response('{"error":"overloaded"}', 503);
      }));
      await expectLater(busy.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>().having((e) => e.status, 'status', 503).having((e) => e.message, 'message', contains('(error 503)'))));
      expect(calls, 2, reason: 'one retry only');
    });

    test('a refusal is reported, not treated as an answer', () async {
      final (client, _) = fake(conn(AiProvider.claude, 'claude-opus-5-5'),
          {'stop_reason': 'refusal', 'content': <Object>[]});
      await expectLater(client.complete(system: 'S', user: 'U'), throwsA(isA<AiException>()));
    });
  });

  group('the AI reply is checked before use', () {
    Future<AssistantIntent> understand(Object json, String message, {List<Account> accounts = const []}) {
      final (client, _) = fake(conn(AiProvider.openAi, 'gpt-mini'), openAiReply(json));
      return AiAssistant(client, now: () => today).understand(message, accounts: accounts);
    }

    test('a comparison without a second month compares with the month before', () async {
      final intent = await understand({
        'kind': 'question',
        'answer': 'comparison',
        'period': {'kind': 'month', 'month': 11, 'year': 2026},
      }, 'compare november');
      final plan = (intent as QuestionIntent).plan;
      expect((plan.intent, plan.targetMonth, plan.targetYear), ('compare', 11, 2026));
      expect((plan.comparisonMonth, plan.comparisonYear), (10, 2026));
    });

    test('bills drop item filters and still fetch the recurring rules', () async {
      final plan = ((await understand({
        'kind': 'question',
        'answer': 'bills_due',
        'merchant': 'netflix',
        'category': 'food',
        'period': {'kind': 'month'},
      }, 'what bills are due')) as QuestionIntent)
          .plan;
      expect(plan.merchant, isNull);
      expect(plan.category, isNull);
      expect(plan.requiredTools, contains('subscription'));
      expect((plan.targetMonth, plan.targetYear), (12, 2026));
    });

    test('a year question reads the whole year; a week question says it shows the month', () async {
      final year = (await understand({
        'kind': 'question',
        'answer': 'category_spending',
        'category': 'coffee',
        'period': {'kind': 'year', 'year': 2026},
      }, 'coffee this year')) as QuestionIntent;
      expect((year.plan.targetMonth, year.plan.targetYear), (null, 2026));
      expect(year.plan.category, 'Food', reason: 'the same category words as the offline reader');

      final week = (await understand({
        'kind': 'question',
        'answer': 'category_spending',
        'period': {'kind': 'other'},
      }, 'food last week')) as QuestionIntent;
      expect(week.notice, isNotNull);
      expect((week.plan.targetMonth, week.plan.targetYear), (12, 2026));
    });

    test('a month out of range falls back to the current month', () async {
      final plan = ((await understand({
        'kind': 'question',
        'answer': 'recent_transactions',
        'period': {'kind': 'month', 'month': 13, 'year': 1990},
      }, 'recent')) as QuestionIntent)
          .plan;
      expect((plan.targetMonth, plan.targetYear), (12, 2026));
    });

    test('an answer type the app does not have is refused', () async {
      await expectLater(understand({'kind': 'question', 'answer': 'run_sql'}, 'drop tables'),
          throwsA(isA<AiException>()));
    });

    test('an entry amount must be one the user typed', () async {
      await expectLater(
          understand({'kind': 'entry', 'type': 'expense', 'amount': 1000, 'title': 'Tea'}, 'paid 100 for tea'),
          throwsA(isA<AiException>()));
      final ok = await understand(
          {'kind': 'entry', 'type': 'expense', 'amount': 100, 'title': 'Tea', 'from': 'cash'}, 'paid 100 for tea');
      expect(ok, isA<AiEntryIntent>().having((e) => e.amount, 'amount', 100).having((e) => e.fromAccount, 'from', 'cash'));
    });

    test('an entry amount sent as text is read like typed words, and a number word counts in full', () async {
      final text = await understand({'kind': 'entry', 'type': 'expense', 'amount': '1,500', 'title': 'Chai'}, 'chai 1,500 kharcha');
      expect((text as AiEntryIntent).amount, 1500);
      final words = await understand({'kind': 'entry', 'type': 'expense', 'amount': 5000, 'title': 'Shoes'}, 'shoes 5 thousand');
      expect((words as AiEntryIntent).amount, 5000);
      await expectLater(understand({'kind': 'entry', 'type': 'expense', 'amount': 5, 'title': 'Shoes'}, 'shoes 5 thousand'),
          throwsA(isA<AiException>()));
    });

    test('a number before "l" or "cr" is never the AI amount, but the other typed amount still is', () async {
      final fuel = await understand({'kind': 'entry', 'type': 'expense', 'amount': 500, 'title': 'Petrol'}, 'petrol 5 l 500');
      expect((fuel as AiEntryIntent).amount, 500);
      await expectLater(understand({'kind': 'entry', 'type': 'expense', 'amount': 5, 'title': 'Petrol'}, 'petrol 5 l 500'),
          throwsA(isA<AiException>()));
      await expectLater(
          understand({'kind': 'entry', 'type': 'income', 'amount': 1.2, 'title': 'Flat sale'}, 'got 1.2 cr from flat sale'),
          throwsA(isA<AiException>()));
    });

    test('digits in an account name are never the AI amount, and account names are never sent', () async {
      Account bank(int id, String name) => Account(
          id: id, name: name, type: 'Bank', balance: 0, icon: 'a', color: '000000', isShared: false, createdAt: DateTime(2026, 1, 1));
      final digits = [bank(1, 'HDFC 1234'), bank(2, 'UAT_Savings')];
      await expectLater(
          understand({'kind': 'entry', 'type': 'expense', 'amount': 1234, 'title': 'Rent', 'from': 'HDFC 1234'},
              'paid rent from HDFC 1234', accounts: digits),
          throwsA(isA<AiException>()));
      final (client, seen) = fake(conn(AiProvider.openAi, 'gpt-mini'),
          openAiReply({'kind': 'entry', 'type': 'expense', 'amount': 15000, 'title': 'Rent', 'from': 'HDFC 1234'}));
      final rent = await AiAssistant(client, now: () => today).understand('paid 15000 rent from HDFC 1234', accounts: digits);
      expect((rent as AiEntryIntent).amount, 15000);
      expect(seen.single.body, isNot(contains('UAT_Savings')));
    });

    test("a general advice question is answered from the user's own data only", () async {
      expect(await understand({'kind': 'other'}, 'how much tax can I save under 80C'), isA<OffTopicIntent>());
    });

    test('general advice is spotted on the phone too, without a key; own-data questions are not', () {
      for (final q in ['how much tax can I save under 80C', 'what is GST', 'should I invest in mutual funds', 'how to save tax']) {
        expect(AiAssistant.looksLikeGeneralAdvice(q), isTrue, reason: q);
      }
      for (final q in ['how much tax did I pay this year', 'How to save more?', 'how much SIP did I pay']) {
        expect(AiAssistant.looksLikeGeneralAdvice(q), isFalse, reason: q);
      }
    });

    test("a question about the user's own investments is not general advice; choosing a fund is", () {
      for (final q in ['which mutual fund should i buy', 'best sip to start', 'which mutual fund is best', 'which sip is better']) {
        expect(AiAssistant.looksLikeGeneralAdvice(q), isTrue, reason: q);
      }
      for (final q in [
        'how much did I invest in my SIP last month',
        'how much did i invest in mutual funds this year',
        'show my mutual fund payments',
        'which sips are due this week',
        'which stocks did i buy last month',
        'which shares do i own',
        'which sip payments are due this week',
        'which sips were paid this month',
        'which stocks are in my portfolio',
        'which sip is the biggest',
      ]) {
        expect(AiAssistant.looksLikeGeneralAdvice(q), isFalse, reason: q);
      }
    });

    test('a date written in the message is read on the phone, and its day is not an amount', () async {
      final e = await understand(
          {'kind': 'entry', 'type': 'expense', 'amount': 250, 'title': 'Biryani', 'date': '2026-11-09'}, 'biryani 250 on 5 nov');
      expect((e as AiEntryIntent).date, DateTime(2026, 11, 5));
      await expectLater(understand({'kind': 'entry', 'type': 'expense', 'amount': 5, 'title': 'Biryani'}, 'biryani 250 on 5 nov'),
          throwsA(isA<AiException>()));
      await expectLater(understand({'kind': 'entry', 'type': 'expense', 'amount': 250, 'title': 'Tea'}, 'tea 250 on 31 nov'),
          throwsA(isA<AiException>()));
    });

    test('a model date out of range is refused, not moved to today', () async {
      await expectLater(
          understand({'kind': 'entry', 'type': 'expense', 'amount': 250, 'title': 'Tea', 'date': '2019-01-01'}, 'tea 250 long ago'),
          throwsA(isA<AiException>()));
    });

    test('JSON is found inside a code fence', () {
      expect(AiClient.jsonObject('```json\n{"kind":"question"}\n```'), {'kind': 'question'});
      expect(AiClient.jsonObject('no json here'), isNull);
    });
  });

  group('answers stream as they are written', () {
    /// A client whose reply is [body], sent as an event stream in small pieces.
    (AiClient, List<Map<String, dynamic>>) streamed(AiConnection c, String body) {
      final seen = <Map<String, dynamic>>[];
      final client = AiClient(c, httpClient: MockClient.streaming((request, bytes) async {
        seen.add(jsonDecode(await bytes.bytesToString()) as Map<String, dynamic>);
        final all = utf8.encode(body);
        return http.StreamedResponse(
            Stream.fromIterable([for (var i = 0; i < all.length; i += 9) all.sublist(i, i + 9 > all.length ? all.length : i + 9)]),
            200,
            headers: {'content-type': 'text/event-stream'});
      }));
      return (client, seen);
    }

    String claudeEvents(List<Map<String, Object?>> events) =>
        events.map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n').join();

    test('Claude: text parts are joined, and the text so far is given as it comes', () async {
      final (client, seen) = streamed(
          conn(AiProvider.claude, 'claude-sonnet-5-5'),
          'event: ping\ndata: {"type": "ping"}\n\n${claudeEvents([
                {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'thinking', 'thinking': ''}},
                {'type': 'content_block_delta', 'index': 1, 'delta': {'type': 'text_delta', 'text': 'You spent '}},
                {'type': 'content_block_delta', 'index': 1, 'delta': {'type': 'text_delta', 'text': '4,500 on food.'}},
                {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}},
                {'type': 'message_stop'},
              ])}');
      final parts = <String>[];
      expect(await client.complete(system: 'S', user: 'U', onText: parts.add), 'You spent 4,500 on food.');
      expect(parts, ['You spent ', 'You spent 4,500 on food.']);
      expect((seen.single['stream'], seen.single['fallbacks']), (true, 'default'));
    });

    test('OpenAI style: keep-alive lines are skipped and [DONE] ends the answer', () async {
      final (client, _) = streamed(
          conn(AiProvider.openRouter, 'google/gemini-flash'),
          ': PROCESSING\n'
          'data: {"choices":[{"delta":{"content":"Net worth "},"finish_reason":null}]}\n'
          'data: {"choices":[{"delta":{"content":"1,20,000."},"finish_reason":"stop"}]}\n'
          'data: [DONE]\n');
      expect(await client.complete(system: 'S', user: 'U', onText: (_) {}), 'Net worth 1,20,000.');
    });

    test('a refusal clears the words shown; a stream that stops early is reported', () async {
      var shown = '';
      final (refused, _) = streamed(conn(AiProvider.claude, 'claude-sonnet-5-5'), claudeEvents([
        {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': 'Some words'}},
        {'type': 'message_delta', 'delta': {'stop_reason': 'refusal'}},
        {'type': 'message_stop'},
      ]));
      await expectLater(refused.complete(system: 'S', user: 'U', onText: (t) => shown = t), throwsA(isA<AiException>()));
      expect(shown, isEmpty);

      final (cut, _) = streamed(conn(AiProvider.claude, 'claude-sonnet-5-5'), claudeEvents([
        {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': 'Part'}},
      ]));
      await expectLater(cut.complete(system: 'S', user: 'U', onText: (t) => shown = t),
          throwsA(isA<AiException>().having((e) => e.message, 'message', contains('cut off'))));
      expect(shown, 'Part', reason: 'the caller keeps the words that came');
    });

    test('a model that refuses the speed field is asked once more without it, and then always without', () async {
      final bodies = <Map<String, dynamic>>[];
      final client = AiClient(conn(AiProvider.gemini, 'gemma-3-27b-it'), httpClient: MockClient((r) async {
        bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
        return bodies.length == 1
            ? http.Response('{"error":{"message":"reasoning_effort is not supported"}}', 400)
            : http.Response(jsonEncode(openAiReply('OK')), 200);
      }));
      expect(await client.complete(system: 'S', user: 'U'), 'OK');
      expect(await client.complete(system: 'S', user: 'U'), 'OK');
      expect([for (final b in bodies) b.containsKey('reasoning_effort')], [true, false, false]);
    });

    test('an error sent with status 200 is an error', () async {
      final (client, _) =
          fake(conn(AiProvider.openRouter, 'x/y'), '{"error":{"code":429,"message":"Rate limit exceeded upstream"}}');
      await expectLater(client.complete(system: 'S', user: 'U'),
          throwsA(isA<AiException>().having((e) => e.status, 'status', 429)));
    });

    test('the answer and its rating are read from plain text, or from JSON as before', () {
      final plain = AiAssistant.parseAnswer('You can save **5,000**.\n\nCONFIDENCE: 85');
      expect((plain.text, plain.rating), ('You can save **5,000**.', 85));
      final json = AiAssistant.parseAnswer('{"answer":"Old style","confidence":64}');
      expect((json.text, json.rating), ('Old style', 64));
      final none = AiAssistant.parseAnswer('No rating here.');
      expect((none.text, none.rating), ('No rating here.', null));
    });

    test('while an answer is written, JSON, the rating line and half a bold figure stay hidden', () {
      expect(AiAssistant.visibleText('{"answer": "x'), '');
      expect(AiAssistant.visibleText('Line one\nCONFIDEN'), 'Line one');
      expect(AiAssistant.visibleText('Spent **4,5'), 'Spent');
      expect(AiAssistant.visibleText('Spent **4,500** on food'), 'Spent **4,500** on food');
    });

    test('reasoning a model writes before its answer never shows', () {
      expect(AiClient.withoutThinking('<think>plan it</think>Hello'), 'Hello');
      expect(AiClient.withoutThinking('Hi <think>still thinking'), 'Hi ');
      expect(AiAssistant.visibleText('<think>about rent'), '');
      expect(AiAssistant.visibleText('<think>x</think>\nYou spent **900**'), 'You spent **900**');
    });
  });

  group('connection setup', () {
    test('keys with a unique prefix pick their service; a bare sk- key does not', () {
      expect(AiProvider.detect('sk-ant-abc'), AiProvider.claude);
      expect(AiProvider.detect('AIzaSyAbc'), AiProvider.gemini);
      expect(AiProvider.detect('nvapi-abc'), AiProvider.nvidia);
      expect(AiProvider.detect('sk-or-v1-abc'), AiProvider.openRouter);
      expect(AiProvider.detect('gsk_abc'), AiProvider.groq);
      expect(AiProvider.detect('sk-abc'), isNull);
    });

    test('only https, or http to this device, is accepted for a custom address', () {
      expect(isAllowedAiBaseUrl('https://example.com/v1'), isTrue);
      expect(isAllowedAiBaseUrl('http://10.0.2.2:8080/v1'), isTrue);
      expect(isAllowedAiBaseUrl('http://example.com/v1'), isFalse);
      expect(isAllowedAiBaseUrl('not a url'), isFalse);
    });

    test('the saved connection reads back, and a broken one reads as none', () {
      final c = conn(AiProvider.nvidia, 'meta/llama-3.1-8b-instruct');
      final back = AiConnection.fromJson(c.toJson())!;
      expect((back.providerId, back.apiKey, back.model, back.baseUrl),
          (c.providerId, c.apiKey, c.model, c.baseUrl));
      expect(AiConnection.fromJson('{broken'), isNull);
    });

    test('Gemini starts from the newest stable flash model; retired and preview builds come later', () {
      final r = AiClient.rankModels(AiProvider.gemini, ['aqa', 'gemini-1.5-flash', 'gemini-2.0-flash',
          'gemini-2.0-flash-live-001', 'gemini-2.5-flash', 'gemini-2.5-pro', 'gemini-3-flash-preview']);
      expect(r.take(3), ['gemini-2.5-flash', 'gemini-2.0-flash', 'gemini-1.5-flash']);
      expect(r.length, 7);
    });

    test('every number of a version counts, so the newest comes first', () {
      const sonnet = AiProvider('t', 'T', AiFormat.openAi, '', preferred: ['sonnet']);
      expect(AiClient.rankModels(sonnet, ['claude-sonnet-5', 'claude-sonnet-5-5', 'claude-sonnet-5-6']),
          ['claude-sonnet-5-6', 'claude-sonnet-5-5', 'claude-sonnet-5']);
    });

    test('the default model follows the service preference, else the first listed', () {
      expect(AiClient.pickDefaultModel(AiProvider.claude, ['claude-haiku-5-5', 'claude-opus-5-5']), 'claude-opus-5-5');
      expect(AiClient.pickDefaultModel(AiProvider.claude, ['claude-opus-5-5', 'claude-sonnet-5-5']), 'claude-sonnet-5-5');
      expect(AiClient.pickDefaultModel(AiProvider.gemini, ['gemini-pro', 'gemini-x-flash']), 'gemini-x-flash');
      expect(AiClient.pickDefaultModel(AiProvider.custom, ['b', 'a']), 'b');
      expect(AiClient.pickDefaultModel(AiProvider.custom, []), isNull);
    });
  });

  group('typed records, read on the phone', () {
    final created = DateTime(2026, 1, 1);
    Account account(int id, String name) => Account(
        id: id, name: name, type: 'Bank', balance: 0, icon: 'a', color: '000000', isShared: false, createdAt: created);
    final accounts = [account(1, 'Cash'), account(2, 'HDFC Savings'), account(3, 'HDFC')];

    test('an expense, with the title left after the amount and small words', () {
      final e = EntryParser.parse('spent 100 on pani puri', accounts, today: today)!;
      expect((e.type, e.amount, e.title, e.date, e.accountId), ('expense', 100.0, 'Pani puri', today, null));
    });

    test('income with paise, an account and yesterday', () {
      final e = EntryParser.parse('got salary 50,000.50 in HDFC Savings yesterday', accounts, today: today)!;
      expect((e.type, e.amount, e.title, e.accountId), ('income', 50000.50, 'Salary', 2));
      expect(e.date, DateTime(2026, 12, 23));
    });

    test('a transfer names where it came from and went to', () {
      final e = EntryParser.parse('moved 2k from HDFC to Cash', accounts, today: today)!;
      expect((e.type, e.amount, e.accountId, e.toAccountId), ('transfer', 2000.0, 3, 1));
    });

    test('a transfer with no target is kept, so the quick-add box can ask where it went', () {
      final e = EntryParser.parse('moved 500 from HDFC', accounts, today: today)!;
      expect((e.type, e.accountId, e.toAccountId), ('transfer', 3, null));
    });

    test('"sent" to a person is spending; to an own account it is a transfer', () {
      expect(EntryParser.parse('sent 500 to Ravi', accounts, today: today)!.type, 'expense');
      expect(EntryParser.parse('sent 500 to Cash', accounts, today: today)!.type, 'transfer');
    });

    String? read(String text) {
      final e = EntryParser.parse(text, accounts, today: today);
      return e == null ? null : '${e.type} ${e.amount} ${e.title}';
    }

    test('amounts written with Indian number words are read in full; unclear units save nothing', () {
      expect(read('spent 5 thousand on shoes'), 'expense 5000.0 Shoes');
      expect(read('spent 5 thousands on shoes'), 'expense 5000.0 Shoes');
      expect(read('spent 2 hazar on gifts'), 'expense 2000.0 Gifts');
      expect(read('got 1 crore from flat sale'), 'income 10000000.0 Flat sale');
      expect(read('paid Rs. 500/- for haircut'), 'expense 500.0 Haircut');
      for (final unclear in ['got 1.2 cr from flat sale', 'spent 2.5L on car', 'got 5000 Cr salary', 'got 100000 crore from flat sale']) {
        expect(read(unclear), isNull, reason: unclear);
      }
    });

    test('money someone paid the user is income; a purchase "got" for an amount is not', () {
      expect(read('got paid 50000 salary'), 'income 50000.0 Salary');
      expect(read('ravi paid me 500'), 'income 500.0 Ravi');
      expect(read('mom gave me 2000 for petrol'), 'income 2000.0 Mom for petrol');
      expect(read('ravi transferred 500 to me'), 'income 500.0 Ravi');
      expect(EntryParser.parse('ravi sent me 500 in HDFC', accounts, today: today)!.accountId, 3, reason: 'where it arrived');
      expect(read('got 500 for selling books'), 'income 500.0 Selling books');
      expect(read('got shoes for 2000'), isNull, reason: 'bought, not received');
      expect(read('got a refund 500 paid by card'), isNull, reason: 'both ways at once');
      expect(read('sent 500 to meera'), 'expense 500.0 Meera');
    });

    test('a note that someone will pay the user back keeps it from being income; "us" is the user, not the US', () {
      expect(read('ravi paid 500 to me'), 'income 500.0 Ravi');
      expect(read('ravi sent me 500 via bank transfer'), 'income 500.0 Ravi via bank', reason: '"transfer" names how');
      for (final paid in ['spent 800 on cab, office will pay me back', 'paid 500 for the book ravi gave me']) {
        expect(read(paid), isNull, reason: 'the user paid, so not sure which way it went: $paid');
      }
      final client = EntryParser.parse('client paid us 50000 in HDFC', accounts, today: today)!;
      expect((client.type, client.title, client.accountId), ('income', 'Client', 3));
      expect(read('mom gave us 2000 for groceries'), 'income 2000.0 Mom for groceries');
      expect(read('paid US visa fee 16000'), 'expense 16000.0 US visa fee');
      expect(EntryParser.parse('moved 2000 to US stocks', accounts, today: today)!.type, 'transfer');
    });

    test('a card bill paid is a move into the card; a purchase on the card stays spending', () {
      final withCard = [account(1, 'HDFC'), account(3, 'SBI Card').copyWith(type: 'Credit Card')];
      ParsedEntry? card(String text) => EntryParser.parse(text, withCard, today: today);
      final bill = card('paid 12000 sbi card bill')!;
      expect((bill.type, bill.accountId, bill.toAccountId), ('transfer', null, 3), reason: 'the quick-add box picks the source');
      final named = card('paid 12000 to SBI Card from HDFC')!;
      expect((named.type, named.accountId, named.toAccountId), ('transfer', 1, 3));
      for (final purchase in ['paid 999 for netflix from sbi card', 'paid 1500 electricity bill on sbi card', 'paid jio bill 299 with sbi card']) {
        final e = card(purchase)!;
        expect((e.type, e.accountId), ('expense', 3), reason: purchase);
      }
      expect(card('paid 12000 credit card bill'), isNull, reason: 'which card is not named');
      // Quick add then offers the cards first as where it went.
      expect(EntryParser.isCardBill('paid 12000 credit card bill'), isTrue);
      expect(EntryParser.isCardBill('lunch 500 by card payment'), isFalse);
    });

    test('a record that names nothing but the money gets a fallback title, so Quick add asks its category', () {
      for (final (text, title) in [('got paid 50000', 'Income'), ('spent 500', 'Expense'), ('got salary 50000', 'Salary')]) {
        final e = EntryParser.parse(text, accounts, today: today)!;
        expect((e.title, EntryParser.fallbackTitles.contains(e.title)), (title, title != 'Salary'), reason: text);
      }
    });

    test('"cc bill", "into" and "towards" are card bills too; a purchase "by card payment" stays spending', () {
      final withCard = [account(1, 'HDFC'), account(3, 'SBI Card').copyWith(type: 'Credit Card')];
      ParsedEntry? card(String text) => EntryParser.parse(text, withCard, today: today);
      for (final bill in ['paid 12000 into sbi card', 'paid 12000 towards sbi card']) {
        final e = card(bill)!;
        expect((e.type, e.toAccountId, e.title), ('transfer', 3, 'Transfer'), reason: bill);
      }
      for (final unnamed in ['paid 12000 cc bill', 'paid 12000 credit card payment']) {
        expect(card(unnamed), isNull, reason: 'which card is not named: $unnamed');
      }
      for (final purchase in ['paid 500 for lunch by card payment', 'spent 1200 on dinner, card payment']) {
        expect(card(purchase)!.type, 'expense', reason: purchase);
      }
      expect(EntryParser.parse('moved 2000 into HDFC', accounts, today: today)!.toAccountId, 3, reason: 'where it went');
    });

    test('questions and unclear records are never saved', () {
      expect(EntryParser.parse('how much did I spend on food', accounts), isNull);
      expect(EntryParser.parse('spent 100?', accounts), isNull);
      expect(EntryParser.parse('spent 100 for 2 plates', accounts), isNull, reason: 'two numbers: not sure which is the amount');
      expect(EntryParser.parse('pani puri 100', accounts), isNull, reason: 'no money word');
      expect(EntryParser.looksLikeEntry('spent 100 on 5 nov'), isTrue);
      expect(EntryParser.looksLikeEntry('show my food spending'), isFalse);
    });

    test('a question that states a figure first is a question; a record with "vs" in its title is a record', () {
      for (final q in [
        'my salary is 50000 how much can i save',
        'i spent 5000 on swiggy this month is that too much',
        'paid 20000 rent today how much is left',
        'got a bonus of 30000 where should i keep it',
        'spent 3000 on food last month vs 2000 this month why',
        '500 se zyada kharcha kahan hua',
        'kharcha 2000 se zyada kis par hua',
      ]) {
        expect(EntryParser.asksSomething(q), isTrue, reason: q);
      }
      for (final record in [
        'spent 100 on pani puri',
        'spent 1500 on india vs pakistan tickets',
        'paid 800 for rcb vs csk match',
        'chai 20 kharcha',
        'bijli ka bill bhara 1200',
      ]) {
        expect(EntryParser.asksSomething(record), isFalse, reason: record);
        expect(EntryParser.parse(record, accounts, today: today), isNotNull, reason: record);
      }
    });

    DateTime? dateOf(String text, [DateTime? on]) => EntryParser.parse(text, accounts, today: on ?? today)?.date;

    test('a mentioned date becomes the record date, and leaves the title', () {
      final e = EntryParser.parse('spent 250 on biryani on 5 nov', accounts, today: today)!;
      expect((e.amount, e.title, e.date), (250.0, 'Biryani', DateTime(2026, 11, 5)));
      expect(dateOf('got 50000 salary on 1st December 2025'), DateTime(2025, 12, 1));
      expect(dateOf('spent 80 on tea on nov 5th'), DateTime(2026, 11, 5));
      expect(dateOf('spent 300 on dinner on 5/11'), DateTime(2026, 11, 5), reason: 'day first');
      expect(dateOf('spent 300 on dinner 05-11-2025'), DateTime(2025, 11, 5));
      expect(dateOf('spent 120 on lunch 3 days ago'), DateTime(2026, 12, 21));
      expect(dateOf('spent 200 on petrol last monday'), DateTime(2026, 12, 21));
      expect(dateOf('spent 200 on petrol on thursday'), today);
      expect(dateOf('spent 200 on petrol last thursday'), DateTime(2026, 12, 17));
    });

    test('a day with no year that is still ahead is last year\'s', () {
      expect(dateOf('spent 250 on biryani on 30 dec'), DateTime(2025, 12, 30));
      expect(dateOf('paid 500 rent 30 dec', DateTime(2027, 1, 2)), DateTime(2026, 12, 30));
    });

    test('a date that is not a real day, or two dates, saves nothing', () {
      expect(EntryParser.parse('spent 100 on 31 nov', accounts, today: today), isNull);
      expect(EntryParser.parse('spent 100 on 29 feb', accounts, today: today), isNull);
      expect(dateOf('spent 100 on 29 feb', DateTime(2028, 3, 1)), DateTime(2028, 2, 29));
      expect(EntryParser.parse('spent 100 on 5 nov and 6 nov', accounts, today: today), isNull);
    });

    test('numbers that are not dates stay what they are', () {
      expect(dateOf('bought 1/2 kg onions for 40'), isNot(DateTime(2026, 2, 1)));
      expect(dateOf('spent 40 on 1/2 plate momos'), isNot(DateTime(2026, 2, 1)));
      final e = EntryParser.parse('paid 50 march rent', accounts, today: today)!;
      expect((e.amount, e.title, e.date), (50.0, 'March rent', today));
    });

    test('last night is yesterday; a week or month with no day is asked about, not dated today', () {
      expect(read('spent 800 on dinner last night'), 'expense 800.0 Dinner');
      expect(dateOf('spent 800 on dinner last night'), DateTime(2026, 12, 23));
      expect(read('paid 5000 rent last month'), isNull);
      expect(EntryParser.needsDay('paid 5000 rent last month'), isTrue);
      expect(dateOf('paid rent for last month 5000'), today, reason: 'paid now for last month');
      expect(dateOf("paid last month's electricity bill 1200"), today);
      expect(dateOf('paid 5000 rent last month on 5 nov'), DateTime(2026, 11, 5));
      expect(dateOf('paid 500 for movie tomorrow'), today, reason: 'the money moved today');
    });

    test('a day with no month next to "last month" is asked about, not dated this month', () {
      expect(read('paid 5000 rent last month on 5th'), isNull, reason: 'the 5th of which month');
      expect(EntryParser.needsDay('paid 5000 rent last month on 5th'), isTrue);
      expect(read('spent 2000 last week on monday'), isNull);
      expect(dateOf('paid rent for last month 5000 on 5th'), DateTime(2026, 12, 5), reason: 'paid this month, for last month');
    });

    test('a day of the month alone, "days back" and Hindi spending words are read on the phone', () {
      expect(dateOf('paid electricity bill 1200 on 5th'), DateTime(2026, 12, 5));
      expect(dateOf('paid electricity bill 1200 on the 21st from HDFC'), DateTime(2026, 12, 21));
      expect(dateOf('paid electricity bill 1200 on 28th'), DateTime(2026, 11, 28), reason: 'the 28th is still ahead this month');
      expect(EntryParser.readDate('paid 1200 on 30th', today: DateTime(2027, 3, 2)), isNull, reason: 'February has no 30th');
      expect(read('spent 50 on 2nd plate'), isNull, reason: 'a number here, not a day');
      expect(dateOf('spent 300 on lunch 2 days back'), DateTime(2026, 12, 22));
      expect(read('chai 20 kharcha'), 'expense 20.0 Chai');
      expect(read('bijli ka bill bhara 1200'), 'expense 1200.0 Bijli ka bill');
      expect(read('uber 230'), isNull, reason: 'no money word: the quick-add box asks spent or received');
      expect(read('spent uber 230'), 'expense 230.0 Uber');
    });

    test('digits in an account name are not the amount', () {
      final digits = [account(1, 'HDFC 1234'), account(2, 'SBI 2')];
      final rent = EntryParser.parse('paid 15000 rent from HDFC 1234', digits, today: today)!;
      expect((rent.amount, rent.title, rent.accountId), (15000.0, 'Rent', 1));
      final moved = EntryParser.parse('moved 2000 from HDFC 1234 to SBI 2', digits, today: today)!;
      expect((moved.type, moved.amount, moved.accountId, moved.toAccountId), ('transfer', 2000.0, 1, 2));
      expect(EntryParser.parse('paid rent from HDFC 1234', digits, today: today), isNull, reason: 'no amount was typed');
    });
  });

  group('category from the user\'s own history', () {
    Category cat(int id, String name, [String type = 'expense']) =>
        Category(id: id, name: name, icon: 'category', color: '757575', isDefault: false, type: type);
    final cats = [cat(1, 'Food'), cat(2, 'Transport'), cat(3, 'Snacks'), cat(4, 'Shopping')];
    var n = 0;
    Transaction tx(String title, int categoryId, {String type = 'expense', int? to, int? sub}) => Transaction(
          id: ++n,
          accountId: 1,
          categoryId: categoryId,
          subcategoryId: sub,
          title: title,
          amount: 50,
          type: type,
          date: DateTime(2026, 12, 1),
          isPrivate: false,
          createdAt: DateTime(2026, 12, 1),
          transferToAccountId: to,
        );

    test('a word never seen before is not guessed; the most used categories are offered', () {
      final history = [tx('Lunch', 1), tx('Dinner', 1), tx('Lunch', 1), tx('Bus', 2)];
      final g = AiCategorizationHelper.guess('Pani puri', 'expense', history, cats);
      expect(g.isSure, isFalse);
      expect(g.candidates.first, 1);
      expect(g.candidates, hasLength(4));
    });

    test('after the user files it once, the same title is sure', () {
      final history = [tx('Lunch', 1), tx('Pani puri', 3)];
      final g = AiCategorizationHelper.guess('pani puri', 'expense', history, cats);
      expect((g.isSure, g.categoryId), (true, 3));
    });

    test('a known word in a new title is sure when the history is clear', () {
      final history = [tx('Rapido office', 2), tx('Rapido home', 2), tx('Rapido airport', 2), tx('Lunch', 1)];
      final g = AiCategorizationHelper.guess('Rapido to mall', 'expense', history, cats);
      expect((g.isSure, g.categoryId), (true, 2));
    });

    test('a word filed under two categories equally is asked about', () {
      final history = [tx('Tea', 1), tx('Tea', 3)];
      final g = AiCategorizationHelper.guess('Tea', 'expense', history, cats);
      expect(g.isSure, isFalse);
      expect(g.candidates.take(2).toSet(), {1, 3});
    });

    test('transfers and card payments are not learned from', () {
      final history = [tx('Pani puri', 4, type: 'transfer'), tx('Pani puri', 4, to: 2)];
      expect(AiCategorizationHelper.guess('Pani puri', 'expense', history, cats).isSure, isFalse);
    });

    test('a title naming a category files it there', () {
      final g = AiCategorizationHelper.guess('Shopping at mall', 'expense', const [], cats);
      expect((g.isSure, g.categoryId), (true, 4));
    });

    test('merchant words match whole words only, and common Indian names are known', () {
      final seeded = [cat(1, 'Food'), cat(2, 'Transport'), cat(5, 'Rent'), cat(6, 'Utilities')];
      for (final asked in ['Cabbage', 'Gift for parent', 'Business lunch', 'Watermelon']) {
        expect(AiCategorizationHelper.guess(asked, 'expense', const [], seeded).isSure, isFalse, reason: asked);
      }
      expect(AiCategorizationHelper.guess('Swiggy', 'expense', const [], seeded).categoryId, 1);
      expect(AiCategorizationHelper.guess('Jio recharge', 'expense', const [], seeded).categoryId, 6);
      expect(AiCategorizationHelper.guess('Cabs to airport', 'expense', const [], seeded).categoryId, 2);
    });

    test('small words are not learned, and a merchant word for another category is asked about', () {
      final history = [for (var i = 0; i < 70; i++) tx('Lunch at office', 1), for (var i = 0; i < 30; i++) tx('Bus to office', 2)];
      final withFun = [...cats, cat(7, 'Entertainment')];
      expect(AiCategorizationHelper.guess('Movie at PVR', 'expense', history, withFun).categoryId, 7);
      final mixed = AiCategorizationHelper.guess('Movie with office friends', 'expense', history, withFun);
      expect((mixed.isSure, mixed.candidates.first), (false, 7));
      expect(AiCategorizationHelper.guess('Lunch at canteen', 'expense', history, withFun).categoryId, 1);
    });

    test("a merchant word the user files under their own category stays there, over the built-in list", () {
      final own = [cat(1, 'Food'), cat(2, 'Transport'), cat(9, 'Groceries'), cat(10, 'Fuel')];
      final history = [for (var i = 0; i < 20; i++) tx('Blinkit order', 9), for (var i = 0; i < 20; i++) tx('Petrol HP', 10)];
      expect(AiCategorizationHelper.guess('Blinkit milk', 'expense', history, own).categoryId, 9);
      expect(AiCategorizationHelper.guess('Petrol Indian Oil', 'expense', history, own).categoryId, 10);
    });

    test('a record saved under a subcategory teaches the subcategory, not its parent', () {
      const chaat = Category(id: 8, name: 'Chaat', icon: 'category', color: '757575', isDefault: false, type: 'expense', parentId: 1);
      final g = AiCategorizationHelper.guess('Pani puri', 'expense', [tx('Pani puri', 1, sub: 8)], [...cats, chaat]);
      expect((g.isSure, g.categoryId), (true, 8));
    });

    test('after a change of category the newest records lead: asked first, then sure after three', () {
      final history = [for (var i = 0; i < 4; i++) tx('Pani puri', 3), tx('Pani puri', 1)];
      final once = AiCategorizationHelper.guess('Pani puri', 'expense', history, cats);
      expect((once.isSure, once.candidates.first), (false, 1));
      final thrice = AiCategorizationHelper.guess('Pani puri', 'expense', [...history, tx('Pani puri', 1), tx('Pani puri', 1)], cats);
      expect((thrice.isSure, thrice.categoryId), (true, 1));
    });
  });
}
