import 'package:flutter/material.dart';
import '../../../core/design/anchor_theme.dart';

class SpinningNumber extends ImplicitlyAnimatedWidget {
  final int number;
  final TextStyle textStyle;

  const SpinningNumber({
    super.key,
    required this.number,
    required this.textStyle,
    super.duration = const Duration(milliseconds: 600),
    super.curve = Curves.easeOutBack,
  });

  @override
  ImplicitlyAnimatedWidgetState<SpinningNumber> createState() =>
      _SpinningNumberState();
}

class _SpinningNumberState extends AnimatedWidgetBaseState<SpinningNumber> {
  IntTween? _numberTween;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _numberTween = visitor(
      _numberTween,
      widget.number,
      (dynamic value) => IntTween(begin: value as int),
    ) as IntTween?;
  }

  @override
  Widget build(BuildContext context) {
    final value = _numberTween?.evaluate(animation) ?? widget.number;
    return Text(
      '$value',
      style: widget.textStyle,
    );
  }
}

class CountdownRing extends StatelessWidget {
  final Widget child;
  final double progress;
  final double size;

  const CountdownRing({
    super.key,
    required this.child,
    required this.progress,
    this.size = 220,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AnchorTheme.accent.withValues(alpha: 0.14),
                  blurRadius: 28,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: progress.clamp(0.0, 1.0)),
              duration: const Duration(milliseconds: 1100),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) {
                return CircularProgressIndicator(
                  value: value,
                  strokeWidth: 8,
                  backgroundColor: AnchorTheme.trackBg,
                  color: AnchorTheme.accent,
                  strokeCap: StrokeCap.round,
                );
              },
            ),
          ),
          child,
        ],
      ),
    );
  }
}
