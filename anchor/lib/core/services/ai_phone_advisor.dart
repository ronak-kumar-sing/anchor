import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../modules/smarterphone/launcher_service.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import 'focus_guard_service.dart';
import 'usage_stats_service.dart';

@immutable
class AiAppSuggestion {
  final String packageName;
  final String label;
  final int todayMinutes;
  final String reason;
  final String actionType; // 'block' or 'black_app'

  const AiAppSuggestion({
    required this.packageName,
    required this.label,
    required this.todayMinutes,
    required this.reason,
    required this.actionType,
  });
}

@immutable
class AiPhonePlan {
  final bool shouldEnableFullBwNow;
  final bool isImportantMoment;
  final String importanceHeadline;
  final String bwTimingGuidance;
  final List<AiAppSuggestion> recommendedBlockApps;
  final List<AiAppSuggestion> recommendedBlackApps;
  final String? aiNarrative;
  final int pendingTaskCount;
  final int bgmiMinutesToday;
  final int screenMinutesToday;

  const AiPhonePlan({
    required this.shouldEnableFullBwNow,
    required this.isImportantMoment,
    required this.importanceHeadline,
    required this.bwTimingGuidance,
    required this.recommendedBlockApps,
    required this.recommendedBlackApps,
    this.aiNarrative,
    this.pendingTaskCount = 0,
    this.bgmiMinutesToday = 0,
    this.screenMinutesToday = 0,
  });
}

/// Evaluates Anchor tasks, today's Android UsageStats, BGMI play time, and India
/// local time (IST) — optionally enriching with Local AI / Gemini — to recommend:
/// 1) When full-phone Black & White should activate
/// 2) Which apps should be hard-blocked (`blockPackages`)
/// 3) Which apps should become "Black Apps" (auto Black & White on open).
class AiPhoneAdvisor {
  static const _highDistractionBlockHints = <String, String>{
    'com.instagram.android': 'Endless Reels feed',
    'com.zhiliaoapp.musically': 'Short-video loop',
    'com.ss.android.ugc.trill': 'Short-video loop',
    'com.snapchat.android': 'Frequent streak notifications',
    'com.facebook.katana': 'Social feed scrolling',
    'com.twitter.android': 'Breaking feed distraction',
    'com.reddit.frontpage': 'Endless thread scrolling',
  };

  static const _blackAppHints = <String, String>{
    'com.google.android.youtube': 'Strip colour from video thumbnails & Shorts',
    'com.pubg.imobile': 'Keep BGMI desaturated to prevent marathon queue',
    'com.pubg.krmobile': 'Keep game visuals low-stimulation',
    'com.android.chrome': 'Make web browsing calm & monochrome',
    'com.brave.browser': 'Make browsing monochrome',
    'com.netflix.mediaclient': 'Reduce binge colour appeal',
    'in.startv.hotstar': 'Monochrome video playback',
    'com.amazon.avod.thirdpartyclient': 'Monochrome video playback',
  };

  static AiPhonePlan buildPlan({
    required List<InstalledAppInfo> installedApps,
    required List<AppUsageStat> usageStats,
    required FocusGuardState guard,
    required int pendingTaskCount,
    required int bgmiMinutesToday,
    required int screenMinutesToday,
    DateTime? now,
  }) {
    final istNow = (now ?? DateTime.now()).toUtc().add(
          const Duration(hours: 5, minutes: 30),
        );
    final minsByPkg = <String, int>{
      for (final s in usageStats) s.packageName: s.totalMinutes,
    };

    final isLateNightIst = istNow.hour >= 22 || istNow.hour < 6;
    final isPrimeStudyIst = istNow.hour >= 8 && istNow.hour <= 20;
    final highUsage = screenMinutesToday >= 120 || bgmiMinutesToday >= 30;
    final hasUrgentTasks = pendingTaskCount > 0;

    final isImportant = isLateNightIst || highUsage || hasUrgentTasks;
    final shouldFullBwNow =
        isLateNightIst || (hasUrgentTasks && (isPrimeStudyIst || highUsage));

    final String headline;
    final String guidance;
    if (isLateNightIst) {
      headline = 'NIGHT WIND-DOWN (IST ${istNow.hour}:${istNow.minute.toString().padLeft(2, '0')})';
      guidance =
          'Turn FULL PHONE Black & White ON after 10:00 PM IST to drop visual overstimulation and protect sleep.';
    } else if (bgmiMinutesToday >= 30 || screenMinutesToday >= 120) {
      headline = 'HIGH SCREEN LOAD ($screenMinutesToday m · BGMI ${bgmiMinutesToday}m)';
      guidance =
          'Important focus intervention: go full Black & White now and convert colour-heavy apps into Black Apps.';
    } else if (hasUrgentTasks) {
      headline = '$pendingTaskCount IMPORTANT ANCHOR TASK(S) ACTIVE';
      guidance =
          'Turn phone Black & White during important focus blocks until today\'s priority tasks are checked off.';
    } else {
      headline = 'FOCUS CHECK (IST)';
      guidance =
          'Use Black & White during study/work sessions, after 10:00 PM IST, or whenever BGMI/social usage spikes.';
    }

    final installedMap = {for (final a in installedApps) a.packageName: a};
    final blockSuggestions = <AiAppSuggestion>[];
    final blackSuggestions = <AiAppSuggestion>[];
    final seenBlock = <String>{};
    final seenBlack = <String>{};

    // Prioritize installed apps matching block hints or heavy non-utility usage.
    for (final entry in _highDistractionBlockHints.entries) {
      final app = installedMap[entry.key];
      if (app != null) {
        seenBlock.add(app.packageName);
        blockSuggestions.add(AiAppSuggestion(
          packageName: app.packageName,
          label: app.label,
          todayMinutes: minsByPkg[app.packageName] ?? 0,
          reason: entry.value,
          actionType: 'block',
        ));
      }
    }

    for (final entry in _blackAppHints.entries) {
      final app = installedMap[entry.key];
      if (app != null) {
        seenBlack.add(app.packageName);
        blackSuggestions.add(AiAppSuggestion(
          packageName: app.packageName,
          label: app.label,
          todayMinutes: minsByPkg[app.packageName] ?? 0,
          reason: entry.value,
          actionType: 'black_app',
        ));
      }
    }

    // Add top high-usage entertainment/games dynamically detected today.
    final sortedStats = List<AppUsageStat>.from(usageStats)
      ..sort((a, b) => b.totalMinutes.compareTo(a.totalMinutes));
    for (final stat in sortedStats) {
      final pkg = stat.packageName;
      if (stat.totalMinutes < 10) continue;
      if (seenBlock.contains(pkg) || seenBlack.contains(pkg)) continue;
      if (pkg.contains('anchor') || pkg.contains('whatsapp')) continue;

      final cat = getDefaultCategory(pkg);
      final label = installedMap[pkg]?.label ?? getAppDisplayName(pkg);
      if (cat == 'Distracting' && blockSuggestions.length < 5) {
        seenBlock.add(pkg);
        blockSuggestions.add(AiAppSuggestion(
          packageName: pkg,
          label: label,
          todayMinutes: stat.totalMinutes,
          reason: '${stat.totalMinutes}m distraction today — AI suggests blocking',
          actionType: 'block',
        ));
      } else if ((cat == 'Game' || FocusGuardController.looksLikeGame(pkg)) &&
          blackSuggestions.length < 5) {
        seenBlack.add(pkg);
        blackSuggestions.add(AiAppSuggestion(
          packageName: pkg,
          label: label,
          todayMinutes: stat.totalMinutes,
          reason: '${stat.totalMinutes}m game today — auto-switch to B&W when opened',
          actionType: 'black_app',
        ));
      }
    }

    // Fallbacks if demo/minimal device has fewer apps installed.
    if (blockSuggestions.isEmpty) {
      blockSuggestions.add(const AiAppSuggestion(
        packageName: 'com.instagram.android',
        label: 'Instagram',
        todayMinutes: 0,
        reason: 'Reels & explore dopamine loop',
        actionType: 'block',
      ));
    }
    if (blackSuggestions.isEmpty) {
      blackSuggestions.add(const AiAppSuggestion(
        packageName: 'com.google.android.youtube',
        label: 'YouTube',
        todayMinutes: 0,
        reason: 'Strip bright thumbnails & Shorts colours on open',
        actionType: 'black_app',
      ));
    }

    blockSuggestions.sort((a, b) => b.todayMinutes.compareTo(a.todayMinutes));
    blackSuggestions.sort((a, b) => b.todayMinutes.compareTo(a.todayMinutes));

    return AiPhonePlan(
      shouldEnableFullBwNow: shouldFullBwNow,
      isImportantMoment: isImportant,
      importanceHeadline: headline,
      bwTimingGuidance: guidance,
      recommendedBlockApps: blockSuggestions.take(5).toList(),
      recommendedBlackApps: blackSuggestions.take(5).toList(),
      pendingTaskCount: pendingTaskCount,
      bgmiMinutesToday: bgmiMinutesToday,
      screenMinutesToday: screenMinutesToday,
    );
  }

  /// Optionally queries Anchor's configured AI engine (Local AI / Gemini) for a concise
  /// personalized recommendation note. Never blocks UI if AI engine is offline.
  static Future<String?> fetchLiveAiGuidance(
    WidgetRef ref,
    AiPhonePlan plan,
  ) async {
    try {
      final tasks = await ref.read(taskDaoProvider).getActiveTasks();
      final taskNames = tasks.take(4).map((t) => t.title).join('; ');
      final prompt =
          'You are Anchor Phone AI Coach (India IST). Respond in 2 concise sentences max.\n'
          'Active tasks (${tasks.length}): $taskNames.\n'
          'Screen time today: ${plan.screenMinutesToday}m, BGMI: ${plan.bgmiMinutesToday}m.\n'
          'Candidate block apps: ${plan.recommendedBlockApps.map((e) => e.label).join(", ")}.\n'
          'Candidate Black Apps (auto B&W on open): ${plan.recommendedBlackApps.map((e) => e.label).join(", ")}.\n'
          'Tell the user clearly when to turn full phone Black & White, which app to block, and which app to make a Black App.';

      final localAi = ref.read(localAiServiceProvider);
      final gemini = ref.read(geminiApiProvider);
      final activeTaskList = tasks.take(4).map((t) => t.title).toList();

      final result = await localAi
          .generate(
            systemPrompt:
                'You are Anchor Phone AI Coach (India IST). Respond in 2 crisp sentences.',
            userPrompt: prompt,
            maxTokens: 160,
            cloudGeminiCall: gemini.isConfigured
                ? () => gemini.generateCoachResponse(
                      question: prompt,
                      daysRemaining: 0,
                      independenceLabel: null,
                      activeTasks: activeTaskList,
                      weeklyProgress: const {},
                      screenTimeSummary:
                          '${plan.screenMinutesToday}m screen, ${plan.bgmiMinutesToday}m BGMI',
                    )
                : null,
          )
          .timeout(const Duration(seconds: 8));
      if (result != null && result.text.trim().isNotEmpty) {
        return '${result.text.trim()} (${result.sourceLabel})';
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AiPhoneAdvisor] live guidance skipped: ${jsonEncode("$e")}');
      }
    }
    return null;
  }
}
