import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallpaper_manager_flutter/wallpaper_manager_flutter.dart';
import 'package:workmanager/workmanager.dart' as wm;

import '../../core/design/anchor_theme.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/services/background_service.dart';
import '../../core/services/focus_guard_service.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/task_provider.dart';
import '../smarterphone/smarter_wallpaper_painter.dart';
import '../smarterphone/smarterphone_models.dart';
import 'wallpaper_canvas.dart';

class WallpaperScreen extends ConsumerStatefulWidget {
  const WallpaperScreen({super.key});
  @override
  ConsumerState<WallpaperScreen> createState() => _WallpaperScreenState();
}

class _WallpaperScreenState extends ConsumerState<WallpaperScreen> {
  Color _bgColor = const Color(0xFF0A0A0E);
  bool _applying = false;
  bool _autoUpdate = false;
  bool _monochromeWallpaper = false;
  bool _togglingAuto = false;
  final GlobalKey _wallpaperKey = GlobalKey();

  String _mode = 'color';
  String _retroStyle = 'hud';
  String _imagePath = '';
  double _gridScale = 1.0;
  double _overlayOpacity = 0.4;
  String _textAlignment = 'bottom';
  String _targetScreen = 'both';

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final rawMode = prefs.getString('anchor_wallpaper_mode') ?? 'color';
    final rawTarget = prefs.getString('anchor_wallpaper_target') ?? 'both';
    final rawAlign =
        prefs.getString('anchor_wallpaper_text_alignment') ?? 'bottom';
    setState(() {
      _autoUpdate = prefs.getBool('anchor_wallpaper_auto') ?? false;
      _monochromeWallpaper =
          prefs.getBool('anchor_wallpaper_monochrome') ?? false;
      _bgColor =
          Color(prefs.getInt('anchor_wallpaper_bg_color') ?? 0xFF0A0A0E);
      _mode = const {'color', 'image', 'retro'}.contains(rawMode)
          ? rawMode
          : 'color';
      _retroStyle = prefs.getString('anchor_wallpaper_retro_style') ?? 'hud';
      _imagePath = prefs.getString('anchor_wallpaper_image_path') ?? '';
      _gridScale =
          (prefs.getDouble('anchor_wallpaper_grid_scale') ?? 1.0).clamp(0.6, 1.4);
      _overlayOpacity =
          (prefs.getDouble('anchor_wallpaper_overlay_opacity') ?? 0.4)
              .clamp(0.1, 0.9);
      _textAlignment = const {'top', 'center', 'bottom'}.contains(rawAlign)
          ? rawAlign
          : 'bottom';
      _targetScreen =
          const {'home', 'lock', 'both'}.contains(rawTarget) ? rawTarget : 'both';
    });
  }

  Future<void> _updateSetting(String key, Object value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value is String) {
      await prefs.setString(key, value);
    } else if (value is double) {
      await prefs.setDouble(key, value);
    } else if (value is bool) {
      await prefs.setBool(key, value);
    }
  }

  Future<void> _updateIntSetting(String key, int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, value);
  }

  Future<bool> _requestWallpaperPermissions() async {
    bool confirmed = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.wallpaper_rounded,
                color: AnchorTheme.accent, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Daily Wallpaper', style: AnchorTheme.display(18)),
            ),
          ],
        ),
        content: Text(
          'Anchor can refresh your Android wallpaper every night at midnight to reflect your countdown and streak progress.',
          style: GoogleFonts.inter(
              fontSize: 13.5, color: AnchorTheme.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Not Now'),
          ),
          ElevatedButton(
            onPressed: () {
              confirmed = true;
              Navigator.pop(dialogContext);
            },
            child: const Text('Enable'),
          ),
        ],
      ),
    );
    return confirmed;
  }

  Future<void> _syncAllWallpaperPrefs(SharedPreferences prefs, Size size) async {
    final journey = await ref.read(journeyConfigProvider.future);
    final streakDays = await ref.read(streakDaysProvider.future);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final startDate = journey.startDate ?? today;
    final goalDate =
        journey.goalDate ?? startDate.add(Duration(days: journey.totalDays));
    final intensities = List<double?>.generate(
      journey.totalDays,
      (i) => i < streakDays.length && streakDays[i].isCompleted
          ? streakDays[i].intensity
          : 0.0,
    );

    await prefs.setInt('anchor_wallpaper_bg_color', _bgColor.toARGB32());
    await prefs.setString('anchor_wallpaper_mode', _mode);
    await prefs.setString('anchor_wallpaper_retro_style', _retroStyle);
    await prefs.setString('anchor_wallpaper_image_path', _imagePath);
    await prefs.setDouble('anchor_wallpaper_grid_scale', _gridScale);
    await prefs.setDouble('anchor_wallpaper_overlay_opacity', _overlayOpacity);
    await prefs.setString('anchor_wallpaper_text_alignment', _textAlignment);
    await prefs.setString('anchor_wallpaper_target', _targetScreen);
    await prefs.setBool(
      'anchor_wallpaper_monochrome',
      _monochromeWallpaper || ref.read(smarterPhoneProvider).noColorMode,
    );
    await prefs.setDouble('anchor_wallpaper_width', size.width);
    await prefs.setDouble('anchor_wallpaper_height', size.height);
    await prefs.setString('anchor_target_date', goalDate.toIso8601String());
    await prefs.setString('anchor_start_date', startDate.toIso8601String());
    await prefs.setString('anchor_goal_title', journey.label);
    await prefs.setInt('anchor_wallpaper_days_remaining', journey.daysRemaining);
    await prefs.setString(
      'anchor_wallpaper_intensities',
      jsonEncode(intensities.map((i) => i ?? 0.0).toList()),
    );
  }

  Future<void> _toggleAutoUpdate(bool enabled) async {
    if (_togglingAuto) return;
    _togglingAuto = true;
    final screenSize = MediaQuery.sizeOf(context);
    try {
      if (enabled) {
        final allowed = await _requestWallpaperPermissions();
        if (!allowed) return;
      }

      final prefs = await SharedPreferences.getInstance();

      if (enabled) {
        await _syncAllWallpaperPrefs(prefs, screenSize);

        final now = DateTime.now();
        final midnight = DateTime(now.year, now.month, now.day + 1, 0, 2, 0);
        final delay = midnight.difference(now);

        if (!kIsWeb && Platform.isAndroid) {
          await wm.Workmanager().registerPeriodicTask(
            'anchor_wallpaper_midnight',
            applyWallpaperTask,
            frequency: const Duration(hours: 24),
            initialDelay: delay,
            existingWorkPolicy: wm.ExistingPeriodicWorkPolicy.update,
            constraints:
                wm.Constraints(networkType: wm.NetworkType.notRequired),
          );
          await _applyOrExportWallpaper(showFeedback: false);
        }

        await prefs.setBool('anchor_wallpaper_auto', true);
        if (mounted) setState(() => _autoUpdate = true);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
              (!kIsWeb && Platform.isAndroid)
                  ? 'Daily wallpaper enabled & applied ✓'
                  : 'Preference saved (auto-apply runs on Android) ✓',
            ),
          ));
        }
      } else {
        if (!kIsWeb && Platform.isAndroid) {
          await wm.Workmanager()
              .cancelByUniqueName('anchor_wallpaper_midnight');
        }
        await prefs.setBool('anchor_wallpaper_auto', false);
        if (mounted) setState(() => _autoUpdate = false);
      }
    } catch (e) {
      debugPrint('Error toggling auto-update: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update daily wallpaper: $e')),
        );
      }
    } finally {
      _togglingAuto = false;
    }
  }

  Future<void> _pickImage() async {
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Custom local photo files are supported on native apps.'),
        ),
      );
      return;
    }
    try {
      final result = await FilePicker.pickFiles(type: FileType.image);
      if (result != null && result.files.single.path != null) {
        final path = result.files.single.path!;
        setState(() {
          _imagePath = path;
          _mode = 'image';
        });
        await _updateSetting('anchor_wallpaper_image_path', path);
        await _updateSetting('anchor_wallpaper_mode', 'image');
      }
    } catch (e) {
      debugPrint('Error picking background file: $e');
    }
  }

  Future<void> _applyOrExportWallpaper({bool showFeedback = true}) async {
    final size = MediaQuery.sizeOf(context);
    setState(() => _applying = true);
    try {
      final boundary = _wallpaperKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      Uint8List? bytes;
      if (boundary != null) {
        bytes = await captureOptimizedWallpaperPng(
          boundary,
          logicalWidth: boundary.size.width,
        );
      }

      if (bytes == null) {
        final journey =
            ref.read(journeyConfigProvider).valueOrNull ?? const JourneyConfig();
        final streakDays =
            ref.read(streakDaysProvider).valueOrNull ?? const [];
        final curStreak = ref.read(currentStreakProvider).valueOrNull ?? 0;
        final activeTasks =
            ref.read(activeTasksProvider).valueOrNull ?? const [];
        final guard = ref.read(focusGuardProvider);
        final sp = ref.read(smarterPhoneProvider);
        final completedFlags = List<bool>.generate(
          journey.totalDays,
          (i) => i < streakDays.length && streakDays[i].isCompleted,
        );
        bytes = await renderRetroWallpaperHeadlessPng(
          style: _mode == 'retro' ? _retroStyle : 'hud',
          palette: sp.effectivePalette(
            forceMonochrome: guard.isFocusMonochromeActive,
          ),
          daysRemaining: journey.daysRemaining,
          totalDays: journey.totalDays,
          completedDays: completedFlags,
          currentStreak: curStreak,
          goalTitle: journey.label,
          topTaskTitles: activeTasks.take(3).map((t) => t.title).toList(),
          blockedSummary: guard.blockedPackages.isNotEmpty
              ? 'GUARD: ${guard.blockedPackages.length} APPS LOCKED'
              : 'ANCHOR × SMARTERPHONE OS',
        );
      }
      if (bytes == null) throw Exception('Could not render wallpaper image');

      if (kIsWeb) {
        if (mounted && showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Wallpaper rendered. Use the Android app to set directly on home/lock screen.'),
            ),
          );
        }
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      await _syncAllWallpaperPrefs(prefs, size);

      if (Platform.isAndroid) {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/anchor_wallpaper.png');
        await file.writeAsBytes(bytes);

        int target = WallpaperManagerFlutter.bothScreens;
        if (_targetScreen == 'home') {
          target = WallpaperManagerFlutter.homeScreen;
        } else if (_targetScreen == 'lock') {
          target = WallpaperManagerFlutter.lockScreen;
        }

        try {
          await WallpaperManagerFlutter().setWallpaper(file, target);
        } catch (pluginError) {
          debugPrint('WallpaperManagerFlutter fallback to native channel: $pluginError');
          final ok = await NativeBridge.wallpaperChannel.invokeMethod<bool>(
            'setWallpaper',
            {'path': file.path, 'type': _targetScreen},
          );
          if (ok != true) rethrow;
        }
        if (mounted && showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Wallpaper applied ✓')),
          );
        }
      } else {
        // Desktop: export PNG via save dialog or app docs directory
        final dir = await getApplicationDocumentsDirectory();
        final file = File('${dir.path}/anchor_wallpaper.png');
        await file.writeAsBytes(bytes);
        if (mounted && showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Saved PNG to ${file.path}')),
          );
        }
      }
    } catch (e) {
      if (mounted && showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Action failed: $e')),
        );
      } else {
        rethrow;
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  void _pickRetroStyleSheet() {
    showAnchorModal(
      context: context,
      builder: (modalCtx) => Consumer(
        builder: (_, innerRef, _) {
          final sp = innerRef.watch(smarterPhoneProvider);
          return Container(
            decoration: const BoxDecoration(
              color: AnchorTheme.cardFloat,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
            ),
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('SmarterPhone Retro LCD', style: AnchorTheme.display(18)),
                const SizedBox(height: 14),
                const SectionHeader(label: 'Layout / Motif'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kRetroWallpaperStyles.map((s) {
                    final selected = _retroStyle == s.$1;
                    return ChoiceChip(
                      label: Text(s.$2),
                      selected: selected,
                      onSelected: (_) {
                        setState(() {
                          _retroStyle = s.$1;
                          _mode = 'retro';
                        });
                        _updateSetting('anchor_wallpaper_mode', 'retro');
                        _updateSetting('anchor_wallpaper_retro_style', s.$1);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const SectionHeader(label: 'LCD Colorway'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kSmarterPhonePalettes.map((pal) {
                    final selected = sp.colorwayId == pal.id;
                    return ActionChip(
                      backgroundColor: pal.bg,
                      side: BorderSide(
                        color: selected ? AnchorTheme.accent : pal.ink,
                        width: selected ? 2.2 : 1,
                      ),
                      label: Text(
                        pal.name,
                        style: TextStyle(
                            color: pal.ink, fontWeight: FontWeight.w700),
                      ),
                      onPressed: () {
                        innerRef
                            .read(smarterPhoneProvider.notifier)
                            .setColorway(pal.id);
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _pickBackground() {
    showAnchorModal(
      context: context,
      builder: (_) => _BackgroundPickerSheet(
        currentColor: _bgColor,
        onColorSelected: (c) {
          setState(() {
            _bgColor = c;
            _mode = 'color';
          });
          _updateIntSetting('anchor_wallpaper_bg_color', c.toARGB32());
          _updateSetting('anchor_wallpaper_mode', 'color');
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final journeyAsync = ref.watch(journeyConfigProvider);
    final journey = journeyAsync.valueOrNull ?? const JourneyConfig();
    final streakAsync = ref.watch(streakDaysProvider);
    final currentStreak = ref.watch(currentStreakProvider).valueOrNull ?? 0;
    final sp = ref.watch(smarterPhoneProvider);
    final activeTasks = ref.watch(activeTasksProvider).valueOrNull ?? const [];
    final guard = ref.watch(focusGuardProvider);

    final streakDays = streakAsync.valueOrNull ?? [];
    final now = DateTime.now();
    final todayKey = DateTime(now.year, now.month, now.day);
    int? todayIndex;
    for (var i = 0; i < streakDays.length; i++) {
      final d = streakDays[i].date;
      if (d.year == todayKey.year &&
          d.month == todayKey.month &&
          d.day == todayKey.day) {
        todayIndex = i;
        break;
      }
    }

    final intensities = List<double?>.generate(
      journey.totalDays,
      (i) => i < streakDays.length && streakDays[i].isCompleted
          ? streakDays[i].intensity
          : 0.0,
    );
    final completedFlags = List<bool>.generate(
      journey.totalDays,
      (i) => i < streakDays.length && streakDays[i].isCompleted,
    );

    final previewWidget = RepaintBoundary(
      key: _wallpaperKey,
      child: _mode == 'retro'
          ? CustomPaint(
              painter: RetroWallpaperPainter(
                style: _retroStyle,
                palette: sp.effectivePalette(
                  forceMonochrome: guard.isFocusMonochromeActive,
                ),
                daysRemaining: journey.daysRemaining,
                totalDays: journey.totalDays,
                completedDays: completedFlags,
                currentStreak: currentStreak,
                todayIndex: todayIndex,
                goalTitle: journey.label,
                topTaskTitles: activeTasks.take(3).map((t) => t.title).toList(),
                blockedSummary: guard.blockedPackages.isNotEmpty
                    ? 'GUARD: ${guard.blockedPackages.length} APPS LOCKED'
                    : 'ANCHOR × SMARTERPHONE OS',
              ),
              child: const SizedBox.expand(),
            )
          : WallpaperCanvas(
              daysRemaining: journey.daysRemaining,
              totalDays: journey.totalDays,
              intensities: intensities,
              goalTitle: journey.label,
              backgroundColor: _bgColor,
              mode: _mode,
              imagePath: _imagePath,
              gridScale: _gridScale,
              overlayOpacity: _overlayOpacity,
              textAlignment: _textAlignment,
              currentStreak: currentStreak,
              monochrome: _monochromeWallpaper ||
                  sp.noColorMode ||
                  guard.isFocusMonochromeActive,
            ),
    );

    final ctaLabel = (!kIsWeb && Platform.isAndroid) ? 'Apply' : 'Export PNG';

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: Column(
          children: [
            AnchorPageHeader(
              eyebrow: 'CUSTOMIZE',
              title: 'Wallpaper',
              onBack: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go(Routes.independenceClock);
                }
              },
              actions: [
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                  onPressed: () => _toggleAutoUpdate(!_autoUpdate),
                  backgroundColor: _autoUpdate
                      ? AnchorTheme.accent.withValues(alpha: 0.16)
                      : AnchorTheme.cardBg,
                  side: BorderSide(
                    color: _autoUpdate
                        ? AnchorTheme.accent
                        : AnchorTheme.cardBorder,
                  ),
                  label: Text(
                    _autoUpdate ? 'Daily ON' : 'Daily OFF',
                    style: TextStyle(
                      color: _autoUpdate
                          ? AnchorTheme.accent
                          : AnchorTheme.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                PrimaryButton(
                  ctaLabel,
                  _applying ? null : _applyOrExportWallpaper,
                  height: 38,
                ),
              ],
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 40, vertical: 8),
                  child: AspectRatio(
                    aspectRatio: 9 / 19.5,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                            color: AnchorTheme.cardBorderHover, width: 1.5),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(23),
                        child: previewWidget,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              height: (MediaQuery.sizeOf(context).height * 0.39)
                  .clamp(240.0, 320.0),
              decoration: const BoxDecoration(
                color: AnchorTheme.cardFloat,
                border: Border(top: BorderSide(color: AnchorTheme.cardBorder)),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: _buildControls(),
              ),
            ),
          ],
        ),
      ),
    );

    final desktopBody = Column(
      children: [
        AnchorPageHeader(
          eyebrow: 'WALLPAPER STUDIO',
          title: 'Dynamic Countdown Wallpaper',
          subtitle: 'Live dot-grid preview synced with your Independence Clock',
          onBack: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(Routes.widgets);
            }
          },
          actions: [
            PrimaryButton(
              ctaLabel,
              _applying ? null : _applyOrExportWallpaper,
              icon: (!kIsWeb && Platform.isAndroid)
                  ? Icons.wallpaper_rounded
                  : Icons.download_rounded,
              height: 40,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: AspectRatio(
                      aspectRatio: 9 / 19.5,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                              color: AnchorTheme.cardBorderHover, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.5),
                              blurRadius: 36,
                              offset: const Offset(0, 16),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(26),
                          child: previewWidget,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                flex: 6,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 32),
                  child: CleanCard(
                    padding: const EdgeInsets.all(24),
                    child: _buildControls(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: desktopBody,
    );
  }

  Widget _buildControls() {
    final streakDays = ref.watch(streakDaysProvider).valueOrNull ?? const [];
    final currentStreak = ref.watch(currentStreakProvider).valueOrNull ?? 0;
    final highlightedCount = streakDays.where((d) => d.isCompleted).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: AnchorTheme.accent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border:
                Border.all(color: AnchorTheme.accent.withValues(alpha: 0.35)),
          ),
          child: Text(
            'Streak: ${currentStreak}d  ·  $highlightedCount day(s) auto-highlighted from tasks & check-ins',
            style: GoogleFonts.inter(
              color: AnchorTheme.accent,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Daily Auto-Update',
                      style: GoogleFonts.inter(
                          color: AnchorTheme.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('Refreshes daily at 12:00 AM on Android',
                      style: GoogleFonts.inter(
                          color: AnchorTheme.textMuted, fontSize: 12)),
                ],
              ),
            ),
            Switch(
              value: _autoUpdate,
              activeThumbColor: AnchorTheme.accent,
              onChanged: _toggleAutoUpdate,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Black & White (No Colour)',
                      style: GoogleFonts.inter(
                          color: AnchorTheme.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('Strip all colour across phone & wallpapers',
                      style: GoogleFonts.inter(
                          color: AnchorTheme.textMuted, fontSize: 12)),
                ],
              ),
            ),
            Switch(
              value:
                  _monochromeWallpaper || ref.watch(smarterPhoneProvider).noColorMode,
              activeThumbColor: AnchorTheme.accent,
              onChanged: (val) async {
                setState(() => _monochromeWallpaper = val);
                await _updateSetting('anchor_wallpaper_monochrome', val);
                await ref
                    .read(smarterPhoneProvider.notifier)
                    .setNoColorMode(val);
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text('Style',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      color: AnchorTheme.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600)),
            ),
            Flexible(
              flex: 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ToggleButtons(
                      constraints:
                          const BoxConstraints(minHeight: 32, minWidth: 48),
                      isSelected: [
                        _mode == 'color',
                        _mode == 'image',
                        _mode == 'retro'
                      ],
                      onPressed: (idx) {
                        setState(() {
                          _mode =
                              idx == 0 ? 'color' : (idx == 1 ? 'image' : 'retro');
                        });
                        _updateSetting('anchor_wallpaper_mode', _mode);
                      },
                      fillColor: AnchorTheme.accent.withValues(alpha: 0.14),
                      selectedColor: AnchorTheme.accent,
                      color: AnchorTheme.textMuted,
                      borderRadius: BorderRadius.circular(10),
                      borderColor: AnchorTheme.cardBorder,
                      selectedBorderColor: AnchorTheme.accent,
                      children: const [
                        Text('Solid', style: TextStyle(fontSize: 11.5)),
                        Text('Photo', style: TextStyle(fontSize: 11.5)),
                        Text('Retro', style: TextStyle(fontSize: 11.5)),
                      ],
                    ),
                    const SizedBox(width: 8),
                    AnchorIconButton(
                      icon: _mode == 'retro'
                          ? Icons.grid_view_rounded
                          : (_mode == 'color'
                              ? Icons.palette_outlined
                              : Icons.image_outlined),
                      tooltip: _mode == 'retro'
                          ? 'Retro LCD style'
                          : (_mode == 'color' ? 'Pick color' : 'Choose image'),
                      onTap: _mode == 'retro'
                          ? _pickRetroStyleSheet
                          : (_mode == 'color' ? _pickBackground : _pickImage),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_mode == 'image' && _imagePath.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.insert_photo_outlined,
                  color: AnchorTheme.textMuted, size: 14),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _imagePath.split('/').last,
                  style: GoogleFonts.inter(
                      color: AnchorTheme.textMuted, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text('Apply Target',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      color: AnchorTheme.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: DropdownButton<String>(
                  dropdownColor: AnchorTheme.cardBgHigh,
                  value: _targetScreen,
                  underline: const SizedBox(),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded,
                      color: AnchorTheme.textSecondary),
                  items: [
                    DropdownMenuItem(
                        value: 'home',
                        child: Text('Home Screen',
                            style: GoogleFonts.inter(
                                color: AnchorTheme.textPrimary, fontSize: 13))),
                    DropdownMenuItem(
                        value: 'lock',
                        child: Text('Lock Screen',
                            style: GoogleFonts.inter(
                                color: AnchorTheme.textPrimary, fontSize: 13))),
                    DropdownMenuItem(
                        value: 'both',
                        child: Text('Both Screens',
                            style: GoogleFonts.inter(
                                color: AnchorTheme.textPrimary, fontSize: 13))),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _targetScreen = val);
                      _updateSetting('anchor_wallpaper_target', val);
                    }
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(
                    'Grid Scale (${_gridScale.toStringAsFixed(1)}x)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        color: AnchorTheme.textSecondary, fontSize: 13)),
              ),
            ),
            Expanded(
              flex: 2,
              child: Slider(
                value: _gridScale.clamp(0.6, 1.4),
                min: 0.6,
                max: 1.4,
                activeColor: AnchorTheme.accent,
                inactiveColor: AnchorTheme.trackBg,
                onChanged: (v) => setState(() => _gridScale = v),
                onChangeEnd: (v) =>
                    _updateSetting('anchor_wallpaper_grid_scale', v),
              ),
            ),
          ],
        ),
        Row(
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(
                    'Dim Overlay (${(_overlayOpacity * 100).round()}%)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        color: AnchorTheme.textSecondary, fontSize: 13)),
              ),
            ),
            Expanded(
              flex: 2,
              child: Slider(
                value: _overlayOpacity.clamp(0.1, 0.9),
                min: 0.1,
                max: 0.9,
                activeColor: AnchorTheme.accent,
                inactiveColor: AnchorTheme.trackBg,
                onChanged: (v) => setState(() => _overlayOpacity = v),
                onChangeEnd: (v) =>
                    _updateSetting('anchor_wallpaper_overlay_opacity', v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text('Text Position',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      color: AnchorTheme.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            ToggleButtons(
              constraints: const BoxConstraints(minHeight: 30, minWidth: 52),
              isSelected: [
                _textAlignment == 'top',
                _textAlignment == 'center',
                _textAlignment == 'bottom',
              ],
              onPressed: (idx) {
                setState(() {
                  _textAlignment =
                      idx == 0 ? 'top' : (idx == 1 ? 'center' : 'bottom');
                });
                _updateSetting(
                    'anchor_wallpaper_text_alignment', _textAlignment);
              },
              fillColor: AnchorTheme.accent.withValues(alpha: 0.14),
              selectedColor: AnchorTheme.accent,
              color: AnchorTheme.textMuted,
              borderRadius: BorderRadius.circular(10),
              borderColor: AnchorTheme.cardBorder,
              selectedBorderColor: AnchorTheme.accent,
              children: const [
                Text('Top', style: TextStyle(fontSize: 12)),
                Text('Center', style: TextStyle(fontSize: 12)),
                Text('Bottom', style: TextStyle(fontSize: 12)),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _BackgroundPickerSheet extends StatelessWidget {
  final Color currentColor;
  final ValueChanged<Color> onColorSelected;

  static const _presets = [
    Color(0xFF0A0A0E),
    Color(0xFF0A1628),
    Color(0xFF14080A),
    Color(0xFF0D1408),
    Color(0xFF1A0A1A),
    Color(0xFF1A1400),
    Color(0xFF001414),
    Color(0xFF000000),
    Color(0xFF0D0D0D),
    Color(0xFF101020),
  ];

  const _BackgroundPickerSheet({
    required this.currentColor,
    required this.onColorSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Choose Background', style: AnchorTheme.display(18)),
          const SizedBox(height: 16),
          const SectionHeader(label: 'Presets'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: _presets.map((c) {
              final selected = c.toARGB32() == currentColor.toARGB32();
              return GestureDetector(
                onTap: () {
                  onColorSelected(c);
                  Navigator.pop(context);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: c,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? AnchorTheme.accent
                          : AnchorTheme.cardBorderHover,
                      width: selected ? 2 : 1,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () async {
              Color picked = currentColor;
              await showDialog<void>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: Text('Custom Color', style: AnchorTheme.display(17)),
                  content: ColorPicker(
                    pickerColor: currentColor,
                    onColorChanged: (c) => picked = c,
                    hexInputBar: true,
                    labelTypes: const [],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        onColorSelected(picked);
                        Navigator.pop(dialogContext);
                        Navigator.pop(context);
                      },
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              );
            },
            icon: const Icon(Icons.color_lens_outlined, size: 16),
            label: const Text('Custom Color'),
          ),
          SizedBox(height: MediaQuery.of(context).viewInsets.bottom + 8),
        ],
      ),
    );
  }
}
