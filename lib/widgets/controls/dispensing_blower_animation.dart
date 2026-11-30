import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';

/// Rich CrayCare automatic-feeder animation shown while [FeederService.isRunning]
/// is true:
/// - Feed hopper with visible settling pellets
/// - Micro-vibrating blower housing with spinning turbine impeller
/// - Airflow jet cone + streaks
/// - Parabolic 3D-shaded pellets hitting a dual-sine aqua water wave
/// - Surface splash droplets + expanding ripples
/// - Underwater sinking pellets trailing tiny rising air bubbles
class DispensingBlowerAnimation extends StatefulWidget {
  const DispensingBlowerAnimation({super.key});

  @override
  State<DispensingBlowerAnimation> createState() =>
      _DispensingBlowerAnimationState();
}

class _DispensingBlowerAnimationState extends State<DispensingBlowerAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: 0.22),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              painter: _BlowerPelletsPainter(progress: _controller.value),
              size: Size.infinite,
            );
          },
        ),
      ),
    );
  }
}

class _PelletSpec {
  final double phaseOffset;
  final double vxFrac;
  final double vyFrac;
  final double radius;
  final double sinkDrift;

  const _PelletSpec(
    this.phaseOffset,
    this.vxFrac,
    this.vyFrac,
    this.radius,
    this.sinkDrift,
  );
}

class _BlowerPelletsPainter extends CustomPainter {
  final double progress;
  const _BlowerPelletsPainter({required this.progress});

  static const _pelletFill = Color(0xFFC86D25);
  static const _pelletHighlight = Color(0xFFF6AD55);
  static const _pelletStroke = Color(0xFF78350F);

  static const List<_PelletSpec> _pellets = [
    _PelletSpec(0.00, 0.30, -0.28, 3.3, 4.0),
    _PelletSpec(0.11, 0.48, -0.40, 3.6, -3.5),
    _PelletSpec(0.22, 0.38, -0.18, 3.1, 3.0),
    _PelletSpec(0.33, 0.60, -0.35, 3.5, -4.2),
    _PelletSpec(0.44, 0.34, -0.24, 3.2, 2.8),
    _PelletSpec(0.55, 0.53, -0.43, 3.6, -2.5),
    _PelletSpec(0.66, 0.43, -0.21, 3.2, 3.6),
    _PelletSpec(0.77, 0.64, -0.32, 3.4, -3.0),
    _PelletSpec(0.88, 0.36, -0.36, 3.3, 2.4),
  ];

  static const _ambientBubbles = [
    (0.32, 0.15, 2.0),
    (0.48, 0.58, 2.4),
    (0.64, 0.34, 1.8),
    (0.79, 0.81, 2.3),
    (0.90, 0.46, 1.9),
  ];

  double _waveYAt(double x, double w, double baseWaterY, double wavePhase) {
    final frac = (x / w).clamp(0.0, 1.0);
    return baseWaterY +
        math.sin(frac * math.pi * 3.2 - wavePhase) * 2.6 +
        math.cos(frac * math.pi * 5.6 + wavePhase * 1.4) * 1.1;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final baseWaterY = h * 0.68;
    final wavePhase = progress * 2 * math.pi * 2.0;

    // 1. Soft aquatic sky backdrop
    final skyRect = Rect.fromLTWH(0, 0, w, h);
    canvas.drawRect(
      skyRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF6FEFE), Color(0xFFE4F7F8)],
        ).createShader(skyRect),
    );

    // 2. Back subtle wave layer for depth
    final backWavePath = Path()..moveTo(0, h);
    for (var i = 0; i <= 32; i++) {
      final x = w * (i / 32);
      final y =
          baseWaterY -
          2.0 +
          math.sin((i / 32) * math.pi * 2.8 + wavePhase * 0.8) * 2.4;
      backWavePath.lineTo(x, y);
    }
    backWavePath
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(
      backWavePath,
      Paint()..color = const Color(0xFF9EE7EA).withValues(alpha: 0.55),
    );

    // 3. Foreground animated water body
    final waterPath = Path()..moveTo(0, h);
    final crestPath = Path();
    for (var i = 0; i <= 36; i++) {
      final x = w * (i / 36);
      final y = _waveYAt(x, w, baseWaterY, wavePhase);
      waterPath.lineTo(x, y);
      if (i == 0) {
        crestPath.moveTo(x, y);
      } else {
        crestPath.lineTo(x, y);
      }
    }
    waterPath
      ..lineTo(w, h)
      ..close();

    final waterRect = Rect.fromLTWH(0, baseWaterY - 6, w, h - baseWaterY + 6);
    canvas.drawPath(
      waterPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFFB5F0F2),
            Color(0xFF6AD3D7),
            Color(0xFF2AA7AD),
          ],
        ).createShader(waterRect),
    );

    // Tank floor subtle substrate band
    canvas.drawRect(
      Rect.fromLTWH(0, h - 5.5, w, 5.5),
      Paint()..color = const Color(0xFF0B3C49).withValues(alpha: 0.18),
    );

    // Crisp aqua surface crest highlight
    canvas.drawPath(
      crestPath,
      Paint()
        ..color = const Color(0xFF159A9C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    // Gentle ambient underwater bubbles
    final ambFill = Paint()..style = PaintingStyle.fill;
    final ambRim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final (bx, phase, br) in _ambientBubbles) {
      final bt = (progress * 1.2 + phase) % 1.0;
      final ba = math.sin(bt * math.pi) * 0.55;
      final x = w * bx + math.sin(bt * 2 * math.pi) * 2.2;
      final y = h - 7 - bt * (h - baseWaterY - 10);
      ambFill.color = Colors.white.withValues(alpha: ba * 0.45);
      ambRim.color = Colors.white.withValues(alpha: ba * 0.8);
      canvas.drawCircle(Offset(x, y), br, ambFill);
      canvas.drawCircle(Offset(x, y), br, ambRim);
    }

    // 4. Feeder Hopper + Vibrating Blower Unit + Spinning Turbine (left)
    final humDx = math.sin(progress * 2 * math.pi * 14) * 0.45;
    final humDy = math.cos(progress * 2 * math.pi * 14) * 0.35;

    canvas.save();
    canvas.translate(humDx, humDy);

    final bx = w * 0.055;
    final by = h * 0.25;
    final bw = w * 0.15;
    final bh = h * 0.35;

    // Top conical feed hopper
    final hopperTopY = h * 0.07;
    final hopperBotY = by + 2;
    final hopperPath = Path()
      ..moveTo(bx - w * 0.012, hopperTopY)
      ..lineTo(bx + bw + w * 0.012, hopperTopY)
      ..lineTo(bx + bw * 0.82, hopperBotY)
      ..lineTo(bx + bw * 0.18, hopperBotY)
      ..close();
    canvas.drawPath(hopperPath, Paint()..color = const Color(0xFF1E4E5C));

    // Hopper lid rim
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(bx - w * 0.018, hopperTopY - 2.5, bw + w * 0.036, 4),
        const Radius.circular(2),
      ),
      Paint()..color = AppColors.primary,
    );

    // Settling feed level inside hopper window
    final windowPath = Path()
      ..moveTo(bx + bw * 0.12, hopperTopY + 4)
      ..lineTo(bx + bw * 0.88, hopperTopY + 4)
      ..lineTo(bx + bw * 0.74, hopperBotY - 2)
      ..lineTo(bx + bw * 0.26, hopperBotY - 2)
      ..close();
    canvas.save();
    canvas.clipPath(windowPath);
    canvas.drawRect(
      Rect.fromLTWH(bx, hopperTopY, bw, hopperBotY - hopperTopY),
      Paint()..color = const Color(0xFFE2E8F0).withValues(alpha: 0.88),
    );
    final settleShift = (progress * 3.0) % 1.0 * 1.8;
    canvas.drawRect(
      Rect.fromLTWH(
        bx,
        hopperTopY + 6.5 + settleShift,
        bw,
        hopperBotY - hopperTopY,
      ),
      Paint()..color = _pelletFill,
    );
    canvas.restore();

    // Angled blower nozzle
    final nozzleBaseX = bx + bw * 0.84;
    final nozzleTipX = bx + bw + w * 0.088;
    final nozzlePath = Path()
      ..moveTo(nozzleBaseX, by + bh * 0.30)
      ..lineTo(nozzleTipX, by + bh * 0.16)
      ..lineTo(nozzleTipX, by + bh * 0.62)
      ..lineTo(nozzleBaseX, by + bh * 0.82)
      ..close();
    canvas.drawPath(nozzlePath, Paint()..color = const Color(0xFF0F3540));

    // Nozzle teal collar accent
    canvas.drawLine(
      Offset(nozzleTipX - 1.5, by + bh * 0.18),
      Offset(nozzleTipX - 1.5, by + bh * 0.60),
      Paint()
        ..color = AppColors.primary
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    // Main blower housing
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(bx, by, bw, bh),
      const Radius.circular(7),
    );
    canvas.drawRRect(bodyRect, Paint()..color = AppColors.dark);

    // Spinning turbine impeller dial on blower housing
    final fanCenter = Offset(bx + bw * 0.50, by + bh * 0.52);
    final fanRadius = math.min(bw, bh) * 0.31;
    canvas.drawCircle(
      fanCenter,
      fanRadius + 1.8,
      Paint()..color = AppColors.primary.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      fanCenter,
      fanRadius,
      Paint()..color = const Color(0xFF072831),
    );
    final bladePaint = Paint()
      ..color = const Color(0xFF67E8F9)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final spinAngle = progress * 2 * math.pi * 4.0;
    for (var b = 0; b < 4; b++) {
      final a = spinAngle + b * (math.pi / 2);
      canvas.drawLine(
        fanCenter,
        Offset(
          fanCenter.dx + math.cos(a) * (fanRadius * 0.78),
          fanCenter.dy + math.sin(a) * (fanRadius * 0.78),
        ),
        bladePaint,
      );
    }
    canvas.drawCircle(fanCenter, 2.0, Paint()..color = Colors.white);

    canvas.restore();

    final spawnX = nozzleTipX + 1;
    final spawnY = by + bh * 0.39;

    // 5. Translucent airflow jet cone + animated wind streaks
    final conePath = Path()
      ..moveTo(spawnX, spawnY - 5)
      ..lineTo(spawnX + w * 0.20, spawnY - 16)
      ..lineTo(spawnX + w * 0.22, spawnY + 11)
      ..lineTo(spawnX, spawnY + 5)
      ..close();
    canvas.drawPath(
      conePath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            AppColors.primary.withValues(alpha: 0.20),
            AppColors.primary.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTWH(spawnX, spawnY - 16, w * 0.22, 28)),
    );

    final airPaint = Paint()
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 3; i++) {
      final t = (progress * 2.5 + i * 0.33) % 1.0;
      final startX = spawnX + 3 + t * (w * 0.09);
      final yOff = (i - 1) * 4.2 - t * 2.0;
      airPaint.color = AppColors.primary.withValues(alpha: (1.0 - t) * 0.55);
      canvas.drawLine(
        Offset(startX, spawnY + yOff),
        Offset(startX + w * 0.048, spawnY + yOff - 1.2),
        airPaint,
      );
    }

    // 6. Airborne pellets -> Splash droplets & ripples -> Sinking pellets
    final gravity = h * 1.75;
    final pelletFillPaint = Paint()..color = _pelletFill;
    final pelletHiPaint = Paint()..color = _pelletHighlight;
    final pelletStrokePaint = Paint()
      ..color = _pelletStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final ripplePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35;
    final dropletPaint = Paint()..style = PaintingStyle.fill;

    for (final p in _pellets) {
      final cycle = (progress + p.phaseOffset) % 1.0;
      final vx = w * p.vxFrac;
      final vy0 = h * p.vyFrac;

      final uHit = _solveWaterHitTime(spawnY, vy0, gravity, baseWaterY);
      final hitCycle = (uHit * 0.58).clamp(0.25, 0.62);
      final hitX = spawnX + vx * (uHit * 1.12);
      final surfaceHitY = _waveYAt(hitX, w, baseWaterY, wavePhase);

      if (cycle < hitCycle) {
        // Airborne parabolic flight
        final u = (cycle / hitCycle) * uHit;
        final x = spawnX + vx * (u * 1.12);
        final y = spawnY + vy0 * u + 0.5 * gravity * u * u;
        _drawShadedPellet(
          canvas,
          Offset(x, math.min(y, surfaceHitY)),
          p.radius,
          pelletFillPaint,
          pelletHiPaint,
          pelletStrokePaint,
        );
      } else {
        // Post-impact: surface splash + underwater sinking toward crayfish floor
        final sinkT = ((cycle - hitCycle) / (1.0 - hitCycle)).clamp(0.0, 1.0);

        // Surface expanding oval ripple + splash droplets during first half
        if (sinkT < 0.62) {
          final rT = sinkT / 0.62;
          final rx = 4.0 + rT * 14.0;
          final ry = 1.6 + rT * 2.8;
          ripplePaint.color = Colors.white.withValues(
            alpha: (1.0 - rT) * 0.85,
          );
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(hitX, surfaceHitY),
              width: rx * 2,
              height: ry * 2,
            ),
            ripplePaint,
          );

          if (rT < 0.55) {
            final dT = rT / 0.55;
            final arcLift = math.sin(dT * math.pi) * 7.5;
            dropletPaint.color = const Color(
              0xFF159A9C,
            ).withValues(alpha: (1.0 - dT) * 0.85);
            canvas.drawCircle(
              Offset(hitX - 3.0 - dT * 5.5, surfaceHitY - arcLift),
              1.6,
              dropletPaint,
            );
            canvas.drawCircle(
              Offset(hitX + 3.0 + dT * 5.5, surfaceHitY - arcLift * 0.85),
              1.4,
              dropletPaint,
            );
          }
        }

        // Underwater sinking pellet (fades softly as it settles on tank floor)
        final maxDepth = h - surfaceHitY - 7.0;
        final sinkEase = Curves.easeOutQuad.transform(sinkT);
        final px =
            hitX +
            math.sin(sinkT * math.pi * 2.0) * p.sinkDrift +
            sinkT * 3.5;
        final py = surfaceHitY + 2.0 + sinkEase * maxDepth;
        final underwaterAlpha = (1.0 - (sinkT - 0.65).clamp(0.0, 0.35) / 0.35)
            .clamp(0.0, 1.0);

        if (underwaterAlpha > 0.04) {
          final subFill = Paint()
            ..color = _pelletFill.withValues(alpha: underwaterAlpha * 0.88);
          final subHi = Paint()
            ..color = _pelletHighlight.withValues(alpha: underwaterAlpha * 0.8);
          final subStroke = Paint()
            ..color = _pelletStroke.withValues(alpha: underwaterAlpha * 0.82)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.95;
          _drawShadedPellet(
            canvas,
            Offset(px, py),
            p.radius * 0.94,
            subFill,
            subHi,
            subStroke,
          );

          // Tiny trailing air bubble rising behind sinking pellet
          if (sinkT < 0.7) {
            canvas.drawCircle(
              Offset(px - 1.2, py - p.radius - 3.5 - sinkT * 5.0),
              1.3,
              Paint()
                ..color = Colors.white.withValues(
                  alpha: (0.7 - sinkT) * 0.85,
                ),
            );
          }
        }
      }
    }
  }

  void _drawShadedPellet(
    Canvas canvas,
    Offset center,
    double radius,
    Paint fill,
    Paint highlight,
    Paint stroke,
  ) {
    canvas.drawCircle(center, radius, fill);
    canvas.drawCircle(
      Offset(center.dx - radius * 0.28, center.dy - radius * 0.28),
      radius * 0.34,
      highlight,
    );
    canvas.drawCircle(center, radius, stroke);
  }

  static double _solveWaterHitTime(
    double y0,
    double vy0,
    double g,
    double targetY,
  ) {
    final a = 0.5 * g;
    final c = y0 - targetY;
    final disc = vy0 * vy0 - 4 * a * c;
    if (disc <= 0) return 0.68;
    return (-vy0 + math.sqrt(disc)) / (2 * a);
  }

  @override
  bool shouldRepaint(_BlowerPelletsPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Pulsing concentric signal rings shown while waiting for the ESP32 feeder to
/// acknowledge a Feed Now command.
class FeederWaitingPulse extends StatefulWidget {
  const FeederWaitingPulse({super.key});

  @override
  State<FeederWaitingPulse> createState() => _FeederWaitingPulseState();
}

class _FeederWaitingPulseState extends State<FeederWaitingPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 108,
      height: 108,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, child) {
          return CustomPaint(
            painter: _RadarRingsPainter(progress: _ctrl.value),
            child: Center(
              child: Transform.scale(
                scale: 1.0 + math.sin(_ctrl.value * 2 * math.pi) * 0.04,
                child: child,
              ),
            ),
          );
        },
        child: Container(
          width: 62,
          height: 62,
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.28),
              width: 1.4,
            ),
          ),
          child: Image.asset(
            'assets/images/FeedingImage.png',
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}

class _RadarRingsPainter extends CustomPainter {
  final double progress;
  const _RadarRingsPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = size.width * 0.50;
    final minR = size.width * 0.28;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    for (var i = 0; i < 3; i++) {
      final t = (progress + i / 3.0) % 1.0;
      final r = minR + (maxR - minR) * Curves.easeOutQuad.transform(t);
      final alpha = (1.0 - t) * 0.48;
      ringPaint.color = AppColors.primary.withValues(alpha: alpha);
      canvas.drawCircle(center, r, ringPaint);
    }
  }

  @override
  bool shouldRepaint(_RadarRingsPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Celebratory elastic-pop badge with expanding ring burst when dispensing
/// completes, or attention badge on failure.
class FeederOutcomeBadge extends StatefulWidget {
  final bool isSuccess;
  const FeederOutcomeBadge({super.key, required this.isSuccess});

  @override
  State<FeederOutcomeBadge> createState() => _FeederOutcomeBadgeState();
}

class _FeederOutcomeBadgeState extends State<FeederOutcomeBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isSuccess ? AppColors.success : AppColors.critical;
    final icon = widget.isSuccess
        ? Icons.check_circle_rounded
        : Icons.error_outline_rounded;

    return SizedBox(
      width: 96,
      height: 96,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final v = _ctrl.value;
          final scale = Curves.easeOutBack.transform(
            (v / 0.72).clamp(0.0, 1.0),
          );
          return Stack(
            alignment: Alignment.center,
            children: [
              if (widget.isSuccess)
                CustomPaint(
                  size: const Size(96, 96),
                  painter: _SuccessBurstPainter(
                    progress: v,
                    color: accent,
                  ),
                ),
              Transform.scale(
                scale: 0.45 + 0.55 * scale,
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.13),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: accent.withValues(alpha: 0.25),
                      width: 1.4,
                    ),
                  ),
                  child: Icon(icon, color: accent, size: 42),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SuccessBurstPainter extends CustomPainter {
  final double progress;
  final Color color;

  const _SuccessBurstPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final ringT = Curves.easeOutCubic.transform(progress);
    final alpha = (1.0 - progress).clamp(0.0, 1.0);

    canvas.drawCircle(
      center,
      28 + 19 * ringT,
      Paint()
        ..color = color.withValues(alpha: alpha * 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    final dotPaint = Paint()
      ..color = color.withValues(alpha: alpha * 0.75)
      ..style = PaintingStyle.fill;
    for (var i = 0; i < 8; i++) {
      final a = i * (math.pi / 4) + 0.2;
      final dist = 26 + 21 * ringT;
      canvas.drawCircle(
        Offset(
          center.dx + math.cos(a) * dist,
          center.dy + math.sin(a) * dist,
        ),
        2.2 * (1.0 - progress * 0.5),
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_SuccessBurstPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Polished animated modal card for the 4 feeder states (waiting, dispensing,
/// done, failed) with backdrop blur, context pills, and live shimmer bar.
class FeederDispenseModal extends StatelessWidget {
  final String stageKey;
  final bool isWaiting;
  final bool isDispensing;
  final bool isDone;
  final bool isFailed;
  final String modeLabel;
  final IconData modeIcon;
  final double? grams;
  final String title;
  final String subtitle;

  const FeederDispenseModal({
    super.key,
    required this.stageKey,
    required this.isWaiting,
    required this.isDispensing,
    required this.isDone,
    required this.isFailed,
    required this.modeLabel,
    required this.modeIcon,
    required this.grams,
    required this.title,
    required this.subtitle,
  });

  String? _formattedDose() {
    final g = grams;
    if (g == null || !g.isFinite || g <= 0) return null;
    return g == g.roundToDouble()
        ? '${g.toInt()} g'
        : '${g.toStringAsFixed(1)} g';
  }

  @override
  Widget build(BuildContext context) {
    final doseLabel = _formattedDose();
    final accentColor = isFailed
        ? AppColors.critical
        : isDone
        ? AppColors.success
        : AppColors.primary;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 4.5, sigmaY: 4.5),
        child: ColoredBox(
          color: AppColors.dark.withValues(alpha: 0.28),
          child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 332),
            margin: const EdgeInsets.symmetric(horizontal: 32),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: accentColor.withValues(alpha: 0.18),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.dark.withValues(alpha: 0.16),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Context & Dose Chip Header
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(modeIcon, size: 12, color: accentColor),
                            const SizedBox(width: 5),
                            Text(
                              modeLabel,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: accentColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (doseLabel != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.dark.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.scale_rounded,
                                size: 11.5,
                                color: AppColors.dark,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                doseLabel,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.dark,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Animated Stage Visual
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.94, end: 1.0).animate(
                          anim,
                        ),
                        child: child,
                      ),
                    ),
                    child: switch ((isDispensing, isWaiting)) {
                      (true, _) => const SizedBox(
                        key: ValueKey('stage-dispensing'),
                        width: double.infinity,
                        height: 128,
                        child: DispensingBlowerAnimation(),
                      ),
                      (_, true) => const KeyedSubtree(
                        key: ValueKey('stage-waiting'),
                        child: FeederWaitingPulse(),
                      ),
                      _ => KeyedSubtree(
                        key: ValueKey('stage-outcome-$isDone'),
                        child: FeederOutcomeBadge(isSuccess: isDone),
                      ),
                    },
                  ),
                  const SizedBox(height: 16),

                  // Title & Subtitle
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Column(
                      key: ValueKey<String>(stageKey),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.dark,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: AppColors.dark.withValues(alpha: 0.62),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Sleek Shimmer Progress Bar while active
                  if (isWaiting || isDispensing) ...[
                    const SizedBox(height: 16),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        minHeight: 4.5,
                        backgroundColor: AppColors.primary.withValues(
                          alpha: 0.13,
                        ),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}
