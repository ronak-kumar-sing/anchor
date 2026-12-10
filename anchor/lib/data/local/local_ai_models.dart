import 'package:flutter/foundation.dart';

/// AI inference backend selection mode for Anchor.
enum AiProviderMode {
  /// Automatically uses installed On-Device GGUF, then local Ollama, then cloud Gemini.
  auto('auto', 'Auto (Local First)', 'On-device offline first, then Ollama, then Gemini'),

  /// Runs GGUF models directly on device via llama.cpp with zero network needed.
  onDevice('on_device', 'On-Device AI', '100% offline GGUF inference directly inside Anchor'),

  /// Connects to a local Ollama server (Mac host / LAN).
  ollama('ollama', 'Ollama Local', 'Host or LAN Ollama server (qwen3:1.7b / qwen3:4b)'),

  /// Cloud Google Gemini REST API.
  gemini('gemini', 'Cloud Gemini', 'Google Gemini API with personal API key');

  final String storageKey;
  final String label;
  final String subtitle;

  const AiProviderMode(this.storageKey, this.label, this.subtitle);

  static AiProviderMode fromKey(String? key) {
    return AiProviderMode.values.firstWhere(
      (m) => m.storageKey == key,
      orElse: () => AiProviderMode.auto,
    );
  }
}

/// Curated compact GGUF models suitable for mobile & desktop on-device inference.
class LocalGgufPreset {
  final String id;
  final String name;
  final String fileName;
  final String downloadUrl;
  final int sizeBytes;
  final String sizeLabel;
  final String badge;
  final String description;
  final int contextSize;

  const LocalGgufPreset({
    required this.id,
    required this.name,
    required this.fileName,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.sizeLabel,
    required this.badge,
    required this.description,
    this.contextSize = 1536,
  });
}

const List<LocalGgufPreset> kLocalGgufPresets = [
  LocalGgufPreset(
    id: 'qwen3-0.6b',
    name: 'Qwen3 0.6B',
    fileName: 'Qwen3-0.6B-Q4_K_M.gguf',
    downloadUrl:
        'https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf',
    sizeBytes: 396705472,
    sizeLabel: '378 MB',
    badge: 'RECOMMENDED',
    description: 'Compact Qwen3 Q4_K_M — fast offline coaching & daily briefs',
    contextSize: 1536,
  ),
  LocalGgufPreset(
    id: 'smollm2-135m',
    name: 'SmolLM2 135M',
    fileName: 'SmolLM2-135M-Instruct-Q4_K_M.gguf',
    downloadUrl:
        'https://huggingface.co/unsloth/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q4_K_M.gguf',
    sizeBytes: 105454144,
    sizeLabel: '101 MB',
    badge: 'ULTRA LIGHT',
    description: 'Minimal storage & RAM footprint for instant offline replies',
    contextSize: 1536,
  ),
  LocalGgufPreset(
    id: 'qwen2.5-1.5b',
    name: 'Qwen2.5 1.5B',
    fileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    downloadUrl:
        'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf',
    sizeBytes: 1117320736,
    sizeLabel: '1.04 GB',
    badge: 'BALANCED',
    description: 'Stronger reasoning & structured JSON when extra RAM is free',
    contextSize: 1536,
  ),
];

/// Recommended default Ollama models users can pull inside Anchor.
const List<String> kRecommendedOllamaModels = [
  'qwen3:1.7b',
  'qwen3:4b',
  'qwen2.5:1.5b',
  'llama3.2:1b',
];

/// Default Ollama endpoint adjusted cleanly for Android emulator loopback vs host.
String defaultOllamaEndpoint() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:11434';
  }
  return 'http://127.0.0.1:11434';
}
