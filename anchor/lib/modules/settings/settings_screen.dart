import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/cloud_sync_service.dart';
import '../../core/services/focus_guard_service.dart';
import '../../core/services/mcp_bridge_service.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../data/remote/gemini_api.dart';
import '../../features/streak/services/widget_sync_service.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/settings_provider.dart';
import '../morning_brief/daily_brief_service.dart';
import '../morning_brief/morning_brief_screen.dart';
import '../smarterphone/launcher_service.dart';
import '../smarterphone/smarterphone_models.dart';
import 'widgets/local_ai_settings_section.dart';

class _ModelItem {
  final String name;
  final String description;
  final String value;
  const _ModelItem({
    required this.name,
    required this.description,
    required this.value,
  });
}

const _models = [
  _ModelItem(
    name: '3.5 Flash-Lite',
    description: 'Fast · Default',
    value: 'gemini-3.5-flash-lite',
  ),
  _ModelItem(
    name: '3.5 Flash',
    description: 'Balanced',
    value: 'gemini-3.5-flash',
  ),
  _ModelItem(
    name: 'Flash-Lite Auto',
    description: 'Latest Alias',
    value: 'gemini-flash-lite-latest',
  ),
];

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController todoistKeyController;
  late final TextEditingController geminiKeyController;
  late final TextEditingController goalTitleController;
  late final TextEditingController nameController;
  late final TextEditingController cityController;

  DateTime? _independenceDate;
  DateTime? _independenceStartDate;
  int limitMinutes = 120;
  String _selectedModel = 'gemini-3.5-flash-lite';

  bool _isSaving = false;
  bool _obscureTodoist = true;
  bool _obscureGemini = true;
  bool? _todoistStatus;
  bool? _geminiStatus;
  bool _testingTodoist = false;
  bool _testingGemini = false;
  bool _whatsappDigestEnabled = false;
  Timer? _sliderDebounce;

  @override
  void initState() {
    super.initState();
    todoistKeyController = TextEditingController();
    geminiKeyController = TextEditingController();
    goalTitleController = TextEditingController();
    nameController = TextEditingController();
    cityController = TextEditingController();
    _loadSettings();
  }

  @override
  void dispose() {
    todoistKeyController.dispose();
    geminiKeyController.dispose();
    goalTitleController.dispose();
    nameController.dispose();
    cityController.dispose();
    _sliderDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final settings = await ref.read(settingsDaoProvider).getSettings();
    if (!mounted) return;
    setState(() {
      todoistKeyController.text = settings.todoistApiToken ?? '';
      geminiKeyController.text = settings.geminiApiKey ?? '';
      goalTitleController.text = settings.independenceLabel ?? '';
      nameController.text = settings.userName ?? '';
      cityController.text = settings.weatherCity ?? '';
      _independenceDate = settings.independenceDate;
      _independenceStartDate = settings.independenceStartDate;
      limitMinutes = settings.distractionLimitMinutes;
      final normalizedModel = GeminiApi.normalizeModel(settings.geminiModel);
      _selectedModel = _models.any((m) => m.value == normalizedModel)
          ? normalizedModel
          : GeminiApi.defaultModel;
      _whatsappDigestEnabled = settings.whatsappDigestEnabled;
    });
  }

  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);

    final dao = ref.read(settingsDaoProvider);
    await dao.updateSettings(AppSettingsCompanion(
      todoistApiToken: Value(todoistKeyController.text.trim()),
      geminiApiKey: Value(geminiKeyController.text.trim()),
      userName: Value(nameController.text.trim()),
      weatherCity: Value(cityController.text.trim()),
      independenceLabel: Value(goalTitleController.text.trim()),
      distractionLimitMinutes: Value(limitMinutes),
      geminiModel: Value(_selectedModel),
      whatsappDigestEnabled: Value(_whatsappDigestEnabled),
    ));

    if (_independenceDate != null) {
      await dao.updateTargetDate(_independenceDate!);
    }
    if (_independenceStartDate != null) {
      await dao.setIndependenceStartDate(_independenceStartDate!);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (_independenceDate != null) {
        await prefs.setString(
            'anchor_target_date', _independenceDate!.toIso8601String());
      }
      if (_independenceStartDate != null) {
        await prefs.setString(
            'anchor_start_date', _independenceStartDate!.toIso8601String());
      }
      if (goalTitleController.text.trim().isNotEmpty) {
        await prefs.setString(
            'anchor_goal_title', goalTitleController.text.trim());
      }
    } catch (e) {
      debugPrint('Failed to sync wallpaper prefs: $e');
    }

    ref.read(todoistApiProvider).setToken(todoistKeyController.text.trim());
    ref.read(geminiApiProvider)
      ..setApiKey(geminiKeyController.text.trim())
      ..setModel(_selectedModel);

    await ref.read(cloudSyncProvider.notifier).markApiConfigUpdated();
    final syncedToCloud = await ref.read(cloudSyncProvider.notifier).syncNow(silent: true);
    await _loadSettings();

    ref.invalidate(settingsProvider);
    ref.invalidate(journeyConfigProvider);
    ref.invalidate(daysRemainingProvider);
    ref.invalidate(independenceDateProvider);
    ref.invalidate(streakDaysProvider);
    ref.invalidate(weatherProvider);
    ref.invalidate(morningBriefingProvider);

    if (!mounted) return;
    setState(() => _isSaving = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          syncedToCloud
              ? 'Settings saved & synced across devices ✓'
              : 'Settings saved locally ✓',
        ),
      ),
    );
  }

  Future<void> _testTodoist() async {
    if (todoistKeyController.text.trim().isEmpty) return;
    setState(() => _testingTodoist = true);
    ref.read(todoistApiProvider).setToken(todoistKeyController.text.trim());
    final (ok, errorMsg) =
        await ref.read(todoistApiProvider).testConnectionWithDetails();
    if (!mounted) return;
    setState(() {
      _todoistStatus = ok;
      _testingTodoist = false;
    });
    if (!ok && errorMsg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Todoist: $errorMsg')),
      );
    }
  }

  Future<void> _testGemini() async {
    if (geminiKeyController.text.trim().isEmpty) return;
    setState(() => _testingGemini = true);
    ref.read(geminiApiProvider)
      ..setApiKey(geminiKeyController.text.trim())
      ..setModel(_selectedModel);
    final (ok, errorMsg) =
        await ref.read(geminiApiProvider).testConnectionWithDetails();
    if (!mounted) return;
    setState(() {
      _geminiStatus = ok;
      _testingGemini = false;
    });
    if (!ok && errorMsg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gemini: $errorMsg')),
      );
    }
  }

  Future<void> _loadFromEnvFile() async {
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Loading local .env files is available on native apps.'),
        ),
      );
      return;
    }
    try {
      final result = await FilePicker.pickFiles(type: FileType.any);
      if (result == null || result.files.single.path == null) return;

      final file = File(result.files.single.path!);
      final lines = await file.readAsLines();

      final envData = <String, String>{};
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
        final parts = trimmed.split('=');
        if (parts.length >= 2) {
          final key = parts[0].trim();
          final val = parts
              .sublist(1)
              .join('=')
              .trim()
              .replaceAll('"', '')
              .replaceAll("'", '');
          envData[key] = val;
        }
      }

      setState(() {
        if (envData.containsKey('TODOIST_API_TOKEN')) {
          todoistKeyController.text = envData['TODOIST_API_TOKEN']!;
        }
        if (envData.containsKey('GEMINI_API_KEY')) {
          geminiKeyController.text = envData['GEMINI_API_KEY']!;
        }
        if (envData.containsKey('USER_NAME')) {
          nameController.text = envData['USER_NAME']!;
        }
        if (envData.containsKey('WEATHER_CITY')) {
          cityController.text = envData['WEATHER_CITY']!;
        }
        if (envData.containsKey('INDEPENDENCE_LABEL')) {
          goalTitleController.text = envData['INDEPENDENCE_LABEL']!;
        }
        if (envData.containsKey('INDEPENDENCE_DATE')) {
          try {
            _independenceDate = DateTime.parse(envData['INDEPENDENCE_DATE']!);
          } catch (_) {}
        }
        if (envData.containsKey('DISTRACTION_LIMIT_MINUTES')) {
          final limit = int.tryParse(envData['DISTRACTION_LIMIT_MINUTES']!);
          if (limit != null) limitMinutes = limit.clamp(30, 360);
        }
        if (envData.containsKey('GEMINI_MODEL')) {
          _selectedModel = envData['GEMINI_MODEL']!;
        }
        _todoistStatus = null;
        _geminiStatus = null;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Loaded from .env — tap Save to persist ✓')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load .env: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildBody(context, isMobileLayout: true),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildBody(context, isMobileLayout: false),
      maxContentWidth: 940,
    );
  }

  Widget _buildBody(BuildContext context, {required bool isMobileLayout}) {
    final formattedDate = _independenceDate != null
        ? DateFormat('MMM dd, yyyy').format(_independenceDate!)
        : 'Select Target Date';
    final formattedStart = _independenceStartDate != null
        ? DateFormat('MMM dd, yyyy').format(_independenceStartDate!)
        : 'Select Start Date';

    final hours = limitMinutes ~/ 60;
    final mins = limitMinutes % 60;
    final formattedLimit = '${hours}h ${mins.toString().padLeft(2, '0')}m';
    final hPad = isMobileLayout ? 20.0 : 0.0;

    return Column(
      children: [
        AnchorPageHeader(
          eyebrow: 'PREFERENCES',
          title: 'Settings',
          subtitle: 'API connections, independence horizon & daily limits',
          onBack: isMobileLayout
              ? () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go(Routes.morningBrief);
                  }
                }
              : null,
          actions: [
            if (!kIsWeb) ...[
              PrimaryButton(
                'Load .env',
                _loadFromEnvFile,
                isOutlined: true,
                height: 38,
              ),
              const SizedBox(width: 8),
            ],
            PrimaryButton(
              _isSaving ? 'Saving...' : 'Save',
              _isSaving ? null : _saveSettings,
              icon: Icons.check_rounded,
              height: 38,
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 64),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader('CLOUD SYNC · MACBOOK ↔ PHONE (DATA & APIS)'),
                _CloudSyncCard(onSynced: _loadSettings),

                _buildSectionHeader('LOCAL AI ENGINE'),
                LocalAiSettingsSection(
                  onAiUpdated: () {
                    DailyBriefService.invalidateToday();
                    ref.invalidate(morningBriefingProvider);
                  },
                ),

                _buildSectionHeader('API KEYS (CLOUD FALLBACK)'),
                CleanCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildApiKeyField(
                        label: 'Todoist API Token',
                        controller: todoistKeyController,
                        obscure: _obscureTodoist,
                        onToggleObscure: () =>
                            setState(() => _obscureTodoist = !_obscureTodoist),
                        onTest: _testTodoist,
                        testing: _testingTodoist,
                        status: _todoistStatus,
                        onChanged: () => setState(() => _todoistStatus = null),
                      ),
                      const Divider(height: 28),
                      _buildApiKeyField(
                        label: 'Gemini API Key',
                        controller: geminiKeyController,
                        obscure: _obscureGemini,
                        onToggleObscure: () =>
                            setState(() => _obscureGemini = !_obscureGemini),
                        onTest: _testGemini,
                        testing: _testingGemini,
                        status: _geminiStatus,
                        onChanged: () => setState(() => _geminiStatus = null),
                      ),
                    ],
                  ),
                ),

                _buildSectionHeader('GEMINI MODEL'),
                Row(
                  children: _models.map((model) {
                    final isSelected = _selectedModel == model.value;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                            right: model == _models.last ? 0 : 10),
                        child: CleanCard(
                          onTap: () => setState(() {
                            _selectedModel = model.value;
                            _geminiStatus = null;
                          }),
                          borderColor: isSelected
                              ? AnchorTheme.accent
                              : AnchorTheme.cardBorder,
                          color: isSelected
                              ? AnchorTheme.accent.withValues(alpha: 0.08)
                              : AnchorTheme.cardBg,
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      model.name,
                                      style: AnchorTheme.display(
                                        14,
                                        color: isSelected
                                            ? AnchorTheme.accent
                                            : AnchorTheme.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      model.description,
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        color: AnchorTheme.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                const Icon(Icons.check_circle_rounded,
                                    size: 16, color: AnchorTheme.accent),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),

                _buildSectionHeader('INDEPENDENCE GOAL'),
                CleanCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Goal Title',
                          style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: AnchorTheme.textSecondary)),
                      const SizedBox(height: 8),
                      TextField(
                        controller: goalTitleController,
                        style: GoogleFonts.inter(
                            color: AnchorTheme.textPrimary, fontSize: 14),
                        decoration: const InputDecoration(
                            hintText: 'e.g. Placement Season 2026'),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: _DateFieldTile(
                              label: 'Start Date',
                              value: formattedStart,
                              onTap: () async {
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate:
                                      _independenceStartDate ?? DateTime.now(),
                                  firstDate: DateTime(2000),
                                  lastDate: DateTime.now(),
                                  builder: (context, child) => Theme(
                                    data: Theme.of(context).copyWith(
                                      colorScheme: const ColorScheme.dark(
                                        primary: AnchorTheme.accent,
                                        onPrimary: AnchorTheme.onAccent,
                                        surface: AnchorTheme.cardBgHigh,
                                        onSurface: AnchorTheme.textPrimary,
                                      ),
                                    ),
                                    child: child!,
                                  ),
                                );
                                if (date != null) {
                                  setState(() => _independenceStartDate = date);
                                  await ref
                                      .read(settingsDaoProvider)
                                      .setIndependenceStartDate(date);
                                  ref.invalidate(journeyConfigProvider);
                                  ref.invalidate(streakDaysProvider);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _DateFieldTile(
                              label: 'Target Date',
                              value: formattedDate,
                              onTap: () async {
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: _independenceDate ??
                                      DateTime.now()
                                          .add(const Duration(days: 365)),
                                  firstDate: DateTime.now()
                                      .subtract(const Duration(days: 365)),
                                  lastDate: DateTime.now()
                                      .add(const Duration(days: 365 * 5)),
                                  builder: (context, child) => Theme(
                                    data: Theme.of(context).copyWith(
                                      colorScheme: const ColorScheme.dark(
                                        primary: AnchorTheme.accent,
                                        onPrimary: AnchorTheme.onAccent,
                                        surface: AnchorTheme.cardBgHigh,
                                        onSurface: AnchorTheme.textPrimary,
                                      ),
                                    ),
                                    child: child!,
                                  ),
                                );
                                if (date != null) {
                                  setState(() => _independenceDate = date);
                                  await ref
                                      .read(settingsDaoProvider)
                                      .updateTargetDate(date);
                                  ref.invalidate(journeyConfigProvider);
                                  ref.invalidate(daysRemainingProvider);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                _buildSectionHeader('PERSONAL & LIMITS'),
                CleanCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Your Name',
                                    style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: AnchorTheme.textSecondary)),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: nameController,
                                  style: GoogleFonts.inter(
                                      color: AnchorTheme.textPrimary,
                                      fontSize: 14),
                                  decoration: const InputDecoration(
                                      hintText: 'e.g. Ronak'),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Weather City',
                                    style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: AnchorTheme.textSecondary)),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: cityController,
                                  style: GoogleFonts.inter(
                                      color: AnchorTheme.textPrimary,
                                      fontSize: 14),
                                  decoration: const InputDecoration(
                                      hintText: 'e.g. Ludhiana'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Text('Daily Distraction Limit',
                              style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: AnchorTheme.textPrimary)),
                          const Spacer(),
                          StatusPill(
                              label: formattedLimit, color: AnchorTheme.accent),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Slider(
                        value: limitMinutes.toDouble().clamp(30, 360),
                        min: 30,
                        max: 360,
                        divisions: 11,
                        activeColor: AnchorTheme.accent,
                        inactiveColor: AnchorTheme.trackBg,
                        onChanged: (v) {
                          setState(() => limitMinutes = v.round());
                          _sliderDebounce?.cancel();
                          _sliderDebounce = Timer(
                            const Duration(milliseconds: 300),
                            () => ref.read(settingsDaoProvider).updateSettings(
                                  AppSettingsCompanion(
                                    distractionLimitMinutes:
                                        Value(limitMinutes),
                                  ),
                                ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                _buildSectionHeader('WIDGETS & SURFACES'),
                CleanCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Home Screen Widgets',
                                    style: GoogleFonts.inter(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: AnchorTheme.textPrimary)),
                                const SizedBox(height: 4),
                                Text(
                                  'Preview and pin your Android Streak & Tasks widgets, or configure dynamic wallpaper.',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    color: AnchorTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          PrimaryButton(
                            'Open Gallery',
                            () => isMobileLayout
                                ? context.push(Routes.widgets)
                                : context.go(Routes.widgets),
                            isOutlined: true,
                            height: 36,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: PrimaryButton(
                              'Pin Streak Widget',
                              () async {
                                final ok =
                                    await WidgetSyncService.pinStreakWidget();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(ok
                                          ? 'Streak widget pin requested ✓'
                                          : 'Home-screen widget pinning is supported on Android.'),
                                    ),
                                  );
                                }
                              },
                              isOutlined: true,
                              height: 42,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: PrimaryButton(
                              'Pin Tasks Widget',
                              () async {
                                final ok =
                                    await WidgetSyncService.pinTasksWidget();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(ok
                                          ? 'Tasks widget pin requested ✓'
                                          : 'Home-screen widget pinning is supported on Android.'),
                                    ),
                                  );
                                }
                              },
                              isOutlined: true,
                              height: 42,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                _buildSectionHeader('WHATSAPP DIGEST'),
                CleanCard(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Enable WhatsApp Digest',
                                style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AnchorTheme.textPrimary)),
                            const SizedBox(height: 4),
                            Text(
                              'Summarize important announcements and deadlines from tracked groups.',
                              style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: AnchorTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _whatsappDigestEnabled,
                        onChanged: (v) =>
                            setState(() => _whatsappDigestEnabled = v),
                        activeThumbColor: AnchorTheme.accent,
                        activeTrackColor:
                            AnchorTheme.accent.withValues(alpha: 0.3),
                        inactiveTrackColor: AnchorTheme.cardInset,
                      ),
                    ],
                  ),
                ),

                if (!kIsWeb && Platform.isMacOS) ...[
                  _buildSectionHeader('MACBOOK GUARD & BROWSER EXTENSION'),
                  const _MacGuardAndExtensionCard(),
                ],
                _buildSectionHeader('IN-APP UPDATES (ANDROID)'),
                _InAppUpdateCard(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildApiKeyField({
    required String label,
    required TextEditingController controller,
    required bool obscure,
    required VoidCallback onToggleObscure,
    required VoidCallback onTest,
    required bool testing,
    required bool? status,
    required VoidCallback onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AnchorTheme.textPrimary)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                obscureText: obscure,
                style: GoogleFonts.inter(
                    color: AnchorTheme.textPrimary, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'Paste key...',
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: AnchorTheme.textMuted,
                    ),
                    onPressed: onToggleObscure,
                  ),
                ),
                onChanged: (_) => onChanged(),
              ),
            ),
            const SizedBox(width: 10),
            PrimaryButton(
              testing ? '...' : 'Test',
              testing ? null : onTest,
              isOutlined: true,
              height: 46,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: status == null
                    ? AnchorTheme.textMuted
                    : (status ? AnchorTheme.statusGreen : AnchorTheme.statusRed),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              status == null
                  ? 'Not tested'
                  : (status ? 'Connected' : 'Connection failed'),
              style: GoogleFonts.inter(
                fontSize: 12,
                color: status == null
                    ? AnchorTheme.textMuted
                    : (status ? AnchorTheme.statusGreen : AnchorTheme.statusRed),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: SectionHeader(label: title),
    );
  }
}

class _DateFieldTile extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;

  const _DateFieldTile({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: AnchorTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: AnchorTheme.cardInset,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AnchorTheme.cardBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: AnchorTheme.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.calendar_today_rounded,
                    size: 15,
                    color: AnchorTheme.accent,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CloudSyncCard extends ConsumerStatefulWidget {
  final Future<void> Function() onSynced;
  const _CloudSyncCard({required this.onSynced});

  @override
  ConsumerState<_CloudSyncCard> createState() => _CloudSyncCardState();
}

class _CloudSyncCardState extends ConsumerState<_CloudSyncCard> {
  final _urlCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();
  bool _seeded = false;
  bool _showKey = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(cloudSyncProvider);
    final syncCtrl = ref.read(cloudSyncProvider.notifier);

    // Wait until the saved (or newly generated) key has loaded before
    // filling the fields, so an empty field never overwrites it.
    if (!_seeded && sync.syncKey.isNotEmpty) {
      _urlCtrl.text = sync.backendUrl;
      _keyCtrl.text = sync.syncKey;
      _seeded = true;
    }

    final remotePhone = sync.remotePhoneStats;

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sync.connected
                          ? 'Connected (${sync.storageBackend})'
                          : 'Cloud Sync Ready',
                      style: GoogleFonts.inter(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AnchorTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sync.lastSyncedAt != null
                          ? 'Last synced ${DateFormat.jm().format(sync.lastSyncedAt!)} · ${sync.syncedTasksCount} tasks · ${sync.syncedJournalCount} check-ins'
                          : 'Syncs Todoist/Gemini APIs, Tasks, Streaks, Black Apps & Phone stats.',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AnchorTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              StatusPill(
                label: sync.syncing
                    ? 'SYNCING'
                    : (sync.connected ? 'LIVE' : 'STANDBY'),
                color: sync.connected
                    ? AnchorTheme.statusGreen
                    : AnchorTheme.accent,
              ),
            ],
          ),
          if (sync.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              sync.lastError!,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AnchorTheme.statusRed,
              ),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _urlCtrl,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AnchorTheme.textPrimary,
            ),
            decoration: const InputDecoration(
              labelText: 'Cloud Backend URL',
              hintText: kDefaultCloudBackendUrl,
              prefixIcon: Icon(Icons.cloud_outlined, size: 18),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _keyCtrl,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AnchorTheme.textPrimary,
            ),
            obscureText: !_showKey,
            decoration: InputDecoration(
              labelText: 'Shared Sync Pair Key (use same key on Mac & Phone)',
              prefixIcon: const Icon(Icons.vpn_key_outlined, size: 18),
              suffixIcon: IconButton(
                tooltip: _showKey ? 'Hide key' : 'Show key',
                icon: Icon(
                  _showKey ? Icons.visibility_off : Icons.visibility,
                  size: 18,
                ),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy key'),
                onPressed: () async {
                  // Copy the saved key, not unsaved text in the field.
                  final savedKey = ref.read(cloudSyncProvider).syncKey;
                  if (savedKey.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('No sync key is saved yet.')),
                    );
                    return;
                  }
                  await Clipboard.setData(ClipboardData(text: savedKey));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Sync key copied. Paste it on your other device.'),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.autorenew_rounded, size: 16),
                label: const Text('New key'),
                onPressed: () async {
                  // Wait for the saved settings to load, then save first
                  // and show whatever key is actually saved.
                  if (!_seeded) return;
                  await syncCtrl.updateConfig(
                    backendUrl: _urlCtrl.text,
                    syncKey: generateSyncKey(),
                  );
                  if (!mounted) return;
                  setState(() {
                    _keyCtrl.text = ref.read(cloudSyncProvider).syncKey;
                    _showKey = true;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Auto-Sync Every 60s',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.textPrimary,
                  ),
                ),
              ),
              Switch(
                value: sync.autoSyncEnabled,
                onChanged: (v) => syncCtrl.updateConfig(
                  backendUrl: _urlCtrl.text,
                  syncKey: _keyCtrl.text,
                  autoSyncEnabled: v,
                ),
                activeThumbColor: AnchorTheme.accent,
              ),
            ],
          ),
          if (sync.connectedDevices.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: sync.connectedDevices.map((d) {
                return Chip(
                  label: Text('${d.name} (${d.platform})',
                      style: const TextStyle(fontSize: 11.5)),
                  backgroundColor: AnchorTheme.cardInset,
                  side: const BorderSide(color: AnchorTheme.cardBorder),
                );
              }).toList(),
            ),
          ],
          if (remotePhone != null && (kIsWeb || !Platform.isAndroid)) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AnchorTheme.cardInset,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AnchorTheme.cardBorder),
              ),
              child: Text(
                'Phone Live Telemetry (${remotePhone.deviceName}): '
                'Screen ${remotePhone.todayScreenTimeMinutes}m · '
                'BGMI ${remotePhone.todayBgmiMinutes}m · '
                'Games ${remotePhone.todayGameMinutes}m',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AnchorTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          PrimaryButton(
            sync.syncing ? 'Syncing...' : 'Sync Everything Now (Data + APIs)',
            sync.syncing
                ? null
                : () async {
                    final saved = await syncCtrl.updateConfig(
                      backendUrl: _urlCtrl.text,
                      syncKey: _keyCtrl.text,
                    );
                    // A refused key stops here instead of syncing with the old one.
                    if (!saved) return;
                    final ok = await syncCtrl.syncNow();
                    if (ok) {
                      await widget.onSynced();
                    }
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok
                              ? 'Synced Data & API Keys with Cloud Backend ✓'
                              : 'Sync failed: ${ref.read(cloudSyncProvider).lastError ?? "Check connection"}'),
                        ),
                      );
                    }
                  },
            icon: Icons.sync_rounded,
            height: 42,
          ),
        ],
      ),
    );
  }
}

class _MacGuardAndExtensionCard extends ConsumerWidget {
  const _MacGuardAndExtensionCard();

  static const String _extensionPath =
      '/Users/ronakkumarsingh/Desktop/anchor/extension';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sp = ref.watch(smarterPhoneProvider);
    final spCtrl = ref.read(smarterPhoneProvider.notifier);
    final guard = ref.watch(focusGuardProvider);
    final guardCtrl = ref.read(focusGuardProvider.notifier);
    final mcp = ref.watch(mcpBridgeProvider);

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.laptop_mac_rounded,
                  color: AnchorTheme.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MacBook System Guard + Chrome Extension',
                      style: GoogleFonts.inter(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AnchorTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Local Extension Bridge: ${mcp.serverRunning ? "ONLINE · 127.0.0.1:${mcp.serverPort}" : "OFFLINE"} · ${guard.blockedPackages.length} blocked',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AnchorTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Full MacBook Black & White',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AnchorTheme.textPrimary,
              ),
            ),
            subtitle: Text(
              'Turns entire macOS display & browser monochrome via CoreGraphics.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AnchorTheme.textSecondary,
              ),
            ),
            value: sp.noColorMode,
            activeThumbColor: AnchorTheme.accent,
            onChanged: (v) async {
              await spCtrl.setNoColorMode(v);
              await LauncherService.instance.setSystemGrayscale(
                v || guard.isFocusMonochromeActive,
              );
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Focus Mode (Mac B&W + App & Site Blocker)',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AnchorTheme.textPrimary,
              ),
            ),
            value: guard.focusSessionActive,
            activeThumbColor: AnchorTheme.accent,
            onChanged: (v) async {
              await guardCtrl.setFocusSessionActive(v);
              await LauncherService.instance.setSystemGrayscale(
                sp.noColorMode || (v && guard.focusBlackAndWhite),
              );
            },
          ),
          const SizedBox(height: 10),
          Text(
            'Chrome / Arc / Brave Extension Path: $_extensionPath',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AnchorTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PrimaryButton(
                'Reveal Extension in Finder',
                () => LauncherService.instance
                    .revealPathInFinder(_extensionPath),
                icon: Icons.folder_open_rounded,
                height: 40,
              ),
              PrimaryButton(
                'Copy Extension Path',
                () async {
                  await Clipboard.setData(
                    const ClipboardData(text: _extensionPath),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Extension path copied ✓ Open chrome://extensions -> Developer mode -> Load unpacked',
                        ),
                      ),
                    );
                  }
                },
                isOutlined: true,
                icon: Icons.copy_rounded,
                height: 40,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InAppUpdateCard extends ConsumerStatefulWidget {
  @override
  ConsumerState<_InAppUpdateCard> createState() => _InAppUpdateCardState();
}

class _InAppUpdateCardState extends ConsumerState<_InAppUpdateCard> {
  final TextEditingController _urlCtrl = TextEditingController();
  bool _syncedUrl = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final upd = ref.watch(appUpdateProvider);
    final updCtrl = ref.read(appUpdateProvider.notifier);
    if (!_syncedUrl && upd.manifestUrl.isNotEmpty) {
      _urlCtrl.text = upd.manifestUrl;
      _syncedUrl = true;
    }

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Installed Version: v${upd.versionName} (build ${upd.versionCode})',
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AnchorTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      upd.statusMessage ??
                          'Check an update JSON URL or install a local APK directly inside Anchor.',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AnchorTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _urlCtrl,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AnchorTheme.textPrimary,
            ),
            decoration: const InputDecoration(
              hintText: 'Update manifest JSON URL (optional, https://.../version.json)',
              prefixIcon: Icon(Icons.system_update_rounded, size: 18),
            ),
          ),
          if (upd.downloading) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: upd.downloadProgress > 0 ? upd.downloadProgress : null,
              color: AnchorTheme.accent,
              backgroundColor: AnchorTheme.cardInset,
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PrimaryButton(
                upd.checking ? 'Checking...' : 'Check for Update',
                upd.checking ? null : () => updCtrl.checkForUpdate(_urlCtrl.text),
                icon: Icons.refresh_rounded,
                height: 40,
              ),
              if (upd.hasNewerVersion &&
                  (upd.availableApkUrl ?? '').isNotEmpty)
                PrimaryButton(
                  upd.downloading
                      ? 'Downloading...'
                      : 'Install v${upd.availableVersionName}',
                  upd.downloading ? null : () => updCtrl.downloadAndInstallUpdate(),
                  icon: Icons.download_rounded,
                  height: 40,
                ),
              PrimaryButton(
                'Pick Local APK',
                upd.downloading ? null : () => updCtrl.pickAndInstallLocalApk(),
                isOutlined: true,
                icon: Icons.folder_open_rounded,
                height: 40,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
