import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'smarterphone_models.dart';

const List<(String id, String label)> kRetroWallpaperStyles = [
  ('hud', 'RETRO HUD'),
  ('skyline', 'SKYLINE'),
  ('moon', 'MOON'),
  ('grid', 'GRID'),
  ('cassette', 'CASSETTE'),
  ('telly', 'TELLY'),
  ('globe', 'GLOBE'),
];

/// Optimizes capture pixel ratio to target sharp ~1080px phone wallpaper width
/// instead of huge 3x/4x intermediate allocations.
double computeOptimalWallpaperPixelRatio(double logicalWidth) {
  if (logicalWidth <= 0) return 2.0;
  return (1080.0 / logicalWidth).clamp(1.5, 2.5);
}

/// Captures a [RenderRepaintBoundary] cleanly with adaptive pixel density and
/// waits a frame if needed so Skia never throws a `debugNeedsPaint` assertion.
Future<Uint8List?> captureOptimizedWallpaperPng(
  RenderRepaintBoundary boundary, {
  required double logicalWidth,
}) async {
  try {
    if (boundary.debugNeedsPaint || boundary.size.isEmpty) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (boundary.debugNeedsPaint || boundary.size.isEmpty) {
      return null;
    }
    final safeW = logicalWidth > 0 ? logicalWidth : boundary.size.width;
    final ratio = computeOptimalWallpaperPixelRatio(safeW);
    final image = await boundary.toImage(pixelRatio: ratio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } catch (_) {
    return null;
  }
}

/// Renders a crisp 1080px Retro LCD wallpaper PNG directly via PictureRecorder,
/// avoiding widget capture failures when previews have not yet painted.
Future<Uint8List?> renderRetroWallpaperHeadlessPng({
  required String style,
  required SmarterPhonePalette palette,
  required int daysRemaining,
  required int totalDays,
  required List<bool> completedDays,
  required int currentStreak,
  required String goalTitle,
  List<String> topTaskTitles = const [],
  String blockedSummary = '',
  double aspectHeightOverWidth = 2.16,
  int? todayIndex,
}) async {
  const double w = 1080.0;
  final double h = (w * aspectHeightOverWidth).clamp(1600.0, 2600.0);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  paintRetroWallpaperCanvas(
    canvas: canvas,
    size: Size(w, h),
    style: style,
    palette: palette,
    daysRemaining: daysRemaining,
    totalDays: totalDays,
    completedDays: completedDays,
    currentStreak: currentStreak,
    goalTitle: goalTitle,
    topTaskTitles: topTaskTitles,
    blockedSummary: blockedSummary,
    todayIndex: todayIndex,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(w.round(), h.round());
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// Shared custom painter + headless canvas renderer for SmarterPhone Retro LCD
/// lock-screen and home-screen wallpapers synced with Anchor goals, tasks, and IST.
class RetroWallpaperPainter extends CustomPainter {
  final String style;
  final SmarterPhonePalette palette;
  final int daysRemaining;
  final int totalDays;
  final List<bool> completedDays;
  final int currentStreak;
  final int? todayIndex;
  final String goalTitle;
  final List<String> topTaskTitles;
  final String blockedSummary;

  const RetroWallpaperPainter({
    required this.style,
    required this.palette,
    this.daysRemaining = 0,
    this.totalDays = 365,
    this.completedDays = const [],
    this.currentStreak = 0,
    this.todayIndex,
    this.goalTitle = 'My Goal',
    this.topTaskTitles = const [],
    this.blockedSummary = '',
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintRetroWallpaperCanvas(
      canvas: canvas,
      size: size,
      style: style,
      palette: palette,
      daysRemaining: daysRemaining,
      totalDays: totalDays,
      completedDays: completedDays,
      currentStreak: currentStreak,
      todayIndex: todayIndex,
      goalTitle: goalTitle,
      topTaskTitles: topTaskTitles,
      blockedSummary: blockedSummary,
    );
  }

  @override
  bool shouldRepaint(covariant RetroWallpaperPainter oldDelegate) =>
      oldDelegate.style != style ||
      oldDelegate.palette.id != palette.id ||
      oldDelegate.palette.bg != palette.bg ||
      oldDelegate.palette.ink != palette.ink ||
      oldDelegate.daysRemaining != daysRemaining ||
      oldDelegate.totalDays != totalDays ||
      oldDelegate.currentStreak != currentStreak ||
      oldDelegate.todayIndex != todayIndex ||
      oldDelegate.completedDays != completedDays ||
      oldDelegate.goalTitle != goalTitle ||
      oldDelegate.blockedSummary != blockedSummary;
}

/// Renders either the full SmarterPhone Retro OS HUD wallpaper (`hud`) or a
/// minimalist pixel-art wallpaper with live streak & countdown summary.
void paintRetroWallpaperCanvas({
  required Canvas canvas,
  required Size size,
  required String style,
  required SmarterPhonePalette palette,
  required int daysRemaining,
  required int totalDays,
  required List<bool> completedDays,
  int currentStreak = 0,
  int? todayIndex,
  required String goalTitle,
  List<String> topTaskTitles = const [],
  String blockedSummary = '',
}) {
  final w = size.width;
  final h = size.height;

  // Sharp fill with 1-bit pixel aesthetic (anti-alias off for flat blocks).
  final bgPaint = Paint()..color = palette.bg;
  canvas.drawRect(Offset.zero & size, bgPaint);

  final ink = Paint()
    ..color = palette.ink
    ..isAntiAlias = false;
  final rulePaint = Paint()
    ..color = palette.rule
    ..isAntiAlias = false;

  if (style == 'hud') {
    _paintRetroHud(
      canvas: canvas,
      w: w,
      h: h,
      palette: palette,
      daysRemaining: daysRemaining,
      totalDays: totalDays,
      completedDays: completedDays,
      currentStreak: currentStreak,
      todayIndex: todayIndex,
      goalTitle: goalTitle,
      topTaskTitles: topTaskTitles,
      blockedSummary: blockedSummary,
    );
    return;
  }

  // Minimal pixel artwork motif in center/bottom + clean streak/countdown header.
  _paintMinimalMotif(
    canvas: canvas,
    w: w,
    h: h,
    style: style,
    palette: palette,
    ink: ink,
    rulePaint: rulePaint,
  );

  // Clean SmarterPhone top date tag + bottom streak/goal rule.
  final completedCount = completedDays.where((c) => c).length;
  final pct = totalDays > 0 ? (completedCount * 100 ~/ totalDays) : 0;
  final pad = w * 0.08;
  final stroke = math.max(1.5, w * 0.005);

  _drawMonoParagraph(
    canvas,
    goalTitle.toUpperCase(),
    Offset(pad, h * 0.14),
    w - pad * 2,
    w * 0.044,
    palette.ink,
    bold: true,
    align: ui.TextAlign.center,
  );
  _drawMonoParagraph(
    canvas,
    'STREAK ${currentStreak}d · $daysRemaining DAYS LEFT · $pct% DONE',
    Offset(pad, h * 0.14 + w * 0.06),
    w - pad * 2,
    w * 0.028,
    palette.muted,
    align: ui.TextAlign.center,
  );
  _drawDottedHLine(
    canvas,
    pad * 2,
    h * 0.14 + w * 0.105,
    w - pad * 4,
    stroke,
    palette.ink,
  );
}

void _drawDottedHLine(
  Canvas canvas,
  double x,
  double y,
  double length,
  double thickness,
  Color color, {
  double? dotLen,
  double? gapLen,
}) {
  final paint = Paint()
    ..color = color
    ..isAntiAlias = false;
  final d = dotLen ?? thickness;
  final g = gapLen ?? thickness * 2.0;
  final step = math.max(1.0, d + g);
  for (double dx = x; dx < x + length; dx += step) {
    final segW = math.min(d, x + length - dx);
    if (segW > 0) {
      canvas.drawRect(Rect.fromLTWH(dx, y, segW, thickness), paint);
    }
  }
}

void _drawDottedVLine(
  Canvas canvas,
  double x,
  double y,
  double length,
  double thickness,
  Color color, {
  double? dotLen,
  double? gapLen,
}) {
  final paint = Paint()
    ..color = color
    ..isAntiAlias = false;
  final d = dotLen ?? thickness;
  final g = gapLen ?? thickness * 2.0;
  final step = math.max(1.0, d + g);
  for (double dy = y; dy < y + length; dy += step) {
    final segH = math.min(d, y + length - dy);
    if (segH > 0) {
      canvas.drawRect(Rect.fromLTWH(x, dy, thickness, segH), paint);
    }
  }
}

void _paintRetroHud({
  required Canvas canvas,
  required double w,
  required double h,
  required SmarterPhonePalette palette,
  required int daysRemaining,
  required int totalDays,
  required List<bool> completedDays,
  required int currentStreak,
  int? todayIndex,
  required String goalTitle,
  required List<String> topTaskTitles,
  required String blockedSummary,
}) {
  final pad = w * 0.065;
  final innerW = w - pad * 2;
  final borderW = math.max(1.5, w * 0.005);
  final inkFill = Paint()
    ..color = palette.ink
    ..isAntiAlias = false;
  final inkStroke = Paint()
    ..color = palette.ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = borderW
    ..isAntiAlias = false;
  final ruleStroke = Paint()
    ..color = palette.rule
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(1.0, borderW * 0.7)
    ..isAntiAlias = false;

  final nowIst = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  final dateLabel =
      '${weekdays[nowIst.weekday - 1]} ${months[nowIst.month - 1]} ${nowIst.day}';

  // Leave generous safe top margin for Android lock-screen clock (~20% of height).
  var y = h * 0.22;

  // Inverted date badge + goal title tag row.
  final badgeW = innerW * 0.36;
  final badgeH = w * 0.078;
  canvas.drawRect(Rect.fromLTWH(pad, y, badgeW, badgeH), inkFill);
  _drawMonoParagraph(
    canvas,
    dateLabel,
    Offset(pad, y + badgeH * 0.18),
    badgeW,
    w * 0.036,
    palette.bg,
    bold: true,
    align: ui.TextAlign.center,
  );
  _drawMonoParagraph(
    canvas,
    'INDIA (IST)',
    Offset(pad + badgeW, y + badgeH * 0.24),
    innerW - badgeW,
    w * 0.032,
    palette.ink,
    bold: true,
    align: ui.TextAlign.right,
  );
  y += badgeH;
  _drawDottedHLine(canvas, pad, y, innerW, borderW, palette.ink);
  y += w * 0.025;

  // 3-Column stats strip (DAYS LEFT | STREAK | COMPLETED).
  final completedCount = completedDays.where((c) => c).length;
  final pct = totalDays > 0 ? (completedCount * 100 ~/ totalDays) : 0;
  final stripH = w * 0.155;
  canvas.drawRect(Rect.fromLTWH(pad, y, innerW, stripH), inkStroke);
  final colW = innerW / 3;
  for (var col = 1; col < 3; col++) {
    final dx = pad + colW * col;
    _drawDottedVLine(
      canvas,
      dx,
      y + borderW * 2,
      stripH - borderW * 4,
      math.max(1.2, borderW * 0.85),
      palette.ink,
    );
  }
  final stats = [
    ('DAYS LEFT', '${daysRemaining}d'),
    ('STREAK', '${currentStreak}d'),
    ('DONE ($pct%)', '${completedCount}d'),
  ];
  for (var i = 0; i < 3; i++) {
    final cx = pad + colW * i;
    _drawMonoParagraph(
      canvas,
      stats[i].$1,
      Offset(cx, y + stripH * 0.18),
      colW,
      w * 0.024,
      palette.muted,
      bold: true,
      align: ui.TextAlign.center,
    );
    _drawMonoParagraph(
      canvas,
      stats[i].$2,
      Offset(cx, y + stripH * 0.48),
      colW,
      w * 0.042,
      palette.ink,
      bold: true,
      align: ui.TextAlign.center,
    );
  }
  y += stripH + w * 0.035;

  // Unified SmarterPhone Card: Pixel Progress Grid + Focus Tasks.
  const cols = 18;
  final shownDays = math.min(totalDays, 360);
  final rows = math.max(1, (shownDays / cols).ceil());
  final gridInnerW = innerW - w * 0.06;
  final cellStep = gridInnerW / cols;
  final cellSize = cellStep * 0.72;
  final gridH = rows * cellStep;

  final taskLines = topTaskTitles.isEmpty
      ? ['Stay off distraction loops', 'Protect deep work blocks']
      : topTaskTitles.take(3).toList();
  final tasksH = w * 0.06 + taskLines.length * (w * 0.052);
  final cardH = w * 0.075 + gridH + w * 0.055 + tasksH + w * 0.03;

  canvas.drawRect(Rect.fromLTWH(pad, y, innerW, cardH), inkStroke);
  var cy = y + w * 0.03;

  _drawMonoParagraph(
    canvas,
    '${goalTitle.toUpperCase()} · ${currentStreak}D STREAK',
    Offset(pad + w * 0.03, cy),
    gridInnerW,
    w * 0.028,
    palette.muted,
    bold: true,
  );
  cy += w * 0.045;

  final gridStartX = pad + (innerW - gridInnerW) / 2;
  for (var i = 0; i < shownDays; i++) {
    final col = i % cols;
    final row = i ~/ cols;
    final dx = gridStartX + col * cellStep;
    final dy = cy + row * cellStep;
    if (dy + cellSize > y + cardH) break;
    final isDone = i < completedDays.length && completedDays[i];
    canvas.drawRect(
      Rect.fromLTWH(dx, dy, cellSize, cellSize),
      isDone ? inkFill : ruleStroke,
    );
    if (todayIndex != null && i == todayIndex && !isDone) {
      canvas.drawRect(
        Rect.fromLTWH(dx, dy, cellSize, cellSize),
        inkStroke,
      );
    }
  }
  cy += gridH + w * 0.03;

  // Dotted horizontal rule
  _drawDottedHLine(
    canvas,
    pad + w * 0.03,
    cy,
    innerW - w * 0.06,
    borderW,
    palette.ink,
  );
  cy += w * 0.025;

  _drawMonoParagraph(
    canvas,
    'FOCUS',
    Offset(pad + w * 0.03, cy),
    gridInnerW,
    w * 0.026,
    palette.muted,
    bold: true,
  );
  cy += w * 0.042;
  for (final task in taskLines) {
    _drawMonoParagraph(
      canvas,
      '[ ] $task',
      Offset(pad + w * 0.03, cy),
      gridInnerW,
      w * 0.032,
      palette.ink,
    );
    cy += w * 0.048;
  }

  // Bottom SmarterPhone dotted footer rule.
  final footerY = h * 0.90;
  _drawDottedHLine(canvas, pad, footerY, innerW, borderW, palette.ink);
  final footerTag =
      blockedSummary.isNotEmpty ? blockedSummary : 'ANCHOR × SMARTERPHONE OS';
  _drawMonoParagraph(
    canvas,
    footerTag.toUpperCase(),
    Offset(pad, footerY + w * 0.02),
    innerW,
    w * 0.027,
    palette.muted,
    bold: true,
    align: ui.TextAlign.center,
  );
}

void _paintMinimalMotif({
  required Canvas canvas,
  required double w,
  required double h,
  required String style,
  required SmarterPhonePalette palette,
  required Paint ink,
  required Paint rulePaint,
}) {
  final step = math.max(6.0, w / 24);

  if (style == 'grid') {
    final lineW = math.max(1.5, w * 0.003);
    for (double x = 0; x < w; x += step) {
      _drawDottedVLine(canvas, x, 0, h, lineW, palette.rule);
    }
    for (double y = 0; y < h; y += step) {
      _drawDottedHLine(canvas, 0, y, w, lineW, palette.rule);
    }
    return;
  }

  if (style == 'skyline') {
    const heights = [4, 7, 5, 10, 6, 12, 8, 5, 9, 11, 6, 4];
    final barW = w / heights.length;
    for (var i = 0; i < heights.length; i++) {
      final bh = heights[i] * step;
      canvas.drawRect(Rect.fromLTWH(i * barW, h - bh, barW - 2, bh), ink);
    }
    return;
  }

  if (style == 'moon') {
    final cx = w * 0.5;
    final cy = h * 0.54;
    final r = w * 0.24;
    for (double y = cy - r; y <= cy + r; y += step) {
      for (double x = cx - r; x <= cx + r; x += step) {
        final dx = x - cx;
        final dy = y - cy;
        if (dx * dx + dy * dy <= r * r) {
          final cutout = (dx - r * 0.35) * (dx - r * 0.35) +
                  (dy + r * 0.15) * (dy + r * 0.15) <=
              (r * 0.72) * (r * 0.72);
          if (!cutout) {
            canvas.drawRect(Rect.fromLTWH(x, y, step - 1, step - 1), ink);
          }
        }
      }
    }
    return;
  }

  if (style == 'cassette') {
    final cw = w * 0.74;
    final ch = cw * 0.62;
    final left = (w - cw) / 2;
    final top = (h - ch) / 2 + h * 0.06;
    canvas.drawRect(
      Rect.fromLTWH(left, top, cw, ch),
      Paint()
        ..color = palette.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.0, w * 0.008)
        ..isAntiAlias = false,
    );
    canvas.drawRect(
        Rect.fromLTWH(left + cw * 0.18, top + ch * 0.28, cw * 0.2, cw * 0.2),
        ink);
    canvas.drawRect(
        Rect.fromLTWH(left + cw * 0.62, top + ch * 0.28, cw * 0.2, cw * 0.2),
        ink);
    canvas.drawRect(
        Rect.fromLTWH(left + cw * 0.22, top + ch * 0.68, cw * 0.56, ch * 0.18),
        rulePaint);
    return;
  }

  if (style == 'telly') {
    final tw = w * 0.7;
    final th = tw * 0.76;
    final left = (w - tw) / 2;
    final top = (h - th) / 2 + h * 0.06;
    canvas.drawRect(
      Rect.fromLTWH(left, top, tw, th),
      Paint()
        ..color = palette.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.0, w * 0.008)
        ..isAntiAlias = false,
    );
    final scanW = math.max(1.5, w * 0.004);
    for (double y = top + tw * 0.06; y < top + th - tw * 0.06; y += tw * 0.04) {
      _drawDottedHLine(canvas, left + tw * 0.06, y, tw * 0.88, scanW, palette.rule);
    }
    return;
  }

  // 'globe' fallback
  final cx = w * 0.5;
  final cy = h * 0.55;
  final r = w * 0.28;
  canvas.drawCircle(
    Offset(cx, cy),
    r,
    Paint()
      ..color = palette.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(2.0, w * 0.008)
      ..isAntiAlias = false,
  );
  final crossW = math.max(2.0, w * 0.005);
  _drawDottedHLine(canvas, cx - r, cy - crossW / 2, r * 2, crossW, palette.ink);
  _drawDottedVLine(canvas, cx - crossW / 2, cy - r, r * 2, crossW, palette.ink);
}

void _drawMonoParagraph(
  Canvas canvas,
  String text,
  Offset offset,
  double maxWidth,
  double fontSize,
  Color color, {
  bool bold = false,
  ui.TextAlign align = ui.TextAlign.left,
}) {
  final pb = ui.ParagraphBuilder(ui.ParagraphStyle(
    fontFamily: 'monospace',
    fontSize: fontSize,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
    textAlign: align,
    maxLines: 1,
    ellipsis: '...',
  ))
    ..pushStyle(ui.TextStyle(color: color))
    ..addText(text);
  final para = pb.build()..layout(ui.ParagraphConstraints(width: maxWidth));
  canvas.drawParagraph(para, offset);
}
