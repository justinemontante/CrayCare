import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Smooth 60fps water-wave reveal for the CrayCare logo:
/// 1) Faint ghost silhouette + rising sine-wave water fill (no heavy shaders/blur)
/// 2) Slow concentric pond-ripple rings around the edges
/// 3) Calm, gentle floating motion once filled
class AnimatedCrayLogo extends StatefulWidget {
  final double size;
  final double ringPadding;
  final Duration startDelay;
  final Duration fillDuration;

  const AnimatedCrayLogo({
    super.key,
    this.size = 150,
    this.ringPadding = 52,
    this.startDelay = const Duration(milliseconds: 450),
    this.fillDuration = const Duration(milliseconds: 2600),
  });

  @override
  State<AnimatedCrayLogo> createState() => _AnimatedCrayLogoState();
}

class _AnimatedCrayLogoState extends State<AnimatedCrayLogo>
    with TickerProviderStateMixin {
  late final AnimationController _buildCtrl;
  late final AnimationController _waveCtrl;
  late final AnimationController _floatCtrl;
  Timer? _startDelayTimer;

  @override
  void initState() {
    super.initState();
    _buildCtrl = AnimationController(
      vsync: this,
      duration: widget.fillDuration,
    );
    _waveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );

    _buildCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _floatCtrl.repeat(reverse: true);
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.startDelay == Duration.zero) {
        _buildCtrl.forward();
      } else {
        _startDelayTimer = Timer(widget.startDelay, () {
          if (mounted) _buildCtrl.forward();
        });
      }
    });
  }

  @override
  void dispose() {
    _startDelayTimer?.cancel();
    _buildCtrl.dispose();
    _waveCtrl.dispose();
    _floatCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final boxSize = widget.size + widget.ringPadding;

    return RepaintBoundary(
      child: SizedBox(
        width: boxSize,
        height: boxSize,
        child: AnimatedBuilder(
          animation: Listenable.merge([_buildCtrl, _waveCtrl, _floatCtrl]),
          child: Image.asset(
            'assets/images/logo.png',
            width: widget.size,
            height: widget.size,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
          builder: (context, logoChild) {
            final p = Curves.easeInOutSine.transform(_buildCtrl.value);
            final wavePhase = _waveCtrl.value * 2 * math.pi;
            final isComplete = _buildCtrl.isCompleted;
            final floatY = isComplete
                ? math.sin(_floatCtrl.value * math.pi) * -3.5
                : 0.0;

            return Transform.translate(
              offset: Offset(0, floatY),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: Size.square(boxSize - 4),
                    painter: _WaterWaveRingsPainter(progress: _waveCtrl.value),
                  ),
                  if (isComplete)
                    logoChild!
                  else
                    SizedBox(
                      width: widget.size,
                      height: widget.size,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Opacity(
                            opacity: 0.12,
                            child: logoChild,
                          ),
                          ClipPath(
                            clipper: _WaterWaveClipper(
                              fillProgress: p,
                              wavePhase: wavePhase,
                            ),
                            child: logoChild,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _WaterWaveClipper extends CustomClipper<Path> {
  final double fillProgress;
  final double wavePhase;

  const _WaterWaveClipper({
    required this.fillProgress,
    required this.wavePhase,
  });

  @override
  Path getClip(Size size) {
    final path = Path();
    if (fillProgress <= 0.0) return path;
    if (fillProgress >= 1.0) {
      path.addRect(Rect.fromLTWH(0, 0, size.width, size.height));
      return path;
    }

    final baseY = size.height * (1.0 - fillProgress);
    final amp =
        7.5 * (1.0 - (fillProgress - 0.5).abs() * 1.4).clamp(0.25, 1.0);
    path.moveTo(0, size.height);
    path.lineTo(0, baseY);

    for (double x = 0; x <= size.width; x += 6) {
      final y = baseY +
          math.sin((x / size.width) * 2 * math.pi * 1.6 + wavePhase) * amp;
      path.lineTo(x, y);
    }

    path.lineTo(size.width, size.height);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(_WaterWaveClipper oldClipper) =>
      oldClipper.fillProgress != fillProgress ||
      oldClipper.wavePhase != wavePhase;
}

class _WaterWaveRingsPainter extends CustomPainter {
  final double progress;
  const _WaterWaveRingsPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseR = size.width * 0.36;

    for (final offset in [0.0, 0.5]) {
      final t = (progress + offset) % 1.0;
      final r = baseR + t * (size.width * 0.13);
      final alpha = (0.30 * math.sin(t * math.pi)).clamp(0.0, 0.30);
      if (alpha > 0.01) {
        final paint = Paint()
          ..color = const Color(0xFF1FA5A5).withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2;
        canvas.drawCircle(center, r, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_WaterWaveRingsPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
