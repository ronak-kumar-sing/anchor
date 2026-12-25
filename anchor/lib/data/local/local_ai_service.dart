import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'local_ai_models.dart';
import 'on_device_llm_runtime.dart';

/// Incremental filter that suppresses `<think>...</think>` reasoning spans
/// across streamed token chunks without stalling normal output.
class ThinkTagStreamFilter {
  static const _openTag = '<think>';
  static const _closeTag = '</think>';

  String _pending = '';
  bool _insideThink = false;

  /// Consumes [chunk] and returns only newly visible text.
  String addChunk(String chunk) {
    if (chunk.isEmpty) return '';
    _pending += chunk;
    final out = StringBuffer();

    while (_pending.isNotEmpty) {
      if (_insideThink) {
        final closeIdx = _pending.toLowerCase().indexOf(_closeTag);
        if (closeIdx != -1) {
          _pending = _pending.substring(closeIdx + _closeTag.length);
          _insideThink = false;
          continue;
        }
        // Keep a short tail in case `</think>` splits across chunks.
        const keep = _closeTag.length - 1;
        if (_pending.length > keep) {
          _pending = _pending.substring(_pending.length - keep);
        }
        break;
      } else {
        final openIdx = _pending.toLowerCase().indexOf(_openTag);
        if (openIdx != -1) {
          out.write(_pending.substring(0, openIdx));
          _pending = _pending.substring(openIdx + _openTag.length);
          _insideThink = true;
          continue;
        }
        final tailHold = _trailingPartialPrefixLength(_pending, _openTag);
        if (tailHold > 0) {
          out.write(_pending.substring(0, _pending.length - tailHold));
          _pending = _pending.substring(_pending.length - tailHold);
        } else {
          out.write(_pending);
          _pending = '';
        }
        break;
      }
    }

    return out.toString();
  }

  /// Flushes any buffered visible text once the stream ends.
  String flush() {
    if (_insideThink) {
      _pending = '';
      return '';
    }
    final remaining = _pending;
    _pending = '';
    return remaining;
  }

  static int _trailingPartialPrefixLength(String text, String tag) {
    final lower = text.toLowerCase();
    final maxCheck = tag.length - 1;
    final start = text.length > maxCheck ? text.length - maxCheck : 0;
    for (var i = start; i < text.length; i++) {
      if (tag.startsWith(lower.substring(i))) {
        return text.length - i;
      }
    }
    return 0;
  }
}

/// Unified coordinator for on-device GGUF models (llamadart) and local Ollama servers.
class LocalAiService extends ChangeNotifier {
  // Public because cloud sync copies these settings between devices.
  static const modePrefsKey = 'anchor_ai_mode';
  static const _kOnDeviceModelIdKey = 'anchor_local_model_id';
  static const _kCustomModelPathKey = 'anchor_local_custom_path';
  static const ollamaUrlPrefsKey = 'anchor_ollama_url';
  static const ollamaModelPrefsKey = 'anchor_ollama_model';
  static const _kOllamaCtxSize = 1536;
  static const _kOllamaKeepAlive = '15m';

  final OnDeviceLlmRuntime _runtime = OnDeviceLlmRuntime();
  final Dio _probeDio = Dio(BaseOptions(
    connectTimeout: const Duration(milliseconds: 1200),
    receiveTimeout: const Duration(milliseconds: 1500),
  ));
  final Dio _ollamaDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 90),
  ));

  bool _initialized = false;
  AiProviderMode _mode = AiProviderMode.auto;
  String _selectedModelId = kLocalGgufPresets.first.id;
  String? _customModelPath;
  String _ollamaUrl = defaultOllamaEndpoint();
  String _ollamaModel = 'qwen3:1.7b';

  final Set<String> _installedPresetIds = {};
  bool _customPathValid = false;
  String? _loadedModelId;
  String? _loadedBackendName;

  bool _isDownloading = false;
  bool _downloadCancelled = false;
  String? _downloadingModelId;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  bool _isLoadingEngine = false;

  bool _ollamaReachable = false;
  List<String> _ollamaInstalledModels = const [];
  bool _isPullingOllama = false;
  double? _ollamaPullProgress;
  String? _ollamaPullStatus;

  String? _lastError;
  String? _lastUsedSourceLabel;

  AiProviderMode get mode => _mode;
  String get selectedModelId => _selectedModelId;
  String? get customModelPath => _customModelPath;
  bool get hasValidCustomModel => _customPathValid;
  String get ollamaUrl => _ollamaUrl;
  String get ollamaModel => _ollamaModel;

  bool get isOnDeviceSupported => _runtime.isSupported;
  Set<String> get installedPresetIds => Set.unmodifiable(_installedPresetIds);
  String? get loadedModelId => _loadedModelId;
  String? get loadedBackendName => _loadedBackendName;
  bool get isModelLoaded => _runtime.isModelLoaded;

  bool get isDownloading => _isDownloading;
  String? get downloadingModelId => _downloadingModelId;
  int get downloadedBytes => _downloadedBytes;
  int get totalBytes => _totalBytes;
  double? get downloadProgress =>
      _totalBytes > 0 ? (_downloadedBytes / _totalBytes).clamp(0.0, 1.0) : null;
  bool get isLoadingEngine => _isLoadingEngine;

  bool get ollamaReachable => _ollamaReachable;
  List<String> get ollamaInstalledModels => _ollamaInstalledModels;
  bool get isPullingOllama => _isPullingOllama;
  double? get ollamaPullProgress => _ollamaPullProgress;
  String? get ollamaPullStatus => _ollamaPullStatus;

  String? get lastError => _lastError;
  String? get lastUsedSourceLabel => _lastUsedSourceLabel;

  LocalGgufPreset get selectedPreset => kLocalGgufPresets.firstWhere(
        (p) => p.id == _selectedModelId,
        orElse: () => kLocalGgufPresets.first,
      );

  bool get isOnDeviceInstalled =>
      _installedPresetIds.contains(_selectedModelId) ||
      (_selectedModelId == 'custom' && _customPathValid);

  bool get hasAnyInstalledOnDeviceModel =>
      _installedPresetIds.isNotEmpty || _customPathValid;

  bool get isLocalAiAvailable {
    switch (_mode) {
      case AiProviderMode.onDevice:
        return isOnDeviceSupported &&
            (isModelLoaded || hasAnyInstalledOnDeviceModel);
      case AiProviderMode.ollama:
        return _ollamaUrl.trim().isNotEmpty && _ollamaModel.trim().isNotEmpty;
      case AiProviderMode.auto:
        return (isOnDeviceSupported &&
                (isModelLoaded || hasAnyInstalledOnDeviceModel)) ||
            _ollamaReachable;
      case AiProviderMode.gemini:
        return false;
    }
  }

  String get activeEngineLabel {
    if (_mode == AiProviderMode.onDevice ||
        (_mode == AiProviderMode.auto &&
            (isModelLoaded || hasAnyInstalledOnDeviceModel))) {
      final name = _loadedModelId == 'custom' ||
              (_selectedModelId == 'custom' && _customPathValid)
          ? p.basename(_customModelPath ?? 'Custom GGUF')
          : _presetById(_loadedModelId ?? _activeInstalledPresetId())?.name ??
              selectedPreset.name;
      return 'On-Device · $name';
    }
    if (_mode == AiProviderMode.ollama ||
        (_mode == AiProviderMode.auto && _ollamaReachable)) {
      return 'Ollama · $_ollamaModel';
    }
    if (_mode == AiProviderMode.gemini) {
      return 'Cloud · Gemini';
    }
    return 'Local Snapshot';
  }

  LocalGgufPreset? _presetById(String? id) {
    if (id == null) return null;
    for (final preset in kLocalGgufPresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  String? _activeInstalledPresetId() {
    if (_installedPresetIds.contains(_selectedModelId)) return _selectedModelId;
    return _installedPresetIds.isEmpty ? null : _installedPresetIds.first;
  }

  String get _resolvedOnDeviceLabel {
    final name = _loadedModelId == 'custom'
        ? p.basename(_customModelPath ?? 'Local GGUF')
        : _presetById(_loadedModelId)?.name ?? selectedPreset.name;
    return 'On-Device · $name';
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await reloadFromPrefs();
  }

  Future<void> reloadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _mode = AiProviderMode.fromKey(prefs.getString(modePrefsKey));
    _selectedModelId =
        prefs.getString(_kOnDeviceModelIdKey) ?? kLocalGgufPresets.first.id;
    _customModelPath = prefs.getString(_kCustomModelPathKey);
    final savedUrl = prefs.getString(ollamaUrlPrefsKey);
    if (savedUrl != null && savedUrl.trim().isNotEmpty) {
      _ollamaUrl = _normalizeBaseUrl(savedUrl);
    } else {
      _ollamaUrl = defaultOllamaEndpoint();
    }
    final savedOllamaModel = prefs.getString(ollamaModelPrefsKey);
    if (savedOllamaModel != null && savedOllamaModel.trim().isNotEmpty) {
      _ollamaModel = savedOllamaModel.trim();
    }

    await refreshInstalledOnDeviceModels();
    await testOllamaConnection(silent: true);
    notifyListeners();
  }

  Future<void> refreshInstalledOnDeviceModels() async {
    _installedPresetIds.clear();
    _customPathValid = false;
    if (!_runtime.isSupported) return;

    final dir = await _runtime.getModelsDirectoryPath();
    for (final preset in kLocalGgufPresets) {
      final path = p.join(dir, preset.fileName);
      if (await _runtime.fileExistsAndValid(path)) {
        _installedPresetIds.add(preset.id);
      }
    }
    if (_customModelPath != null && _customModelPath!.isNotEmpty) {
      _customPathValid = await _runtime.fileExistsAndValid(_customModelPath!);
    }

    if (_selectedModelId != 'custom' &&
        !_installedPresetIds.contains(_selectedModelId) &&
        _installedPresetIds.isNotEmpty) {
      _selectedModelId = _installedPresetIds.first;
    }
    notifyListeners();
  }

  Future<void> setMode(AiProviderMode newMode) async {
    _mode = newMode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(modePrefsKey, newMode.storageKey);
    _lastError = null;
    notifyListeners();
  }

  Future<void> selectPresetModel(String presetId) async {
    _selectedModelId = presetId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOnDeviceModelIdKey, presetId);
    _lastError = null;
    notifyListeners();
  }

  Future<void> setCustomModelPath(String path) async {
    _customModelPath = path;
    _selectedModelId = 'custom';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCustomModelPathKey, path);
    await prefs.setString(_kOnDeviceModelIdKey, 'custom');
    await refreshInstalledOnDeviceModels();
  }

  Future<void> saveOllamaConfig({
    required String baseUrl,
    required String model,
  }) async {
    final normalized = _normalizeBaseUrl(
      baseUrl.trim().isEmpty ? defaultOllamaEndpoint() : baseUrl,
    );
    _ollamaUrl = normalized;
    if (model.trim().isNotEmpty) {
      _ollamaModel = model.trim();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(ollamaUrlPrefsKey, _ollamaUrl);
    await prefs.setString(ollamaModelPrefsKey, _ollamaModel);
    notifyListeners();
  }

  Future<bool> downloadPresetModel(
    String presetId, {
    bool loadAfterDownload = true,
  }) async {
    if (!_runtime.isSupported) {
      _lastError = 'On-device GGUF download requires Android or desktop.';
      notifyListeners();
      return false;
    }
    if (_isDownloading) return false;

    final preset = _presetById(presetId) ?? kLocalGgufPresets.first;
    _isDownloading = true;
    _downloadCancelled = false;
    _downloadingModelId = preset.id;
    _downloadedBytes = 0;
    _totalBytes = preset.sizeBytes;
    _lastError = null;
    notifyListeners();

    try {
      final dir = await _runtime.getModelsDirectoryPath();
      final targetPath = p.join(dir, preset.fileName);

      await _runtime.downloadModel(
        url: preset.downloadUrl,
        targetPath: targetPath,
        isCancelled: () => _downloadCancelled,
        onProgress: (received, total) {
          _downloadedBytes = received;
          if (total > 0) _totalBytes = total;
          notifyListeners();
        },
      );

      await refreshInstalledOnDeviceModels();
      await selectPresetModel(preset.id);

      _isDownloading = false;
      _downloadingModelId = null;
      notifyListeners();

      if (loadAfterDownload) {
        await loadSelectedOnDeviceModel();
      }
      return true;
    } catch (e) {
      _isDownloading = false;
      _downloadingModelId = null;
      if (!_downloadCancelled) {
        _lastError = 'Download failed: $e';
      }
      debugPrint('[LocalAI] download failed: $e');
      notifyListeners();
      return false;
    }
  }

  void cancelDownload() {
    _downloadCancelled = true;
    _runtime.cancelActiveDownload();
    notifyListeners();
  }

  Future<void> deletePresetModel(String presetId) async {
    if (!_runtime.isSupported) return;
    final preset = _presetById(presetId);
    if (preset == null) return;
    final dir = await _runtime.getModelsDirectoryPath();
    final targetPath = p.join(dir, preset.fileName);
    if (_loadedModelId == presetId) {
      _loadedModelId = null;
      _loadedBackendName = null;
    }
    await _runtime.deleteFile(targetPath);
    await refreshInstalledOnDeviceModels();
  }

  Future<bool> loadSelectedOnDeviceModel() async {
    if (!_runtime.isSupported) return false;
    if (_isLoadingEngine) return _runtime.isModelLoaded;

    String? modelPath;
    String modelIdToLoad = _selectedModelId;
    int contextSize = kLocalGgufPresets.first.contextSize;

    if (modelIdToLoad == 'custom' &&
        _customPathValid &&
        _customModelPath != null) {
      modelPath = _customModelPath;
    } else {
      final activeId = _activeInstalledPresetId();
      final preset = _presetById(activeId);
      if (preset != null) {
        modelIdToLoad = preset.id;
        contextSize = preset.contextSize;
        final dir = await _runtime.getModelsDirectoryPath();
        modelPath = p.join(dir, preset.fileName);
      }
    }

    if (modelPath == null || !await _runtime.fileExistsAndValid(modelPath)) {
      _lastError = 'No installed on-device model found.';
      notifyListeners();
      return false;
    }

    if (_runtime.isModelLoaded && _runtime.loadedModelPath == modelPath) {
      _loadedModelId = modelIdToLoad;
      _loadedBackendName = _runtime.backendName;
      notifyListeners();
      return true;
    }

    _isLoadingEngine = true;
    _lastError = null;
    notifyListeners();

    try {
      final backend = await _runtime.loadModel(
        modelPath,
        contextSize: contextSize,
      );
      _loadedModelId = modelIdToLoad;
      _loadedBackendName = backend ?? 'CPU';
      _isLoadingEngine = false;
      notifyListeners();
      return true;
    } catch (e) {
      _isLoadingEngine = false;
      _loadedModelId = null;
      _loadedBackendName = null;
      _lastError = 'Failed to load model: $e';
      debugPrint('[LocalAI] loadModel error: $e');
      notifyListeners();
      return false;
    }
  }

  Future<void> unloadOnDeviceModel() async {
    await _runtime.unloadModel();
    _loadedModelId = null;
    _loadedBackendName = null;
    notifyListeners();
  }

  Future<(bool, String?, List<String>)> testOllamaConnection({
    String? urlOverride,
    bool silent = false,
  }) async {
    final targetUrl = _normalizeBaseUrl(urlOverride ?? _ollamaUrl);
    try {
      final response = await _probeDio.get('$targetUrl/api/tags');
      final data = response.data;
      final models = <String>[];
      if (data is Map<String, dynamic> && data['models'] is List) {
        for (final item in data['models'] as List) {
          final name = item is Map ? item['name']?.toString() : null;
          if (name != null &&
              name.isNotEmpty &&
              !name.contains('embedding')) {
            models.add(name);
          }
        }
      }
      _ollamaReachable = true;
      _ollamaInstalledModels = models;
      if (models.isNotEmpty && !models.contains(_ollamaModel)) {
        _ollamaModel =
            models.contains('qwen3:1.7b') ? 'qwen3:1.7b' : models.first;
      }
      if (!silent) {
        _lastError = null;
        notifyListeners();
      }
      return (true, null, models);
    } catch (e) {
      _ollamaReachable = false;
      if (!silent) {
        _lastError = 'Ollama unreachable at $targetUrl';
        notifyListeners();
      }
      return (false, e.toString(), const <String>[]);
    }
  }

  Future<bool> pullOllamaModel(
    String modelName, {
    String? urlOverride,
  }) async {
    final trimmed = modelName.trim();
    if (trimmed.isEmpty || _isPullingOllama) return false;
    final targetUrl = _normalizeBaseUrl(urlOverride ?? _ollamaUrl);

    _isPullingOllama = true;
    _ollamaPullProgress = 0.0;
    _ollamaPullStatus = 'Starting pull for $trimmed...';
    _lastError = null;
    notifyListeners();

    try {
      final response = await _ollamaDio.post<ResponseBody>(
        '$targetUrl/api/pull',
        data: {'name': trimmed, 'stream': true},
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(minutes: 20),
        ),
      );

      final stream = response.data?.stream;
      if (stream != null) {
        var buffer = '';
        await for (final chunk
            in stream.cast<List<int>>().transform(utf8.decoder)) {
          buffer += chunk;
          while (buffer.contains('\n')) {
            final idx = buffer.indexOf('\n');
            final line = buffer.substring(0, idx).trim();
            buffer = buffer.substring(idx + 1);
            if (line.isEmpty) continue;
            try {
              final json = jsonDecode(line) as Map<String, dynamic>;
              final status = json['status']?.toString() ?? 'Pulling...';
              final completed = json['completed'];
              final total = json['total'];
              _ollamaPullStatus = status;
              if (completed is num && total is num && total > 0) {
                _ollamaPullProgress = (completed / total).clamp(0.0, 1.0);
              }
              notifyListeners();
            } catch (_) {}
          }
        }
      }

      await saveOllamaConfig(baseUrl: targetUrl, model: trimmed);
      await testOllamaConnection(urlOverride: targetUrl, silent: true);
      _isPullingOllama = false;
      _ollamaPullProgress = null;
      _ollamaPullStatus = 'Ready: $trimmed';
      notifyListeners();
      return true;
    } catch (e) {
      _isPullingOllama = false;
      _ollamaPullProgress = null;
      _ollamaPullStatus = null;
      _lastError = 'Failed to pull "$trimmed": $e';
      notifyListeners();
      return false;
    }
  }

  /// Generates cumulative text chunks sequentially for live UI streaming.
  Stream<({String text, String sourceLabel})> generateStream({
    required String systemPrompt,
    required String userPrompt,
    required Future<String?> Function()? cloudGeminiCall,
    double temperature = 0.7,
    int maxTokens = 512,
  }) async* {
    switch (_mode) {
      case AiProviderMode.onDevice:
        yield* _streamOnDevice(
          systemPrompt,
          userPrompt,
          temperature,
          maxTokens,
        );
        return;

      case AiProviderMode.ollama:
        yield* _streamOllama(
          systemPrompt,
          userPrompt,
          temperature,
          maxTokens,
        );
        return;

      case AiProviderMode.gemini:
        final cloud = await _tryCloud(cloudGeminiCall);
        if (cloud != null) yield cloud;
        return;

      case AiProviderMode.auto:
        var yielded = false;
        if (_runtime.isSupported &&
            (isModelLoaded || hasAnyInstalledOnDeviceModel)) {
          await for (final item in _streamOnDevice(
            systemPrompt,
            userPrompt,
            temperature,
            maxTokens,
          )) {
            yielded = true;
            yield item;
          }
          if (yielded) return;
        }

        await for (final item in _streamOllama(
          systemPrompt,
          userPrompt,
          temperature,
          maxTokens,
        )) {
          yielded = true;
          yield item;
        }
        if (yielded) return;

        final cloud = await _tryCloud(cloudGeminiCall);
        if (cloud != null) yield cloud;
    }
  }

  /// Generates text cleanly via the selected local/cloud pipeline.
  Future<({String text, String sourceLabel})?> generate({
    required String systemPrompt,
    required String userPrompt,
    required Future<String?> Function()? cloudGeminiCall,
    double temperature = 0.7,
    int maxTokens = 512,
  }) async {
    switch (_mode) {
      case AiProviderMode.onDevice:
        return _tryOnDevice(systemPrompt, userPrompt, temperature, maxTokens);

      case AiProviderMode.ollama:
        return _tryOllama(systemPrompt, userPrompt, temperature, maxTokens);

      case AiProviderMode.gemini:
        return _tryCloud(cloudGeminiCall);

      case AiProviderMode.auto:
        if (_runtime.isSupported &&
            (isModelLoaded || hasAnyInstalledOnDeviceModel)) {
          final local =
              await _tryOnDevice(systemPrompt, userPrompt, temperature, maxTokens);
          if (local != null) return local;
        }
        final ollama =
            await _tryOllama(systemPrompt, userPrompt, temperature, maxTokens);
        if (ollama != null) return ollama;

        return _tryCloud(cloudGeminiCall);
    }
  }

  Future<({String text, String sourceLabel})?> _tryOnDevice(
    String systemPrompt,
    String userPrompt,
    double temperature,
    int maxTokens,
  ) async {
    if (!_runtime.isSupported) return null;
    if (!isModelLoaded && !await loadSelectedOnDeviceModel()) return null;

    try {
      final raw = await _runtime.generate(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        temperature: temperature,
        maxTokens: maxTokens,
      );
      if (raw == null) return null;
      final cleaned = stripThinkingBlocks(raw);
      if (cleaned.isEmpty) return null;

      final label = _resolvedOnDeviceLabel;
      _lastUsedSourceLabel = label;
      _lastError = null;
      notifyListeners();
      return (text: cleaned, sourceLabel: label);
    } catch (e) {
      _lastError = 'On-device inference error: $e';
      debugPrint('[LocalAI] on-device generation error: $e');
      notifyListeners();
      return null;
    }
  }

  Stream<({String text, String sourceLabel})> _streamOnDevice(
    String systemPrompt,
    String userPrompt,
    double temperature,
    int maxTokens,
  ) async* {
    if (!_runtime.isSupported) return;
    if (!isModelLoaded && !await loadSelectedOnDeviceModel()) return;

    final label = _resolvedOnDeviceLabel;
    final filter = ThinkTagStreamFilter();
    final buffer = StringBuffer();

    try {
      await for (final delta in _runtime.generateStream(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        temperature: temperature,
        maxTokens: maxTokens,
      )) {
        final visible = filter.addChunk(delta);
        if (visible.isNotEmpty) {
          buffer.write(visible);
          final snapshot = buffer.toString().trimLeft();
          if (snapshot.isNotEmpty) {
            yield (text: snapshot, sourceLabel: label);
          }
        }
      }
      final tail = filter.flush();
      if (tail.isNotEmpty) {
        buffer.write(tail);
        final finalText = buffer.toString().trim();
        if (finalText.isNotEmpty) {
          yield (text: finalText, sourceLabel: label);
        }
      }
      if (buffer.isNotEmpty) {
        _lastUsedSourceLabel = label;
        _lastError = null;
        notifyListeners();
      }
    } catch (e) {
      _lastError = 'On-device streaming error: $e';
      debugPrint('[LocalAI] on-device stream error: $e');
      notifyListeners();
    }
  }

  Map<String, dynamic> _ollamaChatPayload({
    required String systemPrompt,
    required String userPrompt,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    return {
      'model': _ollamaModel,
      'stream': stream,
      'think': false,
      'keep_alive': _kOllamaKeepAlive,
      'options': {
        'num_ctx': _kOllamaCtxSize,
        'temperature': temperature,
        'num_predict': maxTokens,
      },
      'messages': [
        if (systemPrompt.trim().isNotEmpty)
          {'role': 'system', 'content': systemPrompt.trim()},
        {'role': 'user', 'content': userPrompt.trim()},
      ],
    };
  }

  Future<({String text, String sourceLabel})?> _tryOllama(
    String systemPrompt,
    String userPrompt,
    double temperature,
    int maxTokens,
  ) async {
    final targetUrl = _normalizeBaseUrl(_ollamaUrl);
    if (targetUrl.isEmpty || _ollamaModel.isEmpty) return null;
    try {
      final response = await _ollamaDio.post(
        '$targetUrl/api/chat',
        data: _ollamaChatPayload(
          systemPrompt: systemPrompt,
          userPrompt: userPrompt,
          temperature: temperature,
          maxTokens: maxTokens,
          stream: false,
        ),
      );
      _ollamaReachable = true;
      final data = response.data;
      final msg = data is Map ? data['message'] : null;
      final raw = msg is Map ? msg['content']?.toString() : null;
      if (raw == null || raw.trim().isEmpty) return null;
      final cleaned = stripThinkingBlocks(raw);
      if (cleaned.isEmpty) return null;

      final label = 'Ollama · $_ollamaModel';
      _lastUsedSourceLabel = label;
      _lastError = null;
      notifyListeners();
      return (text: cleaned, sourceLabel: label);
    } catch (e) {
      _ollamaReachable = false;
      debugPrint('[LocalAI] Ollama generation failed ($targetUrl): $e');
      return null;
    }
  }

  Stream<({String text, String sourceLabel})> _streamOllama(
    String systemPrompt,
    String userPrompt,
    double temperature,
    int maxTokens,
  ) async* {
    final targetUrl = _normalizeBaseUrl(_ollamaUrl);
    if (targetUrl.isEmpty || _ollamaModel.isEmpty) return;

    final label = 'Ollama · $_ollamaModel';
    final filter = ThinkTagStreamFilter();
    final buffer = StringBuffer();

    try {
      final response = await _ollamaDio.post<ResponseBody>(
        '$targetUrl/api/chat',
        data: _ollamaChatPayload(
          systemPrompt: systemPrompt,
          userPrompt: userPrompt,
          temperature: temperature,
          maxTokens: maxTokens,
          stream: true,
        ),
        options: Options(responseType: ResponseType.stream),
      );
      _ollamaReachable = true;

      final stream = response.data?.stream;
      if (stream == null) return;

      var ndjsonBuffer = '';
      await for (final chunk
          in stream.cast<List<int>>().transform(utf8.decoder)) {
        ndjsonBuffer += chunk;
        while (ndjsonBuffer.contains('\n')) {
          final idx = ndjsonBuffer.indexOf('\n');
          final line = ndjsonBuffer.substring(0, idx).trim();
          ndjsonBuffer = ndjsonBuffer.substring(idx + 1);
          if (line.isEmpty) continue;
          try {
            final data = jsonDecode(line) as Map<String, dynamic>;
            final msg = data['message'];
            final delta = msg is Map ? msg['content']?.toString() ?? '' : '';
            if (delta.isNotEmpty) {
              final visible = filter.addChunk(delta);
              if (visible.isNotEmpty) {
                buffer.write(visible);
                final snapshot = buffer.toString().trimLeft();
                if (snapshot.isNotEmpty) {
                  yield (text: snapshot, sourceLabel: label);
                }
              }
            }
          } catch (_) {}
        }
      }

      final tail = filter.flush();
      if (tail.isNotEmpty) {
        buffer.write(tail);
        final finalText = buffer.toString().trim();
        if (finalText.isNotEmpty) {
          yield (text: finalText, sourceLabel: label);
        }
      }

      if (buffer.isNotEmpty) {
        _lastUsedSourceLabel = label;
        _lastError = null;
        notifyListeners();
      }
    } catch (e) {
      _ollamaReachable = false;
      debugPrint('[LocalAI] Ollama stream failed ($targetUrl): $e');
    }
  }

  Future<({String text, String sourceLabel})?> _tryCloud(
    Future<String?> Function()? cloudGeminiCall,
  ) async {
    if (cloudGeminiCall == null) return null;
    final res = await cloudGeminiCall();
    if (res == null || res.trim().isEmpty) return null;
    const label = 'Cloud · Gemini';
    _lastUsedSourceLabel = label;
    notifyListeners();
    return (text: res.trim(), sourceLabel: label);
  }

  /// Removes Qwen3 / DeepSeek reasoning `<think>...</think>` wrappers cleanly.
  static String stripThinkingBlocks(String text) {
    var cleaned = text.replaceAll(
      RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceAll(
      RegExp(r'<think>[\s\S]*$', caseSensitive: false),
      '',
    );
    return cleaned.trim();
  }

  static String _normalizeBaseUrl(String raw) {
    var url = raw.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  @override
  void dispose() {
    _runtime.dispose();
    _probeDio.close(force: false);
    _ollamaDio.close(force: false);
    super.dispose();
  }
}
