import 'package:flutter/material.dart';

/// Crisp 16x16 1-bit pixel art glyphs matching SmarterPhone's two-tone LCD aesthetic.
class PixelArtIcon extends StatelessWidget {
  final String iconKey;
  final Color color;
  final double size;

  const PixelArtIcon({
    super.key,
    required this.iconKey,
    required this.color,
    this.size = 34,
  });

  static String inferKey(String packageName, String label) {
    final s = '${packageName.toLowerCase()} ${label.toLowerCase()}';
    if (s.contains('smarter:notes') || s.contains('keep') || s.contains('note')) {
      return 'notes';
    }
    if (s.contains('smarter:checklist') || s.contains('checklist') || s.contains('todo')) {
      return 'checklist';
    }
    if (s.contains('smarter:converter') || s.contains('calc') || s.contains('convert')) {
      return 'converter';
    }
    if (s.contains('smarter:insights') || s.contains('insight') || s.contains('health') || s.contains('wellness')) {
      return 'insights';
    }
    if (s.contains('smarter:snake') || s.contains('snake')) return 'snake';
    if (s.contains('smarter:anchor') || s.contains('anchor')) return 'anchor';
    if (s.contains('smarter:ai') || s.contains('gemini') || s.contains('coach')) {
      return 'insights';
    }
    if (s.contains('smarter:notifications') || s.contains('alert')) {
      return 'messages';
    }
    if (s.contains('smarter:whatsapp') || s.contains('whatsapp')) {
      return 'messages';
    }
    if (s.contains('instagram') || s.contains('camera')) return 'camera';
    if (s.contains('phone') || s.contains('dialer') || s.contains('call')) {
      return 'phone';
    }
    if (s.contains('messag') || s.contains('sms') || s.contains('chat')) {
      return 'messages';
    }
    if (s.contains('maps') || s.contains('navigation')) return 'maps';
    if (s.contains('gmail') || s.contains('mail')) return 'gmail';
    if (s.contains('calendar')) return 'calendar';
    if (s.contains('clock') || s.contains('alarm')) return 'clock';
    if (s.contains('photo') || s.contains('gallery')) return 'photos';
    if (s.contains('chrome') || s.contains('browser') || s.contains('internet')) {
      return 'chrome';
    }
    if (s.contains('music') || s.contains('spotify') || s.contains('audio')) {
      return 'music';
    }
    if (s.contains('contact') || s.contains('people')) return 'contacts';
    if (s.contains('files') || s.contains('explorer')) return 'files';
    if (s.contains('youtube') || s.contains('video')) return 'youtube';
    if (s.contains('drive') || s.contains('folder')) return 'drive';
    if (s.contains('setting')) return 'settings';
    if (s.contains('play store') || s.contains('vending') || s.contains('store')) {
      return 'store';
    }
    return 'app';
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _PixelBitmapPainter(
        rows: _bitmaps[iconKey] ?? _bitmaps['app']!,
        color: color,
      ),
    );
  }

  static const Map<String, List<String>> _bitmaps = {
    'phone': [
      '................',
      '..############..',
      '.##############.',
      '.####......####.',
      '.##..........##.',
      '.....######.....',
      '....########....',
      '...##########...',
      '..############..',
      '..####.##.####..',
      '..############..',
      '..############..',
      '..############..',
      '..############..',
      '................',
      '................',
    ],
    'messages': [
      '................',
      '.##############.',
      '.#............#.',
      '.#.##########.#.',
      '.#............#.',
      '.#.#######....#.',
      '.#............#.',
      '.#.#####......#.',
      '.#............#.',
      '.##############.',
      '...###..........',
      '...##...........',
      '...#............',
      '................',
      '................',
      '................',
    ],
    'camera': [
      '................',
      '.....######.....',
      '....########....',
      '.##############.',
      '.#............#.',
      '.#....####..#.#.',
      '.#...##..##...#.',
      '.#..##....##..#.',
      '.#..##....##..#.',
      '.#...##..##...#.',
      '.#....####....#.',
      '.#............#.',
      '.##############.',
      '................',
      '................',
      '................',
    ],
    'maps': [
      '................',
      '.....######.....',
      '....########....',
      '...###....###...',
      '...##..##..##...',
      '...##..##..##...',
      '...###....###...',
      '....########....',
      '....########....',
      '.....######.....',
      '......####......',
      '.......##.......',
      '..############..',
      '.##############.',
      '................',
      '................',
    ],
    'gmail': [
      '................',
      '.##############.',
      '.##..........##.',
      '.#.#........#.#.',
      '.#..#......#..#.',
      '.#...#....#...#.',
      '.#....#..#....#.',
      '.#.....##.....#.',
      '.#............#.',
      '.#............#.',
      '.#............#.',
      '.##############.',
      '................',
      '................',
      '................',
      '................',
    ],
    'calendar': [
      '................',
      '...##......##...',
      '.##############.',
      '.##############.',
      '.#............#.',
      '.#.##..##..##.#.',
      '.#.##..##..##.#.',
      '.#............#.',
      '.#.##..##..##.#.',
      '.#.##..##..##.#.',
      '.#............#.',
      '.#.##..##.....#.',
      '.##############.',
      '................',
      '................',
      '................',
    ],
    'clock': [
      '................',
      '.....######.....',
      '...##......##...',
      '..#....##....#..',
      '.#.....##.....#.',
      '.#.....##.....#.',
      '.#.....##.....#.',
      '.#.....#####..#.',
      '.#............#.',
      '..#..........#..',
      '...##......##...',
      '.....######.....',
      '................',
      '................',
      '................',
      '................',
    ],
    'photos': [
      '................',
      '.##############.',
      '.#............#.',
      '.#..........#.#.',
      '.#.........##.#.',
      '.#............#.',
      '.#....#.......#.',
      '.#...###...#..#.',
      '.#..#####.###.#.',
      '.#.##########.#.',
      '.#............#.',
      '.##############.',
      '................',
      '................',
      '................',
      '................',
    ],
    'chrome': [
      '................',
      '.....######.....',
      '...##########...',
      '..##...##...##..',
      '.##....##....##.',
      '.##############.',
      '.##..######..##.',
      '.##..#....#..##.',
      '.##############.',
      '.##....##....##.',
      '..##...##...##..',
      '...##########...',
      '.....######.....',
      '................',
      '................',
      '................',
    ],
    'music': [
      '................',
      '......#########.',
      '......#########.',
      '......##.....##.',
      '......##.....##.',
      '......##.....##.',
      '......##.....##.',
      '......##.....##.',
      '...#####..#####.',
      '..######.######.',
      '..######.######.',
      '...####...####..',
      '................',
      '................',
      '................',
      '................',
    ],
    'contacts': [
      '................',
      '.....######.....',
      '....########....',
      '....########....',
      '....########....',
      '.....######.....',
      '................',
      '...##########...',
      '..############..',
      '.##############.',
      '.##############.',
      '.##############.',
      '................',
      '................',
      '................',
      '................',
    ],
    'files': [
      '................',
      '..#########.....',
      '..#.......##....',
      '..#........##...',
      '..#.........##..',
      '..#..#####...#..',
      '..#..........#..',
      '..#..#######.#..',
      '..#..........#..',
      '..#..#######.#..',
      '..#..........#..',
      '..############..',
      '................',
      '................',
      '................',
      '................',
    ],
    'notes': [
      '................',
      '..############..',
      '..#..........#..',
      '..#..######..#..',
      '..#..........#..',
      '..#..######..#..',
      '..#..........#..',
      '..#..######..#..',
      '..#..........#..',
      '..#..####....#..',
      '..#..........#..',
      '..############..',
      '................',
      '................',
      '................',
      '................',
    ],
    'checklist': [
      '................',
      '.###..########..',
      '.#.#............',
      '.###..########..',
      '................',
      '.###..########..',
      '.#.#............',
      '.###..########..',
      '................',
      '.###..########..',
      '.###............',
      '.###..########..',
      '................',
      '................',
      '................',
      '................',
    ],
    'converter': [
      '................',
      '..############..',
      '..#..........#..',
      '..#.########.#..',
      '..#..........#..',
      '..#.##.##.##.#..',
      '..#.##.##.##.#..',
      '..#..........#..',
      '..#.##.##.##.#..',
      '..#.##.##.##.#..',
      '..#..........#..',
      '..############..',
      '................',
      '................',
      '................',
      '................',
    ],
    'insights': [
      '................',
      '..####....####..',
      '.######..######.',
      '.##############.',
      '.##############.',
      '.##############.',
      '..############..',
      '...##########...',
      '....########....',
      '.....######.....',
      '......####......',
      '.......##.......',
      '................',
      '................',
      '................',
      '................',
    ],
    'youtube': [
      '................',
      '.##############.',
      '.#............#.',
      '.#....##......#.',
      '.#....####....#.',
      '.#....######..#.',
      '.#....####....#.',
      '.#....##......#.',
      '.#............#.',
      '.##############.',
      '......####......',
      '...##########...',
      '................',
      '................',
      '................',
      '................',
    ],
    'drive': [
      '................',
      '..######........',
      '.########.......',
      '.##############.',
      '.#............#.',
      '.#............#.',
      '.#............#.',
      '.#............#.',
      '.#............#.',
      '.#............#.',
      '.##############.',
      '................',
      '................',
      '................',
      '................',
      '................',
    ],
    'settings': [
      '................',
      '......####......',
      '..##..####..##..',
      '.##############.',
      '..############..',
      '.#####....#####.',
      '.####......####.',
      '.####......####.',
      '.#####....#####.',
      '..############..',
      '.##############.',
      '..##..####..##..',
      '......####......',
      '................',
      '................',
      '................',
    ],
    'store': [
      '................',
      '......####......',
      '......####......',
      '......####......',
      '...##########...',
      '....########....',
      '.....######.....',
      '......####......',
      '.......##.......',
      '..#..........#..',
      '..############..',
      '..############..',
      '................',
      '................',
      '................',
      '................',
    ],
    'snake': [
      '................',
      '....##########..',
      '...##........#..',
      '...##........#..',
      '.............#..',
      '...#######...#..',
      '...#.....#...#..',
      '...#.....#####..',
      '...#............',
      '...######..##...',
      '...........##...',
      '................',
      '................',
      '................',
      '................',
      '................',
    ],
    'anchor': [
      '................',
      '......####......',
      '.....##..##.....',
      '......####......',
      '...##########...',
      '.......##.......',
      '.......##.......',
      '..#....##....#..',
      '.##....##....##.',
      '..##...##...##..',
      '...##########...',
      '.....######.....',
      '................',
      '................',
      '................',
      '................',
    ],
    'app': [
      '................',
      '..#####..#####..',
      '..#...#..#...#..',
      '..#...#..#...#..',
      '..#####..#####..',
      '................',
      '..#####..#####..',
      '..#...#..#...#..',
      '..#...#..#...#..',
      '..#####..#####..',
      '................',
      '................',
      '................',
      '................',
      '................',
      '................',
    ],
  };
}

class _PixelBitmapPainter extends CustomPainter {
  final List<String> rows;
  final Color color;

  const _PixelBitmapPainter({required this.rows, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final cellW = size.width / 16.0;
    final cellH = size.height / 16.0;
    for (var y = 0; y < rows.length; y++) {
      final row = rows[y];
      for (var x = 0; x < row.length; x++) {
        if (row[x] == '#') {
          canvas.drawRect(
            Rect.fromLTWH(x * cellW, y * cellH, cellW + 0.25, cellH + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelBitmapPainter old) =>
      old.color != color || old.rows != rows;
}

/// Retro segmented pixel battery glyph matching SmarterPhone's status bar.
class PixelBatteryIcon extends StatelessWidget {
  final int level;
  final Color color;

  const PixelBatteryIcon({
    super.key,
    required this.level,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(26, 13),
      painter: _PixelBatteryPainter(level: level, color: color),
    );
  }
}

class _PixelBatteryPainter extends CustomPainter {
  final int level;
  final Color color;

  const _PixelBatteryPainter({required this.level, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final fill = Paint()..color = color;

    canvas.drawRect(Rect.fromLTWH(0, 1, size.width - 3, size.height - 2), stroke);
    canvas.drawRect(Rect.fromLTWH(size.width - 3, 4, 2.5, size.height - 8), fill);

    final pct = level < 0 ? 100 : level.clamp(0, 100);
    final bars = (pct / 25).ceil().clamp(0, 4);
    for (var i = 0; i < bars; i++) {
      canvas.drawRect(Rect.fromLTWH(3.0 + i * 4.6, 3.5, 3.2, size.height - 7), fill);
    }
  }

  @override
  bool shouldRepaint(covariant _PixelBatteryPainter old) =>
      old.level != level || old.color != color;
}

/// Dotted horizontal or vertical divider matching SmarterPhone's LCD rules.
class DottedRule extends StatelessWidget {
  final Color color;
  final Axis axis;
  final double thickness;

  const DottedRule({
    super.key,
    required this.color,
    this.axis = Axis.horizontal,
    this.thickness = 1.5,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: axis == Axis.horizontal
          ? Size(double.infinity, thickness)
          : Size(thickness, double.infinity),
      painter: _DottedRulePainter(color: color, axis: axis),
    );
  }
}

class _DottedRulePainter extends CustomPainter {
  final Color color;
  final Axis axis;

  const _DottedRulePainter({required this.color, required this.axis});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const dot = 2.0;
    const gap = 4.0;
    if (axis == Axis.horizontal) {
      for (double x = 0; x < size.width; x += dot + gap) {
        canvas.drawRect(Rect.fromLTWH(x, 0, dot, size.height), paint);
      }
    } else {
      for (double y = 0; y < size.height; y += dot + gap) {
        canvas.drawRect(Rect.fromLTWH(0, y, size.width, dot), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DottedRulePainter old) =>
      old.color != color || old.axis != axis;
}
