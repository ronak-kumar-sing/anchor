/// Web/non-IO stub where local native GGUF files & llama.cpp FFI are unavailable.
class OnDeviceLlmRuntime {
  bool get isSupported => false;
  String? get loadedModelPath => null;
  String? get backendName => null;
  bool get isModelLoaded => false;

  Future<String> getModelsDirectoryPath() async => '';

  Future<List<String>> listInstalledFilePaths() async => const [];

  Future<bool> fileExistsAndValid(String path, {int minBytes = 1024 * 1024}) async =>
      false;

  Future<void> downloadModel({
    required String url,
    required String targetPath,
    required void Function(int received, int total) onProgress,
    bool Function()? isCancelled,
  }) async {
    throw UnsupportedError('On-device GGUF downloads require a native device.');
  }

  void cancelActiveDownload() {}

  Future<void> deleteFile(String path) async {}

  Future<String?> loadModel(String path, {int contextSize = 1536}) async {
    throw UnsupportedError('On-device GGUF inference is unavailable on Web.');
  }

  Future<void> unloadModel() async {}

  Stream<String> generateStream({
    required String systemPrompt,
    required String userPrompt,
    double temperature = 0.7,
    int maxTokens = 512,
  }) =>
      const Stream.empty();

  Future<String?> generate({
    required String systemPrompt,
    required String userPrompt,
    double temperature = 0.7,
    int maxTokens = 512,
  }) async =>
      null;

  Future<void> dispose() async {}
}
