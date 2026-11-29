import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Smooth 60fps multi-stage aquatic reveal for the CrayCare logo:
/// 1) Swirling water droplets with tapered trails converge inward into an aura
/// 2) Elastic scale pop-in + subtle tilt settle with counter-rotating arcs
/// 3) Dual-sine rising liquid wave reveal + floating translucent bubbles
/// 4) Completion ripple burst + diagonal glossy sheen, settling into a calm float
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
            filterQuality: FilterQuality.high,
            gaplessPlayback: true,
          ),
          builder: (context, logoChild) {
            final t = _buildCtrl.value;
            final isComplete = _buildCtrl.isCompleted;
            final wavePhase = _waveCtrl.value * 2 * math.pi;

            // Elastic pop-in & gentle angle settle (t: 0.10 .. 0.44)
            final double logoOpacity;
            final double logoScale;
            final double logoTilt;
            if (t <= 0.06) {
              logoOpacity = 0.0;
              logoScale = 0.30;
              logoTilt = -0.22;
            } else if (t < 0.44) {
              final popT = ((t - 0.08) / 0.36).clamp(0.0, 1.0);
              final back = Curves.easeOutBack.transform(popT);
              final smooth = Curves.easeInOutCubic.transform(popT);
              logoOpacity = ((t - 0.06) / 0.14).clamp(0.0, 1.0);
              logoScale = 0.30 + 0.70 * back;
              logoTilt = -0.22 * (1.0 - smooth);
            } else {
              logoOpacity = 1.0;
              logoScale = 1.0;
              logoTilt = 0.0;
            }

            // Liquid fill reveal (t: 0.18 .. 0.76)
            final double fillProgress = t <= 0.18
                ? 0.0
                : t >= 0.76
                ? 1.0
                : Curves.easeInOutSine.transform((t - 0.18) / 0.58);

            // Diagonal sheen sweep right as logo completes (t: 0.72 .. 0.98)
            final double? sheenProgress = (t >= 0.72 && t < 0.98)
                ? Curves.easeInOutCubic.transform((t - 0.72) / 0.26)
                : null;

            final floatY = isComplete
                ? math.sin(_floatCtrl.value * math.pi) * -3.5
                : 0.0;

            return Transform.translate(
              offset: Offset(0, floatY),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: Size.square(boxSize - 2),
                    painter: _SplashEffectsPainter(
                      buildProgress: t,
                      waveProgress: _waveCtrl.value,
                    ),
                  ),
                  if (logoOpacity > 0.0)
                    Opacity(
                      opacity: logoOpacity,
                      child: Transform.rotate(
                        angle: logoTilt,
                        child: Transform.scale(
                          scale: logoScale,
                          child: _buildLogoCore(
                            logoChild: logoChild!,
                            fillProgress: fillProgress,
                            wavePhase: wavePhase,
                            isComplete: isComplete,
                            sheenProgress: sheenProgress,
                          ),
                        ),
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

  Widget _buildLogoCore({
    required Widget logoChild,
    required double fillProgress,
    required double wavePhase,
    required bool isComplete,
    required double? sheenProgress,
  }) {
    if (isComplete) return logoChild;

    Widget revealed = fillProgress >= 1.0
        ? logoChild
        : SizedBox(
            width: widget.size,
            height: widget.size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Opacity(opacity: 0.14, child: logoChild),
                ClipPath(
                  clipper: _WaterWaveClipper(
                    fillProgress: fillProgress,
                    wavePhase: wavePhase,
                  ),
                  child: logoChild,
                ),
              ],
            ),
          );

    if (sheenProgress != null) {
      final center = -0.35 + sheenProgress * 1.7;
      revealed = ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) {
          return LinearGradient(
            begin: Alignment(center - 0.28, -1.0),
            end: Alignment(center + 0.28, 1.0),
            colors: const [
              Color(0x00FFFFFF),
              Color(0x88FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: const [0.0, 0.5, 1.0],
          ).createShader(bounds);
        },
        child: revealed,
      );
    }

    return revealed;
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

    for (double x = 0; x <= size.width; x += 4) {
      final normX = x / size.width;
      final primary = math.sin(normX * 2 * math.pi * 1.5 + wavePhase);
      final harmonic =
          0.35 * math.sin(normX * 2 * math.pi * 2.8 - wavePhase * 1.3);
      final y = baseY + (primary + harmonic) * (amp * 0.8);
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

class _DropletSpec {
  final double startAngle;
  final double radiusFactor;
  final double radius;
  final double speedMult;
  final Color color;

  const _DropletSpec(
    this.startAngle,
    this.radiusFactor,
    this.radius,
    this.speedMult,
    this.color,
  );
}

class _BubbleSpec {
  final double xFrac;
  final double phase;
  final double radius;
  final double wobble;

  const _BubbleSpec(this.xFrac, this.phase, this.radius, this.wobble);
}

class _SplashEffectsPainter extends CustomPainter {
  final double buildProgress;
  final double waveProgress;

  const _SplashEffectsPainter({
    required this.buildProgress,
    required this.waveProgress,
  });

  static const _teal = Color(0xFF1FA5A5);
  static const _emerald = Color(0xFF10B981);
  static const _sky = Color(0xFF0284C7);
  static const _deep = Color(0xFF0B3C49);

  static const List<_DropletSpec> _droplets = [
    _DropletSpec(0.00, 0.46, 5.2, 1.00, _teal),
    _DropletSpec(1.05, 0.49, 4.2, 1.12, _emerald),
    _DropletSpec(2.10, 0.44, 5.6, 0.96, _sky),
    _DropletSpec(3.15, 0.48, 4.5, 1.06, _deep),
    _DropletSpec(4.20, 0.45, 5.0, 1.02, _sky),
    _DropletSpec(5.25, 0.50, 4.0, 1.15, _emerald),
    _DropletSpec(0.55, 0.41, 3.8, 1.20, _deep),
    _DropletSpec(3.70, 0.42, 4.0, 1.14, _teal),
  ];

  static const List<_BubbleSpec> _bubbles = [
    _BubbleSpec(-0.30, 0.12, 2.6, 2.5),
    _BubbleSpec(0.28, 0.34, 3.1, 2.2),
    _BubbleSpec(-0.20, 0.56, 2.1, 1.8),
    _BubbleSpec(0.34, 0.74, 2.5, 2.4),
    _BubbleSpec(0.05, 0.90, 2.2, 1.6),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final t = buildProgress;

    // 1. Soft aquatic core glow behind the logo
    final glowFactor = t <= 0.0
        ? 0.35
        : (0.45 + 0.55 * math.sin((t.clamp(0.0, 1.0)) * math.pi * 0.5));
    final auraPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          _teal.withValues(alpha: 0.14 * glowFactor),
          _emerald.withValues(alpha: 0.06 * glowFactor),
          const Color(0x001FA5A5),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: size.width * 0.46));
    canvas.drawCircle(center, size.width * 0.46, auraPaint);

    // 2. Calm continuous pond-ripple rings
    final baseR = size.width * 0.36;
    for (final offset in [0.0, 0.5]) {
      final rt = (waveProgress + offset) % 1.0;
      final r = baseR + rt * (size.width * 0.13);
      final alpha = (0.28 * math.sin(rt * math.pi)).clamp(0.0, 0.28);
      if (alpha > 0.01) {
        canvas.drawCircle(
          center,
          r,
          Paint()
            ..color = _teal.withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.9,
        );
      }
    }

    // 3. Converging swirling water droplets with tapered trails (t: 0.00 .. 0.36)
    if (t > 0.0 && t < 0.38) {
      final ct = (t / 0.38).clamp(0.0, 1.0);
      final ease = Curves.easeInOutCubic.transform(ct);
      final fade = ct < 0.78 ? 1.0 : ((1.0 - ct) / 0.22).clamp(0.0, 1.0);
      final dotPaint = Paint();

      for (final d in _droplets) {
        final angle = d.startAngle + ease * 3.3 * d.speedMult;
        final radius = size.width * d.radiusFactor * (1.0 - ease * 0.90);

        for (int k = 4; k >= 1; k--) {
          final prevAng = angle - k * 0.15 * d.speedMult;
          final prevR = radius + k * 2.8;
          final trailPos = Offset(
            center.dx + prevR * math.cos(prevAng),
            center.dy + prevR * math.sin(prevAng),
          );
          final trailAlpha = (0.45 * (1.0 - k / 5.0) * fade).clamp(0.0, 1.0);
          if (trailAlpha > 0.01) {
            dotPaint.color = d.color.withValues(alpha: trailAlpha);
            canvas.drawCircle(
              trailPos,
              math.max(0.8, d.radius * (1.0 - k * 0.17)),
              dotPaint,
            );
          }
        }

        final pos = Offset(
          center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle),
        );
        dotPaint.color = d.color.withValues(alpha: 0.9 * fade);
        canvas.drawCircle(pos, d.radius, dotPaint);
      }
    }

    // 4. Dual counter-rotating orbital energy arcs while forming (t: 0.10 .. 0.84)
    if (t >= 0.10 && t <= 0.84) {
      final at = ((t - 0.10) / 0.74).clamp(0.0, 1.0);
      final arcAlpha = (0.88 * math.sin(at * math.pi)).clamp(0.0, 0.88);
      if (arcAlpha > 0.01) {
        final arcR1 = size.width * 0.42;
        final start1 = at * 2 * math.pi * 1.45;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: arcR1),
          start1,
          math.pi * 0.62,
          false,
          Paint()
            ..color = _teal.withValues(alpha: arcAlpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2
            ..strokeCap = StrokeCap.round,
        );

        final arcR2 = size.width * 0.465;
        final start2 = -at * 2 * math.pi * 1.15 + math.pi;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: arcR2),
          start2,
          math.pi * 0.45,
          false,
          Paint()
            ..color = _emerald.withValues(alpha: arcAlpha * 0.90)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    // 5. Completion ripple burst (t: 0.72 .. 1.00)
    if (t >= 0.72 && t < 1.0) {
      final bt = ((t - 0.72) / 0.28).clamp(0.0, 1.0);
      final br = size.width * (0.36 + Curves.easeOut.transform(bt) * 0.14);
      final ba = (0.80 * (1.0 - bt)).clamp(0.0, 0.80);
      if (ba > 0.01) {
        canvas.drawCircle(
          center,
          br,
          Paint()
            ..color = _emerald.withValues(alpha: ba)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2,
        );
      }
    }

    // 6. Subtle rising underwater bubbles (after pop-in begins)
    if (t >= 0.25) {
      for (final b in _bubbles) {
        final bt = (waveProgress * 1.1 + b.phase) % 1.0;
        final alpha = (0.58 * math.sin(bt * math.pi)).clamp(0.0, 0.58);
        if (alpha <= 0.02) continue;

        final bx =
            center.dx +
            size.width * b.xFrac +
            math.sin(bt * 2 * math.pi * 1.5) * b.wobble;
        final by = center.dy + size.height * (0.34 - bt * 0.70);
        final pos = Offset(bx, by);

        canvas.drawCircle(
          pos,
          b.radius,
          Paint()..color = const Color(0xFFB8F2F0).withValues(alpha: alpha * 0.6),
        );
        canvas.drawCircle(
          pos,
          b.radius,
          Paint()
            ..color = _teal.withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SplashEffectsPainter oldDelegate) =>
      oldDelegate.buildProgress != buildProgress ||
      oldDelegate.waveProgress != waveProgress;
}
