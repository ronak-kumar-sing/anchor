import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../modules/english/english_word_model.dart';
import '../local/local_ai_models.dart';
import '../local/local_ai_service.dart';

/// Unified AI client for Anchor (On-device GGUF, Local Ollama, and Cloud Gemini).
class GeminiApi {
  static const String defaultModel = 'gemini-3.5-flash-lite';

  static String normalizeModel(String? model) {
    final m = (model ?? '').trim();
    if (m.isEmpty ||
        m == 'gemini-2.0-flash' ||
        m == 'gemini-2.0-flash-exp' ||
        m == 'gemini-2.5-flash' ||
        m == 'gemini-2.5-pro' ||
        m.startsWith('gemini-1.')) {
      return defaultModel;
    }
    return m;
  }

  final Dio _dio;
  final LocalAiService? _localAi;
  String? _apiKey;
  String _model = defaultModel;

  GeminiApi({Dio? dio, LocalAiService? localAi})
      : _localAi = localAi,
        _dio = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 30),
            ));

  /// Local AI coordinator attached to this client, if any.
  LocalAiService? get localAi => _localAi;

  /// Set the Gemini API key.
  void setApiKey(String key) {
    _apiKey = key;
  }

  /// Set the Gemini model to use (e.g., 'gemini-3.5-flash-lite').
  void setModel(String model) {
    _model = normalizeModel(model);
  }

  /// Get the current Gemini model.
  String get currentModel => _model;

  /// Whether a Gemini cloud key is present.
  bool get hasGeminiKey => _apiKey != null && _apiKey!.isNotEmpty;

  /// Whether ANY AI engine (On-Device, Ollama, or Gemini) can answer right now.
  bool get isConfigured {
    final local = _localAi;
    if (local == null) return hasGeminiKey;
    switch (local.mode) {
      case AiProviderMode.onDevice:
        return local.isOnDeviceSupported &&
            (local.isModelLoaded || local.hasAnyInstalledOnDeviceModel);
      case AiProviderMode.ollama:
        return local.ollamaUrl.trim().isNotEmpty &&
            local.ollamaModel.trim().isNotEmpty;
      case AiProviderMode.gemini:
        return hasGeminiKey;
      case AiProviderMode.auto:
        return local.isLocalAiAvailable || hasGeminiKey;
    }
  }

  /// Active human-readable engine label for UI badges.
  String get activeEngineLabel {
    final local = _localAi;
    if (local != null) {
      if (local.isLocalAiAvailable) return local.activeEngineLabel;
      if (local.mode == AiProviderMode.ollama) {
        return 'Ollama · ${local.ollamaModel}';
      }
      if (hasGeminiKey &&
          (local.mode == AiProviderMode.auto ||
              local.mode == AiProviderMode.gemini)) {
        return 'Cloud · $_model';
      }
      return local.activeEngineLabel;
    }
    return hasGeminiKey ? 'Cloud · $_model' : 'Offline';
  }

  /// Sent as a header so the key never appears in a URL, where proxies, logs
  /// and error messages would record it.
  Options get _auth => Options(headers: {'x-goog-api-key': _apiKey});

  /// Test connectivity — sends a simple prompt and checks for a valid response.
  Future<bool> testConnection() async {
    final result = await testConnectionWithDetails();
    return result.$1;
  }

  /// Test connectivity with detailed error info.
  /// Returns (success, errorMessage).
  Future<(bool, String?)> testConnectionWithDetails() async {
    if (!isConfigured) return (false, 'API key is not set');
    final activeModel = normalizeModel(_model);
    _model = activeModel;
    try {
      final response = await _dio.post(
        '/models/$activeModel:generateContent',
        options: _auth,
        data: {
          'contents': [
            {
              'parts': [
                {'text': 'Reply with only the word: OK'}
              ]
            }
          ],
          'generationConfig': {
            'temperature': 0.0,
            'maxOutputTokens': 64,
          },
        },
      );
      final text = _extractText(response.data);
      if (text != null && text.isNotEmpty) {
        return (true, null);
      }
      return (false, 'No candidates returned. The model may be unavailable.');
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      if (statusCode == 404 && activeModel != defaultModel) {
        _model = defaultModel;
        return testConnectionWithDetails();
      }
      final body = e.response?.data;
      String errorDetail;
      switch (statusCode) {
        case 400:
          errorDetail = 'Invalid API key or malformed request. Check your key.';
          break;
        case 403:
          errorDetail = 'API key does not have access. Check quota/permissions.';
          break;
        case 404:
          errorDetail = 'Model "$_model" not found. Try a different model.';
          break;
        case 429:
          errorDetail = 'Rate limited. Too many requests — try again later.';
          break;
        default:
          errorDetail = 'HTTP $statusCode: ${body ?? e.message}';
      }
      debugPrint('Gemini testConnection error ($statusCode): $body');
      return (false, errorDetail);
    } catch (e) {
      debugPrint('Gemini testConnection error: $e');
      return (false, 'Connection error: $e');
    }
  }

  /// List available Gemini models for the current API key.
  Future<List<String>> listModels() async {
    if (!isConfigured) return [];
    try {
      final response = await _dio.get('/models', options: _auth);
      final models = response.data['models'] as List<dynamic>?;
      if (models == null) return [];
      return models
          .map((m) => (m['name'] as String).replaceFirst('models/', ''))
          .where((name) => name.startsWith('gemini'))
          .toList();
    } catch (e) {
      debugPrint('Gemini listModels error: $e');
      return [
        'gemini-3.5-flash-lite',
        'gemini-3.5-flash',
        'gemini-flash-lite-latest',
      ];
    }
  }

  /// Generate a daily English vocabulary word.
  /// Returns a list containing one word, or null on failure.
  Future<List<EnglishWord>?> generateDailyWords() async {
    const prompt = '''
You are Anchor's Word of the Day generator. Generate one advanced English vocabulary word suitable for a CS student or young professional.

Return ONLY a valid JSON array with one object in this exact format:
[
  {
    "word": "string",
    "meaning": "string",
    "example": "string",
    "pronunciation": "string",
    "topic": "string"
  }
]

Rules:
- The word should be practical and useful.
- The meaning must be clear and concise.
- The example sentence should feel natural.
- Topic should be one word like "Technology", "Leadership", "Communication", "Problem Solving", etc.
- Do not include markdown, explanations, or any text outside the JSON array.
''';
    final raw = await _generateContent(prompt, temperature: 0.6, maxTokens: 200);
    if (raw == null || raw.trim().isEmpty) return null;

    try {
      var jsonText = LocalAiService.stripThinkingBlocks(raw).trim();
      if (jsonText.startsWith('```')) {
        jsonText = jsonText.replaceAll(RegExp(r'^```(?:json)?\s*'), '');
        jsonText = jsonText.replaceAll(RegExp(r'\s*```$'), '');
      }
      final listStart = jsonText.indexOf('[');
      final listEnd = jsonText.lastIndexOf(']');
      if (listStart != -1 && listEnd > listStart) {
        jsonText = jsonText.substring(listStart, listEnd + 1);
      } else {
        final objStart = jsonText.indexOf('{');
        final objEnd = jsonText.lastIndexOf('}');
        if (objStart != -1 && objEnd > objStart) {
          jsonText = '[${jsonText.substring(objStart, objEnd + 1)}]';
        }
      }
      final parsed = jsonDecode(jsonText) as List<dynamic>;
      return parsed
          .map((item) => EnglishWord.fromJson(item as Map<String, dynamic>))
          .where((w) => w.word.isNotEmpty && w.meaning.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('Failed to parse daily words JSON: $e');
      return null;
    }
  }
  Future<String?> generateMorningBriefing({
    required int daysRemaining,
    required String? independenceLabel,
    required List<String> topTasks,
    required String? yesterdayScreenTime,
    required String? weeklyStudyHours,
    required int overdueTaskCount,
  }) async {
    final prompt = _buildMorningBriefPrompt(
      daysRemaining: daysRemaining,
      independenceLabel: independenceLabel,
      topTasks: topTasks,
      yesterdayScreenTime: yesterdayScreenTime,
      weeklyStudyHours: weeklyStudyHours,
      overdueTaskCount: overdueTaskCount,
    );
    return _generateContent(prompt, temperature: 0.6, maxTokens: 96);
  }

  /// Summarize WhatsApp messages into a digest.
  Future<String?> summarizeWhatsappMessages(String rawMessages) async {
    final prompt = '''
You are Anchor's WhatsApp Digest summarizer. Your job is to read through group chat messages and extract only what matters.

Rules:
- Identify announcements, deadlines, events, and action items
- Ignore forwards, memes, casual replies, greetings, and spam
- Format as clean bullet points
- Highlight anything with a deadline or required action
- Group by topic if multiple related messages exist

Messages to summarize:
$rawMessages

Provide the digest in this format:
- [Bullet point of important info]
- [Another bullet point]
- ACTION REQUIRED: [Specific action with deadline]

If nothing important is found, simply say: "No important updates found."
''';
    return _generateContent(prompt, temperature: 0.4, maxTokens: 360);
  }

  String _buildCoachPrompt({
    required String question,
    required int daysRemaining,
    required String? independenceLabel,
    required List<String> activeTasks,
    required Map<String, dynamic> weeklyProgress,
    required String? screenTimeSummary,
    String? phoneControlContext,
    List<Map<String, String>> chatHistory = const [],
  }) {
    final historyText = chatHistory.isEmpty
        ? ''
        : '\nRecent conversation:\n${chatHistory.map((m) => '${m['role']}: ${m['content']}').join('\n')}\n';

    return '''
You are Anchor's AI Daily Coach & Phone Controller. You have deep context about the user's life, phone usage, blockers, tasks, and WhatsApp alerts. Your tone is honest, direct, and helpful.

User Context:
- Days until ${independenceLabel ?? 'goal'}: $daysRemaining
- Active tasks: ${activeTasks.isEmpty ? 'None' : activeTasks.join(', ')}
- Weekly progress: ${jsonEncode(weeklyProgress)}
- Screen time summary: ${screenTimeSummary ?? 'N/A'}
${phoneControlContext != null && phoneControlContext.isNotEmpty ? '- Live Phone & Blocker Control:\n$phoneControlContext\n' : ''}$historyText
You can directly control the user's phone by including action tags in your reply when appropriate:
- [[ACTION:block_app:instagram]] or [[ACTION:unblock_app:instagram]] or [[ACTION:temp_unlock:instagram:10]]
- [[ACTION:game_weekend:on]] or [[ACTION:game_weekend:off]]
- [[ACTION:game_timer:20]] (minutes per day, or 0 for unlimited)
- [[ACTION:add_task:Task title]] or [[ACTION:complete_task:keyword]]
- [[ACTION:whatsapp_digest]]
- [[ACTION:india_time]]
- [[ACTION:theme:classic|amber|terminal|backlight|ice|paper|color|dark]]

User's Question: $question

Respond concisely (2-4 sentences) and include relevant action tags only when executing a change the user asked for.
''';
  }

  /// Generate AI Coach response based on full context.
  Future<String?> generateCoachResponse({
    required String question,
    required int daysRemaining,
    required String? independenceLabel,
    required List<String> activeTasks,
    required Map<String, dynamic> weeklyProgress,
    required String? screenTimeSummary,
    String? phoneControlContext,
    List<Map<String, String>> chatHistory = const [],
  }) {
    final prompt = _buildCoachPrompt(
      question: question,
      daysRemaining: daysRemaining,
      independenceLabel: independenceLabel,
      activeTasks: activeTasks,
      weeklyProgress: weeklyProgress,
      screenTimeSummary: screenTimeSummary,
      phoneControlContext: phoneControlContext,
      chatHistory: chatHistory,
    );
    return _generateContent(prompt, maxTokens: 280);
  }

  /// Streams progressive AI Coach response chunks from the active Local/Cloud backend.
  Stream<({String text, String sourceLabel})> generateCoachResponseStream({
    required String question,
    required int daysRemaining,
    required String? independenceLabel,
    required List<String> activeTasks,
    required Map<String, dynamic> weeklyProgress,
    required String? screenTimeSummary,
    String? phoneControlContext,
    List<Map<String, String>> chatHistory = const [],
  }) {
    final prompt = _buildCoachPrompt(
      question: question,
      daysRemaining: daysRemaining,
      independenceLabel: independenceLabel,
      activeTasks: activeTasks,
      weeklyProgress: weeklyProgress,
      screenTimeSummary: screenTimeSummary,
      phoneControlContext: phoneControlContext,
      chatHistory: chatHistory,
    );
    return _generateContentStream(prompt, maxTokens: 280);
  }

  /// Generate weekly reflection.
  Future<String?> generateWeeklyReflection({
    required Map<String, dynamic> weekData,
  }) async {
    final prompt = '''
You are Anchor's Weekly Reflection writer. Write an honest, direct 3-4 sentence summary of the user's week based on the data below.

Week Data:
${jsonEncode(weekData)}

Rules:
- Be honest, not cheerleading
- Identify the strongest pattern (positive or negative)
- Mention one specific thing to pay attention to next week
- Keep it to 3-4 sentences
- Never use templates or generic phrases like "great week"
''';
    return _generateContent(prompt, temperature: 0.6, maxTokens: 160);
  }

  /// Generate a study/exam plan.
  Future<String?> generateStudyPlan({
    required String examName,
    required DateTime examDate,
    required List<String> topics,
    required int availableHoursPerDay,
  }) async {
    final prompt = '''
You are Anchor's Study Plan Generator. Create a day-by-day study plan.

Exam: $examName
Date: ${examDate.toIso8601String().split('T').first}
Topics to cover: ${topics.join(', ')}
Available hours per day: $availableHoursPerDay

Create a structured plan showing:
1. How to distribute topics across available days
2. Daily schedule with breaks
3. Review sessions
4. Final day buffer

Format as a clear, day-by-day breakdown.
''';
    return _generateContent(prompt, temperature: 0.6, maxTokens: 512);
  }

  /// Generic content streaming — routes through Local AI (On-Device / Ollama) or Cloud Gemini.
  Stream<({String text, String sourceLabel})> _generateContentStream(
    String prompt, {
    String systemPrompt =
        'You are Anchor, a concise, practical personal assistant for a focused student.',
    double temperature = 0.7,
    int maxTokens = 280,
  }) async* {
    final local = _localAi;
    if (local != null) {
      yield* local.generateStream(
        systemPrompt: systemPrompt,
        userPrompt: prompt,
        temperature: temperature,
        maxTokens: maxTokens,
        cloudGeminiCall: () => _generateCloudContent(
          prompt,
          temperature: temperature,
          maxTokens: maxTokens,
        ),
      );
      return;
    }

    final cloud = await _generateCloudContent(
      prompt,
      temperature: temperature,
      maxTokens: maxTokens,
    );
    if (cloud != null && cloud.trim().isNotEmpty) {
      yield (text: cloud.trim(), sourceLabel: 'Cloud · $_model');
    }
  }

  /// Generic content generation — routes through Local AI (On-Device / Ollama) or Cloud Gemini.
  Future<String?> _generateContent(
    String prompt, {
    String systemPrompt =
        'You are Anchor, a concise, practical personal assistant for a focused student.',
    double temperature = 0.7,
    int maxTokens = 768,
  }) async {
    final local = _localAi;
    if (local != null) {
      final result = await local.generate(
        systemPrompt: systemPrompt,
        userPrompt: prompt,
        temperature: temperature,
        maxTokens: maxTokens,
        cloudGeminiCall: () => _generateCloudContent(
          prompt,
          temperature: temperature,
          maxTokens: maxTokens,
        ),
      );
      if (result != null) {
        return result.text;
      }
      return null;
    }

    return _generateCloudContent(
      prompt,
      temperature: temperature,
      maxTokens: maxTokens,
    );
  }

  String? _extractText(dynamic responseData) {
    if (responseData is! Map<String, dynamic>) return null;
    final candidates = responseData['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;
    final content = candidates.first['content'] as Map<String, dynamic>?;
    if (content == null) return null;
    final parts = content['parts'] as List<dynamic>?;
    if (parts == null || parts.isEmpty) return null;
    final visible = parts
        .whereType<Map<String, dynamic>>()
        .where((p) => p['thought'] != true && p['text'] is String)
        .map((p) => p['text'] as String)
        .join();
    if (visible.isNotEmpty) return visible;
    return parts.first['text'] as String?;
  }

  Future<String?> _generateCloudContent(
    String prompt, {
    double temperature = 0.7,
    int maxTokens = 1024,
  }) async {
    if (!hasGeminiKey) {
      debugPrint('Gemini API key not configured');
      return null;
    }

    final activeModel = normalizeModel(_model);
    _model = activeModel;
    try {
      final response = await _dio.post(
        '/models/$activeModel:generateContent',
        options: _auth,
        data: {
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': {
            'temperature': temperature,
            'maxOutputTokens': maxTokens,
          },
        },
      );

      return _extractText(response.data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404 && activeModel != defaultModel) {
        _model = defaultModel;
        return _generateCloudContent(
          prompt,
          temperature: temperature,
          maxTokens: maxTokens,
        );
      }
      debugPrint('Gemini API error ($activeModel): $e');
      return null;
    } catch (e) {
      debugPrint('Gemini API error ($activeModel): $e');
      return null;
    }
  }

  String _buildMorningBriefPrompt({
    required int daysRemaining,
    required String? independenceLabel,
    required List<String> topTasks,
    required String? yesterdayScreenTime,
    required String? weeklyStudyHours,
    required int overdueTaskCount,
  }) {
    return '''
You are Anchor's Morning Brief writer. Write a single, powerful sentence that serves as the user's daily orientation message.

Context:
- Days until ${independenceLabel ?? 'goal'}: $daysRemaining
- Today's top tasks: ${topTasks.isEmpty ? 'None set' : topTasks.join(', ')}
- Yesterday's screen time: ${yesterdayScreenTime ?? 'N/A'}
- Weekly study hours so far: ${weeklyStudyHours ?? 'N/A'}
- Overdue tasks: $overdueTaskCount

Rules:
- Write ONE sentence (max 2 if needed)
- Be specific, not generic
- If screen time was high yesterday, acknowledge it honestly
- If tasks are overdue, mention it
- If they're on track, acknowledge that too
- Never use clichés like "you got this" or "seize the day"
- The tone is calm, honest, and direct

Write the morning brief message:
''';
  }
}
