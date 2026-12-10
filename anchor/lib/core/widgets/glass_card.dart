import 'package:flutter/material.dart';
import '../design/anchor_theme.dart';

enum GlassVariant {
  surface,
  hero,
  inset,
  floating,
}

/// Refined Anchor dark-glass surface card with top-edge specular highlight
/// and optional left accent bar or tap/hover feedback.
class GlassCard extends StatefulWidget {
  final Widget child;
  final GlassVariant variant;
  final EdgeInsets? padding;
  final double borderRadius;
  final bool hasAccent;
  final double? width;
  final double? height;
  final VoidCallback? onTap;
  final Color? borderColor;

  const GlassCard({
    super.key,
    required this.child,
    this.variant = GlassVariant.surface,
    this.padding,
    this.borderRadius = AnchorTheme.radiusCard,
    this.hasAccent = false,
    this.width,
    this.height,
    this.onTap,
    this.borderColor,
  });

  @override
  State<GlassCard> createState() => _GlassCardState();
}

class _GlassCardState extends State<GlassCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final Color baseColor;
    switch (widget.variant) {
      case GlassVariant.surface:
        baseColor = AnchorTheme.cardBg;
        break;
      case GlassVariant.hero:
        baseColor = AnchorTheme.cardBgHigh;
        break;
      case GlassVariant.inset:
        baseColor = AnchorTheme.cardInset;
        break;
      case GlassVariant.floating:
        baseColor = AnchorTheme.cardFloat;
        break;
    }

    final topTint = widget.variant == GlassVariant.inset
        ? baseColor
        : Color.lerp(baseColor, Colors.white, 0.035)!;

    final effectiveBorder = widget.borderColor ??
        (_hovering && widget.onTap != null
            ? AnchorTheme.cardBorderHover
            : AnchorTheme.cardBorder);

    final inner = widget.hasAccent
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 3,
                height: 40,
                decoration: BoxDecoration(
                  color: AnchorTheme.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(child: widget.child),
            ],
          )
        : widget.child;

    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: widget.width,
      height: widget.height,
      padding: widget.padding ?? const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topTint, baseColor],
          stops: const [0.0, 0.45],
        ),
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: effectiveBorder, width: 1),
        boxShadow: widget.variant == GlassVariant.floating
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: inner,
    );

    if (widget.onTap == null) return card;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: card,
      ),
    );
  }
}
