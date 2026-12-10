import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/remote/gemini_api.dart';

/// Caches the AI-generated morning brief once per day.
class DailyBriefService {
  static const String _cacheKeyPrefix = 'anchor_brief_';
  static const String _cacheSourcePrefix = 'anchor_brief_ai_';

  static String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static String _cacheKey() => '$_cacheKeyPrefix${_todayKey()}';
  static String _sourceKey() => '$_cacheSourcePrefix${_todayKey()}';

  /// Returns today's cached brief, or null if not yet generated.
  static Future<String?> _getCachedBrief({required bool requireAiIfConfigured, required bool isConfigured}) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_cacheKey());
    if (cached == null || cached.trim().isEmpty) return null;

    // If user later configures Gemini key, upgrade the cached fallback brief.
    if (requireAiIfConfigured && isConfigured) {
      final wasAi = prefs.getBool(_sourceKey()) ?? false;
      if (!wasAi) return null;
    }
    return cached;
  }

  static Future<void> _cacheBrief(String brief, {required bool fromAi}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey(), brief);
    await prefs.setBool(_sourceKey(), fromAi);
  }

  /// Clear today's brief so the next read regenerates it.
  static Future<void> invalidateToday() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey());
    await prefs.remove(_sourceKey());
  }

  /// Returns the morning brief for today. Generates and caches it once per day.
  static Future<String> getBrief({
    required GeminiApi gemini,
    required int daysRemaining,
    required String? independenceLabel,
    required List<String> topTasks,
    required String? yesterdayScreenTime,
    required String? weeklyStudyHours,
    required int overdueTaskCount,
  }) async {
    final cached = await _getCachedBrief(
      requireAiIfConfigured: true,
      isConfigured: gemini.isConfigured,
    );
    if (cached != null) return cached;

    String brief;
    bool fromAi = false;
    if (!gemini.isConfigured) {
      brief = _buildContextFallback(
        daysRemaining: daysRemaining,
        label: independenceLabel,
        topTasks: topTasks,
        overdueTaskCount: overdueTaskCount,
      );
    } else {
      try {
        final generated = await gemini.generateMorningBriefing(
          daysRemaining: daysRemaining,
          independenceLabel: independenceLabel,
          topTasks: topTasks,
          yesterdayScreenTime: yesterdayScreenTime,
          weeklyStudyHours: weeklyStudyHours,
          overdueTaskCount: overdueTaskCount,
        );
        if (generated != null && generated.trim().isNotEmpty) {
          brief = generated.trim();
          fromAi = true;
        } else {
          brief = _buildContextFallback(
            daysRemaining: daysRemaining,
            label: independenceLabel,
            topTasks: topTasks,
            overdueTaskCount: overdueTaskCount,
          );
        }
      } catch (e) {
        debugPrint('Error generating morning brief: $e');
        brief = _buildContextFallback(
          daysRemaining: daysRemaining,
          label: independenceLabel,
          topTasks: topTasks,
          overdueTaskCount: overdueTaskCount,
        );
      }
    }

    await _cacheBrief(brief, fromAi: fromAi);
    return brief;
  }

  static String _buildContextFallback({
    required int daysRemaining,
    required String? label,
    required List<String> topTasks,
    required int overdueTaskCount,
  }) {
    final goal = (label != null && label.trim().isNotEmpty) ? label : 'your target';
    if (overdueTaskCount > 0) {
      return '$daysRemaining days left until $goal — clear your $overdueTaskCount overdue task${overdueTaskCount > 1 ? 's' : ''} first to reclaim momentum.';
    }
    if (topTasks.isNotEmpty) {
      return '$daysRemaining days left until $goal — lock in "${topTasks.first}" before opening distractions.';
    }
    return '$daysRemaining days left until $goal — set one clear intention and protect your morning focus block.';
  }
}
