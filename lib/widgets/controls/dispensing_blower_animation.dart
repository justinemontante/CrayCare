import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Compact blower-scattering-pellets animation shown inside the feeding
/// overlay modal while [FeederService.isRunning] is true.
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
      duration: const Duration(milliseconds: 1800),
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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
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
  final double vxFrac; // horizontal travel as fraction of canvas width
  final double vyFrac; // initial upward velocity as fraction of canvas height
  final double radius;

  const _PelletSpec(this.phaseOffset, this.vxFrac, this.vyFrac, this.radius);
}

class _BlowerPelletsPainter extends CustomPainter {
  final double progress;
  const _BlowerPelletsPainter({required this.progress});

  static const _skyColor = Color(0xFFDDF0FD);
  static const _waterBodyColor = Color(0xFFBAE6FD);
  static const _waterLineColor = Color(0xFF00A6FB);
  static const _blowerColor = Color(0xFF475569);
  static const _nozzleColor = Color(0xFF334155);
  static const _airColor = Color(0xFF94A3B8);
  static const _pelletFill = Color(0xFFB46424);
  static const _pelletStroke = Color(0xFF703A10);

  // Staggered pellets so several are mid-air immediately at t = 0.
  static const List<_PelletSpec> _pellets = [
    _PelletSpec(0.00, 0.28, -0.30, 3.3),
    _PelletSpec(0.14, 0.45, -0.42, 3.6),
    _PelletSpec(0.28, 0.36, -0.18, 3.2),
    _PelletSpec(0.42, 0.58, -0.36, 3.5),
    _PelletSpec(0.56, 0.32, -0.26, 3.3),
    _PelletSpec(0.70, 0.50, -0.45, 3.5),
    _PelletSpec(0.84, 0.40, -0.22, 3.2),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final waterY = h * 0.79;

    // 1. Sky background
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = _skyColor,
    );

    // 2. Water body and surface line
    canvas.drawRect(
      Rect.fromLTWH(0, waterY, w, h - waterY),
      Paint()..color = _waterBodyColor,
    );
    canvas.drawLine(
      Offset(4, waterY),
      Offset(w - 4, waterY),
      Paint()
        ..color = _waterLineColor
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    // 3. Blower body (upper-left) with chamfered corners & tilted nozzle
    final bx = w * 0.06;
    final by = h * 0.14;
    final bw = w * 0.135;
    final bh = h * 0.43;

    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(bx, by, bw, bh),
      const Radius.circular(5),
    );
    canvas.drawRRect(bodyRect, Paint()..color = _blowerColor);

    final nozzleBaseX = bx + bw * 0.88;
    final nozzleTipX = bx + bw + w * 0.085;
    final nozzlePath = Path()
      ..moveTo(nozzleBaseX, by + bh * 0.44)
      ..lineTo(nozzleTipX, by + bh * 0.24)
      ..lineTo(nozzleTipX, by + bh * 0.68)
      ..lineTo(nozzleBaseX, by + bh * 0.90)
      ..close();
    canvas.drawPath(nozzlePath, Paint()..color = _nozzleColor);

    final spawnX = nozzleTipX - 1;
    final spawnY = by + bh * 0.46;

    // 4. Subtle air puff lines exiting nozzle
    final airPaint = Paint()
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 2; i++) {
      final t = (progress * 2.0 + i * 0.5) % 1.0;
      final startX = spawnX + 4 + t * (w * 0.055);
      final yOff = (i == 0 ? -4.5 : 3.5) - t * 1.5;
      final alpha = (1.0 - t) * 0.65;
      airPaint.color = _airColor.withValues(alpha: alpha);
      canvas.drawLine(
        Offset(startX, spawnY + yOff),
        Offset(startX + w * 0.038, spawnY + yOff - 1.2),
        airPaint,
      );
    }

    // 5. Parabolic pellets + water surface splash ripples
    final gravity = h * 1.85;
    final pelletFillPaint = Paint()..color = _pelletFill;
    final pelletStrokePaint = Paint()
      ..color = _pelletStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    final ripplePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    for (final p in _pellets) {
      final cycle = (progress + p.phaseOffset) % 1.0;
      const flightWindow = 0.72;
      final vx = w * p.vxFrac;
      final vy0 = h * p.vyFrac;

      if (cycle < flightWindow) {
        final u = cycle / flightWindow; // 0..1 across flight
        final x = spawnX + vx * (u * 1.15);
        final y = spawnY + vy0 * u + 0.5 * gravity * u * u;

        if (y <= waterY) {
          canvas.drawCircle(Offset(x, y), p.radius, pelletFillPaint);
          canvas.drawCircle(Offset(x, y), p.radius, pelletStrokePaint);
        } else {
          // Pellet just hit the water -> render expanding ripple
          final splashT = ((y - waterY) / (h * 0.35)).clamp(0.0, 1.0);
          final rippleRx = 4.0 + splashT * 10.0;
          final rippleRy = 1.8 + splashT * 2.6;
          ripplePaint.color = _waterLineColor.withValues(
            alpha: (1.0 - splashT) * 0.85,
          );
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(x, waterY),
              width: rippleRx * 2,
              height: rippleRy * 2,
            ),
            ripplePaint,
          );
        }
      } else {
        // Tail end of ripple after flight ends
        final uHit = _solveWaterHitTime(spawnY, vy0, gravity, waterY);
        final hitX = spawnX + vx * (uHit * 1.15);
        final postT = ((cycle - flightWindow) / (1.0 - flightWindow)).clamp(
          0.0,
          1.0,
        );
        final rippleRx = 7.0 + postT * 11.0;
        final rippleRy = 2.4 + postT * 2.5;
        ripplePaint.color = _waterLineColor.withValues(
          alpha: (1.0 - postT) * 0.6,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(hitX, waterY),
            width: rippleRx * 2,
            height: rippleRy * 2,
          ),
          ripplePaint,
        );
      }
    }
  }

  static double _solveWaterHitTime(
    double y0,
    double vy0,
    double g,
    double targetY,
  ) {
    // 0.5*g*u^2 + vy0*u + (y0 - targetY) = 0
    final a = 0.5 * g;
    final c = y0 - targetY;
    final disc = vy0 * vy0 - 4 * a * c;
    if (disc <= 0) return 0.7;
    return (-vy0 + math.sqrt(disc)) / (2 * a);
  }

  @override
  bool shouldRepaint(_BlowerPelletsPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
