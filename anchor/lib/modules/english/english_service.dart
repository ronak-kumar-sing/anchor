import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/local/local_ai_service.dart';
import '../../data/remote/gemini_api.dart';
import 'english_word_model.dart';

class EnglishService {
  static const String _cacheKeyPrefix = 'anchor_english_';

  static const List<EnglishWord> _demoWords = [
    EnglishWord(
      word: "Articulate",
      meaning: "Expressing ideas clearly and effectively in speech or writing",
      exampleSentence:
          "She was highly articulate during the technical interview, impressing the panel.",
      pronunciation: "ar-TIK-yoo-lit",
      topic: "Professional",
    ),
    EnglishWord(
      word: "Collaborate",
      meaning: "To work together with others to achieve a common goal",
      exampleSentence:
          "We need to collaborate on this architecture doc to ship by Friday.",
      pronunciation: "kuh-LAB-uh-reyt",
      topic: "Teamwork",
    ),
    EnglishWord(
      word: "Resilient",
      meaning: "Able to withstand or recover quickly from difficult conditions",
      exampleSentence:
          "Resilient systems degrade gracefully under heavy traffic spikes.",
      pronunciation: "ri-ZIL-yuhnt",
      topic: "Systems",
    ),
    EnglishWord(
      word: "Pragmatic",
      meaning: "Dealing with things sensibly and realistically, based on practical results",
      exampleSentence:
          "We took a pragmatic approach to ship the fix before optimizing further.",
      pronunciation: "prag-MAT-ik",
      topic: "Problem Solving",
    ),
    EnglishWord(
      word: "Empathetic",
      meaning: "Showing an ability to understand and share the feelings of others",
      exampleSentence:
          "An empathetic leader listens carefully to team members before deciding.",
      pronunciation: "em-puh-THET-ik",
      topic: "Leadership",
    ),
    EnglishWord(
      word: "Ambiguous",
      meaning: "Open to more than one interpretation; unclear or inexact",
      exampleSentence:
          "The requirement in the spec was ambiguous, causing two different implementations.",
      pronunciation: "am-BIG-yoo-uhs",
      topic: "Communication",
    ),
    EnglishWord(
      word: "Meticulous",
      meaning: "Showing great attention to detail; very careful and precise",
      exampleSentence:
          "She did a meticulous review of the pull request before merging.",
      pronunciation: "muh-TIK-yuh-luhs",
      topic: "Work Ethic",
    ),
    EnglishWord(
      word: "Obsolete",
      meaning: "No longer produced or used; out of date",
      exampleSentence:
          "Without continuous learning, older frameworks quickly become obsolete.",
      pronunciation: "ob-suh-LEET",
      topic: "Technology",
    ),
    EnglishWord(
      word: "Subtle",
      meaning: "So delicate or precise as to be difficult to analyze or notice immediately",
      exampleSentence:
          "There was a subtle race condition when two requests updated the cache together.",
      pronunciation: "SUHT-l",
      topic: "Engineering",
    ),
    EnglishWord(
      word: "Vibrant",
      meaning: "Full of energy, enthusiasm, and lively activity",
      exampleSentence:
          "The campus builders club has a vibrant engineering community.",
      pronunciation: "VAHY-bruhnt",
      topic: "Community",
    ),
  ];

  /// Returns today's 10 vocabulary words (lead word via Gemini when configured,
  /// backed by deterministic curated pool), cached per day in SharedPreferences.
  static Future<List<EnglishWord>> getTodayWords({
    required String geminiApiKey,
    required String geminiModel,
    GeminiApi? aiClient,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final today = _todayKey();
    final cacheKey = '${_cacheKeyPrefix}words_$today';

    final cached = prefs.getString(cacheKey);
    if (cached != null && cached.isNotEmpty) {
      try {
        final list = (jsonDecode(cached) as List<dynamic>)
            .map((e) => EnglishWord.fromJson(e as Map<String, dynamic>))
            .toList();
        if (list.length >= 4) return list;
      } catch (e) {
        debugPrint('Failed to parse cached English words: $e');
      }
    }

    List<EnglishWord> leadWords = const [];
    try {
      final client = aiClient ?? GeminiApi(localAi: LocalAiService());
      if (aiClient == null) {
        if (geminiApiKey.isNotEmpty) client.setApiKey(geminiApiKey);
        if (geminiModel.isNotEmpty) client.setModel(geminiModel);
      }
      if (client.isConfigured) {
        final generated = await client.generateDailyWords();
        if (generated != null && generated.isNotEmpty) {
          leadWords = generated;
        }
      }
    } catch (e) {
      debugPrint('Failed to generate daily words: $e');
    }

    final offset = _dayOfYear() % _demoWords.length;
    final rotatedPool = <EnglishWord>[
      ..._demoWords.sublist(offset),
      ..._demoWords.sublist(0, offset),
    ];

    final combined = <EnglishWord>[...leadWords];
    final seen = combined.map((w) => w.word.toLowerCase()).toSet();
    for (final w in rotatedPool) {
      if (combined.length >= 10) break;
      if (seen.add(w.word.toLowerCase())) {
        combined.add(w);
      }
    }

    if (leadWords.isNotEmpty) {
      await prefs.setString(
        cacheKey,
        jsonEncode(combined.map((w) => w.toJson()).toList()),
      );
    }

    return combined;
  }

  static String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static int _dayOfYear() {
    final now = DateTime.now();
    final start = DateTime(now.year, 1, 1);
    return now.difference(start).inDays;
  }

  static Future<String?> getCachedDateKey() async {
    final prefs = await SharedPreferences.getInstance();
    final keys =
        prefs.getKeys().where((k) => k.startsWith('${_cacheKeyPrefix}words_'));
    if (keys.isEmpty) return null;
    return keys.first.split('_').last;
  }

  static Future<void> saveTestResult(int score) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('${_cacheKeyPrefix}test_${_todayKey()}', score);
  }

  static Future<int> getTodayTestResult() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('${_cacheKeyPrefix}test_${_todayKey()}') ?? -1;
  }
}
