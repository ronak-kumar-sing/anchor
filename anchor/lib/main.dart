import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import 'app.dart';
import 'core/constants/env_config.dart';
import 'core/platform/native_bridge.dart';
import 'core/services/background_service.dart';
import 'core/utils/date_extensions.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wallpaper_manager_flutter/wallpaper_manager_flutter.dart';
import 'package:workmanager/workmanager.dart';
import 'data/local/database.dart';
import 'data/local/daos/journal_dao.dart';
import 'data/local/daos/progress_dao.dart';
import 'data/local/daos/task_dao.dart';
import 'modules/smarterphone/smarter_wallpaper_painter.dart';
import 'modules/smarterphone/smarterphone_models.dart';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == applyWallpaperTask) {
      await _backgroundApplyWallpaper();
    } else if (task == updateWallpaperTask) {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('anchor_wallpaper_auto') ?? false) {
        await _backgroundApplyWallpaper();
      }
      final daysRemaining = prefs.getInt('anchor_wallpaper_days_remaining') ?? 0;
      final intensitiesJson = prefs.getString('anchor_wallpaper_intensities');
      final completedCount = intensitiesJson != null
          ? (jsonDecode(intensitiesJson) as List<dynamic>)
              .where((i) => (i as num).toDouble() > 0)
              .length
          : 0;
      await BackgroundService.showNotification(
        'Anchor',
        '$daysRemaining days remaining · $completedCount days completed',
      );
    }
    return true;
  });
}

Future<void> _backgroundApplyWallpaper() async {
  AnchorDatabase? db;
  try {
    final prefs = await SharedPreferences.getInstance();

    final targetDateStr = prefs.getString('anchor_target_date') ?? '';
    final goalTitle     = prefs.getString('anchor_goal_title')  ?? 'My Goal';
    final bgColorInt    = prefs.getInt('anchor_wallpaper_bg_color') ?? 0xFF0A0A0A;
    final startDateStr  = prefs.getString('anchor_start_date')  ?? '';

    // New configurations
    final mode          = prefs.getString('anchor_wallpaper_mode') ?? 'color';
    final imagePath     = prefs.getString('anchor_wallpaper_image_path') ?? '';
    final gridScale     = prefs.getDouble('anchor_wallpaper_grid_scale') ?? 1.0;
    final overlayOpacity = prefs.getDouble('anchor_wallpaper_overlay_opacity') ?? 0.4;
    final textAlignment = prefs.getString('anchor_wallpaper_text_alignment') ?? 'bottom';
    final targetScreen  = prefs.getString('anchor_wallpaper_target') ?? 'both';
    final monochrome    = (prefs.getBool('anchor_wallpaper_monochrome') ?? false) ||
        (prefs.getBool('sp_no_color_mode') ?? false);

    if (targetDateStr.isEmpty) return;

    final targetDate = DateTime.parse(targetDateStr);
    final startDate  = startDateStr.isNotEmpty ? DateTime.parse(startDateStr) : DateTime.now();
    final now = DateTime.now();

    final daysRemaining = calendarDaysBetween(now, targetDate).clamp(0, 9999);
    final totalDays     = calendarDaysBetween(startDate, targetDate).clamp(1, 9999);
    final bgColor       = Color(bgColorInt);

    // Build actual check-in + progress + completed-task streak data from the database.
    db = AnchorDatabase();
    final journalDao = JournalDao(db);
    final progressDao = ProgressDao(db);
    final taskDao = TaskDao(db);
    final today = DateTime(now.year, now.month, now.day);
    final entries = await journalDao.getEntriesForRange(startDate, today);
    final entryMap = {
      for (var e in entries)
        DateTime(e.date.year, e.date.month, e.date.day): e,
    };
    final progressValues = await progressDao.getAllValuesForRange(startDate, today);
    final progressDays = <DateTime>{
      for (final v in progressValues)
        if (v.value > 0) DateTime(v.date.year, v.date.month, v.date.day),
    };
    final completedTasks = await (db.select(db.tasks)
          ..where((t) => t.isCompleted.equals(true)))
        .get();
    final taskDays = <DateTime>{
      for (final t in completedTasks)
        DateTime(
          (t.completedAt ?? t.createdAt).year,
          (t.completedAt ?? t.createdAt).month,
          (t.completedAt ?? t.createdAt).day,
        ),
    };

    final completedDays = List<bool>.generate(totalDays, (i) {
      final date = startDate.add(Duration(days: i));
      final key = DateTime(date.year, date.month, date.day);
      final entry = entryMap[key];
      final hasJournal = entry != null &&
          ((entry.focusRating != null && entry.focusRating! >= 1) ||
              (entry.moodRating != null && entry.moodRating! >= 1) ||
              (entry.energyRating != null && entry.energyRating! >= 1) ||
              (entry.sleepRating != null && entry.sleepRating! >= 1) ||
              (entry.moodNote != null && entry.moodNote!.trim().isNotEmpty) ||
              (entry.reflection != null &&
                  entry.reflection!.trim().isNotEmpty) ||
              entry.tasksCompleted > 0);
      return hasJournal || progressDays.contains(key) || taskDays.contains(key);
    });

    int currentStreak = 0;
    final startDayOnly = DateTime(startDate.year, startDate.month, startDate.day);
    final todayIdx = today.difference(startDayOnly).inDays;
    for (int offset = 0; offset <= todayIdx; offset++) {
      final idx = todayIdx - offset;
      if (idx >= 0 && idx < completedDays.length && completedDays[idx]) {
        currentStreak++;
      } else if (offset == 0) {
        // If today isn't finished yet, keep counting consecutive run through yesterday.
        continue;
      } else {
        break;
      }
    }

    ui.Image? bgImage;
    if (mode == 'image' && imagePath.isNotEmpty && File(imagePath).existsSync()) {
      final bytes = await File(imagePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      bgImage = frame.image;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final screenW = (prefs.getDouble('anchor_wallpaper_width') ?? 412.0).clamp(200.0, 4000.0);
    final screenH = (prefs.getDouble('anchor_wallpaper_height') ?? 915.0).clamp(300.0, 8000.0);
    const W = 1080.0;
    final H = (W * (screenH / screenW)).clamp(1600.0, 2600.0);

    if (mode == 'retro') {
      final colorwayId = monochrome
          ? 'bw'
          : (prefs.getString('sp_colorway') ?? 'classic');
      final polarity = prefs.getString('sp_polarity') ?? 'auto';
      final followSun = prefs.getBool('sp_follow_sun') ?? false;
      final tint = prefs.getInt('sp_tint') ?? 5;
      final contrast = prefs.getInt('sp_contrast') ?? 5;
      final retroStyle = prefs.getString('anchor_wallpaper_retro_style') ?? 'hud';
      final blockedPkgs = prefs.getStringList('fg_blocked_packages') ?? const [];
      final activeTasks = await taskDao.getActiveTasks();

      final palette = resolveSmarterPhonePalette(
        colorwayId,
        followSun: followSun,
        polarity: polarity,
        tint: tint,
        contrast: contrast,
      );

      paintRetroWallpaperCanvas(
        canvas: canvas,
        size: Size(W, H),
        style: retroStyle,
        palette: palette,
        daysRemaining: daysRemaining,
        totalDays: totalDays,
        completedDays: completedDays,
        currentStreak: currentStreak,
        todayIndex: (todayIdx >= 0 && todayIdx < totalDays) ? todayIdx : null,
        goalTitle: goalTitle,
        topTaskTitles: activeTasks.take(3).map((t) => t.title).toList(),
        blockedSummary: blockedPkgs.isNotEmpty
            ? 'GUARD: ${blockedPkgs.length} APPS LOCKED'
            : 'ANCHOR × SMARTERPHONE OS',
      );
    } else {
      _paintWallpaperHeadless(
        canvas: canvas,
        w: W,
        h: H,
        daysRemaining: daysRemaining,
        totalDays: totalDays,
        completedDays: completedDays,
        currentStreak: currentStreak,
        goalTitle: goalTitle,
        bgColor: bgColor,
        bgImage: bgImage,
        gridScale: gridScale,
        overlayOpacity: overlayOpacity,
        textAlignment: textAlignment,
        monochrome: monochrome,
      );
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(W.round(), H.round());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    bgImage?.dispose();
    if (bytes == null) return;

    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/anchor_wallpaper_bg.png');
    await file.writeAsBytes(bytes.buffer.asUint8List());

    int target = WallpaperManagerFlutter.bothScreens;
    if (targetScreen == 'home') {
      target = WallpaperManagerFlutter.homeScreen;
    } else if (targetScreen == 'lock') {
      target = WallpaperManagerFlutter.lockScreen;
    }

    try {
      await WallpaperManagerFlutter().setWallpaper(file, target);
    } catch (_) {
      await NativeBridge.wallpaperChannel.invokeMethod<bool>(
        'setWallpaper',
        {'path': file.path, 'type': targetScreen},
      );
    }

  } catch (e) {
    debugPrint('Background wallpaper error: $e');
  } finally {
    db?.close();
  }
}

void _paintWallpaperHeadless({
  required Canvas canvas,
  required double w, required double h,
  required int daysRemaining, required int totalDays,
  required List<bool> completedDays,
  int currentStreak = 0,
  required String goalTitle, required Color bgColor,
  ui.Image? bgImage,
  required double gridScale,
  required double overlayOpacity,
  required String textAlignment,
  bool monochrome = false,
}) {
  // 1. Draw background
  if (bgImage != null) {
    final double imgW = bgImage.width.toDouble();
    final double imgH = bgImage.height.toDouble();
    final double scaleX = w / imgW;
    final double scaleY = h / imgH;
    final double scale = math.max(scaleX, scaleY);
    final double dx = (w - imgW * scale) / 2;
    final double dy = (h - imgH * scale) / 2;
    final imgPaint = Paint()..isAntiAlias = true;
    if (monochrome) {
      imgPaint.colorFilter = kGrayscaleColorFilter;
    }
    canvas.drawImageRect(
      bgImage,
      Rect.fromLTWH(0, 0, imgW, imgH),
      Rect.fromLTWH(dx, dy, imgW * scale, imgH * scale),
      imgPaint,
    );
  } else {
    final effectiveBg = monochrome ? const Color(0xFF0E0E0E) : bgColor;
    // Draw solid color gradient
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        Offset(w / 2, h / 2),
        w * 0.9,
        [
          effectiveBg,
          Color.lerp(effectiveBg, Colors.black, 0.6)!,
          Colors.black,
        ],
        [0.0, 0.7, 1.0],
      );
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
  }

  // 2. Draw Tint overlay
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w, h),
    Paint()..color = Colors.black.withValues(alpha: overlayOpacity),
  );

  // 3. Draw Grid
  const int cols = 18;
  final int rows = totalDays > 0 ? (totalDays / cols).ceil() : 1;
  final double hMargin = w * 0.055;
  final double gridW = w - hMargin * 2;

  final double dotStep = gridW / cols;
  final double dotSize = (dotStep * 0.72) * gridScale;
  final double dotGap = (dotStep - dotStep * 0.72) * gridScale;

  final double actualGridW = cols * dotSize + (cols - 1) * dotGap;
  final double actualGridH = rows * dotSize + (rows - 1) * dotGap;
  final double gridY = (h - actualGridH) / 2;
  final double startX = (w - actualGridW) / 2;

  final Color accentColor =
      monochrome ? Colors.white : const Color(0xFFC6F52C);
  final Paint filledP = Paint()..color = accentColor;
  final Paint emptyP  = Paint()
    ..color = Colors.white.withValues(alpha: 0.12) // Subtle outline
    ..style = PaintingStyle.stroke
    ..strokeWidth = dotSize * 0.10;

  final double step = dotSize + dotGap;
  final double cornerR = dotSize * 0.28;

  final int completedCount = completedDays.where((c) => c).length;

  for (int i = 0; i < totalDays; i++) {
    int col = i % cols;
    int row = i ~/ cols;
    double x = startX + col * step;
    double y = gridY + row * step;

    if (y + dotSize > h) break;

    final rr = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, y, dotSize, dotSize),
      Radius.circular(cornerR));

    final bool isCompleted = i < completedDays.length && completedDays[i];
    if (isCompleted) {
      canvas.drawRRect(rr, filledP);
    } else {
      canvas.drawRRect(rr, emptyP);
    }
  }

  // 4. Draw Elegant Text (No clock months:days)
  double textY;
  if (textAlignment == 'top') {
    textY = h * 0.08;
  } else if (textAlignment == 'center') {
    textY = gridY - 140;
  } else {
    textY = gridY + actualGridH + 60;
  }

  final double progressPct = totalDays > 0 ? (completedCount / totalDays * 100) : 0;

  void drawText(String text, Offset offset, double size, FontWeight weight, Color color) {
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(
      fontFamily: 'sans-serif',
      fontSize: size,
      fontWeight: weight,
      textAlign: ui.TextAlign.center,
    ))
      ..pushStyle(ui.TextStyle(color: color))
      ..addText(text);
    final para = pb.build()..layout(ui.ParagraphConstraints(width: gridW));
    canvas.drawParagraph(para, Offset((w - gridW) / 2, offset.dy));
  }

  drawText(
    goalTitle.toUpperCase(),
    Offset(0, textY),
    w * 0.046,
    FontWeight.w800,
    Colors.white,
  );

  drawText(
    "STREAK ${currentStreak}d  ·  ${progressPct.round()}% DONE  ·  $daysRemaining DAYS LEFT",
    Offset(0, textY + w * 0.046 + 15),
    w * 0.030,
    FontWeight.w700,
    accentColor,
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize environment and Android background worker in parallel without
  // blocking first frame on network font downloads.
  await Future.wait([
    EnvConfig.load(),
    if (!kIsWeb && Platform.isAndroid)
      Workmanager()
          .initialize(callbackDispatcher, isInDebugMode: false)
          .then((_) => BackgroundService.initialize(
                initializeWorkmanager: false,
              ))
          .catchError((Object e) {
        debugPrint('Background worker init skipped: $e');
      }),
  ]);

  GoogleFonts.config.allowRuntimeFetching = true;
  unawaited(
    GoogleFonts.pendingFonts([
      GoogleFonts.spaceGrotesk(),
      GoogleFonts.inter(),
    ]).timeout(const Duration(seconds: 3)).catchError((e) {
      debugPrint('Google Fonts preloading skipped: $e');
      return const <void>[];
    }),
  );

  // Initialize window manager for desktop only
  if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    await windowManager.ensureInitialized();

    final windowOptions = WindowOptions(
      size: Size(1400, 900),
      minimumSize: Size(1000, 700),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: Platform.isMacOS ? true : false,
    );

    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  runApp(
    const ProviderScope(
      child: AnchorApp(),
    ),
  );
}
