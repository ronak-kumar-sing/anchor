import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anchor/data/remote/todoist_api.dart';

/// Answers requests from [reply] and records them, so no test calls Todoist.
class _FakeTodoist implements HttpClientAdapter {
  _FakeTodoist(this.reply);

  final (int, Object) Function(RequestOptions) reply;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final (status, body) = reply(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

TodoistApi _api(_FakeTodoist server) {
  final dio = Dio(BaseOptions(baseUrl: 'https://todoist.invalid/api/v1'))
    ..httpClientAdapter = server;
  return TodoistApi(dio: dio)..setToken('test-token');
}

void main() {
  test('reads every page of tasks, sending the token', () async {
    final server = _FakeTodoist((request) {
      final secondPage = request.queryParameters['cursor'] == 'next';
      return (
        200,
        {
          'results': [
            {
              'id': secondPage ? '2' : '1',
              'content': secondPage ? 'Second' : 'First',
              'priority': 4,
            },
          ],
          'next_cursor': secondPage ? null : 'next',
        },
      );
    });

    final (ok, tasks) = await _api(server).getTasksWithStatus();

    expect(ok, isTrue);
    expect(tasks.map((t) => t.title), ['First', 'Second']);
    // Todoist's 4 is the urgent level, which Anchor calls 1.
    expect(tasks.first.priority, 1);
    expect(server.requests, hasLength(2));
    expect(server.requests.first.headers['Authorization'], 'Bearer test-token');
  });

  test('a refused token is reported, not treated as an empty list', () async {
    final api = _api(_FakeTodoist((_) => (401, {'error': 'Unauthorized'})));

    final (ok, message) = await api.testConnectionWithDetails();
    expect(ok, isFalse);
    expect(message, startsWith('Unauthorized'));
    expect((await api.getTasksWithStatus()).$1, isFalse);
  });
}
