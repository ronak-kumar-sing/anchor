import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../design/anchor_theme.dart';
import '../responsive/responsive_breakpoints.dart';
import 'desktop_nav_rail.dart';
import 'desktop_window_chrome.dart';

/// Primary daily rhythm items shown in the Desktop rail and primary mobile tabs.
const List<DesktopNavItem> kAnchorPrimaryNavItems = [
  DesktopNavItem(
    icon: Icons.wb_sunny_rounded,
    label: 'Brief',
    route: '/',
  ),
  DesktopNavItem(
    icon: Icons.checklist_rounded,
    label: 'Tasks',
    route: '/tasks',
  ),
  DesktopNavItem(
    icon: Icons.insights_rounded,
    label: 'Progress',
    route: '/progress',
  ),
  DesktopNavItem(
    icon: Icons.timelapse_rounded,
    label: 'Clock',
    route: '/clock',
  ),
  DesktopNavItem(
    icon: Icons.auto_awesome_rounded,
    label: 'AI Coach',
    route: '/coach',
  ),
];

/// Secondary tools & intel modules shown in Desktop rail and Mobile "More" drawer.
const List<DesktopNavItem> kAnchorSecondaryNavItems = [
  DesktopNavItem(
    icon: Icons.chat_bubble_outline_rounded,
    label: 'WhatsApp',
    route: '/whatsapp',
  ),
  DesktopNavItem(
    icon: Icons.monitor_heart_outlined,
    label: 'Screen Mirror',
    route: '/screen',
  ),
  DesktopNavItem(
    icon: Icons.work_outline_rounded,
    label: 'Placements',
    route: '/placement',
  ),
];

/// Backward-compat alias for callers referencing kAnchorNavItems.
const List<DesktopNavItem> kAnchorNavItems = kAnchorPrimaryNavItems;

/// Routes on mobile where the bottom floating pill should hide so action bars
/// or back navigation remain unobstructed.
const Set<String> _kMobileHideNavRoutes = {
  '/settings',
  '/widgets',
  '/wallpaper',
};

/// Anchor MainShell — responsive wrapper for mobile and desktop layouts.
class MainShell extends StatelessWidget {
  final Widget child;
  const MainShell({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final path = GoRouterState.of(context).uri.path;

    return ResponsiveBuilder(
      mobile: (_) => _MobileShell(currentPath: path, child: child),
      tablet: (_) => _MobileShell(currentPath: path, child: child),
      desktop: (_) => _DesktopShell(currentPath: path, child: child),
    );
  }
}

// ─── Mobile Shell ──────────────────────────────────────────────────────────
class _MobileShell extends StatelessWidget {
  final String currentPath;
  final Widget child;

  const _MobileShell({required this.currentPath, required this.child});

  @override
  Widget build(BuildContext context) {
    final hideNav = _kMobileHideNavRoutes.contains(currentPath);

    return Scaffold(
      backgroundColor: AnchorTheme.background,
      extendBody: true,
      body: child,
      bottomNavigationBar:
          hideNav ? null : _FloatingNav(currentPath: currentPath),
    );
  }
}

// ─── Desktop Shell ─────────────────────────────────────────────────────────
class _DesktopShell extends StatelessWidget {
  final String currentPath;
  final Widget child;

  const _DesktopShell({required this.currentPath, required this.child});

  String _windowTitleFor(String path) {
    switch (path) {
      case '/':
        return 'Anchor — Morning Brief';
      case '/tasks':
        return 'Anchor — Task Command Center';
      case '/progress':
        return 'Anchor — Life Progress Board';
      case '/clock':
        return 'Anchor — Independence Clock';
      case '/coach':
        return 'Anchor — AI Daily Coach';
      case '/whatsapp':
        return 'Anchor — WhatsApp Digest';
      case '/screen':
        return 'Anchor — Screen Mirror';
      case '/placement':
        return 'Anchor — Placement Tracker';
      case '/widgets':
        return 'Anchor — Widgets';
      case '/wallpaper':
        return 'Anchor — Dynamic Wallpaper';
      case '/settings':
        return 'Anchor — Settings';
      default:
        return 'Anchor';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AnchorTheme.backgroundDeep,
      body: Row(
        children: [
          DesktopNavRail(
            primaryItems: kAnchorPrimaryNavItems,
            secondaryItems: kAnchorSecondaryNavItems,
            currentPath: currentPath,
            onSettingsTap: () => context.go('/settings'),
          ),
          Expanded(
            child: Column(
              children: [
                DesktopWindowChrome(title: _windowTitleFor(currentPath)),
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Mobile Floating Frosted Pill Nav ──────────────────────────────────────
class _FloatingNav extends StatelessWidget {
  final String currentPath;
  const _FloatingNav({required this.currentPath});

  @override
  Widget build(BuildContext context) {
    final mobilePrimary = kAnchorPrimaryNavItems.take(4).toList();
    final isMoreActive = currentPath == '/coach' ||
        currentPath == '/whatsapp' ||
        currentPath == '/screen' ||
        currentPath == '/placement' ||
        currentPath == '/widgets' ||
        currentPath == '/wallpaper' ||
        currentPath == '/settings';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AnchorTheme.navHorizMargin,
        0,
        AnchorTheme.navHorizMargin,
        AnchorTheme.navBottomOffset + MediaQuery.of(context).padding.bottom,
      ),
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AnchorTheme.radiusNav),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            height: 64,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AnchorTheme.cardBgHigh.withValues(alpha: 0.92),
                  AnchorTheme.cardFloat.withValues(alpha: 0.96),
                ],
              ),
              borderRadius: BorderRadius.circular(AnchorTheme.radiusNav),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                ...mobilePrimary.map(
                  (item) => _NavTile(
                    icon: item.icon,
                    label: item.label,
                    isActive: currentPath == item.route,
                    onTap: () => context.go(item.route),
                  ),
                ),
                _NavTile(
                  icon: Icons.apps_rounded,
                  label: 'More',
                  isActive: isMoreActive,
                  onTap: () => _openMoreModulesSheet(context, currentPath),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

void _openMoreModulesSheet(BuildContext context, String currentPath) {
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _MoreModulesSheet(currentPath: currentPath),
  );
}

class _MoreModulesSheet extends StatelessWidget {
  final String currentPath;
  const _MoreModulesSheet({required this.currentPath});

  @override
  Widget build(BuildContext context) {
    final items = [
      const _ModuleTileData(
        icon: Icons.phone_android_rounded,
        title: 'SmarterPhone Launcher',
        subtitle: 'Retro LCD minimalist phone mode & keypad gate',
        route: '/phone',
        color: Color(0xFFABB894),
      ),
      const _ModuleTileData(
        icon: Icons.auto_awesome_rounded,
        title: 'AI Daily Coach',
        subtitle: 'Personalized planning & advice',
        route: '/coach',
        color: AnchorTheme.accent,
      ),
      const _ModuleTileData(
        icon: Icons.chat_bubble_outline_rounded,
        title: 'WhatsApp Digest',
        subtitle: 'Group highlights & deadlines',
        route: '/whatsapp',
        color: Color(0xFF25D366),
      ),
      const _ModuleTileData(
        icon: Icons.monitor_heart_outlined,
        title: 'Screen Mirror',
        subtitle: 'Focus timer & screen awareness',
        route: '/screen',
        color: AnchorTheme.statusBlue,
      ),
      const _ModuleTileData(
        icon: Icons.work_outline_rounded,
        title: 'Placement Tracker',
        subtitle: 'Applications & interview pipeline',
        route: '/placement',
        color: AnchorTheme.statusOrange,
      ),
      const _ModuleTileData(
        icon: Icons.widgets_outlined,
        title: 'Widgets',
        subtitle: 'Home screen streak & tasks widgets',
        route: '/widgets',
        color: AnchorTheme.statusPurple,
      ),
      const _ModuleTileData(
        icon: Icons.wallpaper_rounded,
        title: 'Dynamic Wallpaper',
        subtitle: 'Auto-updating dot-grid wallpaper',
        route: '/wallpaper',
        color: AnchorTheme.statusGreen,
      ),
      const _ModuleTileData(
        icon: Icons.settings_outlined,
        title: 'Settings',
        subtitle: 'API keys, goal dates & preferences',
        route: '/settings',
        color: AnchorTheme.textSecondary,
      ),
    ];

    return Container(
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        24 + MediaQuery.of(context).padding.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Anchor Modules',
              style: AnchorTheme.display(20),
            ),
            const SizedBox(height: 4),
            Text(
              'Jump to any workspace tool',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AnchorTheme.textMuted,
              ),
            ),
            const SizedBox(height: 16),
            ...items.map((item) {
              final active = currentPath == item.route;
              return GestureDetector(
                onTap: () {
                  Navigator.pop(context);
                  if (item.route == '/settings' ||
                      item.route == '/widgets' ||
                      item.route == '/wallpaper') {
                    context.push(item.route);
                  } else {
                    context.go(item.route);
                  }
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: active
                        ? AnchorTheme.accent.withValues(alpha: 0.10)
                        : AnchorTheme.cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active
                          ? AnchorTheme.accent.withValues(alpha: 0.45)
                          : AnchorTheme.cardBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: item.color.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(item.icon, size: 19, color: item.color),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AnchorTheme.textPrimary,
                              ),
                            ),
                            Text(
                              item.subtitle,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AnchorTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: active ? AnchorTheme.accent : AnchorTheme.textMuted,
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _ModuleTileData {
  final IconData icon;
  final String title;
  final String subtitle;
  final String route;
  final Color color;

  const _ModuleTileData({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.route,
    required this.color,
  });
}

class _NavTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _NavTile({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 58,
        height: 64,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 21,
              color: isActive ? AnchorTheme.accent : AnchorTheme.textMuted,
            )
                .animate(target: isActive ? 1.0 : 0.0)
                .scale(
                  begin: const Offset(1.0, 1.0),
                  end: const Offset(1.12, 1.12),
                  duration: 120.ms,
                  curve: Curves.easeOut,
                ),
            const SizedBox(height: 3),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive ? AnchorTheme.accent : AnchorTheme.textMuted,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 3),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: isActive ? 14 : 0,
              height: 3,
              decoration: BoxDecoration(
                color: AnchorTheme.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
