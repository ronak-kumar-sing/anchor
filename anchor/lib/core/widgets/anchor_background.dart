import 'package:flutter/material.dart';
import '../design/anchor_theme.dart';

class AnchorBackground extends StatelessWidget {
  final Widget child;

  const AnchorBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AnchorTheme.background,
      child: Stack(
        children: [
          RepaintBoundary(
            child: IgnorePointer(
              child: Stack(
                children: [
                  Positioned(
                    top: -120,
                    left: -100,
                    child: Container(
                      width: 420,
                      height: 420,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            AnchorTheme.accent.withValues(alpha: 0.05),
                            AnchorTheme.background.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: -160,
                    right: -80,
                    child: Container(
                      width: 480,
                      height: 480,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            AnchorTheme.statusBlue.withValues(alpha: 0.04),
                            AnchorTheme.background.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(bottom: false, child: child),
        ],
      ),
    );
  }
}
