import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Calm, pastel-aqua watercolor bubbles spread across a top header banner card
/// (lighter behind left-side text, denser around the right-side artwork).
class AnimatedBannerBubbles extends StatefulWidget {
  const AnimatedBannerBubbles({super.key});

  @override
  State<AnimatedBannerBubbles> createState() => _AnimatedBannerBubblesState();
}

class _AnimatedBannerBubblesState extends State<AnimatedBannerBubbles>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          return CustomPaint(
            painter: _BannerBubblesPainter(progress: _ctrl.value),
          );
        },
      ),
    );
  }
}

class _BannerBubblesPainter extends CustomPainter {
  final double progress;
  const _BannerBubblesPainter({required this.progress});

  static const _bubbles = [
    // (baseXFraction across full card, phaseOffset, radius, wobbleAmp)
    // Left & center (light, non-distracting behind text)
    (0.07, 0.12, 2.6, 2.0),
    (0.15, 0.56, 3.6, 2.4),
    (0.23, 0.31, 2.2, 1.8),
    (0.32, 0.80, 3.2, 2.2),
    (0.41, 0.18, 3.6, 2.4),
    (0.50, 0.64, 2.4, 2.0),
    // Right side (denser rising stream around the illustration)
    (0.56, 0.08, 3.1, 2.2),
    (0.59, 0.44, 2.3, 1.9),
    (0.63, 0.78, 3.8, 2.5),
    (0.67, 0.22, 4.1, 2.6),
    (0.70, 0.59, 2.5, 2.0),
    (0.74, 0.91, 3.5, 2.4),
    (0.78, 0.35, 2.2, 1.8),
    (0.81, 0.68, 4.0, 2.5),
    (0.85, 0.14, 2.9, 2.1),
    (0.88, 0.49, 3.4, 2.3),
    (0.92, 0.83, 2.4, 1.9),
    (0.95, 0.03, 3.2, 2.2),
    (0.97, 0.39, 2.0, 1.7),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final (bx, phase, r, wobble) in _bubbles) {
      final t = (progress + phase) % 1.0;
      final maxAlpha = bx < 0.50 ? 0.48 : 0.65;
      final alpha = (math.sin(t * math.pi) * maxAlpha).clamp(0.0, maxAlpha);
      if (alpha <= 0.01) continue;

      final x = size.width * bx + math.sin(t * 2 * math.pi * 1.4) * wobble;
      final y = size.height * (0.93 - t * 0.86);
      final center = Offset(x, y);

      final fillPaint = Paint()
        ..color = const Color(0xFFB8F2F0).withValues(alpha: alpha * 0.65)
        ..style = PaintingStyle.fill;
      final rimPaint = Paint()
        ..color = const Color(0xFF56C2C4).withValues(alpha: alpha * 0.88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95;

      canvas.drawCircle(center, r, fillPaint);
      canvas.drawCircle(center, r, rimPaint);

      final shinePaint = Paint()
        ..color = Colors.white.withValues(alpha: alpha * 0.95)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(
        Offset(x - r * 0.34, y - r * 0.34),
        r * 0.30,
        shinePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_BannerBubblesPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Isolated gentle underwater motion for header banner illustrations.
/// Anchored at bottomRight so size, layout footprint, and grounding stay intact.
class AnimatedBannerArt extends StatefulWidget {
  final String assetPath;
  final double swayAmount;
  final double breathAmount;
  final double floatYAmount;
  final Duration duration;
  final AlignmentGeometry alignment;

  const AnimatedBannerArt({
    super.key,
    required this.assetPath,
    this.swayAmount = 0.018,
    this.breathAmount = 0.016,
    this.floatYAmount = 2.0,
    this.duration = const Duration(milliseconds: 4200),
    this.alignment = Alignment.bottomRight,
  });

  @override
  State<AnimatedBannerArt> createState() => _AnimatedBannerArtState();
}

class _AnimatedBannerArtState extends State<AnimatedBannerArt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: widget.duration,
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        child: Image.asset(
          widget.assetPath,
          fit: BoxFit.contain,
          alignment: widget.alignment,
          gaplessPlayback: true,
        ),
        builder: (context, child) {
          final theta = _ctrl.value * 2 * math.pi;
          final skew = math.sin(theta) * widget.swayAmount;
          final stretchY = 1.0 + math.sin(theta * 2) * widget.breathAmount;
          final dy = math.sin(theta) * -widget.floatYAmount;
          final matrix = Matrix4.identity()
            ..translateByDouble(0.0, dy, 0.0, 1.0)
            ..setEntry(0, 1, skew)
            ..scaleByDouble(1.0, stretchY, 1.0, 1.0);

          return Transform(
            alignment: widget.alignment,
            transform: matrix,
            child: child,
          );
        },
      ),
    );
  }
}

/// Analytics-specific banner animation:
/// - Smooth slanted up-and-down inspection glide (down-right <-> up-left)
/// - Real optical zoom (1.00x -> 1.18x) clipped cleanly to the glass lens
/// - Subtle diagonal glass glint inside the circular lens
class AnimatedAnalyticsMagnify extends StatefulWidget {
  final String assetPath;

  const AnimatedAnalyticsMagnify({
    super.key,
    required this.assetPath,
  });

  @override
  State<AnimatedAnalyticsMagnify> createState() =>
      _AnimatedAnalyticsMagnifyState();
}

class _AnimatedAnalyticsMagnifyState extends State<AnimatedAnalyticsMagnify>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  // Measured from analytics_image.png (752x300):
  // Rendered inside 150x120 with BoxFit.contain + Alignment.bottomRight,
  // actual image rect occupies width=150, height=59.84 at bottom.
  static const double _imgAspect = 752.0 / 300.0;
  static const double _lensCxFrac = 417.0 / 752.0;
  static const double _lensCyFrac = 118.5 / 300.0;
  static const double _lensRadiusFrac = 92.0 / 752.0;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boxW = constraints.maxWidth;
          final boxH = constraints.maxHeight;
          final imgW = boxW;
          final imgH = imgW / _imgAspect;
          final topOffset = boxH - imgH;

          final lensCx = imgW * _lensCxFrac;
          final lensCy = topOffset + imgH * _lensCyFrac;
          final lensR = imgW * _lensRadiusFrac;

          final baseImg = Image.asset(
            widget.assetPath,
            fit: BoxFit.contain,
            alignment: Alignment.bottomRight,
            gaplessPlayback: true,
          );

          return AnimatedBuilder(
            animation: _ctrl,
            child: baseImg,
            builder: (context, child) {
              // Smooth 0 -> 1 -> 0 wave for slanted up-and-down motion
              final wave = 0.5 - 0.5 * math.cos(_ctrl.value * 2 * math.pi);
              // Slanted diagonal motion: up-left (-3.5, -3.2) <-> resting (0, 0)
              final dx = -3.5 * wave;
              final dy = -3.2 * wave;
              final tilt = -0.022 * wave;
              final lensZoom = 1.0 + 0.18 * wave;

              return Transform.translate(
                offset: Offset(dx, dy),
                child: Transform.rotate(
                  angle: tilt,
                  alignment: Alignment.bottomRight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      child!,
                      Positioned(
                        left: lensCx - lensR,
                        top: lensCy - lensR,
                        width: lensR * 2,
                        height: lensR * 2,
                        child: ClipOval(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Transform.scale(
                                scale: lensZoom,
                                alignment: Alignment.center,
                                child: OverflowBox(
                                  maxWidth: boxW,
                                  maxHeight: boxH,
                                  alignment: Alignment.topLeft,
                                  child: Transform.translate(
                                    offset: Offset(
                                      -(lensCx - lensR),
                                      -(lensCy - lensR),
                                    ),
                                    child: SizedBox(
                                      width: boxW,
                                      height: boxH,
                                      child: child,
                                    ),
                                  ),
                                ),
                              ),
                              CustomPaint(
                                painter: _LensGlintPainter(
                                  progress: _ctrl.value,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _LensGlintPainter extends CustomPainter {
  final double progress;
  const _LensGlintPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final sweep = (progress * 1.4) % 1.4 - 0.2;
    if (sweep < 0.0 || sweep > 1.0) return;

    final x = size.width * sweep;
    final alpha = (math.sin(sweep * math.pi) * 0.28).clamp(0.0, 0.28);
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.22
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(x - size.width * 0.25, size.height * 1.1),
      Offset(x + size.width * 0.25, -size.height * 0.1),
      paint,
    );
  }

  @override
  bool shouldRepaint(_LensGlintPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
