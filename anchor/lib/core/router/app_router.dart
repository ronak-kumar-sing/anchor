import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../modules/ai_coach/ai_coach_screen.dart';
import '../../modules/independence_clock/independence_clock_screen.dart';
import '../../modules/independence_clock/wallpaper_screen.dart';
import '../../modules/independence_clock/widgets_screen.dart';
import '../../modules/life_progress/life_progress_screen.dart';
import '../../modules/morning_brief/morning_brief_screen.dart';
import '../../modules/placement_tracker/placement_tracker_screen.dart';
import '../../modules/screen_mirror/screen_mirror_screen.dart';
import '../../modules/settings/settings_screen.dart';
import '../../modules/smarterphone/smarterphone_launcher_screen.dart';
import '../../modules/task_center/task_center_screen.dart';
import '../../modules/whatsapp_digest/whatsapp_digest_screen.dart';
import '../widgets/main_shell.dart';

/// Route names for type-safe navigation
class Routes {
  Routes._();

  static const String morningBrief = '/';
  static const String independenceClock = '/clock';
  static const String screenMirror = '/screen';
  static const String taskCenter = '/tasks';
  static const String lifeProgress = '/progress';
  static const String aiCoach = '/coach';
  static const String whatsappDigest = '/whatsapp';
  static const String placementTracker = '/placement';
  static const String settings = '/settings';
  static const String widgets = '/widgets';
  static const String wallpaper = '/wallpaper';
  static const String smarterPhone = '/phone';
}

/// GoRouter configuration for Anchor.
/// All top-level modules and utility screens stay inside [ShellRoute] so
/// desktop navigation remains persistent across every page.
final GoRouter appRouter = GoRouter(
  initialLocation: Routes.morningBrief,
  debugLogDiagnostics: false,
  routes: [
    GoRoute(
      path: Routes.smarterPhone,
      name: 'smarterPhone',
      pageBuilder: (context, state) =>
          _buildPage(state, const SmarterPhoneLauncherScreen()),
    ),
    ShellRoute(
      builder: (context, state, child) => MainShell(child: child),
      routes: [
        GoRoute(
          path: Routes.morningBrief,
          name: 'morningBrief',
          pageBuilder: (context, state) =>
              _buildPage(state, const MorningBriefScreen()),
        ),
        GoRoute(
          path: Routes.lifeProgress,
          name: 'lifeProgress',
          pageBuilder: (context, state) =>
              _buildPage(state, const LifeProgressScreen()),
        ),
        GoRoute(
          path: Routes.independenceClock,
          name: 'independenceClock',
          pageBuilder: (context, state) =>
              _buildPage(state, const IndependenceClockScreen()),
        ),
        GoRoute(
          path: Routes.screenMirror,
          name: 'screenMirror',
          pageBuilder: (context, state) =>
              _buildPage(state, const ScreenMirrorScreen()),
        ),
        GoRoute(
          path: Routes.taskCenter,
          name: 'taskCenter',
          pageBuilder: (context, state) =>
              _buildPage(state, const TaskCenterScreen()),
        ),
        GoRoute(
          path: Routes.aiCoach,
          name: 'aiCoach',
          pageBuilder: (context, state) =>
              _buildPage(state, const AICoachScreen()),
        ),
        GoRoute(
          path: Routes.whatsappDigest,
          name: 'whatsappDigest',
          pageBuilder: (context, state) =>
              _buildPage(state, const WhatsappDigestScreen()),
        ),
        GoRoute(
          path: Routes.placementTracker,
          name: 'placementTracker',
          pageBuilder: (context, state) =>
              _buildPage(state, const PlacementTrackerScreen()),
        ),
        GoRoute(
          path: Routes.settings,
          name: 'settings',
          pageBuilder: (context, state) =>
              _buildPage(state, const SettingsScreen()),
        ),
        GoRoute(
          path: Routes.widgets,
          name: 'widgets',
          pageBuilder: (context, state) =>
              _buildPage(state, const WidgetsScreen()),
        ),
        GoRoute(
          path: Routes.wallpaper,
          name: 'wallpaper',
          pageBuilder: (context, state) =>
              _buildPage(state, const WallpaperScreen()),
        ),
      ],
    ),
  ],
);

/// Builds a page with smooth cross-fade transition.
Page<dynamic> _buildPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 160),
    transitionsBuilder: (context, animation, secondaryAnimation, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}
