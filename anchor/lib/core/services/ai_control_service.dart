import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/local/database.dart';
import '../../modules/smarterphone/launcher_service.dart';
import '../../modules/smarterphone/smarterphone_models.dart';
import '../../modules/whatsapp_digest/whatsapp_message_source.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';
import '../../providers/whatsapp_bridge_provider.dart';
import 'focus_guard_service.dart';
import 'mcp_bridge_service.dart';
import 'notification_feed_service.dart';
import 'phone_optimizer_service.dart';

const _uuid = Uuid();

@immutable
class AiExecutionOutcome {
  final List<String> executedActions;
  final String cleanedReply;

  const AiExecutionOutcome({
    required this.executedActions,
    required this.cleanedReply,
  });
}

/// Parses natural-language user requests and structured `[[ACTION:name:arg]]`
/// directives emitted by Local AI / Gemini so Anchor AI controls the blocker,
/// game timer / weekend rules, tasks, theme, IST clock, and WhatsApp digest.
class AiControlService {
  static final RegExp _actionTagPattern =
      RegExp(r'\[\[ACTION:([a-zA-Z0-9_]+)(?::([^\]]*))?\]\]');

  /// Strip raw `[[ACTION:...]]` directives from visible chat text.
  static String stripActionTags(String text) => text
      .replaceAll(_actionTagPattern, '')
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  static bool _hasWord(String lower, String pattern) =>
      RegExp('\\b(?:$pattern)\\b').hasMatch(lower);

  /// Whole words only: "list", "history" and "exist" all contain "ist".
  @visibleForTesting
  static bool asksForIndiaTime(String lower) =>
      _hasWord(lower, 'ist|india time|indian time');

  /// The optimizer preset a message asks for, or null. The message has to name
  /// the phone or a part of it: "boost my productivity" is a question for the
  /// coach, not a command to change the device.
  @visibleForTesting
  static String? requestedOptimizePreset(String lower) {
    if (_hasWord(lower, r'(?:clean|clear) (?:the |my )?cache')) {
      return 'clean_cache';
    }
    final wantsBoost = _hasWord(lower, r'optimi[sz]\w*|boost\w*');
    final aboutPhone = _hasWord(
      lower,
      'phone|device|ram|battery|bgmi|gaming|games?(?! plan)|cache|storage',
    );
    if (!wantsBoost || !aboutPhone) return null;
    if (_hasWord(lower, 'cache|storage')) return 'clean_cache';
    if (_hasWord(lower, 'battery|focus')) return 'focus_battery';
    return 'bgmi_boost';
  }

  /// Execute deterministic natural-language commands directly from the user's message.
  Future<List<String>> executeDirectUserCommand(
    String userText,
    WidgetRef ref,
  ) async {
    final text = userText.trim();
    final lower = text.toLowerCase();
    final executed = <String>[];

    // 1. Block / Unblock / Temporary unlock apps
    final unblockMatch = RegExp(
      r'(?:unblock|unlock|allow)\s+([a-z0-9.\s_-]{2,28}?)(?:\s+for\s+(\d+)\s*m(?:in(?:ute)?s?)?)?(?:$|[.,!?])',
      caseSensitive: false,
    ).firstMatch(text);
    final blockMatch = RegExp(
      r'\bblock\s+([a-z0-9.\s_-]{2,28}?)(?:$|[.,!?])',
      caseSensitive: false,
    ).firstMatch(text);

    if (unblockMatch != null &&
        !lower.contains('weekend') &&
        !lower.contains('game')) {
      final rawTarget = unblockMatch.group(1)?.trim() ?? '';
      final tempMins = int.tryParse(unblockMatch.group(2) ?? '');
      final res = await _handleAppBlockCommand(
        ref,
        targetQuery: rawTarget,
        block: false,
        tempMinutes: tempMins,
      );
      if (res != null) executed.add(res);
    } else if (blockMatch != null &&
        !lower.contains('game') &&
        !lower.contains('weekend')) {
      final rawTarget = blockMatch.group(1)?.trim() ?? '';
      final res = await _handleAppBlockCommand(
        ref,
        targetQuery: rawTarget,
        block: true,
      );
      if (res != null) executed.add(res);
    }

    // 2. Game weekend-only / all-days toggle
    if (lower.contains('game') &&
        (lower.contains('weekend') ||
            lower.contains('weak end') ||
            _hasWord(lower, 'sat|saturdays?') ||
            lower.contains('weekday'))) {
      final disableWeekend = lower.contains('all day') ||
          lower.contains('every day') ||
          lower.contains('everyday') ||
          lower.contains('allow on weekday') ||
          lower.contains('turn off weekend');
      final nextWeekend = !disableWeekend;
      await ref
          .read(focusGuardProvider.notifier)
          .setGameWeekendsOnly(nextWeekend);
      executed.add(
        nextWeekend
            ? 'Games restricted to weekends only (Sat–Sun)'
            : 'Games allowed all days of the week',
      );
    }

    // 3. Game daily timer limit ("set game timer to 20 min", "game limit 15 minutes", "no game limit")
    if (lower.contains('game') &&
        (lower.contains('timer') ||
            lower.contains('limit') ||
            lower.contains('min'))) {
      if (lower.contains('unlimited') ||
          lower.contains('no limit') ||
          lower.contains('remove limit') ||
          _hasWord(lower, 'off')) {
        await ref.read(focusGuardProvider.notifier).setGameDailyLimitMinutes(0);
        executed.add('Removed daily game timer limit');
      } else {
        final minsMatch = RegExp(r'(\d{1,3})\s*(?:m|min|minutes|hr|hour)?')
            .firstMatch(lower);
        if (minsMatch != null) {
          var mins = int.tryParse(minsMatch.group(1) ?? '') ?? 30;
          if (lower.contains('hour') || lower.contains('hr')) {
            mins *= 60;
          }
          await ref
              .read(focusGuardProvider.notifier)
              .setGameDailyLimitMinutes(mins);
          executed.add('Set daily game timer limit to ${mins}m');
        }
      }
    }

    // 3b. Black Apps ("make youtube black app") & Full Phone B&W ("black and white")
    final blackAppMatch = RegExp(
      r'(?:make|set|turn)\s+([a-z0-9.\s_-]{2,28}?)\s+(?:as\s+)?(?:a\s+)?(?:black\s*app|black\s+and\s+white|b&w|grayscale)(?:$|[.,!?])',
      caseSensitive: false,
    ).firstMatch(text);
    if (blackAppMatch != null && !lower.contains('phone')) {
      final rawTarget = blackAppMatch.group(1)?.trim() ?? '';
      final res = await _handleBlackAppCommand(ref, targetQuery: rawTarget, enable: true);
      if (res != null) executed.add(res);
    } else if (lower.contains('black and white') ||
        lower.contains('full b&w') ||
        lower.contains('no colour') ||
        lower.contains('no color')) {
      final turnOff = _hasWord(lower, 'off') ||
          lower.contains('disable') ||
          lower.contains('restore color') ||
          lower.contains('restore colour');
      await ref.read(smarterPhoneProvider.notifier).setNoColorMode(!turnOff);
      await LauncherService.instance.setSystemGrayscale(!turnOff);
      executed.add(turnOff
          ? 'Disabled Full-Phone Black & White mode'
          : 'Enabled Full-Phone Black & White mode');
    }

    // 4. Add / Complete Anchor task
    final addTaskMatch = RegExp(
      r'(?:add|create|remind\s+me\s+to)\s+(?:a\s+)?(?:task\s*:?\s*)?(.+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (addTaskMatch != null &&
        (lower.contains('task') || lower.startsWith('remind me to'))) {
      final title = addTaskMatch.group(1)?.trim() ?? '';
      if (title.isNotEmpty) {
        await _addTask(ref, title);
        executed.add('Added Anchor task: "$title"');
      }
    } else if (lower.startsWith('complete task ') ||
        lower.startsWith('finish task ') ||
        lower.startsWith('done task ')) {
      final keyword = text
          .replaceFirst(
            RegExp(r'^(?:complete|finish|done)\s+task\s*:?\s*',
                caseSensitive: false),
            '',
          )
          .trim();
      final doneTitle = await _completeTaskByKeyword(ref, keyword);
      if (doneTitle != null) {
        executed.add('Completed task: "$doneTitle"');
      }
    }

    // 5. Switch to India time (IST) or SmarterPhone theme / retro mode
    if (asksForIndiaTime(lower)) {
      await ref
          .read(smarterPhoneProvider.notifier)
          .setWorldClock('India (IST)', 330);
      executed.add(
        'Clock synced to India (IST): ${formatIndiaTime12h(DateTime.now())}',
      );
    }

    for (final pal in kSmarterPhonePalettes) {
      if (lower.contains('theme') && lower.contains(pal.id)) {
        await ref.read(smarterPhoneProvider.notifier).setColorway(pal.id);
        executed.add('Switched SmarterPhone theme to ${pal.name}');
        break;
      }
    }

    if (lower.contains('retro mode on') || lower.contains('enable retro')) {
      await ref.read(smarterPhoneProvider.notifier).setRetroMode(true);
      executed.add('Enabled SmarterPhone Retro Mode');
    } else if (lower.contains('retro mode off') ||
        lower.contains('disable retro')) {
      await ref.read(smarterPhoneProvider.notifier).setRetroMode(false);
      executed.add('Disabled SmarterPhone Retro Mode');
    }

    // 6. WhatsApp summary / digest command
    if (lower.contains('whatsapp') &&
        (lower.contains('summar') ||
            lower.contains('digest') ||
            lower.contains('check') ||
            lower.contains('unread') ||
            lower.contains('message'))) {
      final summaryMsg = await _summarizeWhatsappNow(ref);
      executed.add(summaryMsg);
    }

    // 7. Phone optimization presets (BGMI boost, Focus battery, Cache trim)
    final preset = requestedOptimizePreset(lower);
    if (preset != null) {
      final summary =
          await ref.read(phoneOptimizerProvider.notifier).applyPreset(preset);
      executed.add(summary);
    }

    // 8. Handoff to Google Gemini Android app with live MCP context
    if (lower.contains('gemini app') ||
        lower.contains('open gemini') ||
        lower.contains('ask gemini')) {
      final ok = await ref
          .read(mcpBridgeProvider.notifier)
          .askGeminiAppWithLiveContext(text);
      executed.add(ok
          ? 'Sent live Anchor MCP context to Google Gemini app'
          : 'Could not launch Gemini app');
    }

    return executed;
  }

  /// Parse and run any `[[ACTION:name:arg]]` directives produced by the LLM response.
  Future<AiExecutionOutcome> executeModelResponseTags(
    String rawReply,
    WidgetRef ref,
  ) async {
    final executed = <String>[];
    final matches = _actionTagPattern.allMatches(rawReply).toList();

    for (final m in matches) {
      final cmd = (m.group(1) ?? '').trim().toLowerCase();
      final arg = (m.group(2) ?? '').trim();

      switch (cmd) {
        case 'block_app':
          final r = await _handleAppBlockCommand(
            ref,
            targetQuery: arg,
            block: true,
          );
          if (r != null) executed.add(r);
          break;
        case 'unblock_app':
          final r = await _handleAppBlockCommand(
            ref,
            targetQuery: arg,
            block: false,
          );
          if (r != null) executed.add(r);
          break;
        case 'black_app':
          final r = await _handleBlackAppCommand(
            ref,
            targetQuery: arg,
            enable: true,
          );
          if (r != null) executed.add(r);
          break;
        case 'unblack_app':
          final r = await _handleBlackAppCommand(
            ref,
            targetQuery: arg,
            enable: false,
          );
          if (r != null) executed.add(r);
          break;
        case 'full_bw':
          final on = arg.toLowerCase() != 'off' && arg.toLowerCase() != 'false';
          await ref.read(smarterPhoneProvider.notifier).setNoColorMode(on);
          await LauncherService.instance.setSystemGrayscale(on);
          executed.add('Full-phone Black & White ${on ? "ON" : "OFF"}');
          break;
        case 'temp_unlock':
          final parts = arg.split(':');
          final target = parts.first.trim();
          final mins =
              parts.length > 1 ? (int.tryParse(parts[1].trim()) ?? 10) : 10;
          final r = await _handleAppBlockCommand(
            ref,
            targetQuery: target,
            block: false,
            tempMinutes: mins,
          );
          if (r != null) executed.add(r);
          break;
        case 'game_weekend':
          final on = arg.toLowerCase() != 'off' && arg.toLowerCase() != 'false';
          await ref.read(focusGuardProvider.notifier).setGameWeekendsOnly(on);
          executed.add(
            on
                ? 'Games locked to weekends only'
                : 'Games enabled all days',
          );
          break;
        case 'game_timer':
          final mins = int.tryParse(arg) ?? 30;
          await ref
              .read(focusGuardProvider.notifier)
              .setGameDailyLimitMinutes(mins);
          executed.add(
            mins <= 0
                ? 'Disabled game timer limit'
                : 'Set daily game timer to ${mins}m',
          );
          break;
        case 'add_task':
          if (arg.isNotEmpty) {
            await _addTask(ref, arg);
            executed.add('Added task "$arg"');
          }
          break;
        case 'complete_task':
          final done = await _completeTaskByKeyword(ref, arg);
          if (done != null) executed.add('Completed "$done"');
          break;
        case 'whatsapp_digest':
          executed.add(await _summarizeWhatsappNow(ref));
          break;
        case 'india_time':
          await ref
              .read(smarterPhoneProvider.notifier)
              .setWorldClock('India (IST)', 330);
          executed.add('Clock switched to India (IST)');
          break;
        case 'theme':
          final match = kSmarterPhonePalettes.where((e) => e.id == arg.toLowerCase());
          if (match.isNotEmpty) {
            await ref
                .read(smarterPhoneProvider.notifier)
                .setColorway(match.first.id);
            executed.add('Theme changed to ${match.first.name}');
          }
          break;
        case 'retro_mode':
          final on = arg.toLowerCase() != 'off' && arg.toLowerCase() != 'false';
          await ref.read(smarterPhoneProvider.notifier).setRetroMode(on);
          executed.add('Retro mode ${on ? "ON" : "OFF"}');
          break;
        case 'optimize':
          final msg = await ref
              .read(phoneOptimizerProvider.notifier)
              .applyPreset(arg.isEmpty ? 'bgmi_boost' : arg);
          executed.add(msg);
          break;
        case 'send_gemini':
          final ok = await ref
              .read(mcpBridgeProvider.notifier)
              .askGeminiAppWithLiveContext(arg);
          if (ok) executed.add('Forwarded prompt to Gemini app');
          break;
      }
    }

    return AiExecutionOutcome(
      executedActions: executed,
      cleanedReply: stripActionTags(rawReply),
    );
  }

  Future<String?> _handleAppBlockCommand(
    WidgetRef ref, {
    required String targetQuery,
    required bool block,
    int? tempMinutes,
  }) async {
    if (targetQuery.isEmpty) return null;
    final guard = ref.read(focusGuardProvider.notifier);
    final installed = await LauncherService.instance.getInstalledApps();
    final pairs = installed
        .map((a) => (packageName: a.packageName, label: a.label))
        .toList();
    final resolved = guard.resolveAppTarget(targetQuery, installedApps: pairs);
    if (resolved == null) return null;

    if (!block && tempMinutes != null && tempMinutes > 0) {
      await guard.grantTemporaryUnlock(resolved.packageName, minutes: tempMinutes);
      return 'Unlocked ${resolved.label} for ${tempMinutes}m';
    }
    if (block) {
      await guard.blockPackage(resolved.packageName, label: resolved.label);
      return 'Blocked ${resolved.label}';
    }
    await guard.unblockPackage(resolved.packageName);
    return 'Unblocked ${resolved.label}';
  }

  Future<String?> _handleBlackAppCommand(
    WidgetRef ref, {
    required String targetQuery,
    required bool enable,
  }) async {
    if (targetQuery.isEmpty) return null;
    final guard = ref.read(focusGuardProvider.notifier);
    final installed = await LauncherService.instance.getInstalledApps();
    final pairs = installed
        .map((a) => (packageName: a.packageName, label: a.label))
        .toList();
    final resolved = guard.resolveAppTarget(targetQuery, installedApps: pairs);
    if (resolved == null) return null;
    if (enable) {
      await guard.addBwPackage(resolved.packageName, label: resolved.label);
      return '${resolved.label} set as Black App (auto B&W on open)';
    }
    await guard.removeBwPackage(resolved.packageName);
    return 'Removed ${resolved.label} from Black Apps';
  }

  Future<void> _addTask(WidgetRef ref, String title) async {
    final now = DateTime.now();
    await ref.read(taskDaoProvider).upsertTask(TasksCompanion(
          id: Value(_uuid.v4()),
          title: Value(title),
          dueDate: Value(now),
          label: const Value('AI'),
          source: const Value('local'),
          isCompleted: const Value(false),
          priority: const Value(2),
          createdAt: Value(now),
        ));
    ref.invalidate(activeTasksProvider);
    ref.invalidate(tasksDueTodayProvider);
    ref.invalidate(topTasksProvider);
    ref.read(syncServiceProvider).syncTasks();
  }

  Future<String?> _completeTaskByKeyword(WidgetRef ref, String keyword) async {
    final clean = keyword.trim().toLowerCase();
    if (clean.isEmpty) return null;
    final tasks = await ref.read(taskDaoProvider).getActiveTasks();
    for (final t in tasks) {
      if (t.title.toLowerCase().contains(clean)) {
        await ref.read(taskDaoProvider).completeTask(t.id);
        ref.invalidate(activeTasksProvider);
        ref.invalidate(tasksDueTodayProvider);
        ref.invalidate(completedTasksProvider);
        ref.invalidate(topTasksProvider);
        ref.read(syncServiceProvider).syncTasks();
        return t.title;
      }
    }
    return null;
  }

  Future<String> _summarizeWhatsappNow(WidgetRef ref) async {
    await ref.read(notificationFeedProvider.notifier).syncActiveNotifications();
    final dao = ref.read(whatsappDaoProvider);
    final groups = await dao.getAllGroups();
    if (groups.isEmpty) {
      final waNotifs = ref
          .read(notificationFeedProvider)
          .items
          .where((n) => n.isWhatsapp)
          .toList();
      if (waNotifs.isEmpty) {
        return 'Checked WhatsApp: no unread messages captured yet (grant Notification Access in WhatsApp Digest).';
      }
      final preview = waNotifs
          .take(5)
          .map((n) => '• ${n.title}: ${n.content}')
          .join('\n');
      return 'WhatsApp alerts (${waNotifs.length}):\n$preview';
    }

    final gemini = ref.read(geminiApiProvider);
    final src = NotificationMessageSource(dao);
    int generated = 0;
    for (final g in groups) {
      final msgs = await src.fetchMessages(groupName: g.name, groupJid: g.jid);
      if (msgs.isEmpty) continue;
      final formatted =
          msgs.map((m) => '[${m.senderName}]: ${m.text}').join('\n');
      final summary = await gemini.summarizeWhatsappMessages(formatted) ??
          msgs.take(5).map((m) => '- ${m.senderName}: ${m.text}').join('\n');
      await dao.insertDigest(WhatsappDigestsCompanion(
        id: Value(_uuid.v4()),
        groupName: Value(g.name),
        groupJid: Value(g.jid),
        rawMessages: Value(formatted),
        summary: Value(summary),
        digestDate: Value(DateTime.now()),
      ));
      await dao.updateGroupLastDigest(g.jid, DateTime.now());
      await src.markProcessed(msgs);
      generated++;
    }
    ref.invalidate(todayDigestsProvider);
    ref.invalidate(recentDigestsProvider);
    ref.invalidate(unprocessedMessageCountsProvider);
    return generated > 0
        ? 'Generated $generated WhatsApp digest(s)'
        : 'Checked WhatsApp (${groups.length} chats synced, no new unprocessed messages)';
  }
}

final aiControlServiceProvider = Provider<AiControlService>((ref) {
  return AiControlService();
});
