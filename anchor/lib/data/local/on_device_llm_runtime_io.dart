import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Native-platform on-device GGUF model storage and serialized llama.cpp runtime.
class OnDeviceLlmRuntime {
  LlamaEngine? _engine;
  String? _loadedModelPath;
  String? _backendName;
  CancelToken? _activeDownloadCancel;

  /// Serializes engine load/generation calls so concurrent UI providers never collide.
  Future<void> _serialQueue = Future.value();

  bool get isSupported => true;
  String? get loadedModelPath => _loadedModelPath;
  String? get backendName => _backendName;
  bool get isModelLoaded => _engine != null && _loadedModelPath != null;

  int get _optimalThreadCount =>
      math.max(2, math.min(Platform.numberOfProcessors, 6));

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _serialQueue = _serialQueue.catchError((_) {}).then((_) async {
      try {
        completer.complete(await task());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<String> getModelsDirectoryPath() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'local_models'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  Future<List<String>> listInstalledFilePaths() async {
    final dirPath = await getModelsDirectoryPath();
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];
    final paths = <String>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
        final len = await entity.length();
        if (len >= 5 * 1024 * 1024) {
          paths.add(entity.path);
        }
      }
    }
    return paths;
  }

  Future<bool> fileExistsAndValid(
    String path, {
    int minBytes = 5 * 1024 * 1024,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) return false;
      return await file.length() >= minBytes;
    } catch (_) {
      return false;
    }
  }

  Future<void> downloadModel({
    required String url,
    required String targetPath,
    required void Function(int received, int total) onProgress,
    bool Function()? isCancelled,
  }) async {
    final partPath = '$targetPath.part';
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final cancelToken = CancelToken();
    _activeDownloadCancel = cancelToken;

    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 20),
      followRedirects: true,
      maxRedirects: 8,
    ));

    try {
      await dio.download(
        url,
        partPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          if (isCancelled != null &&
              isCancelled() &&
              !cancelToken.isCancelled) {
            cancelToken.cancel('User cancelled download');
            return;
          }
          onProgress(received, total);
        },
      );

      final targetFile = File(targetPath);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetPath);
    } finally {
      _activeDownloadCancel = null;
      dio.close(force: false);
    }
  }

  void cancelActiveDownload() {
    _activeDownloadCancel?.cancel('Cancelled by user');
  }

  Future<void> deleteFile(String path) async {
    if (_loadedModelPath == path) {
      await unloadModel();
    }
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
    final part = File('$path.part');
    if (await part.exists()) {
      await part.delete();
    }
  }

  Future<String?> loadModel(String path, {int contextSize = 1536}) {
    return _enqueue(() async {
      if (_engine != null && _loadedModelPath == path) {
        return _backendName;
      }
      await _disposeEngineInternal();

      final file = File(path);
      if (!await file.exists()) {
        throw FileSystemException('Model file does not exist', path);
      }

      final threads = _optimalThreadCount;
      final engine = LlamaEngine(LlamaBackend());
      try {
        // q8_0 KV cache + FlashAttention halves KV memory (~50%) while multi-thread
        // batching accelerates prompt prefill & decoding on mobile CPUs.
        await engine.setModel(
          LlamaModel(ModelSource.path(path)),
          params: ModelParams(
            contextSize: contextSize,
            device: ComputeDevice.cpu,
            gpuLayers: 0,
            numberOfThreads: threads,
            numberOfThreadsBatch: threads,
            batchSize: 256,
            microBatchSize: 64,
            flashAttention: FlashAttention.enabled,
            cacheTypeK: KvCacheType.q8_0,
            cacheTypeV: KvCacheType.q8_0,
          ),
        );
        final backendName = await engine.getBackendName();
        _engine = engine;
        _loadedModelPath = path;
        _backendName = backendName;
        debugPrint(
          '[OnDeviceLLM] Loaded $path on $backendName (${threads}T, q8_0 KV, ctx=$contextSize)',
        );
        return backendName;
      } catch (e) {
        await engine.dispose().catchError((_) {});
        rethrow;
      }
    });
  }

  Future<void> unloadModel() => _enqueue(_disposeEngineInternal);

  Future<void> _disposeEngineInternal() async {
    final existing = _engine;
    _engine = null;
    _loadedModelPath = null;
    _backendName = null;
    if (existing != null) {
      try {
        await existing.dispose();
      } catch (e) {
        debugPrint('[OnDeviceLLM] Dispose warning: $e');
      }
    }
  }

  List<LlamaChatMessage> _buildMessages(
    String systemPrompt,
    String userPrompt,
  ) {
    return <LlamaChatMessage>[
      if (systemPrompt.trim().isNotEmpty)
        LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: systemPrompt.trim(),
        ),
      LlamaChatMessage.fromText(
        role: LlamaChatRole.user,
        text: userPrompt.trim(),
      ),
    ];
  }

  /// Streams raw generated chunks sequentially on the loaded llama.cpp engine.
  Stream<String> generateStream({
    required String systemPrompt,
    required String userPrompt,
    double temperature = 0.7,
    int maxTokens = 512,
  }) {
    final controller = StreamController<String>();
    unawaited(
      _enqueue(() async {
        final engine = _engine;
        if (engine == null) return;
        try {
          await for (final chunk in engine.create(
            _buildMessages(systemPrompt, userPrompt),
            params: GenerationParams(
              temp: temperature,
              maxTokens: maxTokens,
            ),
            enableThinking: false,
          )) {
            if (controller.isClosed) break;
            if (chunk.text.isNotEmpty) {
              controller.add(chunk.text);
            }
          }
        } catch (e, st) {
          if (!controller.isClosed) {
            controller.addError(e, st);
          }
        } finally {
          if (!controller.isClosed) {
            await controller.close();
          }
        }
      }),
    );
    return controller.stream;
  }

  Future<String?> generate({
    required String systemPrompt,
    required String userPrompt,
    double temperature = 0.7,
    int maxTokens = 512,
  }) {
    return _enqueue(() async {
      final engine = _engine;
      if (engine == null) return null;

      final buffer = StringBuffer();
      await for (final chunk in engine.create(
        _buildMessages(systemPrompt, userPrompt),
        params: GenerationParams(
          temp: temperature,
          maxTokens: maxTokens,
        ),
        enableThinking: false,
      )) {
        buffer.write(chunk.text);
      }

      final output = buffer.toString().trim();
      return output.isEmpty ? null : output;
    });
  }

  Future<void> dispose() => unloadModel();
}
