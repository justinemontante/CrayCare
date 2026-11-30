import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../services/connectivity_service.dart';
import '../../services/sensor_service.dart';
import '../../services/tank_service.dart';
import '../../theme/app_colors.dart';

/// Full-screen aquatic bubble curtain shown over [MainShell] during initial
/// entry from Splash or Login.
///
/// While this curtain animates at 60fps on top, [DashboardScreen],
/// [SensorService], and [TankService] mount and connect to Firestore
/// underneath—completely hiding transient "Connecting to sensors..." states
/// before lifting upward like receding tank water.
class AquaDashboardCurtain extends StatefulWidget {
  final bool isRoleLoaded;
  final bool isAdmin;
  final VoidCallback? onRevealStart;
  final VoidCallback onCompleted;

  const AquaDashboardCurtain({
    super.key,
    required this.isRoleLoaded,
    required this.isAdmin,
    this.onRevealStart,
    required this.onCompleted,
  });

  @override
  State<AquaDashboardCurtain> createState() => _AquaDashboardCurtainState();
}

class _AquaDashboardCurtainState extends State<AquaDashboardCurtain>
    with TickerProviderStateMixin {
  static const _minOwnerHold = Duration(milliseconds: 680);
  static const _minAdminHold = Duration(milliseconds: 420);
  static const _maxHold = Duration(milliseconds: 1450);

  late final AnimationController _loopController;
  late final AnimationController _exitController;
  Timer? _minHoldTimer;
  Timer? _maxHoldTimer;
  Timer? _readyBadgeTimer;

  bool _minHoldElapsed = false;
  bool _showingReadyState = false;
  bool _isExiting = false;

  @override
  void initState() {
    super.initState();
    _loopController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();

    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          widget.onCompleted();
        }
      });

    SensorService.instance.addListener(_evaluateReadiness);
    TankService.instance.addListener(_evaluateReadiness);

    final minHold = widget.isAdmin ? _minAdminHold : _minOwnerHold;
    _minHoldTimer = Timer(minHold, () {
      if (!mounted) return;
      _minHoldElapsed = true;
      _evaluateReadiness();
    });

    _maxHoldTimer = Timer(_maxHold, () {
      if (!mounted) return;
      _triggerReveal();
    });
  }

  @override
  void didUpdateWidget(covariant AquaDashboardCurtain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRoleLoaded != widget.isRoleLoaded ||
        oldWidget.isAdmin != widget.isAdmin) {
      _evaluateReadiness();
    }
  }

  bool get _isBackendReady {
    if (!widget.isRoleLoaded) return false;
    if (widget.isAdmin) return true;
    if (!ConnectivityService.instance.isOnline) return true;

    final ss = SensorService.instance;
    final ts = TankService.instance;
    final hasAnySensorValue = SensorService.sensorKeys.any(ss.hasSensorData);

    if (ss.lastError != null) return true;
    if (ts.isInitialized && (ss.initialDataLoaded || hasAnySensorValue)) {
      return true;
    }
    return false;
  }

  void _evaluateReadiness() {
    if (_isExiting || !_minHoldElapsed) return;
    if (_isBackendReady) {
      _triggerReveal();
    }
  }

  void _triggerReveal() {
    if (_isExiting) return;
    _isExiting = true;
    _minHoldTimer?.cancel();
    _maxHoldTimer?.cancel();

    if (mounted) {
      setState(() => _showingReadyState = true);
    }

    // Brief 130ms beat so the user catches the crisp "Tank ready" confirmation
    // right as the water curtain begins lifting and cards cascade in.
    _readyBadgeTimer = Timer(const Duration(milliseconds: 130), () {
      if (!mounted) return;
      widget.onRevealStart?.call();
      _exitController.forward();
    });
  }

  @override
  void dispose() {
    _minHoldTimer?.cancel();
    _maxHoldTimer?.cancel();
    _readyBadgeTimer?.cancel();
    SensorService.instance.removeListener(_evaluateReadiness);
    TankService.instance.removeListener(_evaluateReadiness);
    _loopController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: _isExiting,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_loopController, _exitController]),
          builder: (context, _) {
            final exitT = Curves.easeInOutCubic.transform(
              _exitController.value,
            );
            final fadeOut = (1.0 -
                    Curves.easeInCubic.transform(
                      ((_exitController.value - 0.35) / 0.65).clamp(0.0, 1.0),
                    ))
                .clamp(0.0, 1.0);

            return Opacity(
              opacity: fadeOut,
              child: ClipPath(
                clipper: _LiquidCurtainClipper(
                  liftProgress: exitT,
                  wavePhase: _loopController.value * 2 * math.pi,
                ),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFFF9FFFF),
                        Color(0xFFEEFCFC),
                        Color(0xFFDEF6F7),
                        Color(0xFFCBECEF),
                      ],
                      stops: [0.0, 0.38, 0.76, 1.0],
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        painter: _AquaCurtainBubblesPainter(
                          loopProgress: _loopController.value,
                          exitProgress: exitT,
                        ),
                      ),
                      Center(
                        child: Transform.translate(
                          offset: Offset(0, -36.0 * exitT),
                          child: Transform.scale(
                            scale: 1.0 - 0.06 * exitT,
                            child: _buildCenterBadge(_loopController.value),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildCenterBadge(double loopValue) {
    final angle = loopValue * 2 * math.pi;
    final breath = 1.0 + math.sin(angle) * 0.035;
    final statusLabel = widget.isAdmin
        ? (_showingReadyState ? 'Workspace ready' : 'Preparing console...')
        : (_showingReadyState ? 'Tank ready' : 'Syncing tank sensors...');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 112,
          height: 112,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Outer soft glowing water halo
              Transform.scale(
                scale: breath * 1.06,
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        AppColors.primary.withValues(alpha: 0.18),
                        AppColors.primary.withValues(alpha: 0.05),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              // Rotating aqua ripple arcs
              CustomPaint(
                size: const Size(104, 104),
                painter: _RippleOrbitPainter(angle: angle),
              ),
              // Frosted white-aqua emblem disc
              Transform.scale(
                scale: breath,
                child: Container(
                  width: 72,
                  height: 72,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.22),
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.16),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Image.asset('assets/images/logo.png'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.18),
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.dark.withValues(alpha: 0.05),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Row(
              key: ValueKey<bool>(_showingReadyState),
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _showingReadyState
                      ? Icons.check_circle_rounded
                      : Icons.water_drop_rounded,
                  size: 14,
                  color: _showingReadyState
                      ? AppColors.success
                      : AppColors.primary,
                ),
                const SizedBox(width: 7),
                Text(
                  statusLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.dark,
                    letterSpacing: 0.1,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Clips the bottom of the curtain with a smooth dual-sine water wave as it
/// rises upward from bottom to top during reveal.
class _LiquidCurtainClipper extends CustomClipper<Path> {
  final double liftProgress;
  final double wavePhase;

  const _LiquidCurtainClipper({
    required this.liftProgress,
    required this.wavePhase,
  });

  @override
  Path getClip(Size size) {
    if (liftProgress <= 0.001) {
      return Path()..addRect(Offset.zero & size);
    }
    if (liftProgress >= 0.999) {
      return Path();
    }

    final baseBottomY = size.height * (1.0 - liftProgress * 1.08);
    final waveAmp = 22.0 * math.sin(liftProgress * math.pi);
    final path = Path()..moveTo(0, 0);

    const steps = 36;
    final startY = baseBottomY + math.sin(wavePhase) * waveAmp;
    path.lineTo(0, startY.clamp(0.0, size.height));

    for (var i = 1; i <= steps; i++) {
      final frac = i / steps;
      final x = size.width * frac;
      final primaryWave = math.sin(frac * math.pi * 2.2 + wavePhase) * waveAmp;
      final secondaryWave =
          math.cos(frac * math.pi * 4.0 - wavePhase * 1.3) * (waveAmp * 0.35);
      final y = (baseBottomY + primaryWave + secondaryWave).clamp(
        0.0,
        size.height,
      );
      path.lineTo(x, y);
    }

    path
      ..lineTo(size.width, 0)
      ..close();
    return path;
  }

  @override
  bool shouldReclip(_LiquidCurtainClipper oldClipper) =>
      oldClipper.liftProgress != liftProgress ||
      oldClipper.wavePhase != wavePhase;
}

class _RippleOrbitPainter extends CustomPainter {
  final double angle;
  const _RippleOrbitPainter({required this.angle});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r1 = size.width * 0.44;
    final r2 = size.width * 0.49;

    final p1 = Paint()
      ..color = AppColors.primary.withValues(alpha: 0.38)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;

    final p2 = Paint()
      ..color = const Color(0xFF52C283).withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r1),
      angle,
      math.pi * 0.72,
      false,
      p1,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r1),
      angle + math.pi,
      math.pi * 0.72,
      false,
      p1,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r2),
      -angle * 0.8 + 0.6,
      math.pi * 0.55,
      false,
      p2,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r2),
      -angle * 0.8 + 0.6 + math.pi,
      math.pi * 0.55,
      false,
      p2,
    );
  }

  @override
  bool shouldRepaint(_RippleOrbitPainter oldDelegate) =>
      oldDelegate.angle != angle;
}

class _AquaCurtainBubblesPainter extends CustomPainter {
  final double loopProgress;
  final double exitProgress;

  const _AquaCurtainBubblesPainter({
    required this.loopProgress,
    required this.exitProgress,
  });

  // (xFrac, phase, speedMult, radius, wobblePx, layerAlpha)
  static const _bubbles = [
    (0.08, 0.05, 1.0, 4.2, 6.0, 0.55),
    (0.14, 0.42, 1.3, 7.5, 9.0, 0.72),
    (0.19, 0.78, 0.9, 3.2, 4.5, 0.48),
    (0.25, 0.18, 1.1, 5.8, 7.5, 0.68),
    (0.31, 0.63, 1.4, 9.2, 10.5, 0.78),
    (0.36, 0.91, 1.0, 3.8, 5.0, 0.52),
    (0.43, 0.29, 1.2, 6.4, 8.0, 0.66),
    (0.49, 0.71, 0.8, 2.8, 4.0, 0.44),
    (0.54, 0.11, 1.3, 8.4, 9.5, 0.74),
    (0.60, 0.52, 1.0, 4.6, 6.5, 0.58),
    (0.66, 0.84, 1.2, 6.8, 8.2, 0.70),
    (0.72, 0.23, 1.4, 9.6, 11.0, 0.80),
    (0.77, 0.67, 0.9, 3.5, 5.2, 0.50),
    (0.83, 0.37, 1.1, 5.5, 7.0, 0.64),
    (0.89, 0.94, 1.3, 7.8, 9.2, 0.75),
    (0.93, 0.15, 1.0, 4.0, 5.8, 0.54),
    // Secondary effervescent micro-bubbles
    (0.11, 0.60, 1.5, 2.6, 3.8, 0.45),
    (0.22, 0.95, 1.6, 3.0, 4.2, 0.50),
    (0.39, 0.48, 1.5, 2.5, 3.5, 0.42),
    (0.57, 0.33, 1.7, 3.1, 4.4, 0.48),
    (0.70, 0.04, 1.5, 2.7, 3.9, 0.46),
    (0.86, 0.57, 1.6, 3.3, 4.6, 0.52),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;
    final shinePaint = Paint()..style = PaintingStyle.fill;

    for (final (bx, phase, speed, r, wobble, maxAlpha) in _bubbles) {
      final rawT = (loopProgress * speed + phase) % 1.0;
      final alpha = (math.sin(rawT * math.pi) * maxAlpha).clamp(0.0, maxAlpha);
      if (alpha <= 0.015) continue;

      final wobbleOffset =
          math.sin((rawT * 2.2 + phase) * 2 * math.pi) * wobble;
      final x = size.width * bx + wobbleOffset;
      // Accelerate upward gently as the curtain lifts
      final y =
          size.height * (1.04 - rawT * 1.08) - (exitProgress * size.height * 0.42);
      if (y < -r * 2 || y > size.height + r * 2) continue;

      final center = Offset(x, y);
      fillPaint.color = const Color(0xFFB4F1EF).withValues(alpha: alpha * 0.58);
      rimPaint.color = const Color(0xFF39B5B6).withValues(alpha: alpha * 0.85);
      shinePaint.color = Colors.white.withValues(alpha: alpha * 0.95);

      canvas.drawCircle(center, r, fillPaint);
      canvas.drawCircle(center, r, rimPaint);
      canvas.drawCircle(
        Offset(x - r * 0.33, y - r * 0.33),
        r * 0.30,
        shinePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_AquaCurtainBubblesPainter oldDelegate) =>
      oldDelegate.loopProgress != loopProgress ||
      oldDelegate.exitProgress != exitProgress;
}
