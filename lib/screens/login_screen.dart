import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_colors.dart';
import '../widgets/gradient_button.dart';
import '../widgets/animated_cray_logo.dart';
import 'signup_screen.dart';
import 'verify_screen.dart';
import 'main_shell.dart';
import '../services/auth_service.dart';
import '../utils/smooth_page_route.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _obscurePassword = true;
  int _logoReplayKey = 0;
  bool _rememberMe = false;

  // SEPARATE LOADING STATES
  bool _isEmailLoading = false;
  bool _isGoogleLoading = false;
  bool _isResetLoading = false;

  String? _loginError;
  int _failedSignInAttempts = 0;
  int _loginCooldownLevel = 0;
  bool _loginLimitReady = false;
  DateTime? _loginLockedUntil;
  Timer? _loginCooldownTimer;

  static const _failedAttemptsKey = 'login_failed_attempts';
  static const _cooldownLevelKey = 'login_cooldown_level';
  static const _lockedUntilKey = 'login_locked_until_ms';

  // Global keys for the form and email field
  final _formKey = GlobalKey<FormState>();
  final _emailKey = GlobalKey<FormFieldState<String>>();

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _authService = AuthService();

  @override
  void initState() {
    super.initState();
    _loadSavedCredentials();
    _loadLoginLimitState();

    // Dismiss the keyboard when the app first opens
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusScope.of(context).unfocus();
    });
  }

  bool get _anyLoading =>
      _isEmailLoading || _isGoogleLoading || _isResetLoading;

  bool get _isLoginLocked =>
      _loginLockedUntil != null && DateTime.now().isBefore(_loginLockedUntil!);

  Future<void> _loadLoginLimitState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lockedUntilMs = prefs.getInt(_lockedUntilKey) ?? 0;
      final lockedUntil = DateTime.fromMillisecondsSinceEpoch(lockedUntilMs);
      if (lockedUntilMs > 0 && DateTime.now().isBefore(lockedUntil)) {
        if (!mounted) return;
        setState(() {
          _failedSignInAttempts = prefs.getInt(_failedAttemptsKey) ?? 0;
          _loginCooldownLevel = prefs.getInt(_cooldownLevelKey) ?? 0;
          _loginLockedUntil = lockedUntil;
          _loginError = _cooldownMessage();
        });
        _startLoginCooldownTimer();
      } else if (lockedUntilMs > 0) {
        await prefs.remove(_lockedUntilKey);
        await prefs.remove(_failedAttemptsKey);
        if (mounted) {
          setState(() {
            _failedSignInAttempts = 0;
            _loginCooldownLevel = prefs.getInt(_cooldownLevelKey) ?? 0;
            _loginLockedUntil = null;
          });
        }
      } else if (mounted) {
        setState(() {
          _failedSignInAttempts = prefs.getInt(_failedAttemptsKey) ?? 0;
          _loginCooldownLevel = prefs.getInt(_cooldownLevelKey) ?? 0;
        });
      }
    } catch (_) {
      // The Firebase Auth throttling remains active if local preferences fail.
    } finally {
      if (mounted) setState(() => _loginLimitReady = true);
    }
  }

  Future<void> _persistLoginLimitState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_failedAttemptsKey, _failedSignInAttempts);
      await prefs.setInt(_cooldownLevelKey, _loginCooldownLevel);
      if (_loginLockedUntil == null) {
        await prefs.remove(_lockedUntilKey);
      } else {
        await prefs.setInt(
          _lockedUntilKey,
          _loginLockedUntil!.millisecondsSinceEpoch,
        );
      }
    } catch (_) {
      // The local cooldown is best-effort; Firebase also applies throttling.
    }
  }

  Future<void> _recordFailedSignIn(String code) async {
    if (!{
      'wrong-password',
      'user-not-found',
      'invalid-credential',
      'invalid-login-credentials',
    }.contains(code)) {
      return;
    }

    _failedSignInAttempts++;
    if (_failedSignInAttempts >= 5) {
      const cooldownMinutes = [1, 2, 5, 10, 15];
      final index = _loginCooldownLevel
          .clamp(0, cooldownMinutes.length - 1)
          .toInt();
      final wait = Duration(minutes: cooldownMinutes[index]);
      _loginCooldownLevel++;
      _failedSignInAttempts = 0;
      _loginLockedUntil = DateTime.now().add(wait);
      _startLoginCooldownTimer();
      _loginError = _cooldownMessage();
    }
    await _persistLoginLimitState();
  }

  String _cooldownMessage() {
    final remaining = _loginLockedUntil?.difference(DateTime.now());
    final seconds = remaining == null || remaining.isNegative
        ? 0
        : remaining.inSeconds;
    final minutesText = (seconds ~/ 60).toString().padLeft(2, '0');
    final secondsText = (seconds % 60).toString().padLeft(2, '0');
    return 'Too many failed attempts. Try again in $minutesText:$secondsText.';
  }

  void _startLoginCooldownTimer() {
    _loginCooldownTimer?.cancel();
    _loginCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (!_isLoginLocked) {
        timer.cancel();
        setState(() {
          _loginLockedUntil = null;
          _loginError = null;
        });
        _persistLoginLimitState();
        return;
      }
      setState(() => _loginError = _cooldownMessage());
    });
  }

  Future<void> _clearLoginLimitState() async {
    _loginCooldownTimer?.cancel();
    _failedSignInAttempts = 0;
    _loginCooldownLevel = 0;
    _loginLockedUntil = null;
    await _persistLoginLimitState();
  }

  void _loadSavedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _rememberMe = prefs.getBool('remember_me') ?? false;
        if (_rememberMe) {
          _emailController.text = prefs.getString('saved_email') ?? '';
        }
      });
    } catch (e) {
      // Quiet fail
    }
  }

  void _saveCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_rememberMe) {
        await prefs.setBool('remember_me', true);
        await prefs.setString('saved_email', _emailController.text.trim());
      } else {
        await prefs.setBool('remember_me', false);
        await prefs.remove('saved_email');
      }
    } catch (e) {
      // Quiet fail
    }
  }

  // EMAIL SIGN IN
  void _signIn() async {
    if (!_loginLimitReady) await _loadLoginLimitState();
    if (_isLoginLocked) {
      setState(() => _loginError = _cooldownMessage());
      return;
    }

    if (!_formKey.currentState!.validate()) {
      setState(() {
        _autovalidateMode = AutovalidateMode.onUserInteraction;
      });
      return;
    }

    setState(() {
      _isEmailLoading = true;
      _loginError = null;
    });
    try {
      await _authService.signIn(
        _emailController.text.trim(),
        _passwordController.text,
      );

      await _clearLoginLimitState();

      _saveCredentials();

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        smoothPageRoute(
          (_) => MainShell(
            initialProfile: _authService.lastAuthenticatedProfile,
            initialAdminData: _authService.lastAdminBootstrapData,
          ),
        ),
      );
    } catch (e) {
      final code = e is FirebaseAuthException ? e.code : '';
      await _recordFailedSignIn(code);
      if (code == 'user-disabled') {
        setState(() {
          _loginError = _isLoginLocked
              ? _cooldownMessage()
              : authErrorMessage(e);
          _autovalidateMode = AutovalidateMode.onUserInteraction;
        });
      } else if (code == 'email-not-verified') {
        // User exists but hasn't verified their email yet — send them to
        // the VerifyScreen instead of showing a misleading error.
        await _clearLoginLimitState();
        setState(() => _loginError = null);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          smoothPageRoute((_) => const VerifyScreen()),
        );
      } else {
        setState(() {
          _loginError = _isLoginLocked
              ? _cooldownMessage()
              : authErrorMessage(e);
          _autovalidateMode = AutovalidateMode.onUserInteraction;
        });
      }
    } finally {
      if (mounted) setState(() => _isEmailLoading = false);
    }
  }

  // GOOGLE SIGN IN
  void _signInWithGoogle() async {
    try {
      final user = await _authService.signInWithGoogle(
        onAccountSelected: () {
          if (mounted) setState(() => _isGoogleLoading = true);
        },
      );
      if (user != null) {
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          smoothPageRoute(
            (_) => MainShell(
              initialProfile: _authService.lastAuthenticatedProfile,
              initialAdminData: _authService.lastAdminBootstrapData,
            ),
          ),
        );
      }
    } catch (e) {
      _showErrorSnackBar(authErrorMessage(e));
    } finally {
      if (mounted) setState(() => _isGoogleLoading = false);
    }
  }

  // PASSWORD RESET DIRECTLY
  void _forgotPassword() async {
    final emailCtl = TextEditingController(text: _emailController.text.trim());
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      animationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 220),
        reverseDuration: Duration(milliseconds: 180),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => PopScope(
          canPop: !_isResetLoading,
          child: AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lock_outline_rounded,
                      color: AppColors.primary,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Reset Password',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Enter your email and we\'ll send you a password reset link.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: emailCtl,
                    keyboardType: TextInputType.emailAddress,
                    enabled: !_isResetLoading,
                    decoration: InputDecoration(
                      hintText: 'Email address',
                      filled: true,
                      fillColor: AppColors.whiteWith(0.8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Email is required';
                      }
                      if (!RegExp(
                        r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                      ).hasMatch(val.trim())) {
                        return 'Enter a valid email';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
            actions: [
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isResetLoading
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          setState(() => _isResetLoading = true);
                          setDialogState(() {});
                          try {
                            final resetEmail = emailCtl.text.trim();
                            await _authService.sendPasswordResetEmail(
                              resetEmail,
                            );
                            if (!mounted || !ctx.mounted) return;
                            setState(() => _isResetLoading = false);
                            setDialogState(() {});
                            Navigator.pop(ctx);
                            _showSuccessSnackBar(
                              'If an account exists for $resetEmail, a password reset link has been sent.',
                            );
                          } catch (e) {
                            if (!mounted || !ctx.mounted) return;
                            setState(() => _isResetLoading = false);
                            setDialogState(() {});
                            _showErrorSnackBar(authErrorMessage(e));
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: AppColors.primary.withValues(
                      alpha: 0.4,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: _isResetLoading
                      ? const Text(
                          'Sending...',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Send Reset Link',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: _isResetLoading ? null : () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.darkWith(0.5),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    emailCtl.dispose();
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
    );
  }

  void _showSuccessSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.primary),
    );
  }

  @override
  void dispose() {
    _loginCooldownTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // DYNAMIC AUTOVALIDATE STATE
  AutovalidateMode _autovalidateMode = AutovalidateMode.disabled;

  InputDecoration _buildInputDecoration(String hintText) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(color: AppColors.darkWith(0.4), fontSize: 14),
      filled: true,
      fillColor: AppColors.whiteWith(0.8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: AppColors.whiteWith(0.3)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: AppColors.whiteWith(0.3)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
      ),
      errorStyle: const TextStyle(
        color: Colors.redAccent,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Wraps the whole scaffold in a gesture detector with opaque behavior so all taps are detected
    return GestureDetector(
      onTap: () => FocusScope.of(
        context,
      ).unfocus(), // Dismiss the keyboard when tapping outside
      behavior: HitTestBehavior
          .opaque, // Pro-Tip: Gagana kahit sa mga transparent o bakanteng parte ng screen
      child: Scaffold(
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: const BoxDecoration(
            image: DecorationImage(
              image: AssetImage('assets/images/background.jpg'),
              fit: BoxFit.cover,
            ),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
                child: Column(
                  children: [
                    AnimatedCrayLogo(
                      key: ValueKey(_logoReplayKey),
                      size: 120,
                      ringPadding: 34,
                      startDelay: const Duration(milliseconds: 150),
                      fillDuration: const Duration(milliseconds: 2200),
                    ),
                    const SizedBox(height: 4),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Cray',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: AppColors.dark,
                          ),
                        ),
                        Text(
                          'Care',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Welcome back!',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.darkWith(0.7),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Form(
                      key: _formKey,
                      autovalidateMode: _autovalidateMode,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Email',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.dark,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            key: _emailKey,
                            controller: _emailController,
                            enabled: !_anyLoading && !_isLoginLocked,
                            keyboardType: TextInputType.emailAddress,
                            onChanged: (val) {
                              if (_loginError != null) {
                                setState(() {
                                  _loginError = null;
                                });
                                _emailKey.currentState!.validate();
                              }
                            },
                            decoration: _buildInputDecoration(
                              'Enter your email',
                            ),
                            validator: (value) {
                              if (value == null || value.trim().isEmpty) {
                                return 'Email is required';
                              }
                              if (!RegExp(
                                r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                              ).hasMatch(value.trim())) {
                                return 'Please enter a valid email address';
                              }
                              return null;
                            },
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppColors.dark,
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Password',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.dark,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _passwordController,
                            enabled: !_anyLoading && !_isLoginLocked,
                            obscureText: _obscurePassword,
                            onChanged: (val) {
                              if (_loginError != null) {
                                setState(() {
                                  _loginError = null;
                                });
                              }
                            },
                            decoration:
                                _buildInputDecoration(
                                  'Enter your password',
                                ).copyWith(
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      color: AppColors.darkWith(0.5),
                                      size: 20,
                                    ),
                                    onPressed: () => setState(
                                      () =>
                                          _obscurePassword = !_obscurePassword,
                                    ),
                                  ),
                                ),
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'Password is required';
                              }
                              return null;
                            },
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppColors.dark,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Theme(
                                    data: Theme.of(context).copyWith(
                                      checkboxTheme: CheckboxThemeData(
                                        fillColor:
                                            WidgetStateProperty.resolveWith((
                                              states,
                                            ) {
                                              if (states.contains(
                                                WidgetState.selected,
                                              )) {
                                                return AppColors.primary;
                                              }
                                              return Colors.white;
                                            }),
                                        side: BorderSide(
                                          color: Colors.grey.shade400,
                                          width: 1.2,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                      ),
                                    ),
                                    child: Checkbox(
                                      value: _rememberMe,
                                      onChanged: _anyLoading
                                          ? null
                                          : (v) => setState(
                                              () => _rememberMe = v ?? false,
                                            ),
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    'Remember me',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: AppColors.dark,
                                    ),
                                  ),
                                ],
                              ),
                              GestureDetector(
                                onTap: _anyLoading ? null : _forgotPassword,
                                child: const Text(
                                  'Forgot password?',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (_loginError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(
                                _loginError!,
                                style: const TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          GradientButton(
                            onTap:
                                (_anyLoading ||
                                    !_loginLimitReady ||
                                    _isLoginLocked)
                                ? () {}
                                : _signIn,
                            child: _isEmailLoading
                                ? const Text(
                                    'Signing in…',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                      letterSpacing: 0.5,
                                    ),
                                  )
                                : const Text(
                                    'Sign In',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  height: 1,
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Colors.transparent,
                                        AppColors.primary,
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Text(
                                  'or',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                    letterSpacing: 1,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Container(
                                  height: 1,
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Colors.transparent,
                                        AppColors.primary,
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: _anyLoading ? null : _signInWithGoogle,
                              style: OutlinedButton.styleFrom(
                                backgroundColor: AppColors.whiteWith(0.8),
                                side: BorderSide(
                                  color: AppColors.whiteWith(0.3),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: _isGoogleLoading
                                  ? const Text(
                                      'Signing in…',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primary,
                                      ),
                                    )
                                  : Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Image.asset(
                                          'assets/icons/google.png',
                                          width: 20,
                                          height: 20,
                                        ),
                                        const SizedBox(width: 10),
                                        const Text(
                                          'Continue with Google',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.dark,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                "Don't have an account? ",
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.dark,
                                ),
                              ),
                              GestureDetector(
                                onTap: _anyLoading
                                    ? null
                                    : () async {
                                        _formKey.currentState?.reset();
                                        setState(() {
                                          _loginError = null;
                                          _autovalidateMode =
                                              AutovalidateMode.disabled;
                                        });

                                        FocusScope.of(context).unfocus();

                                        await Navigator.push(
                                          context,
                                          smoothPageRoute(
                                            (_) => const SignupScreen(),
                                          ),
                                        );
                                        if (mounted) {
                                          setState(() => _logoReplayKey++);
                                        }
                                      },
                                child: const Text(
                                  'Sign up',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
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
