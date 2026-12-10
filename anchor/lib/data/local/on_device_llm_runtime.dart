/// Conditional entrypoint for on-device GGUF inference.
export 'on_device_llm_runtime_stub.dart'
    if (dart.library.io) 'on_device_llm_runtime_io.dart';
