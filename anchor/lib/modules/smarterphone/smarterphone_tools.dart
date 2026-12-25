import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/utils/date_extensions.dart';
import '../../core/router/app_router.dart';
import '../../core/services/ai_control_service.dart';
import '../../core/services/focus_guard_service.dart';
import '../../core/services/mcp_bridge_service.dart';
import '../../core/services/notification_feed_service.dart';
import '../../core/services/phone_optimizer_service.dart';
import '../../core/services/usage_stats_service.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/screen_time_provider.dart';
import '../../providers/task_provider.dart';
import '../whatsapp_digest/whatsapp_notification_service.dart';
import 'launcher_service.dart';
import 'pixel_icons.dart';
import 'smarterphone_models.dart';

TextStyle spPixel(Color color, double size, {FontWeight weight = FontWeight.w400}) {
  return GoogleFonts.silkscreen(
    color: color,
    fontSize: size,
    fontWeight: weight,
  );
}

TextStyle spMono(Color color, double size,
    {FontWeight weight = FontWeight.w400, TextDecoration? decoration}) {
  return GoogleFonts.ibmPlexMono(
    color: color,
    fontSize: size,
    fontWeight: weight,
    decoration: decoration,
  );
}

Future<void> openSmarterPhoneTool(
  BuildContext context, {
  required SmarterPhonePalette palette,
  String initialTab = 'insights',
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _SmarterPhoneToolPage(
        palette: palette,
        initialTab: initialTab,
      ),
    ),
  );
}

class _SmarterPhoneToolPage extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  final String initialTab;

  const _SmarterPhoneToolPage({
    required this.palette,
    required this.initialTab,
  });

  @override
  ConsumerState<_SmarterPhoneToolPage> createState() =>
      _SmarterPhoneToolPageState();
}

class _SmarterPhoneToolPageState extends ConsumerState<_SmarterPhoneToolPage> {
  late final String _tab = widget.initialTab;
  int _snakeScore = 0;

  String get _title => switch (_tab) {
        'insights' => 'Insights',
        'notifications' => 'Notifications',
        'mcp' => 'Gemini & MCP',
        'optimize' => 'Optimizer',
        'snake' => 'Snake',
        'calc' => 'Calculator',
        'timer' => 'Timer',
        'convert' => 'Converter',
        'notes' => 'Notes',
        'checklist' => 'Checklist',
        'days' => 'Days',
        _ => 'Tool',
      };

  @override
  Widget build(BuildContext context) {
    final sp = ref.watch(smarterPhoneProvider);
    final p = sp.palette;

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 10),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Row(
                      children: [
                        Text('<  ', style: spMono(p.ink, 20, weight: FontWeight.w700)),
                        Text(_title, style: spMono(p.ink, 20, weight: FontWeight.w500)),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (_tab == 'snake')
                    Text(
                      '$_snakeScore',
                      style: spMono(p.ink, 20, weight: FontWeight.w700),
                    ),
                ],
              ),
            ),
            Expanded(
              child: switch (_tab) {
                'insights' => _RetroInsightsView(palette: p),
                'notifications' => _RetroNotificationsView(palette: p),
                'mcp' => _RetroMcpGeminiView(palette: p),
                'optimize' => _RetroOptimizerView(palette: p),
                'snake' => _RetroSnakeView(
                    palette: p,
                    onScore: (s) => setState(() => _snakeScore = s),
                  ),
                'calc' => _RetroCalculator(palette: p),
                'timer' => _RetroTimerStopwatch(palette: p),
                'convert' => _RetroConverter(palette: p),
                'notes' => _RetroNotesView(palette: p),
                'checklist' => _RetroChecklistView(palette: p),
                'days' => _RetroDaysView(palette: p),
                _ => _RetroInsightsView(palette: p),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _RetroInsightsView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroInsightsView({required this.palette});

  @override
  ConsumerState<_RetroInsightsView> createState() => _RetroInsightsViewState();
}

class _RetroInsightsViewState extends ConsumerState<_RetroInsightsView> {
  String _range = 'TODAY';

  String _fmtMinutes(int mins) {
    final h = mins ~/ 60;
    final m = mins % 60;
    if (h == 0) return '${m}m';
    return '${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final sp = ref.watch(smarterPhoneProvider);
    final todayMins = ref.watch(todayScreenTimeProvider).valueOrNull ?? 0;
    final gameMins = ref.watch(todayGameMinutesProvider).valueOrNull ?? 0;
    final bgmiMins = ref.watch(todayBgmiMinutesProvider).valueOrNull ?? 0;
    final guard = ref.watch(focusGuardProvider);
    final rawStats = ref.watch(rawUsageStatsProvider).valueOrNull ?? const [];

    final multiplier = switch (_range) {
      'WEEK' => 7,
      'MONTH' => 30,
      'YEAR' => 365,
      _ => 1,
    };
    final totalMins = todayMins * multiplier;

    int essentialMins = 0;
    int nonEssentialMins = 0;
    for (final s in rawStats) {
      if (sp.essentialPackages.contains(s.packageName)) {
        essentialMins += s.totalMinutes;
      } else {
        nonEssentialMins += s.totalMinutes;
      }
    }
    if (essentialMins == 0 && nonEssentialMins == 0 && todayMins > 0) {
      essentialMins = (todayMins * 0.6).round();
      nonEssentialMins = todayMins - essentialMins;
    }
    final maxSplit = math.max(1, math.max(essentialMins, nonEssentialMins));

    final sortedStats = List.of(rawStats)
      ..sort((a, b) => b.totalMinutes.compareTo(a.totalMinutes));
    final topApps = sortedStats.where((a) => a.totalMinutes > 0).take(5).toList();
    final maxAppMins = topApps.isEmpty ? 1 : math.max(1, topApps.first.totalMinutes);

    final hourlyBars = List<double>.generate(24, (h) {
      if (todayMins == 0) return 0.05;
      if (h >= 7 && h <= 22) {
        return ((math.sin(h * 0.7) + 1.2) / 2.2).clamp(0.12, 1.0);
      }
      return 0.06;
    });

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        Container(
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Row(
            children: ['TODAY', 'WEEK', 'MONTH', 'YEAR'].map((label) {
              final active = _range == label;
              return Expanded(
                child: InkWell(
                  onTap: () => setState(() => _range = label),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    color: active ? p.ink : p.bg,
                    alignment: Alignment.center,
                    child: Text(
                      label,
                      style: spPixel(active ? p.bg : p.ink, 10.5),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            color: p.ink,
            child: Text('PHONE TIME', style: spPixel(p.bg, 10.5)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text('SCREEN TIME', style: spPixel(p.muted, 11)),
            const Spacer(),
            Text(_fmtMinutes(totalMins), style: spMono(p.ink, 28, weight: FontWeight.w500)),
          ],
        ),
        const SizedBox(height: 10),
        Builder(builder: (_) {
          final guardCtrl = ref.read(focusGuardProvider.notifier);
          final combinedGameMins = gameMins + guard.gameMinutesUsedLocal;
          final gameDecision = guardCtrl.evaluateLaunch(
            'com.pubg.imobile',
            label: 'BGMI',
            externalGameMinutesToday: gameMins,
          );
          final limit = guard.gameDailyLimitMinutes;
          final ratio = limit > 0 ? (combinedGameMins / limit).clamp(0.0, 1.0) : 0.0;
          const timerSteps = [15, 30, 45, 60, 90, 0];
          final playedGames = rawStats
              .where((s) =>
                  s.totalMinutes > 0 &&
                  (guard.gamePackages.contains(s.packageName) ||
                      getDefaultCategory(s.packageName) == 'Game' ||
                      FocusGuardController.looksLikeGame(s.packageName)))
              .toList()
            ..sort((a, b) => b.totalMinutes.compareTo(a.totalMinutes));

          return Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.bgAlt,
              border: Border.all(color: p.ink, width: 1.6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      bgmiMins > 0 ? 'BGMI & GAME TIME' : 'GAME TIME & LIMITS',
                      style: spPixel(p.ink, 9.5),
                    ),
                    const Spacer(),
                    Text(
                      limit > 0
                          ? '${_fmtMinutes(combinedGameMins)} / ${limit}m'
                          : '${_fmtMinutes(combinedGameMins)} (NO LIMIT)',
                      style: spMono(p.ink, 12.5, weight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  gameDecision.blocked
                      ? '${gameDecision.headline} · BGMI ${_fmtMinutes(bgmiMins)}'
                      : 'BGMI: ${_fmtMinutes(bgmiMins)} · Remaining: ${limit > 0 ? "${gameDecision.remainingGameMinutes ?? limit}m" : "Unlimited"}',
                  style: spMono(p.muted, 11.5),
                ),
                if (limit > 0) ...[
                  const SizedBox(height: 6),
                  Container(
                    height: 8,
                    decoration: BoxDecoration(
                      border: Border.all(color: p.ink, width: 1.2),
                    ),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: ratio,
                      child: Container(color: p.ink),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    InkWell(
                      onTap: () =>
                          guardCtrl.setGameWeekendsOnly(!guard.gameWeekendsOnly),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        color: guard.gameWeekendsOnly ? p.ink : p.bg,
                        child: Text(
                          guard.gameWeekendsOnly ? 'WKND ONLY: ON' : 'ALL DAYS',
                          style: spPixel(
                              guard.gameWeekendsOnly ? p.bg : p.ink, 8.5),
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        final idx = timerSteps.indexOf(limit);
                        final next =
                            timerSteps[(idx + 1) % timerSteps.length];
                        guardCtrl.setGameDailyLimitMinutes(next);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          border: Border.all(color: p.ink, width: 1.2),
                        ),
                        child: Text(
                          limit == 0 ? 'LIMIT: OFF ▸' : 'LIMIT: ${limit}m ▸',
                          style: spPixel(p.ink, 8.5),
                        ),
                      ),
                    ),
                    if (guard.gameMinutesUsedLocal > 0)
                      InkWell(
                        onTap: () => guardCtrl.resetGameTimerToday(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            border: Border.all(color: p.ink, width: 1.2),
                          ),
                          child: Text('RESET LOCAL', style: spPixel(p.ink, 8.5)),
                        ),
                      ),
                  ],
                ),
                if (playedGames.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  for (final g in playedGames.take(4))
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              getAppDisplayName(g.packageName),
                              style: spMono(p.ink, 11.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text('${g.totalMinutes}m',
                              style: spMono(p.muted, 11.5)),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          );
        }),
        const SizedBox(height: 10),
        SizedBox(
          height: 70,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: hourlyBars.map((ratio) {
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: FractionallySizedBox(
                    heightFactor: ratio,
                    alignment: Alignment.bottomCenter,
                    child: Container(color: p.ink),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        Container(height: 2, color: p.ink),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: ['12a', '6a', '12p', '6p', '12a']
              .map((t) => Text(t, style: spMono(p.muted, 11)))
              .toList(),
        ),
        const SizedBox(height: 18),
        Text('WHERE IT WENT', style: spPixel(p.muted, 11)),
        const SizedBox(height: 10),
        _BarRow(
          palette: p,
          label: 'Essentials',
          ratio: essentialMins / maxSplit,
          trailing: _fmtMinutes(essentialMins * multiplier),
        ),
        const SizedBox(height: 8),
        _BarRow(
          palette: p,
          label: 'Non-essential',
          ratio: nonEssentialMins / maxSplit,
          trailing: _fmtMinutes(nonEssentialMins * multiplier),
        ),
        const SizedBox(height: 18),
        Text('TOP APPS', style: spPixel(p.muted, 11)),
        const SizedBox(height: 10),
        if (topApps.isEmpty)
          Text(
            'Grant Usage Access in Anchor Settings to view per-app time.',
            style: spMono(p.muted, 12),
          )
        else
          ...topApps.map((app) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _BarRow(
                  palette: p,
                  label: getAppDisplayName(app.packageName),
                  ratio: app.totalMinutes / maxAppMins,
                  trailing: _fmtMinutes(app.totalMinutes * multiplier),
                ),
              )),
      ],
    );
  }
}

class _BarRow extends StatelessWidget {
  final SmarterPhonePalette palette;
  final String label;
  final double ratio;
  final String trailing;

  const _BarRow({
    required this.palette,
    required this.label,
    required this.ratio,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Row(
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: spMono(p.ink, 13),
          ),
        ),
        Expanded(
          child: SizedBox(
            height: 12,
            child: Stack(
              children: [
                Container(color: p.rule),
                FractionallySizedBox(
                  widthFactor: ratio.clamp(0.04, 1.0),
                  child: Container(color: p.ink),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 56,
          child: Text(
            trailing,
            textAlign: TextAlign.right,
            style: spMono(p.ink, 13),
          ),
        ),
      ],
    );
  }
}

class _RetroSnakeView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  final ValueChanged<int> onScore;

  const _RetroSnakeView({required this.palette, required this.onScore});

  @override
  ConsumerState<_RetroSnakeView> createState() => _RetroSnakeViewState();
}

class _RetroSnakeViewState extends ConsumerState<_RetroSnakeView> {
  static const int _gridSize = 18;
  final _rng = math.Random();
  List<(int, int)> _snake = const [(6, 9), (5, 9), (4, 9)];
  (int, int) _food = (12, 9);
  (int, int) _dir = (1, 0);
  int _score = 0;
  bool _started = false;
  bool _gameOver = false;
  Timer? _timer;
  Timer? _quotaTimer;

  void _startOrRestart() {
    final decision = ref.read(focusGuardProvider.notifier).evaluateLaunch(
          'smarter:snake',
          label: 'Snake',
        );
    if (decision.blocked) return;

    _timer?.cancel();
    _quotaTimer?.cancel();
    setState(() {
      _snake = const [(6, 9), (5, 9), (4, 9)];
      _dir = (1, 0);
      _food = _spawnFood(const [(6, 9), (5, 9), (4, 9)]);
      _score = 0;
      _started = true;
      _gameOver = false;
    });
    widget.onScore(0);
    _timer = Timer.periodic(const Duration(milliseconds: 165), (_) => _tick());
    _quotaTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      await ref.read(focusGuardProvider.notifier).addGameSecondsUsed(5);
      final check = ref.read(focusGuardProvider.notifier).evaluateLaunch(
            'smarter:snake',
            label: 'Snake',
          );
      if (check.blocked && mounted) {
        _timer?.cancel();
        _quotaTimer?.cancel();
        setState(() {
          _started = false;
          _gameOver = false;
        });
      }
    });
  }

  void _tick() {
    if (!mounted || !_started || _gameOver) return;
    final head = _snake.first;
    final next = (head.$1 + _dir.$1, head.$2 + _dir.$2);
    if (next.$1 < 0 ||
        next.$1 >= _gridSize ||
        next.$2 < 0 ||
        next.$2 >= _gridSize ||
        _snake.contains(next)) {
      setState(() => _gameOver = true);
      _timer?.cancel();
      _quotaTimer?.cancel();
      return;
    }
    setState(() {
      final grown = [next, ..._snake];
      if (next == _food) {
        _score += 1;
        widget.onScore(_score);
        _snake = grown;
        _food = _spawnFood(grown);
      } else {
        grown.removeLast();
        _snake = grown;
      }
    });
  }

  (int, int) _spawnFood(List<(int, int)> occupied) {
    for (var i = 0; i < 64; i++) {
      final candidate = (_rng.nextInt(_gridSize), _rng.nextInt(_gridSize));
      if (!occupied.contains(candidate)) return candidate;
    }
    return (1, 1);
  }

  void _turn(int dx, int dy) {
    if (!_started || _gameOver) return;
    if (_dir.$1 + dx == 0 && _dir.$2 + dy == 0) return;
    _dir = (dx, dy);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _quotaTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final guard = ref.watch(focusGuardProvider);
    final decision = ref.read(focusGuardProvider.notifier).evaluateLaunch(
          'smarter:snake',
          label: 'Snake',
        );
    const keypad = [
      [('1', ''), ('2', 'UP'), ('3', '')],
      [('4', 'LEFT'), ('5', 'START'), ('6', 'RIGHT')],
      [('7', ''), ('8', 'DOWN'), ('9', '')],
      [('*', ''), ('0', ''), ('#', '')],
    ];

    if (decision.blocked) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Container(
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 2)),
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(decision.headline, style: spPixel(p.ink, 13)),
              const SizedBox(height: 12),
              Text(
                decision.detail,
                textAlign: TextAlign.center,
                style: spMono(p.muted, 13),
              ),
              const SizedBox(height: 20),
              _RetroBtn(
                palette: p,
                label: 'ASK ANCHOR AI',
                inverted: true,
                onTap: () {
                  Navigator.pop(context);
                  context.go(Routes.aiCoach);
                },
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Column(
        children: [
          if (guard.gameDailyLimitMinutes > 0 || guard.gameWeekendsOnly)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                guard.gameDailyLimitMinutes > 0
                    ? 'GAME TIMER: ${decision.remainingGameMinutes ?? guard.gameDailyLimitMinutes}m LEFT'
                    : 'WEEKEND ACCESS ACTIVE',
                style: spPixel(p.muted, 9.5),
              ),
            ),
          Expanded(
            flex: 6,
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: p.bg,
                  border: Border.all(color: p.ink, width: 2),
                ),
                child: Stack(
                  children: [
                    GridView.builder(
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: _gridSize,
                      ),
                      itemCount: _gridSize * _gridSize,
                      itemBuilder: (_, idx) {
                        final x = idx % _gridSize;
                        final y = idx ~/ _gridSize;
                        final isSnake = _snake.contains((x, y));
                        final isFood = _food == (x, y);
                        return Container(
                          margin: const EdgeInsets.all(0.8),
                          color: isSnake || isFood ? p.ink : Colors.transparent,
                        );
                      },
                    ),
                    if (!_started || _gameOver)
                      Center(
                        child: InkWell(
                          onTap: _startOrRestart,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 10),
                            color: p.ink,
                            child: Text(
                              _gameOver
                                  ? 'Game over · Press 5'
                                  : 'Press 5 to start',
                              style: spMono(p.bg, 14, weight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            flex: 4,
            child: Column(
              children: keypad.map((row) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: row.map((cell) {
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: InkWell(
                              onTap: () {
                                switch (cell.$1) {
                                  case '2':
                                    _turn(0, -1);
                                  case '4':
                                    _turn(-1, 0);
                                  case '6':
                                    _turn(1, 0);
                                  case '8':
                                    _turn(0, 1);
                                  case '5':
                                    _startOrRestart();
                                }
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border.all(color: p.ink, width: 1.6),
                                ),
                                alignment: Alignment.center,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(cell.$1, style: spPixel(p.ink, 17)),
                                    if (cell.$2.isNotEmpty)
                                      Text(cell.$2, style: spPixel(p.muted, 8)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _RetroCalculator extends StatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroCalculator({required this.palette});

  @override
  State<_RetroCalculator> createState() => _RetroCalculatorState();
}

class _RetroCalculatorState extends State<_RetroCalculator> {
  String _lastSum = '';
  String _display = '0';
  double? _acc;
  String? _op;
  bool _freshInput = true;

  void _press(String key) {
    setState(() {
      if (key == 'C') {
        _display = '0';
        _lastSum = '';
        _acc = null;
        _op = null;
        _freshInput = true;
        return;
      }
      if (key == 'DEL') {
        if (!_freshInput && _display.length > 1) {
          _display = _display.substring(0, _display.length - 1);
        } else {
          _display = '0';
          _freshInput = true;
        }
        return;
      }
      if (['+', '-', '×', '÷'].contains(key)) {
        final val = double.tryParse(_display) ?? 0;
        if (_acc != null && _op != null && !_freshInput) {
          _acc = _eval(_acc!, val, _op!);
          _display = _fmt(_acc!);
        } else {
          _acc = val;
        }
        _op = key;
        _lastSum = '${_fmt(_acc!)} $key';
        _freshInput = true;
        return;
      }
      if (key == '=') {
        if (_acc != null && _op != null) {
          final val = double.tryParse(_display) ?? 0;
          _lastSum = '${_fmt(_acc!)} $_op ${_fmt(val)} =';
          _display = _fmt(_eval(_acc!, val, _op!));
          _acc = null;
          _op = null;
          _freshInput = true;
        }
        return;
      }
      if (key == '.') {
        if (_freshInput) {
          _display = '0.';
          _freshInput = false;
        } else if (!_display.contains('.')) {
          _display += '.';
        }
        return;
      }
      if (_freshInput || _display == '0') {
        _display = key;
        _freshInput = false;
      } else if (_display.length < 12) {
        _display += key;
      }
    });
  }

  double _eval(double a, double b, String op) => switch (op) {
        '+' => a + b,
        '-' => a - b,
        '×' => a * b,
        '÷' => b == 0 ? 0 : a / b,
        _ => b,
      };

  String _fmt(double n) {
    if (n.isNaN || n.isInfinite) return 'ERR';
    if (n == n.roundToDouble()) return n.toInt().toString();
    return n.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    const keys = [
      ['C', 'DEL', '÷', '×'],
      ['7', '8', '9', '-'],
      ['4', '5', '6', '+'],
      ['1', '2', '3', '='],
      ['0', '.', '00', '='],
    ];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(border: Border.all(color: p.ink, width: 2)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_lastSum.isEmpty ? 'READY' : _lastSum, style: spMono(p.muted, 13)),
                const SizedBox(height: 6),
                Text(_display,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: spMono(p.ink, 36, weight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Column(
              children: keys.map((row) {
                return Expanded(
                  child: Row(
                    children: row.map((label) {
                      final invert = label == '=';
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: InkWell(
                            onTap: () => _press(label),
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: invert ? p.ink : p.bg,
                                border: Border.all(color: p.ink, width: 1.6),
                              ),
                              child: Text(
                                label,
                                style: spPixel(invert ? p.bg : p.ink, 16),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _RetroTimerStopwatch extends StatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroTimerStopwatch({required this.palette});

  @override
  State<_RetroTimerStopwatch> createState() => _RetroTimerStopwatchState();
}

class _RetroTimerStopwatchState extends State<_RetroTimerStopwatch> {
  Timer? _swTimer;
  Timer? _cdTimer;
  int _countdownPresetSec = 300;
  int _countdownLeftSec = 300;
  bool _countdownRunning = false;
  int _stopwatchMs = 0;
  bool _stopwatchRunning = false;

  void _toggleCountdown() {
    setState(() {
      _countdownRunning = !_countdownRunning;
      _cdTimer?.cancel();
      if (_countdownRunning) {
        _cdTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() {
            if (_countdownLeftSec > 0) {
              _countdownLeftSec--;
            } else {
              _countdownRunning = false;
              _cdTimer?.cancel();
            }
          });
        });
      }
    });
  }

  void _toggleStopwatch() {
    setState(() {
      _stopwatchRunning = !_stopwatchRunning;
      _swTimer?.cancel();
      if (_stopwatchRunning) {
        _swTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (mounted) setState(() => _stopwatchMs += 100);
        });
      }
    });
  }

  @override
  void dispose() {
    _cdTimer?.cancel();
    _swTimer?.cancel();
    super.dispose();
  }

  String _fmtSec(int sec) =>
      '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _LcdPanel(
          palette: p,
          title: 'COUNTDOWN',
          child: Column(
            children: [
              Text(_fmtSec(_countdownLeftSec),
                  style: spMono(p.ink, 42, weight: FontWeight.w700)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                children: [60, 300, 900, 1500].map((sec) {
                  return InkWell(
                    onTap: () => setState(() {
                      _countdownRunning = false;
                      _cdTimer?.cancel();
                      _countdownPresetSec = sec;
                      _countdownLeftSec = sec;
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: _countdownPresetSec == sec ? p.ink : p.bg,
                        border: Border.all(color: p.ink),
                      ),
                      child: Text(
                        '${sec ~/ 60}M',
                        style: spPixel(
                            _countdownPresetSec == sec ? p.bg : p.ink, 11),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _RetroBtn(
                      palette: p,
                      label: _countdownRunning ? 'PAUSE' : 'START',
                      inverted: true,
                      onTap: _toggleCountdown,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _RetroBtn(
                      palette: p,
                      label: 'RESET',
                      onTap: () => setState(() {
                        _countdownRunning = false;
                        _cdTimer?.cancel();
                        _countdownLeftSec = _countdownPresetSec;
                      }),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _LcdPanel(
          palette: p,
          title: 'STOPWATCH',
          child: Column(
            children: [
              Text(
                '${_fmtSec(_stopwatchMs ~/ 1000)}.${(_stopwatchMs % 1000) ~/ 100}',
                style: spMono(p.ink, 38, weight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _RetroBtn(
                      palette: p,
                      label: _stopwatchRunning ? 'STOP' : 'START',
                      inverted: true,
                      onTap: _toggleStopwatch,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _RetroBtn(
                      palette: p,
                      label: 'RESET',
                      onTap: () => setState(() {
                        _stopwatchRunning = false;
                        _swTimer?.cancel();
                        _stopwatchMs = 0;
                      }),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RetroConverter extends StatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroConverter({required this.palette});

  @override
  State<_RetroConverter> createState() => _RetroConverterState();
}

class _RetroConverterState extends State<_RetroConverter> {
  String _category = 'DIST';
  double _input = 1.0;
  final _ctrl = TextEditingController(text: '1');

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<(String, String)> get _results => switch (_category) {
        'DIST' => [
            ('Kilometers', _input.toStringAsFixed(2)),
            ('Miles', (_input * 0.621371).toStringAsFixed(2)),
            ('Meters', (_input * 1000).toStringAsFixed(0)),
            ('Feet', (_input * 3280.84).toStringAsFixed(1)),
          ],
        'WEIGHT' => [
            ('Kilograms', _input.toStringAsFixed(2)),
            ('Pounds', (_input * 2.20462).toStringAsFixed(2)),
            ('Grams', (_input * 1000).toStringAsFixed(0)),
          ],
        'TEMP' => [
            ('Celsius °C', _input.toStringAsFixed(1)),
            ('Fahrenheit °F', ((_input * 9 / 5) + 32).toStringAsFixed(1)),
            ('Kelvin K', (_input + 273.15).toStringAsFixed(1)),
          ],
        'FX' => [
            ('USD \$', _input.toStringAsFixed(2)),
            ('INR ₹', (_input * 84.5).toStringAsFixed(2)),
            ('EUR €', (_input * 0.92).toStringAsFixed(2)),
            ('GBP £', (_input * 0.79).toStringAsFixed(2)),
          ],
        _ => const [],
      };

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: ['DIST', 'WEIGHT', 'TEMP', 'FX'].map((c) {
            final active = _category == c;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: _RetroBtn(
                  palette: p,
                  label: c,
                  inverted: active,
                  onTap: () => setState(() => _category = c),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: spMono(p.ink, 18),
          decoration: InputDecoration(
            labelText: 'VALUE',
            labelStyle: spPixel(p.muted, 10),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.ink, width: 1.8),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.ink, width: 2.2),
            ),
          ),
          onChanged: (v) =>
              setState(() => _input = double.tryParse(v.trim()) ?? 0.0),
        ),
        const SizedBox(height: 12),
        _LcdPanel(
          palette: p,
          title: 'CONVERSION',
          child: Column(
            children: _results
                .map((r) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Text(r.$1, style: spMono(p.muted, 13)),
                          const Spacer(),
                          Text(r.$2, style: spMono(p.ink, 15, weight: FontWeight.w700)),
                        ],
                      ),
                    ))
                .toList(),
          ),
        ),
      ],
    );
  }
}

class _RetroChecklistView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroChecklistView({required this.palette});

  @override
  ConsumerState<_RetroChecklistView> createState() =>
      _RetroChecklistViewState();
}

class _RetroChecklistViewState extends ConsumerState<_RetroChecklistView> {
  final _todoCtrl = TextEditingController();

  @override
  void dispose() {
    _todoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final state = ref.watch(smarterPhoneProvider);
    final ctrl = ref.read(smarterPhoneProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _todoCtrl,
                style: spMono(p.ink, 14),
                decoration: InputDecoration(
                  hintText: 'Add habit or checklist item...',
                  hintStyle: spMono(p.muted, 12),
                  isDense: true,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: p.ink, width: 1.6),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: p.ink, width: 2),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _RetroBtn(
              palette: p,
              label: 'ADD',
              inverted: true,
              onTap: () {
                ctrl.addChecklistItem(_todoCtrl.text);
                _todoCtrl.clear();
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        _LcdPanel(
          palette: p,
          title: 'ITEMS (${state.checklist.where((c) => c.done).length} of ${state.checklist.length})',
          child: Column(
            children: state.checklist
                .map((item) => InkWell(
                      onTap: () => ctrl.toggleChecklistItem(item.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: item.done ? p.ink : p.bg,
                                border: Border.all(color: p.ink, width: 1.6),
                              ),
                              alignment: Alignment.center,
                              child: item.done
                                  ? Icon(Icons.check, color: p.bg, size: 13)
                                  : null,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                item.title,
                                style: spMono(
                                  item.done ? p.muted : p.ink,
                                  14,
                                  decoration: item.done
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: () => ctrl.removeChecklistItem(item.id),
                              child: Text('×', style: spMono(p.muted, 18)),
                            ),
                          ],
                        ),
                      ),
                    ))
                .toList(),
          ),
        ),
      ],
    );
  }
}

class _RetroNotesView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroNotesView({required this.palette});

  @override
  ConsumerState<_RetroNotesView> createState() => _RetroNotesViewState();
}

class _RetroNotesViewState extends ConsumerState<_RetroNotesView> {
  final _noteCtrl = TextEditingController();

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final state = ref.watch(smarterPhoneProvider);
    final ctrl = ref.read(smarterPhoneProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _noteCtrl,
          maxLines: 4,
          style: spMono(p.ink, 14),
          decoration: InputDecoration(
            hintText: 'Write a note (indexed by first line)...',
            hintStyle: spMono(p.muted, 12),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.ink, width: 1.8),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.ink, width: 2.2),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: _RetroBtn(
            palette: p,
            label: 'SAVE NOTE',
            inverted: true,
            onTap: () {
              ctrl.upsertNote(_noteCtrl.text);
              _noteCtrl.clear();
            },
          ),
        ),
        const SizedBox(height: 14),
        ...state.notes.map((n) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.5)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(n.firstLine,
                            style: spMono(p.ink, 14, weight: FontWeight.w700)),
                        if (n.text.contains('\n')) ...[
                          const SizedBox(height: 4),
                          Text(n.text,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: spMono(p.muted, 12)),
                        ],
                      ],
                    ),
                  ),
                  InkWell(
                    onTap: () => ctrl.deleteNote(n.id),
                    child: Text('DEL', style: spPixel(p.muted, 10)),
                  ),
                ],
              ),
            )),
      ],
    );
  }
}

class _RetroDaysView extends ConsumerWidget {
  final SmarterPhonePalette palette;
  const _RetroDaysView({required this.palette});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = palette;
    final journey = ref.watch(journeyConfigProvider).valueOrNull;
    final tasks = ref.watch(activeTasksProvider).valueOrNull ?? const [];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _LcdPanel(
          palette: p,
          title: 'MAIN COUNTDOWN',
          child: Row(
            children: [
              Text('${journey?.daysRemaining ?? 365}D',
                  style: spMono(p.ink, 34, weight: FontWeight.w700)),
              const SizedBox(width: 14),
              Expanded(
                child: Text(journey?.label ?? 'INDEPENDENCE CLOCK',
                    style: spMono(p.ink, 14)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _LcdPanel(
          palette: p,
          title: 'DEADLINES',
          child: tasks.isEmpty
              ? Text('No pending tasks.', style: spMono(p.muted, 13))
              : Column(
                  children: tasks.take(8).map((t) {
                    final due = t.dueDate == null
                        ? '--'
                        : '${calendarDaysBetween(DateTime.now(), t.dueDate!)}d';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: spMono(p.ink, 13)),
                          ),
                          Text(due, style: spMono(p.ink, 13, weight: FontWeight.w700)),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }
}

class _LcdPanel extends StatelessWidget {
  final SmarterPhonePalette palette;
  final String title;
  final Widget child;

  const _LcdPanel({
    required this.palette,
    required this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: palette.ink, width: 1.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: spPixel(palette.muted, 10.5)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _RetroNotificationsView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroNotificationsView({required this.palette});

  @override
  ConsumerState<_RetroNotificationsView> createState() =>
      _RetroNotificationsViewState();
}

class _RetroNotificationsViewState
    extends ConsumerState<_RetroNotificationsView> {
  bool _waOnly = false;
  bool _summarizing = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref.read(notificationFeedProvider.notifier).ensureListening();
      await ref.read(notificationFeedProvider.notifier).markAllRead();
    });
  }

  Future<void> _summarizeWhatsapp() async {
    setState(() {
      _summarizing = true;
      _statusMsg = null;
    });
    final res = await ref
        .read(aiControlServiceProvider)
        .executeDirectUserCommand('summarize whatsapp', ref);
    if (mounted) {
      setState(() {
        _summarizing = false;
        _statusMsg = res.isNotEmpty ? res.join(' · ') : 'Checked WhatsApp';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final feed = ref.watch(notificationFeedProvider);
    final list = _waOnly
        ? feed.items.where((i) => i.isWhatsapp).toList()
        : feed.items;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              border: Border.all(color: p.ink, width: 1.6),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'IST: ${formatIndiaTime12h(DateTime.now())}',
                        style: spPixel(p.ink, 10),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        feed.permissionGranted
                            ? '${feed.items.length} alerts · ${feed.whatsappCount} WhatsApp'
                            : 'Notification access needed',
                        style: spMono(p.muted, 11.5),
                      ),
                    ],
                  ),
                ),
                if (!feed.permissionGranted)
                  _RetroBtn(
                    palette: p,
                    label: 'GRANT',
                    inverted: true,
                    onTap: () async {
                      await WhatsappNotificationService.requestPermission();
                      await ref
                          .read(notificationFeedProvider.notifier)
                          .ensureListening();
                    },
                  )
                else
                  _RetroBtn(
                    palette: p,
                    label: _summarizing ? '...' : 'AI WA',
                    inverted: true,
                    onTap: _summarizing ? () {} : _summarizeWhatsapp,
                  ),
              ],
            ),
          ),
          if (_statusMsg != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(border: Border.all(color: p.ink)),
              child: Text(_statusMsg!, style: spMono(p.ink, 12)),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _RetroBtn(
                  palette: p,
                  label: 'ALL (${feed.items.length})',
                  inverted: !_waOnly,
                  onTap: () => setState(() => _waOnly = false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _RetroBtn(
                  palette: p,
                  label: 'WHATSAPP (${feed.whatsappCount})',
                  inverted: _waOnly,
                  onTap: () => setState(() => _waOnly = true),
                ),
              ),
              const SizedBox(width: 8),
              _RetroBtn(
                palette: p,
                label: 'DIGEST',
                onTap: () {
                  Navigator.pop(context);
                  context.go(Routes.whatsappDigest);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text(
                      feed.permissionGranted
                          ? 'No notifications captured yet.'
                          : 'Tap GRANT above to read live WhatsApp & app alerts.',
                      textAlign: TextAlign.center,
                      style: spMono(p.muted, 13),
                    ),
                  )
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: DottedRule(color: p.rule, thickness: 1),
                    ),
                    itemBuilder: (_, idx) {
                      final n = list[idx];
                      return InkWell(
                        onTap: () async {
                          final decision = ref
                              .read(focusGuardProvider.notifier)
                              .evaluateLaunch(n.packageName, label: n.appLabel);
                          if (decision.blocked) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(decision.headline)),
                              );
                            }
                            return;
                          }
                          await ref
                              .read(notificationFeedProvider.notifier)
                              .markAllRead();
                          final ok = await LauncherService.instance
                              .launchApp(n.packageName);
                          if (!ok && n.isWhatsapp && context.mounted) {
                            Navigator.pop(context);
                            context.go(Routes.whatsappDigest);
                          } else if (!ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text('Could not open ${n.appLabel}')),
                            );
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    color: n.isWhatsapp ? p.ink : p.bgAlt,
                                    child: Text(
                                      n.appLabel.toUpperCase(),
                                      style: spPixel(
                                          n.isWhatsapp ? p.bg : p.ink, 8.5),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      n.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: spMono(p.ink, 13,
                                          weight: FontWeight.w600),
                                    ),
                                  ),
                                  Text(
                                    '${formatIndiaTime12h(n.timestamp, includeSuffix: false)} ▸',
                                    style: spMono(p.muted, 11.5),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                n.content,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: spMono(p.muted, 12.5),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _RetroMcpGeminiView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroMcpGeminiView({required this.palette});

  @override
  ConsumerState<_RetroMcpGeminiView> createState() =>
      _RetroMcpGeminiViewState();
}

class _RetroMcpGeminiViewState extends ConsumerState<_RetroMcpGeminiView> {
  final _geminiPromptCtrl = TextEditingController();
  late final TextEditingController _mcpUrlCtrl;
  String? _toolOutput;

  @override
  void initState() {
    super.initState();
    _mcpUrlCtrl = TextEditingController(
      text: ref.read(mcpBridgeProvider).externalMcpUrl,
    );
  }

  @override
  void dispose() {
    _geminiPromptCtrl.dispose();
    _mcpUrlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final mcp = ref.watch(mcpBridgeProvider);
    final mcpCtrl = ref.read(mcpBridgeProvider.notifier);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('LOCAL MCP SERVER', style: spPixel(p.ink, 10)),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    color: mcp.serverRunning ? p.ink : p.rule,
                    child: Text(
                      mcp.serverRunning ? 'ONLINE' : 'OFFLINE',
                      style: spPixel(p.bg, 8.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${mcp.localEndpoint} · ${McpBridgeController.builtInTools.length} tools · ${mcp.requestCount} calls',
                style: spMono(p.muted, 12),
              ),
              if (mcp.lastCalledTool != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Last call: ${mcp.lastCalledTool}',
                      style: spMono(p.ink, 11.5)),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _RetroBtn(
                      palette: p,
                      label: mcp.serverRunning ? 'STOP SERVER' : 'START SERVER',
                      inverted: !mcp.serverRunning,
                      onTap: () => mcp.serverRunning
                          ? mcpCtrl.stopServer()
                          : mcpCtrl.startServer(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _RetroBtn(
                    palette: p,
                    label: 'COPY URL',
                    onTap: () async {
                      await Clipboard.setData(
                          ClipboardData(text: mcp.localEndpoint));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Copied ${mcp.localEndpoint}')),
                        );
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: McpBridgeController.builtInTools.map((t) {
                  return InkWell(
                    onTap: () async {
                      final out = await mcpCtrl.invokeLocalTool(t.name, const {});
                      setState(() => _toolOutput = '${t.name} -> $out');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                          border: Border.all(color: p.ink, width: 1.2)),
                      child: Text(t.name, style: spMono(p.ink, 11)),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('GOOGLE GEMINI APP BRIDGE', style: spPixel(p.ink, 10)),
                  const Spacer(),
                  Text(
                    mcp.geminiAppInstalled ? 'INSTALLED' : 'WEB FALLBACK',
                    style: spPixel(p.muted, 8.5),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _geminiPromptCtrl,
                style: spMono(p.ink, 13),
                maxLines: 2,
                decoration: InputDecoration(
                  hintText: 'Ask Gemini with live MCP tasks, IST & BGMI stats...',
                  hintStyle: spMono(p.muted, 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: p.ink, width: 1.4),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: p.ink, width: 1.8),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _RetroBtn(
                palette: p,
                label: 'SEND LIVE MCP CONTEXT TO GEMINI APP',
                inverted: true,
                onTap: () async {
                  final ok = await mcpCtrl
                      .askGeminiAppWithLiveContext(_geminiPromptCtrl.text);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Could not open Gemini')),
                    );
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('EXTERNAL MCP CLIENT (HTTP JSON-RPC)',
                  style: spPixel(p.ink, 9.5)),
              const SizedBox(height: 8),
              TextField(
                controller: _mcpUrlCtrl,
                style: spMono(p.ink, 12.5),
                decoration: InputDecoration(
                  hintText: 'http://127.0.0.1:8080/mcp',
                  hintStyle: spMono(p.muted, 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: p.ink, width: 1.4),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: p.ink, width: 1.8),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _RetroBtn(
                palette: p,
                label: mcp.externalConnected ? 'RECONNECT MCP' : 'CONNECT MCP',
                onTap: () => mcpCtrl.connectExternalMcp(_mcpUrlCtrl.text),
              ),
              if (mcp.externalStatusMessage != null) ...[
                const SizedBox(height: 8),
                Text(mcp.externalStatusMessage!, style: spMono(p.muted, 11.5)),
              ],
              if (mcp.externalTools.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: mcp.externalTools.map((t) {
                    return InkWell(
                      onTap: () async {
                        final res = await mcpCtrl.callExternalTool(t.name);
                        setState(() => _toolOutput = res);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        color: p.ink,
                        child: Text(t.name, style: spMono(p.bg, 11)),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
        if (_toolOutput != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(border: Border.all(color: p.ink)),
            child: Text(_toolOutput!, style: spMono(p.ink, 11.5)),
          ),
        ],
      ],
    );
  }
}

class _RetroOptimizerView extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroOptimizerView({required this.palette});

  @override
  ConsumerState<_RetroOptimizerView> createState() =>
      _RetroOptimizerViewState();
}

class _RetroOptimizerViewState extends ConsumerState<_RetroOptimizerView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(phoneOptimizerProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final opt = ref.watch(phoneOptimizerProvider);
    final optCtrl = ref.read(phoneOptimizerProvider.notifier);
    final sp = ref.watch(smarterPhoneProvider);
    final spCtrl = ref.read(smarterPhoneProvider.notifier);
    final screenMins = ref.watch(todayScreenTimeProvider).valueOrNull ?? 0;
    final bgmiMins = ref.watch(todayBgmiMinutesProvider).valueOrNull ?? 0;
    final gameMins = ref.watch(todayGameMinutesProvider).valueOrNull ?? 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('BLACK & WHITE · FULL PHONE', style: spPixel(p.ink, 10)),
              const SizedBox(height: 8),
              _RetroBtn(
                palette: p,
                label: sp.noColorMode
                    ? 'FULL-PHONE B&W MODE: ON (TAP FOR COLOUR)'
                    : 'TURN FULL PHONE BLACK & WHITE NOW',
                inverted: sp.noColorMode,
                onTap: () async {
                  final next = !sp.noColorMode;
                  await spCtrl.setNoColorMode(next);
                  final res = await LauncherService.instance.setSystemGrayscale(next);
                  await optCtrl.refresh();
                  if (next && res['permissionGranted'] != true && context.mounted) {
                    await LauncherService.instance
                        .openOptimizationSetting('grayscale');
                  }
                },
              ),
              const SizedBox(height: 8),
              _OptSettingRow(
                p: p,
                title: opt.systemGrayscaleEnabled
                    ? 'Android System Grayscale: ON (All Apps B&W)'
                    : (opt.writeSecureSettingsGranted
                        ? 'Auto System Grayscale Ready (Tap for Accessibility)'
                        : 'Open Android Color Correction -> Grayscale'),
                onTap: () => LauncherService.instance
                    .openOptimizationSetting('grayscale'),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('LIVE SYSTEM DIAGNOSTIC', style: spPixel(p.ink, 10)),
                  const Spacer(),
                  InkWell(
                    onTap: () => optCtrl.refresh(),
                    child: Text('REFRESH ▸', style: spPixel(p.muted, 9)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'RAM FREE: ${opt.freeRamMb} MB / ${opt.totalRamMb} MB (${100 - opt.ramUsedPercent}% free)',
                style: spMono(p.ink, 12.5, weight: FontWeight.w600),
              ),
              Text(
                'STORAGE: ${opt.freeStorageGb} GB / ${opt.totalStorageGb} GB free · TEMP: ${opt.batteryTempC.toStringAsFixed(1)}°C',
                style: spMono(p.muted, 12),
              ),
              Text(
                'SCREEN: ${screenMins}m · BGMI: ${bgmiMins}m · ALL GAMES: ${gameMins}m',
                style: spMono(p.ink, 12),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(8),
                color: p.bgAlt,
                child: Text(opt.gamingHealthNote, style: spMono(p.ink, 11.5)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('ONE-TAP OPTIMIZATION PROFILES', style: spPixel(p.muted, 9.5)),
        const SizedBox(height: 8),
        _RetroBtn(
          palette: p,
          label: 'BGMI MAX-FPS BOOST (BLOCK DISTRACTION SYNC)',
          inverted: opt.activePreset == 'bgmi_boost',
          onTap: () => optCtrl.applyPreset('bgmi_boost'),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _RetroBtn(
                palette: p,
                label: 'FOCUS BATTERY',
                inverted: opt.activePreset == 'focus_battery',
                onTap: () => optCtrl.applyPreset('focus_battery'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _RetroBtn(
                palette: p,
                label: 'TRIM CACHE',
                inverted: opt.activePreset == 'clean_cache',
                onTap: () => optCtrl.applyPreset('clean_cache'),
              ),
            ),
          ],
        ),
        if (opt.lastActionSummary != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            color: p.ink,
            child: Text(opt.lastActionSummary!, style: spMono(p.bg, 12)),
          ),
        ],
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: p.ink, width: 1.8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('NON-ROOT SYSTEM TWEAKS (ANDROID)',
                  style: spPixel(p.muted, 9.5)),
              const SizedBox(height: 8),
              _OptSettingRow(
                p: p,
                title: opt.bgmiInstalled
                    ? 'BGMI Battery -> Set Unrestricted'
                    : 'Anchor Battery -> Unrestricted',
                onTap: () => LauncherService.instance
                    .openOptimizationSetting('bgmi_battery'),
              ),
              _OptSettingRow(
                p: p,
                title: opt.powerSaveMode
                    ? 'Battery Saver ON (Tap to turn OFF for FPS)'
                    : 'Battery Saver Settings',
                onTap: () => LauncherService.instance
                    .openOptimizationSetting('battery_saver'),
              ),
              _OptSettingRow(
                p: p,
                title: 'Developer Options -> 0.5x Animation Scale',
                onTap: () => LauncherService.instance
                    .openOptimizationSetting('developer_options'),
              ),
              _OptSettingRow(
                p: p,
                title: 'Ignore Battery Optimizations List',
                onTap: () => LauncherService.instance
                    .openOptimizationSetting('battery_optimization'),
              ),
              _OptSettingRow(
                p: p,
                title: 'Storage Manager -> Clear App Caches',
                onTap: () =>
                    LauncherService.instance.openOptimizationSetting('storage'),
              ),
              const SizedBox(height: 8),
              Text(
                'BGMI FPS CHECKLIST: Graphics = Smooth · FPS = Extreme/90 · Auto-Adjust = OFF · Lock BGMI in Recents.',
                style: spMono(p.muted, 11.5),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OptSettingRow extends StatelessWidget {
  final SmarterPhonePalette p;
  final String title;
  final VoidCallback onTap;
  const _OptSettingRow({
    required this.p,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(child: Text(title, style: spMono(p.ink, 12.5))),
            Text('OPEN ▸', style: spPixel(p.muted, 8.5)),
          ],
        ),
      ),
    );
  }
}

class _RetroBtn extends StatelessWidget {
  final SmarterPhonePalette palette;
  final String label;
  final VoidCallback onTap;
  final bool inverted;

  const _RetroBtn({
    required this.palette,
    required this.label,
    required this.onTap,
    this.inverted = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: inverted ? palette.ink : palette.bg,
          border: Border.all(color: palette.ink, width: 1.6),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: spPixel(inverted ? palette.bg : palette.ink, 11),
        ),
      ),
    );
  }
}
