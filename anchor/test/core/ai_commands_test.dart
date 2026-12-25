import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anchor/core/services/ai_control_service.dart';
import 'package:anchor/data/remote/gemini_api.dart';

/// Records each request and answers like the Gemini API.
class _FakeGemini implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode({
        'models': <Object>[],
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': 'OK'},
              ],
            },
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('India time needs the whole word', () {
    for (final text in ['list my tasks', 'show my history', 'i exist']) {
      expect(AiControlService.asksForIndiaTime(text), isFalse, reason: text);
    }
    for (final text in ['switch to ist', 'show india time']) {
      expect(AiControlService.asksForIndiaTime(text), isTrue, reason: text);
    }
  });

  test('optimizing needs the message to be about the phone', () {
    String? preset(String text) =>
        AiControlService.requestedOptimizePreset(text);

    expect(preset('how do i boost my productivity?'), isNull);
    expect(preset('optimize my study plan'), isNull);
    expect(preset('optimize phone for bgmi'), 'bgmi_boost');
    expect(preset('boost battery'), 'focus_battery');
    expect(preset('boost my game'), 'bgmi_boost');
    expect(preset('optimize my game plan'), isNull);
    expect(preset('clear cache'), 'clean_cache');
  });

  test('the Gemini key is sent in a header, not in the URL', () async {
    final server = _FakeGemini();
    final dio = Dio(BaseOptions(baseUrl: 'https://gemini.invalid/v1beta'))
      ..httpClientAdapter = server;
    final api = GeminiApi(dio: dio)..setApiKey('test-key');

    expect((await api.testConnectionWithDetails()).$1, isTrue);
    await api.listModels();

    expect(server.requests, hasLength(2));
    for (final request in server.requests) {
      expect(request.uri.toString(), isNot(contains('test-key')));
      expect(request.headers['x-goog-api-key'], 'test-key');
    }
  });
}
