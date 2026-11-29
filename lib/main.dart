import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'theme/app_theme.dart';
import 'screens/login_screen.dart';
import 'screens/main_shell.dart';
import 'services/background_service.dart';
import 'firebase_options.dart';
import 'screens/verify_screen.dart';
import 'services/settings_service.dart';
import 'services/notification_service.dart';
import 'services/connectivity_service.dart';
import 'services/feeder_service.dart';
import 'services/tank_service.dart';
import 'services/auth_service.dart';
import 'services/home_widget_service.dart';
import 'utils/smooth_page_route.dart';
import 'widgets/animated_cray_logo.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const CrayCareApp());
}

class CrayCareApp extends StatelessWidget {
  const CrayCareApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrayCare',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: const SplashScreen(),
    );
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  double _targetProgress = 0.0;
  late AnimationController _animController;
  late final AnimationController _brandIntroController;
  late final AnimationController _brandLoopController;
  late final Future<void> _minSplashFuture;

  static const _totalSteps = 10;
  int _currentStep = 0;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _brandIntroController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..forward();
    _brandLoopController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat();
    _minSplashFuture = Future.delayed(const Duration(milliseconds: 3150));
    _initServices();
  }

  @override
  void dispose() {
    _animController.dispose();
    _brandIntroController.dispose();
    _brandLoopController.dispose();
    super.dispose();
  }

  void _advanceProgress() {
    _currentStep++;
    _targetProgress = (_currentStep / _totalSteps).clamp(0.0, 1.0);
    _animController.animateTo(
      _targetProgress,
      duration: const Duration(milliseconds: 500),
    );
  }

  Future<void> _withTimeout(Future<void> Function() fn, int timeoutMs) async {
    try {
      await fn().timeout(Duration(milliseconds: timeoutMs));
    } catch (e) {
      debugPrint('[Splash] Service timeout/error: $e');
    }
  }

  Future<void> _initServices() async {
    await _withTimeout(() async {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      // Callable Cloud Functions can be protected by Firebase App Check.
      // Without a provider the SDK sends a placeholder token and protected
      // calls are rejected before our function code can authenticate the user.
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? const AndroidDebugProvider()
            : const AndroidPlayIntegrityProvider(),
      );
    }, 10000);
    _advanceProgress();
    if (!mounted) return;

    // Must be set before any Firestore use; guard so a late call can
    // never crash startup (throws if the instance was already touched).
    try {
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
      );
    } catch (_) {}
    _advanceProgress();
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundMessageHandler);

    await _withTimeout(() => initializeWorkmanager(), 3000);
    _advanceProgress();

    await _withTimeout(() => SettingsService.instance.init(), 3000);
    _advanceProgress();

    await _withTimeout(() => ConnectivityService.instance.init(), 5000);
    _advanceProgress();

    await _withTimeout(() async {
      NotificationService.instance.init();
      await NotificationService.instance.initFCM();
    }, 5000);
    _advanceProgress();

    if (!mounted) return;

    FeederService.instance.init();
    _advanceProgress();
    TankService.instance.init();
    _advanceProgress();
    _advanceProgress();
    HomeWidgetService.instance.init();
    _advanceProgress();

    _checkAuthAndNavigate();
  }

  Future<void> _exitTo(WidgetBuilder builder) async {
    await _minSplashFuture;
    if (!mounted) return;
    _targetProgress = 1.0;
    await _animController.animateTo(
      1.0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
    if (!mounted) return;
    Navigator.pushReplacement(context, splashExitPageRoute(builder));
  }

  Future<void> _checkAuthAndNavigate() async {
    bool isOnline = false;
    final connectivity = ConnectivityService.instance;
    if (connectivity.hasCompletedInitialConnectivityCheck) {
      // init() already performed a real internet probe; reuse it instead of
      // making startup wait for the same check a second time.
      isOnline = connectivity.isOnline;
    } else {
      // If initialization failed or timed out, keep the bounded fallback
      // check. A failure stays offline-safe rather than assuming internet.
      try {
        isOnline = await connectivity.checkConnectivity().timeout(
          const Duration(seconds: 3),
        );
      } catch (e, stack) {
        debugPrint('[Splash] Connectivity check failed: $e\n$stack');
      }
    }

    try {
      User? currentUser = FirebaseAuth.instance.currentUser;

      if (currentUser != null) {
        if (isOnline) {
          try {
            await currentUser.reload().timeout(const Duration(seconds: 5));
          } catch (reloadError) {
            debugPrint("RELOAD TIMEOUT/ERROR: $reloadError");
          }
        }

        final freshUser = FirebaseAuth.instance.currentUser;

        if (freshUser != null) {
          Map<String, dynamic>? initialProfile;
          Map<String, dynamic>? initialAdminData;
          if (isOnline) {
            try {
              final authService = AuthService();
              initialProfile = await authService.prepareCurrentUser();
              initialAdminData = authService.lastAdminBootstrapData;
            } catch (e, stack) {
              debugPrint('[Splash] prepare profile error: $e\n$stack');
              if (e is FirebaseAuthException && e.code == 'user-disabled') {
                await _exitTo((_) => const LoginScreen());
                return;
              }
            }
          }

          if (!mounted) return;
          if (freshUser.emailVerified) {
            await _exitTo(
              (_) => MainShell(
                initialProfile: initialProfile,
                initialAdminData: initialAdminData,
              ),
            );
          } else {
            await _exitTo((_) => const VerifyScreen());
          }
        } else {
          await _exitTo((_) => const LoginScreen());
        }
      } else {
        await _exitTo((_) => const LoginScreen());
      }
    } catch (e) {
      debugPrint("SPLASH SCREEN MAIN ERROR: $e");
      await _exitTo((_) => const LoginScreen());
    }
  }

  Widget _buildAnimatedBrandTitle() {
    const letters = ['C', 'r', 'a', 'y', 'C', 'a', 'r', 'e'];
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _brandIntroController,
          _brandLoopController,
        ]),
        builder: (context, _) {
          final v = _brandIntroController.value;
          final loopV = _brandLoopController.value;
          final loopAngle = loopV * 2 * math.pi;

          final lineT = Curves.easeOutCubic.transform(
            ((v - 0.42) / 0.26).clamp(0.0, 1.0),
          );
          final linePulse = lineT >= 1.0 ? math.sin(loopAngle) * 5.0 : 0.0;

          final tagT = ((v - 0.52) / 0.28).clamp(0.0, 1.0);
          final tagOpacity = Curves.easeOut.transform(tagT);
          final tagDy = 10.0 * (1.0 - Curves.easeOutCubic.transform(tagT));

          // Periodic cyan-white glint sweep across the wordmark
          final sheenWindow = loopV >= 0.18 && loopV <= 0.66 && v > 0.55;
          final sheenT = sheenWindow
              ? Curves.easeInOutCubic.transform((loopV - 0.18) / 0.48)
              : 0.0;

          Widget wordmark = Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: List.generate(letters.length, (i) {
              final start = 0.08 + i * 0.045;
              final lt = ((v - start) / 0.24).clamp(0.0, 1.0);
              final opacity = Curves.easeOut.transform(lt);
              final popScale = 0.65 + 0.35 * Curves.easeOutBack.transform(lt);
              final riseDy = 16.0 * (1.0 - Curves.easeOutCubic.transform(lt));
              final waveBob = math.sin(loopAngle - i * 0.55) * 2.2 * opacity;

              return Opacity(
                opacity: opacity,
                child: Transform.translate(
                  offset: Offset(0, riseDy + waveBob),
                  child: Transform.scale(
                    scale: popScale,
                    child: Text(
                      letters[i],
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w800,
                        color: i < 4
                            ? const Color(0xFF0B3C49)
                            : const Color(0xFF1FA5A5),
                      ),
                    ),
                  ),
                ),
              );
            }),
          );

          if (sheenWindow) {
            final center = -0.35 + sheenT * 1.7;
            wordmark = ShaderMask(
              blendMode: BlendMode.srcATop,
              shaderCallback: (bounds) {
                return LinearGradient(
                  begin: Alignment(center - 0.28, -0.6),
                  end: Alignment(center + 0.28, 0.6),
                  colors: const [
                    Color(0x00FFFFFF),
                    Color(0xCC99F6E4),
                    Color(0x00FFFFFF),
                  ],
                  stops: const [0.0, 0.5, 1.0],
                ).createShader(bounds);
              },
              child: wordmark,
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              wordmark,
              const SizedBox(height: 6),
              Opacity(
                opacity: lineT * 0.85,
                child: Container(
                  width: (58.0 * lineT + linePulse).clamp(0.0, 72.0),
                  height: 3.0,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0B3C49), Color(0xFF1FA5A5)],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Opacity(
                opacity: tagOpacity,
                child: Transform.translate(
                  offset: Offset(0, tagDy),
                  child: Text(
                    'Better Care, Better Crayfish',
                    style: TextStyle(
                      fontSize: 14,
                      color: const Color(0xFF0B3C49).withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage('assets/images/background.jpg'),
            fit: BoxFit.cover,
          ),
        ),
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const AnimatedCrayLogo(
                    size: 136,
                    ringPadding: 40,
                    startDelay: Duration(milliseconds: 150),
                    fillDuration: Duration(milliseconds: 2400),
                  ),
                  const SizedBox(height: 12),
                  _buildAnimatedBrandTitle(),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 60,
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _animController,
                  builder: (context, _) {
                    final progress = _animController.value;
                    return Column(
                      children: [
                        Text(
                          '${(progress * 100).toInt()}%',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1FA5A5),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: SizedBox(
                            width: 200,
                            child: LinearProgressIndicator(
                              value: progress,
                              backgroundColor: const Color(0xFFE0E0E0),
                              valueColor: const AlwaysStoppedAnimation(
                                Color(0xFF1FA5A5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
