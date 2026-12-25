import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../data/local/database.dart';
import '../../modules/smarterphone/launcher_service.dart';
import '../../modules/smarterphone/smarterphone_models.dart';
import '../../providers/database_provider.dart';
import '../../providers/screen_time_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';
import 'cloud_sync_service.dart';
import 'focus_guard_service.dart';
import 'local_request_guard.dart';
import 'notification_feed_service.dart';
import 'phone_optimizer_service.dart';

const _mcpUuid = Uuid();

@immutable
class McpToolSpec {
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  const McpToolSpec({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'inputSchema': inputSchema,
      };
}

@immutable
class McpBridgeState {
  final bool serverRunning;
  final int serverPort;
  final String? serverError;
  final int requestCount;
  final String? lastCalledTool;
  final String externalMcpUrl;
  final bool externalConnected;
  final List<McpToolSpec> externalTools;
  final String? externalStatusMessage;
  final bool geminiAppInstalled;

  const McpBridgeState({
    this.serverRunning = false,
    this.serverPort = 8765,
    this.serverError,
    this.requestCount = 0,
    this.lastCalledTool,
    this.externalMcpUrl = 'http://127.0.0.1:8080/mcp',
    this.externalConnected = false,
    this.externalTools = const [],
    this.externalStatusMessage,
    this.geminiAppInstalled = false,
  });

  String get localEndpoint => 'http://127.0.0.1:$serverPort/mcp';

  McpBridgeState copyWith({
    bool? serverRunning,
    int? serverPort,
    String? serverError,
    bool clearServerError = false,
    int? requestCount,
    String? lastCalledTool,
    String? externalMcpUrl,
    bool? externalConnected,
    List<McpToolSpec>? externalTools,
    String? externalStatusMessage,
    bool? geminiAppInstalled,
  }) {
    return McpBridgeState(
      serverRunning: serverRunning ?? this.serverRunning,
      serverPort: serverPort ?? this.serverPort,
      serverError: clearServerError ? null : (serverError ?? this.serverError),
      requestCount: requestCount ?? this.requestCount,
      lastCalledTool: lastCalledTool ?? this.lastCalledTool,
      externalMcpUrl: externalMcpUrl ?? this.externalMcpUrl,
      externalConnected: externalConnected ?? this.externalConnected,
      externalTools: externalTools ?? this.externalTools,
      externalStatusMessage:
          externalStatusMessage ?? this.externalStatusMessage,
      geminiAppInstalled: geminiAppInstalled ?? this.geminiAppInstalled,
    );
  }
}

/// Real Model Context Protocol (MCP) JSON-RPC 2.0 server & client + Google
/// Gemini Android app bridge (`com.google.android.apps.bard`).
class McpBridgeController extends Notifier<McpBridgeState> {
  /// The on/off switch as the user last set it.
  static const _kServerChoice = 'mcp_server_user_choice';

  /// Older key. Auto-start also wrote `true` to it, so only a stored `false`
  /// says anything about what the user wanted.
  static const _kLegacyEnabled = 'mcp_server_enabled';
  static const _kServerPort = 'mcp_server_port';
  static const _kExternalUrl = 'mcp_external_url';

  HttpServer? _server;
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 15),
  ));

  static final List<McpToolSpec> builtInTools = [
    const McpToolSpec(
      name: 'get_phone_status',
      description:
          'Get live IST clock, screen time, BGMI & game time, battery, RAM, and Focus Guard rules.',
      inputSchema: {'type': 'object', 'properties': {}},
    ),
    const McpToolSpec(
      name: 'get_tasks',
      description: 'List active Anchor tasks synced across SmarterPhone & Todoist.',
      inputSchema: {'type': 'object', 'properties': {}},
    ),
    const McpToolSpec(
      name: 'add_task',
      description: 'Create a new task in Anchor & sync it to SmarterPhone screen.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Task title'},
        },
        'required': ['title'],
      },
    ),
    const McpToolSpec(
      name: 'complete_task',
      description: 'Mark an active Anchor task completed by title keyword.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'keyword': {'type': 'string'},
        },
        'required': ['keyword'],
      },
    ),
    const McpToolSpec(
      name: 'block_app',
      description: 'Block a distraction app (e.g. instagram, youtube, reddit).',
      inputSchema: {
        'type': 'object',
        'properties': {
          'app': {'type': 'string'},
        },
        'required': ['app'],
      },
    ),
    const McpToolSpec(
      name: 'unblock_app',
      description: 'Unblock an app permanently or grant temporary minutes.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'app': {'type': 'string'},
          'minutes': {'type': 'integer'},
        },
        'required': ['app'],
      },
    ),
    const McpToolSpec(
      name: 'set_game_rules',
      description: 'Configure daily game timer minutes and weekend-only mode.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'weekendsOnly': {'type': 'boolean'},
          'dailyLimitMinutes': {'type': 'integer'},
        },
      },
    ),
    const McpToolSpec(
      name: 'set_black_app',
      description: 'Mark/unmark an app as a Black App (auto switches phone to Black & White when opened).',
      inputSchema: {
        'type': 'object',
        'properties': {
          'app': {'type': 'string'},
          'enabled': {'type': 'boolean'},
        },
        'required': ['app'],
      },
    ),
    const McpToolSpec(
      name: 'set_full_bw',
      description: 'Turn full-phone Black & White (no colour) ON or OFF.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'enabled': {'type': 'boolean'},
        },
        'required': ['enabled'],
      },
    ),
    const McpToolSpec(
      name: 'get_notifications',
      description: 'Read recent WhatsApp & Android notifications in IST time.',
      inputSchema: {'type': 'object', 'properties': {}},
    ),
    const McpToolSpec(
      name: 'optimize_phone_preset',
      description:
          'Apply optimization preset: bgmi_boost, focus_battery, or clean_cache.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'preset': {
            'type': 'string',
            'enum': ['bgmi_boost', 'focus_battery', 'clean_cache'],
          },
        },
        'required': ['preset'],
      },
    ),
  ];

  /// Whether to start the server at launch. On Android every app on the phone
  /// can reach a loopback port, so there it stays off until switched on.
  @visibleForTesting
  static bool shouldAutoStart(
    SharedPreferences prefs, {
    required bool isAndroid,
  }) {
    final choice = prefs.getBool(_kServerChoice);
    if (choice != null) return choice;
    if (prefs.getBool(_kLegacyEnabled) == false) return false;
    return !isAndroid;
  }

  @override
  McpBridgeState build() {
    ref.onDispose(() {
      _server?.close(force: true);
      _server = null;
    });
    _init();
    return const McpBridgeState();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final port = prefs.getInt(_kServerPort) ?? 8765;
    final extUrl = prefs.getString(_kExternalUrl) ?? 'http://127.0.0.1:8080/mcp';
    final geminiInstalled = await LauncherService.instance.isGeminiInstalled();

    state = state.copyWith(
      serverPort: port,
      externalMcpUrl: extUrl,
      geminiAppInstalled: geminiInstalled,
    );

    if (!kIsWeb && shouldAutoStart(prefs, isAndroid: Platform.isAndroid)) {
      await _listen(port);
    }
  }

  /// Start Anchor's local MCP HTTP JSON-RPC 2.0 server (`http://127.0.0.1:8765/mcp`)
  /// because the user switched it on.
  Future<bool> startServer({int? port}) async {
    if (kIsWeb) return false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kServerChoice, true);
    return _listen(port ?? state.serverPort);
  }

  /// Stop the server because the user switched it off.
  Future<void> stopServer() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kServerChoice, false);
    await _close();
  }

  Future<bool> _listen(int port) async {
    await _close();
    try {
      final server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: true,
      );
      _server = server;
      server.listen(_handleHttpRequest);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kServerPort, port);

      state = state.copyWith(
        serverRunning: true,
        serverPort: port,
        clearServerError: true,
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        serverRunning: false,
        serverError: e.toString(),
      );
      return false;
    }
  }

  Future<void> _close() async {
    await _server?.close(force: true);
    _server = null;
    state = state.copyWith(serverRunning: false);
  }

  Future<void> _handleHttpRequest(HttpRequest req) async {
    req.response.headers.set('Content-Type', 'application/json; charset=utf-8');

    final origin = req.headers.value('origin');
    if (!isAllowedLocalRequest(
      host: req.headers.value(HttpHeaders.hostHeader),
      origin: origin,
    )) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.write(jsonEncode({'error': 'Origin not allowed'}));
      await req.response.close();
      return;
    }
    if (origin != null) {
      req.response.headers.set('Access-Control-Allow-Origin', origin);
      req.response.headers.set('Vary', 'Origin');
    }
    req.response.headers.set('Access-Control-Allow-Headers', 'Content-Type');
    req.response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');

    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    if (req.method == 'GET' && req.uri.path == '/health') {
      req.response.write(jsonEncode({
        'status': 'ok',
        'server': 'anchor-smarterphone-mcp',
        'version': '1.0.0',
        'tools': builtInTools.map((t) => t.name).toList(),
      }));
      await req.response.close();
      return;
    }

    if (req.method == 'GET' && req.uri.path == '/tools') {
      req.response.write(jsonEncode({
        'tools': builtInTools.map((t) => t.toJson()).toList(),
      }));
      await req.response.close();
      return;
    }

    if (req.method == 'GET' && req.uri.path == '/extension/state') {
      req.response.write(jsonEncode(await _buildExtensionStatePayload()));
      await req.response.close();
      return;
    }

    if (req.method == 'POST' && req.uri.path == '/extension/action') {
      try {
        final raw = await utf8.decoder.bind(req).join();
        final body = jsonDecode(raw) as Map<String, dynamic>;
        final payload = await _handleExtensionAction(body);
        req.response.write(jsonEncode(payload));
      } catch (e) {
        req.response.statusCode = HttpStatus.badRequest;
        req.response.write(jsonEncode({'ok': false, 'error': e.toString()}));
      }
      await req.response.close();
      return;
    }

    if (req.method != 'POST') {
      req.response.statusCode = HttpStatus.methodNotAllowed;
      req.response.write(jsonEncode({'error': 'Use POST /mcp or GET /health'}));
      await req.response.close();
      return;
    }

    try {
      final raw = await utf8.decoder.bind(req).join();
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final rpcResponse = await handleJsonRpc(body);
      if (rpcResponse == null) {
        req.response.statusCode = HttpStatus.accepted;
        await req.response.close();
        return;
      }
      req.response.write(jsonEncode(rpcResponse));
      await req.response.close();
    } catch (e) {
      req.response.statusCode = HttpStatus.badRequest;
      req.response.write(jsonEncode({
        'jsonrpc': '2.0',
        'id': null,
        'error': {'code': -32700, 'message': 'Invalid JSON-RPC request: $e'},
      }));
      await req.response.close();
    }
  }

  /// Process a single MCP JSON-RPC 2.0 payload (`initialize`, `tools/list`, `tools/call`).
  Future<Map<String, dynamic>?> handleJsonRpc(Map<String, dynamic> req) async {
    final id = req['id'];
    final method = req['method'] as String? ?? '';
    final rawParams = req['params'];
    final params = rawParams is Map
        ? Map<String, dynamic>.from(rawParams)
        : const <String, dynamic>{};

    if (method == 'notifications/initialized') {
      return null;
    }

    if (method == 'initialize') {
      return {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': '2024-11-05',
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {
            'name': 'anchor-smarterphone-mcp',
            'version': '1.0.0',
          },
        },
      };
    }

    if (method == 'tools/list') {
      return {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'tools': builtInTools.map((t) => t.toJson()).toList(),
        },
      };
    }

    if (method == 'tools/call') {
      final toolName = params['name'] as String? ?? '';
      final rawArgs = params['arguments'];
      final args = rawArgs is Map
          ? Map<String, dynamic>.from(rawArgs)
          : const <String, dynamic>{};
      final output = await invokeLocalTool(toolName, args);
      state = state.copyWith(
        requestCount: state.requestCount + 1,
        lastCalledTool: toolName,
      );
      return {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'content': [
            {
              'type': 'text',
              'text': jsonEncode(output),
            }
          ],
          'isError': false,
        },
      };
    }

    return {
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': -32601, 'message': 'Method not found: $method'},
    };
  }

  /// Execute an Anchor phone tool via MCP (used by HTTP server and Gemini bridge).
  Future<Map<String, dynamic>> invokeLocalTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    switch (name) {
      case 'get_phone_status':
        final report = await LauncherService.instance.getOptimizationReport();
        final guard = ref.read(focusGuardProvider);
        final screenMins =
            await ref.read(todayScreenTimeProvider.future).catchError((_) => 0);
        final gameMins =
            await ref.read(todayGameMinutesProvider.future).catchError((_) => 0);
        final bgmiMins =
            await ref.read(todayBgmiMinutesProvider.future).catchError((_) => 0);
        return {
          'istTime': formatIndiaTime12h(DateTime.now()),
          'screenTimeMinutes': screenMins,
          'gameTimeMinutes': gameMins + guard.gameMinutesUsedLocal,
          'bgmiMinutes': bgmiMins,
          'blockedApps': guard.blockedPackages.toList(),
          'gameWeekendsOnly': guard.gameWeekendsOnly,
          'gameDailyLimitMinutes': guard.gameDailyLimitMinutes,
          'device': report,
        };

      case 'get_tasks':
        final tasks = await ref.read(taskDaoProvider).getActiveTasks();
        return {
          'count': tasks.length,
          'tasks': tasks
              .take(15)
              .map((t) => {
                    'id': t.id,
                    'title': t.title,
                    'label': t.label,
                    'dueDate': t.dueDate?.toIso8601String(),
                  })
              .toList(),
        };

      case 'add_task':
        final title = (args['title'] as String? ?? '').trim();
        if (title.isEmpty) return {'error': 'title required'};
        final now = DateTime.now();
        await ref.read(taskDaoProvider).upsertTask(TasksCompanion(
              id: Value(_mcpUuid.v4()),
              title: Value(title),
              dueDate: Value(now),
              label: const Value('MCP'),
              source: const Value('local'),
              isCompleted: const Value(false),
              priority: const Value(2),
              createdAt: Value(now),
            ));
        ref.invalidate(activeTasksProvider);
        ref.invalidate(tasksDueTodayProvider);
        ref.invalidate(topTasksProvider);
        ref.read(syncServiceProvider).syncTasks();
        return {'added': title};

      case 'complete_task':
        final kw = (args['keyword'] as String? ?? '').trim().toLowerCase();
        // Every title contains '', which would complete whichever task is first.
        if (kw.isEmpty) return {'error': 'keyword required'};
        final tasks = await ref.read(taskDaoProvider).getActiveTasks();
        for (final t in tasks) {
          if (t.title.toLowerCase().contains(kw)) {
            await ref.read(taskDaoProvider).completeTask(t.id);
            ref.invalidate(activeTasksProvider);
            ref.invalidate(topTasksProvider);
            ref.invalidate(completedTasksProvider);
            return {'completed': t.title};
          }
        }
        return {'completed': null};

      case 'block_app':
        final query = (args['app'] as String? ?? '').trim();
        final installed = await LauncherService.instance.getInstalledApps();
        final resolved = ref.read(focusGuardProvider.notifier).resolveAppTarget(
              query,
              installedApps: installed
                  .map((a) => (packageName: a.packageName, label: a.label))
                  .toList(),
            );
        if (resolved == null) return {'error': 'App not found: $query'};
        await ref
            .read(focusGuardProvider.notifier)
            .blockPackage(resolved.packageName, label: resolved.label);
        return {'blocked': resolved.label, 'packageName': resolved.packageName};

      case 'unblock_app':
        final query = (args['app'] as String? ?? '').trim();
        final mins = (args['minutes'] as num?)?.toInt();
        final installed = await LauncherService.instance.getInstalledApps();
        final resolved = ref.read(focusGuardProvider.notifier).resolveAppTarget(
              query,
              installedApps: installed
                  .map((a) => (packageName: a.packageName, label: a.label))
                  .toList(),
            );
        if (resolved == null) return {'error': 'App not found: $query'};
        if (mins != null && mins > 0) {
          await ref
              .read(focusGuardProvider.notifier)
              .grantTemporaryUnlock(resolved.packageName, minutes: mins);
          return {'unlockedForMinutes': mins, 'app': resolved.label};
        }
        await ref
            .read(focusGuardProvider.notifier)
            .unblockPackage(resolved.packageName);
        return {'unblocked': resolved.label};

      case 'set_game_rules':
        final guardCtrl = ref.read(focusGuardProvider.notifier);
        if (args.containsKey('weekendsOnly')) {
          await guardCtrl
              .setGameWeekendsOnly(args['weekendsOnly'] as bool? ?? false);
        }
        if (args.containsKey('dailyLimitMinutes')) {
          await guardCtrl.setGameDailyLimitMinutes(
              (args['dailyLimitMinutes'] as num?)?.toInt() ?? 30);
        }
        final updated = ref.read(focusGuardProvider);
        return {
          'weekendsOnly': updated.gameWeekendsOnly,
          'dailyLimitMinutes': updated.gameDailyLimitMinutes,
        };

      case 'set_black_app':
        final query = (args['app'] as String? ?? '').trim();
        final enable = args['enabled'] as bool? ?? true;
        final installed = await LauncherService.instance.getInstalledApps();
        final resolved = ref.read(focusGuardProvider.notifier).resolveAppTarget(
              query,
              installedApps: installed
                  .map((a) => (packageName: a.packageName, label: a.label))
                  .toList(),
            );
        if (resolved == null) return {'error': 'App not found: $query'};
        if (enable) {
          await ref
              .read(focusGuardProvider.notifier)
              .addBwPackage(resolved.packageName, label: resolved.label);
        } else {
          await ref
              .read(focusGuardProvider.notifier)
              .removeBwPackage(resolved.packageName);
        }
        return {'blackApp': resolved.label, 'enabled': enable};

      case 'set_full_bw':
        final on = args['enabled'] as bool? ?? true;
        await ref.read(smarterPhoneProvider.notifier).setNoColorMode(on);
        await LauncherService.instance.setSystemGrayscale(on);
        return {'fullPhoneBlackAndWhite': on};

      case 'get_notifications':
        final feed = ref.read(notificationFeedProvider);
        return {
          'unreadCount': feed.unreadCount,
          'notifications': feed.items
              .take(12)
              .map((n) => {
                    'app': n.appLabel,
                    'title': n.title,
                    'content': n.content,
                    'istTime': formatIndiaTime12h(n.timestamp),
                    'isWhatsapp': n.isWhatsapp,
                  })
              .toList(),
        };

      case 'optimize_phone_preset':
        final preset = args['preset'] as String? ?? 'bgmi_boost';
        final msg = await ref
            .read(phoneOptimizerProvider.notifier)
            .applyPreset(preset);
        return {'preset': preset, 'summary': msg};

      default:
        return {'error': 'Unknown tool: $name'};
    }
  }

  /// Connect as an MCP client to an external HTTP JSON-RPC 2.0 MCP server.
  Future<bool> connectExternalMcp(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kExternalUrl, clean);

    state = state.copyWith(
      externalMcpUrl: clean,
      externalStatusMessage: 'Connecting...',
    );

    try {
      await _dio.post(clean, data: {
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {
          'protocolVersion': '2024-11-05',
          'capabilities': {},
          'clientInfo': {'name': 'anchor-mobile', 'version': '1.0.0'},
        },
      });
      final listResp = await _dio.post(clean, data: {
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
        'params': {},
      });
      final result = (listResp.data as Map)['result'] as Map?;
      final rawTools = (result?['tools'] as List?) ?? const [];
      final specs = rawTools.map((t) {
        final m = t as Map;
        return McpToolSpec(
          name: m['name'] as String? ?? '',
          description: m['description'] as String? ?? '',
          inputSchema: Map<String, dynamic>.from(
              (m['inputSchema'] as Map?) ?? const {}),
        );
      }).toList();

      state = state.copyWith(
        externalConnected: true,
        externalTools: specs,
        externalStatusMessage: 'Connected · ${specs.length} MCP tool(s)',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        externalConnected: false,
        externalTools: const [],
        externalStatusMessage: 'Could not reach MCP server ($e)',
      );
      return false;
    }
  }

  /// Call a tool on the connected external MCP server.
  Future<String> callExternalTool(
    String toolName, {
    Map<String, dynamic> arguments = const {},
  }) async {
    try {
      final resp = await _dio.post(state.externalMcpUrl, data: {
        'jsonrpc': '2.0',
        'id': DateTime.now().millisecondsSinceEpoch,
        'method': 'tools/call',
        'params': {'name': toolName, 'arguments': arguments},
      });
      final result = (resp.data as Map)['result'] as Map?;
      final content = result?['content'] as List?;
      if (content != null && content.isNotEmpty) {
        return (content.first as Map)['text']?.toString() ?? jsonEncode(result);
      }
      return jsonEncode(resp.data);
    } catch (e) {
      return 'MCP call error: $e';
    }
  }

  /// Build live Anchor MCP context and send a query directly to Google Gemini app
  /// (`com.google.android.apps.bard`).
  Future<bool> askGeminiAppWithLiveContext(String userQuestion) async {
    final status = await invokeLocalTool('get_phone_status', const {});
    final tasks = await invokeLocalTool('get_tasks', const {});
    final notifs = await invokeLocalTool('get_notifications', const {});

    final taskList = ((tasks['tasks'] as List?) ?? const [])
        .take(4)
        .map((t) => '- ${(t as Map)['title']}')
        .join('\n');
    final notifList = ((notifs['notifications'] as List?) ?? const [])
        .take(3)
        .map((n) => '- ${(n as Map)['app']}: ${n['title']} (${n['istTime']})')
        .join('\n');

    final payload = '''
[Anchor MCP Context · ${status['istTime']}]
Screen Time Today: ${status['screenTimeMinutes']}m | BGMI Today: ${status['bgmiMinutes']}m | All Games: ${status['gameTimeMinutes']}m
Blocked Apps: ${(status['blockedApps'] as List).join(', ')}
Game Rules: weekendsOnly=${status['gameWeekendsOnly']}, dailyLimit=${status['gameDailyLimitMinutes']}m
Active Tasks:
${taskList.isEmpty ? '- None' : taskList}
Recent Alerts:
${notifList.isEmpty ? '- None' : notifList}

Question: ${userQuestion.trim().isEmpty ? 'Give me a crisp focus & gaming discipline plan right now.' : userQuestion.trim()}
''';
    return LauncherService.instance.sendToGeminiApp(payload);
  }

  /// Build live Focus Guard & Black & White state for Anchor Browser Extension.
  Future<Map<String, dynamic>> _buildExtensionStatePayload() async {
    final guard = ref.read(focusGuardProvider);
    final sp = ref.read(smarterPhoneProvider);
    final tasks = await ref
        .read(activeTasksProvider.future)
        .catchError((_) => const <Task>[]);
    final extGameMins = await ref
        .read(todayGameMinutesProvider.future)
        .catchError((_) => 0);

    final blockedDomains = guard.blockedDomains.toList()..sort();
    final bwDomains = guard.bwDomains.toList()..sort();
    final gameBlockedNow = guard.isGameBlockedNow(null, extGameMins);
    final effectiveBw = sp.noColorMode || guard.isFocusMonochromeActive;

    return {
      'ok': true,
      'connected': true,
      'blockerEnabled': guard.blockerEnabled,
      'focusSessionActive': guard.focusSessionActive,
      'alwaysBw': sp.noColorMode,
      'focusBlackAndWhite': guard.focusBlackAndWhite,
      'effectiveMonochrome': effectiveBw,
      'blockedPackages': guard.blockedPackages.toList(),
      'blockedDomains': blockedDomains,
      'bwPackages': guard.bwPackages.toList(),
      'bwDomains': bwDomains,
      'webGameDomains': kDefaultWebGameDomains,
      'gameWeekendsOnly': guard.gameWeekendsOnly,
      'gameDailyLimitMinutes': guard.gameDailyLimitMinutes,
      'gameMinutesUsedToday': guard.gameMinutesUsedLocal + extGameMins,
      'isGameBlockedNow': gameBlockedNow,
      'tempUnlockUntilMs': guard.tempUnlockUntilMs,
      'activeTaskCount': tasks.length,
      'topTasks': tasks.take(5).map((t) => t.title).toList(),
    };
  }

  /// Handle one-tap controls & domain blocking requests from the Browser Extension.
  Future<Map<String, dynamic>> _handleExtensionAction(
    Map<String, dynamic> body,
  ) async {
    final action = (body['action'] as String? ?? '').trim();
    final guardCtrl = ref.read(focusGuardProvider.notifier);
    final spCtrl = ref.read(smarterPhoneProvider.notifier);

    switch (action) {
      case 'toggle_focus':
        final enabled = body['enabled'] as bool? ??
            !ref.read(focusGuardProvider).focusSessionActive;
        await guardCtrl.setFocusSessionActive(enabled);
        final sp = ref.read(smarterPhoneProvider);
        final guard = ref.read(focusGuardProvider);
        await LauncherService.instance.setSystemGrayscale(
          sp.noColorMode || guard.isFocusMonochromeActive,
        );
        unawaited(ref.read(cloudSyncProvider.notifier).syncNow(silent: true));
        break;
      case 'toggle_bw':
        final enabled = body['enabled'] as bool? ??
            !ref.read(smarterPhoneProvider).noColorMode;
        await spCtrl.setNoColorMode(enabled);
        final guard = ref.read(focusGuardProvider);
        await LauncherService.instance.setSystemGrayscale(
          enabled || guard.isFocusMonochromeActive,
        );
        unawaited(ref.read(cloudSyncProvider.notifier).syncNow(silent: true));
        break;
      case 'block_domain':
        final domain = normalizeWebDomain(body['domain'] as String? ?? '');
        if (domain.isNotEmpty) {
          await guardCtrl.blockPackage('web:$domain', label: domain);
          unawaited(ref.read(cloudSyncProvider.notifier).syncNow(silent: true));
        }
        break;
      case 'unblock_domain':
        final domain = normalizeWebDomain(body['domain'] as String? ?? '');
        if (domain.isNotEmpty) {
          await guardCtrl.unblockPackage('web:$domain');
          for (final entry in kPackageToDomains.entries) {
            if (entry.value.contains(domain)) {
              await guardCtrl.unblockPackage(entry.key);
            }
          }
          unawaited(ref.read(cloudSyncProvider.notifier).syncNow(silent: true));
        }
        break;
      case 'toggle_bw_domain':
        final domain = normalizeWebDomain(body['domain'] as String? ?? '');
        if (domain.isNotEmpty) {
          await guardCtrl.toggleBwPackage('web:$domain', label: domain);
          unawaited(ref.read(cloudSyncProvider.notifier).syncNow(silent: true));
        }
        break;
      case 'temp_unlock':
        final domain = normalizeWebDomain(body['domain'] as String? ?? '');
        final mins = (body['minutes'] as num?)?.toInt() ?? 5;
        if (domain.isNotEmpty) {
          await guardCtrl.grantTemporaryUnlock('web:$domain', minutes: mins);
          for (final entry in kPackageToDomains.entries) {
            if (entry.value.contains(domain)) {
              await guardCtrl.grantTemporaryUnlock(entry.key, minutes: mins);
            }
          }
        }
        break;
    }

    return _buildExtensionStatePayload();
  }
}

final mcpBridgeProvider = NotifierProvider<McpBridgeController, McpBridgeState>(
  McpBridgeController.new,
);
