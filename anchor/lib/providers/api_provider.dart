import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/local_ai_service.dart';
import '../data/remote/gemini_api.dart';
import '../data/remote/todoist_api.dart';
import '../data/remote/weather_api.dart';
import '../data/remote/whatsapp_bridge_api.dart';

/// Todoist API client provider.
final todoistApiProvider = Provider<TodoistApi>((ref) {
  return TodoistApi();
});

/// On-device GGUF & local Ollama coordinator provider.
final localAiServiceProvider = ChangeNotifierProvider<LocalAiService>((ref) {
  return LocalAiService();
});

/// Unified AI client provider (Local On-Device / Ollama / Cloud Gemini).
final geminiApiProvider = Provider<GeminiApi>((ref) {
  final localAi = ref.read(localAiServiceProvider);
  return GeminiApi(localAi: localAi);
});

/// Weather API client provider.
final weatherApiProvider = Provider<WeatherApi>((ref) {
  return WeatherApi();
});

/// WhatsApp Bridge API client provider.
final whatsappBridgeApiProvider = Provider<WhatsappBridgeApi>((ref) {
  return WhatsappBridgeApi();
});
