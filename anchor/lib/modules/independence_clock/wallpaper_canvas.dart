import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../smarterphone/smarterphone_models.dart';

class WallpaperCanvas extends StatelessWidget {
  final int daysRemaining;
  final int totalDays;
  final List<double?> intensities;
  final String goalTitle;
  final Color backgroundColor;
  final String mode; // 'color' or 'image'
  final String imagePath;
  final double gridScale;
  final double overlayOpacity;
  final String textAlignment; // 'top', 'center', 'bottom'
  final int currentStreak;
  final bool monochrome;

  const WallpaperCanvas({
    super.key,
    required this.daysRemaining,
    required this.totalDays,
    required this.intensities,
    required this.goalTitle,
    this.backgroundColor = const Color(0xFF0A0A0A),
    this.mode = 'color',
    this.imagePath = '',
    this.gridScale = 1.0,
    this.overlayOpacity = 0.4,
    this.textAlignment = 'bottom',
    this.currentStreak = 0,
    this.monochrome = false,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, constraints) {
      final w = constraints.maxWidth;
      final h = constraints.maxHeight;
      return Container(
        width: w,
        height: h,
        color: Colors.black,
        child: _WallpaperLayout(
          screenW: w,
          screenH: h,
          daysRemaining: daysRemaining,
          totalDays: totalDays,
          intensities: intensities,
          goalTitle: goalTitle,
          backgroundColor: backgroundColor,
          mode: mode,
          imagePath: imagePath,
          gridScale: gridScale,
          overlayOpacity: overlayOpacity,
          textAlignment: textAlignment,
          currentStreak: currentStreak,
          monochrome: monochrome,
        ),
      );
    });
  }
}

class _WallpaperLayout extends StatelessWidget {
  final double screenW, screenH;
  final int daysRemaining, totalDays;
  final List<double?> intensities;
  final String goalTitle;
  final Color backgroundColor;
  final String mode;
  final String imagePath;
  final double gridScale;
  final double overlayOpacity;
  final String textAlignment;
  final int currentStreak;
  final bool monochrome;

  const _WallpaperLayout({
    required this.screenW,
    required this.screenH,
    required this.daysRemaining,
    required this.totalDays,
    required this.intensities,
    required this.goalTitle,
    required this.backgroundColor,
    required this.mode,
    required this.imagePath,
    required this.gridScale,
    required this.overlayOpacity,
    required this.textAlignment,
    required this.currentStreak,
    required this.monochrome,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveBg =
        monochrome ? const Color(0xFF0E0E0E) : backgroundColor;
    final accentDotColor =
        monochrome ? Colors.white : const Color(0xFFC6F52C);

    Widget bgWidget;
    if (!kIsWeb &&
        mode == 'image' &&
        imagePath.isNotEmpty &&
        File(imagePath).existsSync()) {
      final img = Image.file(
        File(imagePath),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        cacheWidth: 1080,
        errorBuilder: (_, _, _) => Container(color: effectiveBg),
      );
      bgWidget = monochrome
          ? ColorFiltered(colorFilter: kGrayscaleColorFilter, child: img)
          : img;
    } else {
      bgWidget = Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment.center,
            radius: 0.9,
            colors: [
              effectiveBg,
              Color.lerp(effectiveBg, Colors.black, 0.6)!,
              Colors.black,
            ],
            stops: const [0.0, 0.7, 1.0],
          ),
        ),
      );
    }

    const int cols = 18;
    final int safeTotal = totalDays > 0 ? totalDays : 365;
    final int rows = (safeTotal / cols).ceil();

    final double hMargin = screenW * 0.055;
    final double gridW = screenW - hMargin * 2;
    final double dotStep = gridW / cols;

    final double dotSize = (dotStep * 0.72) * gridScale;
    final double dotGap = (dotStep - dotStep * 0.72) * gridScale;

    final double actualGridH = rows * dotSize + (rows - 1) * dotGap;

    final double minGridY = screenH * 0.12;
    final double maxGridY =
        (screenH * 0.72 - actualGridH).clamp(minGridY, screenH * 0.72);
    final double centeredGridY = (screenH - actualGridH) / 2;
    final double gridY = centeredGridY.clamp(minGridY, maxGridY);

    final double progressPct = safeTotal > 0
        ? ((intensities.where((i) => (i ?? 0) > 0).length / safeTotal) * 100)
        : 0;

    final double titleFontSize = screenW * 0.046;
    final double subtitleFontSize = screenW * 0.030;
    final double estimatedTextHeight =
        titleFontSize + 6 + subtitleFontSize + 24;

    final textBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          goalTitle.toUpperCase(),
          textAlign: TextAlign.center,
          style: GoogleFonts.spaceGrotesk(
            fontSize: titleFontSize,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: 2.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'STREAK ${currentStreak}d  ·  ${progressPct.round()}% DONE  ·  $daysRemaining DAYS LEFT',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: subtitleFontSize,
            fontWeight: FontWeight.w700,
            color: accentDotColor,
            letterSpacing: 1.0,
          ),
        ),
      ],
    );

    final double minTextY = screenH * 0.06;
    final double maxTextY = screenH * 0.94 - estimatedTextHeight;
    double textY;
    if (textAlignment == 'top') {
      textY = screenH * 0.08;
    } else if (textAlignment == 'center') {
      textY = gridY - 75;
    } else {
      textY = gridY + actualGridH + 35;
    }
    textY = textY.clamp(minTextY, maxTextY);

    return Stack(
      children: [
        Positioned.fill(child: bgWidget),
        Positioned.fill(
          child: Container(
            color: Colors.black.withValues(alpha: overlayOpacity),
          ),
        ),
        Positioned(
          top: gridY,
          left: 0,
          right: 0,
          height: actualGridH,
          child: CustomPaint(
            painter: _DotGridPainter(
              totalDays: safeTotal,
              intensities: intensities,
              cols: cols,
              dotSize: dotSize,
              dotGap: dotGap,
              filledColor: accentDotColor,
              emptyColor: Colors.white,
            ),
          ),
        ),
        Positioned(
          top: textY,
          left: hMargin,
          right: hMargin,
          child: Center(child: textBlock),
        ),
      ],
    );
  }
}

class _DotGridPainter extends CustomPainter {
  final int totalDays, cols;
  final List<double?> intensities;
  final double dotSize, dotGap;
  final Color filledColor, emptyColor;

  const _DotGridPainter({
    required this.totalDays,
    required this.intensities,
    required this.cols,
    required this.dotSize,
    required this.dotGap,
    required this.filledColor,
    required this.emptyColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double step = dotSize + dotGap;
    final double cornerR = dotSize * 0.28;

    final Paint emptyPaint = Paint()
      ..color = emptyColor.withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = dotSize * 0.10;

    final double actualGridW = cols * dotSize + (cols - 1) * dotGap;
    final double startX = (size.width - actualGridW) / 2;

    for (int i = 0; i < totalDays; i++) {
      int col = i % cols;
      int row = i ~/ cols;
      double x = startX + col * step;
      double y = row * step;

      if (y + dotSize > size.height) break;
      if (x + dotSize > size.width) continue;

      final RRect rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, dotSize, dotSize),
        Radius.circular(cornerR),
      );

      final intensity = i < intensities.length ? (intensities[i] ?? 0.0) : 0.0;
      if (intensity > 0) {
        final Paint filledPaint = Paint()
          ..color = filledColor.withValues(alpha: intensity.clamp(0.0, 1.0))
          ..style = PaintingStyle.fill;
        canvas.drawRRect(rr, filledPaint);
      } else {
        canvas.drawRRect(rr, emptyPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter old) =>
      old.intensities != intensities ||
      old.dotSize != dotSize ||
      old.totalDays != totalDays;
}
