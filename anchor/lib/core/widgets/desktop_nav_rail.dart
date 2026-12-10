import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../design/anchor_theme.dart';

/// Data class for a single desktop navigation item.
class DesktopNavItem {
  final IconData icon;
  final String label;
  final String route;

  const DesktopNavItem({
    required this.icon,
    required this.label,
    required this.route,
  });
}

/// Desktop side navigation rail custom-styled for Anchor's dark OLED obsidian UI.
class DesktopNavRail extends StatelessWidget {
  final List<DesktopNavItem> primaryItems;
  final List<DesktopNavItem> secondaryItems;
  final String currentPath;
  final VoidCallback? onSettingsTap;
  final double width;

  const DesktopNavRail({
    super.key,
    required this.primaryItems,
    this.secondaryItems = const [],
    required this.currentPath,
    this.onSettingsTap,
    this.width = 236,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: AnchorTheme.backgroundDeep,
        border: Border(
          right: BorderSide(color: AnchorTheme.cardBorder, width: 1),
        ),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Brand wordmark
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              child: GestureDetector(
                onTap: () => context.go('/'),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: AnchorTheme.accent,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(
                              color: AnchorTheme.accent.withValues(alpha: 0.25),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.anchor_rounded,
                          color: AnchorTheme.onAccent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ANCHOR',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.5,
                                color: AnchorTheme.textPrimary,
                              ),
                            ),
                            Text(
                              'STUDENT LIFE OS',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.2,
                                color: AnchorTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Primary + Secondary nav lists
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _RailSectionLabel('DAILY RHYTHM'),
                    const SizedBox(height: 6),
                    ...primaryItems.map(
                      (item) => _NavRailTile(
                        item: item,
                        isActive: currentPath == item.route,
                        onTap: () => context.go(item.route),
                      ),
                    ),
                    if (secondaryItems.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _RailSectionLabel('TOOLS & INTEL'),
                      const SizedBox(height: 6),
                      ...secondaryItems.map(
                        (item) => _NavRailTile(
                          item: item,
                          isActive: currentPath == item.route,
                          onTap: () => context.go(item.route),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Footer utility links
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: AnchorTheme.cardBorder, width: 1),
                ),
              ),
              child: Column(
                children: [
                  _NavRailTile(
                    item: const DesktopNavItem(
                      icon: Icons.phone_android_rounded,
                      label: 'SmarterPhone Mode',
                      route: '/phone',
                    ),
                    isActive: currentPath == '/phone',
                    onTap: () => context.go('/phone'),
                  ),
                  _NavRailTile(
                    item: const DesktopNavItem(
                      icon: Icons.widgets_outlined,
                      label: 'Widgets & Wallpaper',
                      route: '/widgets',
                    ),
                    isActive: currentPath == '/widgets' || currentPath == '/wallpaper',
                    onTap: () => context.go('/widgets'),
                  ),
                  _NavRailTile(
                    item: const DesktopNavItem(
                      icon: Icons.settings_outlined,
                      label: 'Settings',
                      route: '/settings',
                    ),
                    isActive: currentPath == '/settings',
                    onTap: onSettingsTap ?? () => context.go('/settings'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailSectionLabel extends StatelessWidget {
  final String label;
  const _RailSectionLabel(this.label);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.3,
          color: AnchorTheme.textMuted,
        ),
      ),
    );
  }
}

class _NavRailTile extends StatefulWidget {
  final DesktopNavItem item;
  final bool isActive;
  final VoidCallback onTap;

  const _NavRailTile({
    required this.item,
    required this.isActive,
    required this.onTap,
  });

  @override
  State<_NavRailTile> createState() => _NavRailTileState();
}

class _NavRailTileState extends State<_NavRailTile> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = widget.isActive
        ? AnchorTheme.accent.withValues(alpha: 0.12)
        : _hovering
            ? AnchorTheme.cardBg.withValues(alpha: 0.85)
            : Colors.transparent;
    final borderColor = widget.isActive
        ? AnchorTheme.accent.withValues(alpha: 0.3)
        : _hovering
            ? AnchorTheme.cardBorder
            : Colors.transparent;
    final iconColor = widget.isActive
        ? AnchorTheme.accent
        : _hovering
            ? AnchorTheme.textPrimary
            : AnchorTheme.textMuted;
    final textColor = widget.isActive
        ? AnchorTheme.textPrimary
        : _hovering
            ? AnchorTheme.textPrimary
            : AnchorTheme.textSecondary;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: 150.ms,
          curve: Curves.easeOut,
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            children: [
              Icon(widget.item.icon, size: 19, color: iconColor),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.item.label,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: widget.isActive ? FontWeight.w600 : FontWeight.w500,
                    color: textColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (widget.isActive)
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: AnchorTheme.accent,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
