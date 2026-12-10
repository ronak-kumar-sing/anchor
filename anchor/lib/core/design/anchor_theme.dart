import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Anchor design tokens — "Anchor High-Performance"
/// Deep OLED obsidian surfaces, specular top-edge rims, crisp tabular numerals,
/// and Anchor Volt Lime accent.
class AnchorTheme {
  AnchorTheme._();

  // ─── OLED Obsidian Backgrounds ───
  static const Color background     = Color(0xFF0A0A0E); // primary canvas
  static const Color backgroundDeep = Color(0xFF060608); // rail / window chrome
  static const Color cardBg         = Color(0xFF131318); // card base
  static const Color cardBgHigh     = Color(0xFF1C1C23); // elevated card / hover
  static const Color cardInset      = Color(0xFF0D0D12); // inset / inputs
  static const Color cardFloat      = Color(0xFF111116); // floating nav / modals

  // ─── Surfaces ───
  static const Color surfaceContainer     = Color(0xFF191920);
  static const Color surfaceContainerHigh = Color(0xFF23232C);
  static const Color surfaceContainerLow  = Color(0xFF15151B);
  static const Color surfaceBright        = Color(0xFF2E2E3A);
  static const Color surfaceVariant       = Color(0xFF2A2A34);

  // ─── Borders & Specular Highlights ───
  static const Color cardBorder      = Color(0xFF22222B);
  static const Color cardBorderHover = Color(0xFF343444);
  static const Color sheenTop        = Color(0x14FFFFFF);
  static const Color sheenBottom     = Color(0x00FFFFFF);
  static const Color outlineVariant  = Color(0xFF3E4430);
  static const Color outline         = Color(0xFF7C8294);

  // ─── Accent (Volt Lime) ───
  static const Color accent          = Color(0xFFC6F52C);
  static const Color accentDim       = Color(0xFFAAD600);
  static const Color accentContainer = Color(0xFFC4F32A);
  static const Color onAccent        = Color(0xFF161D00);

  // ─── Typography Colors ───
  static const Color textPrimary   = Color(0xFFF3F4F6);
  static const Color textSecondary = Color(0xFFA4A9B8);
  static const Color textMuted     = Color(0xFF6B7082);

  // ─── Semantic Status ───
  static const Color statusGreen  = Color(0xFF4ADE80);
  static const Color statusRed    = Color(0xFFFF5252);
  static const Color statusOrange = Color(0xFFF59E0B);
  static const Color statusBlue   = Color(0xFF38BDF8);
  static const Color statusPurple = Color(0xFFA78BFA);
  static const Color statusError  = Color(0xFFFFB4AB);

  // ─── Progress / Chart ───
  static const Color trackBg     = Color(0xFF23232D);
  static const Color trackFill   = Color(0xFFC6F52C);
  static const Color chartBar    = Color(0xFF252530);
  static const Color chartActive = Color(0xFFC6F52C);

  // ─── Legacy compat aliases ───
  @Deprecated('Use background')
  static const Color bg          = background;
  static const Color primary     = accent;
  static const Color rimTop      = cardBorder;
  static const Color rimSide     = cardBorder;
  static const Color rimBottom   = cardBorder;
  static const Color cardSurface = cardBg;
  static const Color cardHero    = cardBgHigh;
  static const double glassBlur  = 16.0;

  // ─── Spacing ───
  static const double containerPadding = 20;
  static const double stackGap         = 16;
  static const double sectionGap       = 28;
  static const double cardPadding      = 22;
  static const double navBottomOffset  = 16;
  static const double navHorizMargin   = 20;

  // ─── Radii ───
  static const double radiusCard  = 20;
  static const double radiusNav   = 26;
  static const double radiusBtn   = 999;
  static const double radiusTag   = 8;
  static const double radiusInput = 12;

  // ─── Unified Typography Helpers ───
  static TextStyle display(
    double size, {
    Color? color,
    FontWeight? weight,
    double? letterSpacing,
    double? height,
    bool tabular = true,
  }) =>
      GoogleFonts.spaceGrotesk(
        fontSize: size,
        color: color ?? textPrimary,
        fontWeight: weight ?? FontWeight.w700,
        letterSpacing: letterSpacing ?? (size >= 28 ? -0.8 : -0.3),
        height: height,
        fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
      );

  static TextStyle body(
    double size, {
    Color? color,
    FontWeight? weight,
    double? height,
    FontStyle? fontStyle,
  }) =>
      GoogleFonts.inter(
        fontSize: size,
        color: color ?? textPrimary,
        fontWeight: weight ?? FontWeight.w400,
        height: height,
        fontStyle: fontStyle,
      );

  static TextStyle label(
    double size, {
    Color? color,
    FontWeight? weight,
    double? letterSpacing,
  }) =>
      GoogleFonts.inter(
        fontSize: size,
        color: color ?? textSecondary,
        fontWeight: weight ?? FontWeight.w600,
        letterSpacing: letterSpacing ?? 0.5,
      );
}

/// Hex string helper for colors (e.g. #C6F52C).
extension ColorHex on Color {
  String toHex() {
    final hex = toARGB32().toRadixString(16).padLeft(8, '0');
    return '#${hex.substring(2).toUpperCase()}';
  }
}
