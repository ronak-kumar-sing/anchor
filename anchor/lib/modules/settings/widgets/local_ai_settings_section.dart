import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path/path.dart' as p;

import '../../../core/design/anchor_theme.dart';
import '../../../core/widgets/slice_widgets.dart';
import '../../../data/local/local_ai_models.dart';
import '../../../data/local/local_ai_service.dart';
import '../../../providers/api_provider.dart';

/// Unified Local AI + Ollama installer and configuration card for Settings.
class LocalAiSettingsSection extends ConsumerStatefulWidget {
  final VoidCallback? onAiUpdated;

  const LocalAiSettingsSection({super.key, this.onAiUpdated});

  @override
  ConsumerState<LocalAiSettingsSection> createState() =>
      _LocalAiSettingsSectionState();
}

class _LocalAiSettingsSectionState
    extends ConsumerState<LocalAiSettingsSection> {
  late final TextEditingController _ollamaUrlCtrl;
  late final TextEditingController _pullModelCtrl;
  bool _testingOllama = false;

  @override
  void initState() {
    super.initState();
    final localAi = ref.read(localAiServiceProvider);
    _ollamaUrlCtrl = TextEditingController(text: localAi.ollamaUrl);
    _pullModelCtrl = TextEditingController(text: 'qwen3:1.7b');
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref.read(localAiServiceProvider).initialize();
      if (mounted) {
        final refreshed = ref.read(localAiServiceProvider);
        if (_ollamaUrlCtrl.text != refreshed.ollamaUrl) {
          _ollamaUrlCtrl.text = refreshed.ollamaUrl;
        }
      }
    });
  }

  @override
  void dispose() {
    _ollamaUrlCtrl.dispose();
    _pullModelCtrl.dispose();
    super.dispose();
  }

  Future<void> _selectMode(AiProviderMode mode) async {
    await ref.read(localAiServiceProvider).setMode(mode);
    widget.onAiUpdated?.call();
  }

  Future<void> _installAndLoad(LocalGgufPreset preset) async {
    final svc = ref.read(localAiServiceProvider);
    final ok = await svc.downloadPresetModel(preset.id);
    if (!mounted) return;
    if (ok) {
      if (svc.mode == AiProviderMode.gemini) {
        await svc.setMode(AiProviderMode.auto);
      }
      widget.onAiUpdated?.call();
      _showSnack('${preset.name} installed and loaded ✓');
    } else if (svc.lastError != null) {
      _showSnack(svc.lastError!);
    }
  }

  Future<void> _loadPreset(LocalGgufPreset preset) async {
    final svc = ref.read(localAiServiceProvider);
    await svc.selectPresetModel(preset.id);
    final ok = await svc.loadSelectedOnDeviceModel();
    if (!mounted) return;
    if (ok) {
      widget.onAiUpdated?.call();
      _showSnack('${preset.name} active on-device ✓');
    } else if (svc.lastError != null) {
      _showSnack(svc.lastError!);
    }
  }

  Future<void> _pickCustomGguf() async {
    if (kIsWeb) {
      _showSnack('Custom GGUF files are supported on Android & desktop.');
      return;
    }
    final result = await FilePicker.pickFiles(type: FileType.any);
    final path = result?.files.single.path;
    if (path == null) return;
    if (!path.toLowerCase().endsWith('.gguf')) {
      _showSnack('Please select a .gguf model file.');
      return;
    }
    final svc = ref.read(localAiServiceProvider);
    await svc.setCustomModelPath(path);
    final ok = await svc.loadSelectedOnDeviceModel();
    if (!mounted) return;
    if (ok) {
      widget.onAiUpdated?.call();
      _showSnack('Loaded ${p.basename(path)} ✓');
    } else if (svc.lastError != null) {
      _showSnack(svc.lastError!);
    }
  }

  Future<void> _testOllama() async {
    setState(() => _testingOllama = true);
    final svc = ref.read(localAiServiceProvider);
    final url = _ollamaUrlCtrl.text.trim().isEmpty
        ? defaultOllamaEndpoint()
        : _ollamaUrlCtrl.text.trim();
    await svc.saveOllamaConfig(baseUrl: url, model: svc.ollamaModel);
    final (ok, error, models) =
        await svc.testOllamaConnection(urlOverride: url);
    if (!mounted) return;
    setState(() => _testingOllama = false);
    if (ok) {
      widget.onAiUpdated?.call();
      _showSnack(
        models.isEmpty
            ? 'Connected to Ollama (no chat models pulled yet)'
            : 'Ollama connected · ${models.length} model${models.length == 1 ? '' : 's'} ready ✓',
      );
    } else {
      _showSnack(
        'Cannot reach Ollama at $url${error != null ? ' ($error)' : ''}',
      );
    }
  }

  Future<void> _pullOllamaModel([String? overrideName]) async {
    final model = (overrideName ?? _pullModelCtrl.text).trim();
    if (model.isEmpty) return;
    final svc = ref.read(localAiServiceProvider);
    final url = _ollamaUrlCtrl.text.trim().isEmpty
        ? defaultOllamaEndpoint()
        : _ollamaUrlCtrl.text.trim();
    final ok = await svc.pullOllamaModel(model, urlOverride: url);
    if (!mounted) return;
    if (ok) {
      widget.onAiUpdated?.call();
      _showSnack('Pulled $model on Ollama ✓');
    } else if (svc.lastError != null) {
      _showSnack(svc.lastError!);
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  String _formatMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(2)} GB'
        : '${mb.toStringAsFixed(0)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final localAi = ref.watch(localAiServiceProvider);
    final mode = localAi.mode;

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.memory_rounded,
                  size: 18, color: AnchorTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI Backend Mode',
                  style: AnchorTheme.display(15, weight: FontWeight.w700),
                ),
              ),
              StatusPill(
                label: localAi.activeEngineLabel,
                color: localAi.isLocalAiAvailable
                    ? AnchorTheme.statusGreen
                    : AnchorTheme.accent,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            mode.subtitle,
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AnchorTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 12),

          // Mode Selector Chips
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: AiProviderMode.values.map((m) {
              final selected = mode == m;
              return GestureDetector(
                onTap: () => _selectMode(m),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: selected
                        ? AnchorTheme.accent.withValues(alpha: 0.14)
                        : AnchorTheme.cardInset,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected
                          ? AnchorTheme.accent
                          : AnchorTheme.cardBorder,
                    ),
                  ),
                  child: Text(
                    m.label,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? AnchorTheme.accent
                          : AnchorTheme.textSecondary,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),

          const Divider(height: 28),

          // On-Device GGUF Model Installer
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'On-Device Offline AI (GGUF)',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AnchorTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      localAi.isOnDeviceSupported
                          ? 'Runs locally inside Anchor with llama.cpp — zero internet needed once installed.'
                          : 'Browser builds use Ollama or Cloud Gemini.',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AnchorTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (localAi.isOnDeviceSupported)
                TextButton.icon(
                  onPressed:
                      localAi.isDownloading ? null : _pickCustomGguf,
                  icon: const Icon(Icons.folder_open_rounded, size: 15),
                  label: const Text('Custom'),
                ),
            ],
          ),
          if (localAi.isOnDeviceSupported) ...[
            const SizedBox(height: 12),
            ...kLocalGgufPresets.map(
              (preset) => _buildGgufPresetTile(localAi, preset),
            ),
            if (localAi.customModelPath != null &&
                localAi.hasValidCustomModel) ...[
              const SizedBox(height: 8),
              _buildCustomModelBanner(localAi),
            ],
          ],

          if (localAi.lastError != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AnchorTheme.statusRed.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AnchorTheme.statusRed.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                localAi.lastError!,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AnchorTheme.statusRed,
                ),
              ),
            ),
          ],

          const Divider(height: 28),

          // Ollama Host Server Card
          Row(
            children: [
              Expanded(
                child: Text(
                  'Local Ollama Server (Host / LAN)',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AnchorTheme.textPrimary,
                  ),
                ),
              ),
              StatusPill(
                label: localAi.ollamaReachable ? 'Connected' : 'Offline',
                color: localAi.ollamaReachable
                    ? AnchorTheme.statusGreen
                    : AnchorTheme.textMuted,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ollamaUrlCtrl,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AnchorTheme.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'http://10.0.2.2:11434',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 44,
                child: OutlinedButton(
                  onPressed: _testingOllama ? null : _testOllama,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AnchorTheme.accent,
                    side: BorderSide(
                      color: AnchorTheme.accent.withValues(alpha: 0.45),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _testingOllama
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AnchorTheme.accent,
                          ),
                        )
                      : const Text('Test'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _UrlQuickChip(
                label: 'Android Emulator (10.0.2.2)',
                onTap: () {
                  _ollamaUrlCtrl.text = 'http://10.0.2.2:11434';
                  _testOllama();
                },
              ),
              _UrlQuickChip(
                label: 'Mac / Desktop (127.0.0.1)',
                onTap: () {
                  _ollamaUrlCtrl.text = 'http://127.0.0.1:11434';
                  _testOllama();
                },
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (localAi.ollamaInstalledModels.isNotEmpty) ...[
            Text(
              'Installed Ollama Models',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AnchorTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: localAi.ollamaInstalledModels.map((modelName) {
                final active = localAi.ollamaModel == modelName;
                return GestureDetector(
                  onTap: () async {
                    await ref.read(localAiServiceProvider).saveOllamaConfig(
                          baseUrl: _ollamaUrlCtrl.text,
                          model: modelName,
                        );
                    widget.onAiUpdated?.call();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: active
                          ? AnchorTheme.accent.withValues(alpha: 0.14)
                          : AnchorTheme.cardInset,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: active
                            ? AnchorTheme.accent
                            : AnchorTheme.cardBorder,
                      ),
                    ),
                    child: Text(
                      modelName,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight:
                            active ? FontWeight.w700 : FontWeight.w500,
                        color: active
                            ? AnchorTheme.accent
                            : AnchorTheme.textPrimary,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
          ],

          // Pull additional Ollama model row
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _pullModelCtrl,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AnchorTheme.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Pull model tag (e.g. qwen3:1.7b)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 44,
                child: ElevatedButton(
                  onPressed:
                      localAi.isPullingOllama ? null : () => _pullOllamaModel(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AnchorTheme.cardInset,
                    foregroundColor: AnchorTheme.textPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AnchorTheme.cardBorder),
                    ),
                  ),
                  child: Text(localAi.isPullingOllama ? 'Pulling...' : 'Pull'),
                ),
              ),
            ],
          ),
          if (localAi.isPullingOllama || localAi.ollamaPullStatus != null) ...[
            const SizedBox(height: 8),
            if (localAi.ollamaPullProgress != null)
              AnchorProgressBar(
                progress: localAi.ollamaPullProgress!,
                height: 6,
              ),
            const SizedBox(height: 4),
            Text(
              localAi.ollamaPullStatus ?? '',
              style: GoogleFonts.inter(
                fontSize: 11,
                color: AnchorTheme.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGgufPresetTile(LocalAiService localAi, LocalGgufPreset preset) {
    final installed = localAi.installedPresetIds.contains(preset.id);
    final loaded = localAi.loadedModelId == preset.id;
    final downloadingThis =
        localAi.isDownloading && localAi.downloadingModelId == preset.id;
    final selected = localAi.selectedModelId == preset.id;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: loaded || selected
            ? AnchorTheme.accent.withValues(alpha: 0.06)
            : AnchorTheme.cardInset,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: loaded
              ? AnchorTheme.statusGreen.withValues(alpha: 0.6)
              : (selected
                  ? AnchorTheme.accent.withValues(alpha: 0.5)
                  : AnchorTheme.cardBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        preset.name,
                        style: AnchorTheme.display(14.5, weight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: loaded
                            ? AnchorTheme.statusGreen.withValues(alpha: 0.14)
                            : AnchorTheme.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        loaded
                            ? 'LOADED · ${localAi.loadedBackendName ?? 'CPU'}'
                            : (installed ? 'INSTALLED' : preset.badge),
                        style: GoogleFonts.inter(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: loaded
                              ? AnchorTheme.statusGreen
                              : AnchorTheme.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                preset.sizeLabel,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AnchorTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            preset.description,
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AnchorTheme.textSecondary,
            ),
          ),
          if (downloadingThis) ...[
            const SizedBox(height: 10),
            AnchorProgressBar(
              progress: localAi.downloadProgress ?? 0.0,
              height: 6,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '${_formatMb(localAi.downloadedBytes)} / ${_formatMb(localAi.totalBytes)} (${((localAi.downloadProgress ?? 0) * 100).round()}%)',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AnchorTheme.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () =>
                      ref.read(localAiServiceProvider).cancelDownload(),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: AnchorTheme.statusRed),
                  ),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (!installed)
                  ElevatedButton.icon(
                    onPressed: localAi.isDownloading
                        ? null
                        : () => _installAndLoad(preset),
                    icon: const Icon(Icons.download_rounded, size: 15),
                    label: const Text('Install & Load'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AnchorTheme.accent,
                      foregroundColor: AnchorTheme.onAccent,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      minimumSize: const Size(0, 34),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  )
                else ...[
                  ElevatedButton.icon(
                    onPressed: localAi.isLoadingEngine
                        ? null
                        : (loaded
                            ? () => ref
                                .read(localAiServiceProvider)
                                .unloadOnDeviceModel()
                            : () => _loadPreset(preset)),
                    icon: Icon(
                      loaded
                          ? Icons.stop_circle_outlined
                          : Icons.play_arrow_rounded,
                      size: 16,
                    ),
                    label: Text(
                      localAi.isLoadingEngine && selected
                          ? 'Loading...'
                          : (loaded ? 'Unload' : 'Load Model'),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: loaded
                          ? AnchorTheme.cardBg
                          : AnchorTheme.accent,
                      foregroundColor: loaded
                          ? AnchorTheme.textPrimary
                          : AnchorTheme.onAccent,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      minimumSize: const Size(0, 34),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: loaded
                            ? const BorderSide(color: AnchorTheme.cardBorder)
                            : BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: () => ref
                        .read(localAiServiceProvider)
                        .deletePresetModel(preset.id),
                    tooltip: 'Delete downloaded model',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AnchorTheme.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCustomModelBanner(LocalAiService localAi) {
    final loaded = localAi.loadedModelId == 'custom';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AnchorTheme.cardInset,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: loaded ? AnchorTheme.statusGreen : AnchorTheme.cardBorder,
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.insert_drive_file_outlined,
              size: 16, color: AnchorTheme.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              p.basename(localAi.customModelPath!),
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AnchorTheme.textPrimary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: localAi.isLoadingEngine
                ? null
                : () => ref
                    .read(localAiServiceProvider)
                    .loadSelectedOnDeviceModel(),
            child: Text(loaded ? 'Active' : 'Load'),
          ),
        ],
      ),
    );
  }
}

class _UrlQuickChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _UrlQuickChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AnchorTheme.cardInset,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AnchorTheme.cardBorder),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            color: AnchorTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
