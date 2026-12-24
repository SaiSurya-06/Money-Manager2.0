import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';

/// OFF-07: after the AI fails, the chat answers on the phone at once instead of waiting on the AI again.
void main() {
  final now = DateTime(2026, 12, 25, 10, 30);

  test('a key or model the service refuses pauses the AI until the connection changes', () {
    for (final status in [401, 402, 403, 404]) {
      expect(chatAiPausedUntil(status, now), DateTime(9999), reason: '$status');
    }
  });

  test('a timeout, rate limit, outage or no status pauses the AI for two minutes', () {
    for (final status in [null, 408, 429, 500, 502, 503]) {
      expect(chatAiPausedUntil(status, now), DateTime(2026, 12, 25, 10, 32), reason: '$status');
    }
  });

  test('any other failure does not pause the AI', () {
    for (final status in [400, 413, 422]) {
      expect(chatAiPausedUntil(status, now), isNull, reason: '$status');
    }
  });
}
