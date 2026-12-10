import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../design/anchor_theme.dart';
import '../responsive/responsive_breakpoints.dart';

// ─────────────────────────────────────────────────────────────────
// Anchor Shared Widgets — Unified Obsidian + Specular Glass Craft
// ─────────────────────────────────────────────────────────────────

/// Standard dark card with subtle top-edge sheen and optional hover/tap affordance.
class CleanCard extends StatefulWidget {
  final Widget child;
  final EdgeInsets? padding;
  final double borderRadius;
  final Color? color;
  final Color? borderColor;
  final Gradient? gradient;
  final VoidCallback? onTap;
  final bool showGlow;

  const CleanCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = AnchorTheme.radiusCard,
    this.color,
    this.borderColor,
    this.gradient,
    this.onTap,
    this.showGlow = false,
  });

  @override
  State<CleanCard> createState() => _CleanCardState();
}

class _CleanCardState extends State<CleanCard> {
  bool _hovering = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final baseBg = widget.color ?? AnchorTheme.cardBg;
    final topTint = Color.lerp(baseBg, Colors.white, 0.035)!;
    final effectiveBorder = widget.borderColor ??
        (_hovering && widget.onTap != null
            ? AnchorTheme.cardBorderHover
            : AnchorTheme.cardBorder);

    final container = AnimatedScale(
      scale: _pressed && widget.onTap != null ? 0.985 : 1.0,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOut,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        width: double.infinity,
        padding: widget.padding ?? const EdgeInsets.all(AnchorTheme.cardPadding),
        decoration: BoxDecoration(
          color: widget.gradient == null ? baseBg : null,
          gradient: widget.gradient ??
              LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [topTint, baseBg],
                stops: const [0.0, 0.45],
              ),
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(color: effectiveBorder, width: 1),
          boxShadow: widget.showGlow
              ? [
                  BoxShadow(
                    color: AnchorTheme.accent.withValues(alpha: 0.08),
                    blurRadius: 32,
                    spreadRadius: -4,
                  ),
                ]
              : null,
        ),
        child: widget.child,
      ),
    );

    if (widget.onTap == null) return container;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: container,
      ),
    );
  }
}

/// Interactive press & hover wrapper used across cards and action tiles.
class AnchorInteractiveScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const AnchorInteractiveScale({super.key, required this.child, this.onTap});

  @override
  State<AnchorInteractiveScale> createState() => _AnchorInteractiveScaleState();
}

class _AnchorInteractiveScaleState extends State<AnchorInteractiveScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final child = AnimatedScale(
      scale: _pressed && widget.onTap != null ? 0.975 : 1.0,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOut,
      child: widget.child,
    );

    if (widget.onTap == null) return child;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: child,
      ),
    );
  }
}

/// Unified screen header across all Anchor modules.
class AnchorPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? eyebrow;
  final Widget? leading;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final EdgeInsetsGeometry? padding;

  const AnchorPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.leading,
    this.onBack,
    this.actions = const [],
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktop(context);
    return Padding(
      padding: padding ??
          EdgeInsets.fromLTRB(
            desktop ? 0 : 20,
            desktop ? 24 : 16,
            desktop ? 0 : 20,
            12,
          ),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (onBack != null) ...[
              _HeaderCircleButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                onTap: onBack!,
              ),
              const SizedBox(width: 10),
            ] else if (leading != null) ...[
              leading!,
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (eyebrow != null) ...[
                    Text(
                      eyebrow!.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                        color: AnchorTheme.accent,
                      ),
                    ),
                    const SizedBox(height: 3),
                  ],
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: AnchorTheme.display(
                        desktop ? 28 : 24,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AnchorTheme.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: (constraints.maxWidth * (desktop ? 0.5 : 0.56))
                      .clamp(80.0, 600.0),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeaderCircleButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HeaderCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_HeaderCircleButton> createState() => _HeaderCircleButtonState();
}

class _HeaderCircleButtonState extends State<_HeaderCircleButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: _hovering ? AnchorTheme.cardBgHigh : AnchorTheme.cardBg,
              shape: BoxShape.circle,
              border: Border.all(
                color: _hovering ? AnchorTheme.cardBorderHover : AnchorTheme.cardBorder,
              ),
            ),
            child: Icon(widget.icon, size: 18, color: AnchorTheme.textPrimary),
          ),
        ),
      ),
    );
  }
}

/// Reusable icon pill button for headers and toolbars.
class AnchorIconButton extends StatefulWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback onTap;
  final Color? color;
  final Color? backgroundColor;
  final bool highlighted;

  const AnchorIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.color,
    this.backgroundColor,
    this.highlighted = false,
  });

  @override
  State<AnchorIconButton> createState() => _AnchorIconButtonState();
}

class _AnchorIconButtonState extends State<AnchorIconButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final btn = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: widget.backgroundColor ??
                (widget.highlighted
                    ? AnchorTheme.accent.withValues(alpha: 0.14)
                    : (_hovering ? AnchorTheme.cardBgHigh : AnchorTheme.cardBg)),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: widget.highlighted
                  ? AnchorTheme.accent.withValues(alpha: 0.4)
                  : (_hovering ? AnchorTheme.cardBorderHover : AnchorTheme.cardBorder),
            ),
          ),
          child: Icon(
            widget.icon,
            size: 18,
            color: widget.color ??
                (widget.highlighted ? AnchorTheme.accent : AnchorTheme.textSecondary),
          ),
        ),
      ),
    );

    if (widget.tooltip == null) return btn;
    return Tooltip(message: widget.tooltip!, child: btn);
  }
}

/// Responsive modal sheet: bottom sheet on mobile, centered floating card on desktop.
Future<T?> showAnchorModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxDesktopWidth = 520,
}) {
  if (isDesktop(context) || isTablet(context)) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxDesktopWidth),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: builder(ctx),
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: builder,
  );
}

/// Card with a colored left accent strip (3px wide).
class AccentCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;
  final double borderRadius;
  final Color accentColor;
  final VoidCallback? onTap;

  const AccentCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = AnchorTheme.radiusCard,
    this.accentColor = AnchorTheme.accent,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final base = Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AnchorTheme.cardBg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: AnchorTheme.cardBorder, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 3, color: accentColor),
            Expanded(
              child: Padding(
                padding: padding ?? const EdgeInsets.all(AnchorTheme.cardPadding),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );

    if (onTap == null) return base;
    return AnchorInteractiveScale(onTap: onTap, child: base);
  }
}

/// Lime pill button (primary CTA).
class PrimaryButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isOutlined;
  final double? height;

  const PrimaryButton(
    this.text,
    this.onPressed, {
    super.key,
    this.icon,
    this.isOutlined = false,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AnchorTheme.radiusBtn);
    if (isOutlined) {
      return SizedBox(
        height: height,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: AnchorTheme.accent,
            side: BorderSide(color: AnchorTheme.accent.withValues(alpha: 0.55), width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          child: icon != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16),
                    const SizedBox(width: 6),
                    Text(text),
                  ],
                )
              : Text(text),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AnchorTheme.accent,
          foregroundColor: AnchorTheme.onAccent,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        child: icon != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: AnchorTheme.onAccent),
                  const SizedBox(width: 6),
                  Text(text),
                ],
              )
            : Text(text),
      ),
    );
  }
}

/// Section header — UPPERCASE 11px/700, wide tracking.
class SectionHeader extends StatelessWidget {
  final String label;
  final Color? color;
  final bool isMobile;

  const SectionHeader({
    super.key,
    required this.label,
    this.color,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      label.toUpperCase(),
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
        color: color ?? AnchorTheme.textMuted,
      ),
    );
  }
}

/// Status pill/badge — 8px radius, colored bg.
class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AnchorTheme.radiusTag),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pill progress bar — lime fill on dark track.
class AnchorProgressBar extends StatelessWidget {
  final double progress;
  final double height;
  final Color? trackColor;
  final Color? fillColor;

  const AnchorProgressBar({
    super.key,
    required this.progress,
    this.height = 6,
    this.trackColor,
    this.fillColor,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return Stack(
          children: [
            Container(
              width: w,
              height: height,
              decoration: BoxDecoration(
                color: trackColor ?? AnchorTheme.trackBg,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              width: (w * progress.clamp(0.0, 1.0)).toDouble(),
              height: height,
              decoration: BoxDecoration(
                color: fillColor ?? AnchorTheme.trackFill,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Animated counter.
class AnimatedCounter extends StatelessWidget {
  final int value;
  final String? prefix;
  final String? suffix;
  final TextStyle? style;

  const AnimatedCounter({
    super.key,
    required this.value,
    this.prefix,
    this.suffix,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<int>(
      tween: IntTween(begin: 0, end: value),
      duration: const Duration(milliseconds: 1000),
      curve: Curves.easeOutCubic,
      builder: (context, val, _) {
        return Text(
          '${prefix ?? ''}$val${suffix ?? ''}',
          style: style ??
              AnchorTheme.display(
                72,
                weight: FontWeight.w800,
                color: AnchorTheme.accent,
              ),
        );
      },
    );
  }
}

/// Fade + slide entrance using flutter_animate
class FadeSlideIn extends StatelessWidget {
  final Widget child;
  final double delaySeconds;

  const FadeSlideIn({super.key, required this.child, this.delaySeconds = 0});

  @override
  Widget build(BuildContext context) {
    return child
        .animate(delay: (delaySeconds * 1000).ms)
        .fade(duration: 380.ms, curve: Curves.easeOut)
        .slideY(begin: 0.06, duration: 380.ms, curve: Curves.easeOutCubic);
  }
}

/// 1-5 rating row with tappable pill buttons.
class RatingRow extends StatelessWidget {
  final String label;
  final int max;
  final int? selectedValue;
  final ValueChanged<int>? onSelected;
  final bool isMobile;

  const RatingRow({
    super.key,
    required this.label,
    required this.max,
    this.selectedValue,
    this.onSelected,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 60,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AnchorTheme.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: List.generate(max, (i) {
              final v = i + 1;
              final active = selectedValue == v;
              return Expanded(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: onSelected != null ? () => onSelected!(v) : null,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      margin: const EdgeInsets.only(right: 6),
                      height: 32,
                      decoration: BoxDecoration(
                        color: active
                            ? AnchorTheme.accent.withValues(alpha: 0.16)
                            : AnchorTheme.cardInset,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: active ? AnchorTheme.accent : AnchorTheme.cardBorder,
                          width: active ? 1.5 : 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '$v',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                            color: active ? AnchorTheme.accent : AnchorTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}

/// Stat pill for dashboard overview.
class StatPill extends StatelessWidget {
  final String label;
  final int count;
  final Color color;

  const StatPill({
    super.key,
    required this.label,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AnchorTheme.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AnchorTheme.cardBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$count',
            style: AnchorTheme.display(22, weight: FontWeight.w800, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: AnchorTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
