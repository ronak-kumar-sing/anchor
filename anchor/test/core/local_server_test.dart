import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anchor/core/services/local_request_guard.dart';
import 'package:anchor/core/services/mcp_bridge_service.dart';
import 'package:anchor/data/local/database.dart';
import 'package:anchor/providers/database_provider.dart';

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isAllowedLocalRequest', () {
    bool allowed(String? origin, {String? host = '127.0.0.1:8765'}) =>
        isAllowedLocalRequest(host: host, origin: origin);

    test('answers native clients, extensions and localhost pages', () {
      expect(allowed(null), isTrue);
      expect(allowed('chrome-extension://abcdef'), isTrue);
      expect(allowed('moz-extension://abcdef'), isTrue);
      expect(allowed('http://localhost:3000'), isTrue);
      expect(allowed(null, host: 'localhost:8765'), isTrue);
    });

    test('refuses web pages', () {
      expect(allowed('https://example.com'), isFalse);
      expect(allowed('http://localhost.example.com'), isFalse);
      expect(allowed('null'), isFalse);
      expect(allowed(''), isFalse);
    });

    test('refuses a rebound host name', () {
      expect(allowed(null, host: 'attacker.example:8765'), isFalse);
      expect(allowed(null, host: null), isFalse);
    });
  });

  test('server auto-starts on desktop but not on Android', () async {
    Future<bool> autoStart(
      Map<String, Object> stored, {
      required bool isAndroid,
    }) async {
      SharedPreferences.setMockInitialValues(stored);
      return McpBridgeController.shouldAutoStart(
        await SharedPreferences.getInstance(),
        isAndroid: isAndroid,
      );
    }

    expect(await autoStart({}, isAndroid: false), isTrue);
    expect(await autoStart({}, isAndroid: true), isFalse);
    // Written by the old auto-start, so it is not a choice the user made.
    expect(
      await autoStart({'mcp_server_enabled': true}, isAndroid: true),
      isFalse,
    );
    expect(
      await autoStart({'mcp_server_enabled': false}, isAndroid: false),
      isFalse,
    );
    expect(
      await autoStart({'mcp_server_user_choice': true}, isAndroid: true),
      isTrue,
    );
  });

  group('running server', () {
    late ProviderContainer container;
    late AnchorDatabase db;
    late McpBridgeController server;
    late int port;
    late HttpClient client;

    setUp(() async {
      // The test binding replaces HttpClient with a stub; use the real one.
      HttpOverrides.global = null;
      client = HttpClient();
      SharedPreferences.setMockInitialValues({'mcp_server_enabled': false});
      db = AnchorDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      server = container.read(mcpBridgeProvider.notifier);
      port = await _freePort();
      expect(await server.startServer(port: port), isTrue);
    });

    tearDown(() async {
      await server.stopServer();
      container.dispose();
      await db.close();
    });

    Future<(int, String?, String)> send(
      String method,
      String path, {
      String? origin,
      Object? body,
    }) async {
      final request = await client.open(method, '127.0.0.1', port, path);
      if (origin != null) request.headers.set('origin', origin);
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close();
      return (
        response.statusCode,
        response.headers.value('access-control-allow-origin'),
        await utf8.decoder.bind(response).join(),
      );
    }

    test('a web page cannot call tools', () async {
      final (status, allowOrigin, _) = await send(
        'POST',
        '/mcp',
        origin: 'https://example.com',
        body: {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {
            'name': 'add_task',
            'arguments': {'title': 'injected'},
          },
        },
      );
      expect(status, HttpStatus.forbidden);
      expect(allowOrigin, isNull);
      expect(await db.select(db.tasks).get(), isEmpty);
    });

    test('the browser extension is still answered', () async {
      final (status, allowOrigin, body) = await send(
        'GET',
        '/health',
        origin: 'chrome-extension://abc',
      );
      expect(status, HttpStatus.ok);
      expect(allowOrigin, 'chrome-extension://abc');
      expect(body, contains('anchor-smarterphone-mcp'));
    });

    test('complete_task needs a keyword', () async {
      expect(await server.invokeLocalTool('complete_task', {'keyword': '  '}), {
        'error': 'keyword required',
      });
    });
  });
}
