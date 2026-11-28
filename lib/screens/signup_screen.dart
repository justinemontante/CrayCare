import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/app_colors.dart';
import '../widgets/gradient_button.dart';
import '../widgets/animated_cray_logo.dart';
import 'verify_screen.dart';
import 'main_shell.dart';
import '../services/auth_service.dart';
import '../utils/smooth_page_route.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  bool _obscurePassword = true;
  bool _isEmailLoading = false;
  bool _isGoogleLoading = false;

  String? _emailError;

  // DYNAMIC AUTOVALIDATE MODE (Tahimik sa simula)
  AutovalidateMode _autovalidateMode = AutovalidateMode.disabled;

  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _authService = AuthService();

  void _signUp() async {
    setState(() => _emailError = null);

    // 1. I-validate ang form. Kung may kulang, i-switch sa onUserInteraction!
    if (!_formKey.currentState!.validate()) {
      setState(() {
        _autovalidateMode = AutovalidateMode.onUserInteraction;
      });
      return;
    }

    setState(() => _isEmailLoading = true);
    try {
      await _authService.signUp(
        _nameController.text.trim(),
        _emailController.text.trim(),
        _passwordController.text,
      );

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        smoothPageRoute((_) => const VerifyScreen()),
      );
    } catch (e) {
      if (e is FirebaseAuthException && e.code == 'email-already-in-use') {
        if (!mounted) return;
        setState(() {
          _emailError =
              'This email is already registered.\nTry signing in instead.';
          _autovalidateMode = AutovalidateMode.onUserInteraction;
        });
        _formKey.currentState!.validate();
      } else {
        _showErrorSnackBar(authErrorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _isEmailLoading = false);
    }
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
    );
  }

  void _signUpWithGoogle() async {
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

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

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
      errorMaxLines: 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    final anyLoading = _isEmailLoading || _isGoogleLoading;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        resizeToAvoidBottomInset: true,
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
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
              child: Column(
                children: [
                  const AnimatedCrayLogo(
                    size: 120,
                    ringPadding: 34,
                    startDelay: Duration(milliseconds: 150),
                    fillDuration: Duration(milliseconds: 2200),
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
                    'Create an account',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.darkWith(0.7),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // BININD ANG DYNAMIC AUTOVALIDATE MODE DITO
                  Form(
                    key: _formKey,
                    autovalidateMode: _autovalidateMode,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Full Name',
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
                          controller: _nameController,
                          enabled: !anyLoading,
                          decoration: _buildInputDecoration(
                            'Enter your full name',
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Full name is required';
                            }
                            return null;
                          },
                          style: const TextStyle(
                            fontSize: 14,
                            color: AppColors.dark,
                          ),
                        ),
                        const SizedBox(height: 14),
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
                          controller: _emailController,
                          enabled: !anyLoading,
                          keyboardType: TextInputType.emailAddress,
                          decoration: _buildInputDecoration('Enter your email')
                              .copyWith(
                                error: _emailError == null
                                    ? null
                                    : SizedBox(
                                        width: double.infinity,
                                        child: Text(
                                          _emailError!,
                                          textAlign: TextAlign.center,
                                          style: _buildInputDecoration(
                                            'Enter your email',
                                          ).errorStyle,
                                        ),
                                      ),
                              ),
                          onChanged: (value) {
                            if (_emailError != null) {
                              setState(() {
                                _emailError = null;
                              });
                              _formKey.currentState!.validate();
                            }
                          },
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
                        const SizedBox(height: 14),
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
                        FormField<String>(
                          initialValue: _passwordController.text,
                          validator: (value) {
                            final text = _passwordController.text;
                            if (text.isEmpty) {
                              return 'Password is required';
                            }
                            if (text.length < 8) {
                              return 'Password must be at least 8 characters';
                            }
                            if (!RegExp(r'\d').hasMatch(text)) {
                              return 'Password must include at least one number';
                            }
                            if (!RegExp(r'[^A-Za-z0-9\s]').hasMatch(text)) {
                              return 'Password must include at least\none special character';
                            }
                            return null;
                          },
                          builder: (FormFieldState<String> state) {
                            return TextField(
                              controller: _passwordController,
                              enabled: !anyLoading,
                              obscureText: _obscurePassword,
                              onChanged: (val) {
                                state.didChange(val);
                              },
                              style: const TextStyle(
                                fontSize: 14,
                                color: AppColors.dark,
                              ),
                              decoration:
                                  _buildInputDecoration('Create a password')
                                      .copyWith(
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                    color: AppColors.darkWith(0.5),
                                    size: 20,
                                  ),
                                  onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  ),
                                ),
                                error: state.hasError
                                    ? SizedBox(
                                        width: double.infinity,
                                        child: Text(
                                          state.errorText!,
                                          textAlign: TextAlign.center,
                                          style: _buildInputDecoration(
                                            'Create a password',
                                          ).errorStyle,
                                        ),
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 18),
                        GradientButton(
                          onTap: anyLoading ? () {} : _signUp,
                          child: _isEmailLoading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text(
                                  'Sign Up',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 12),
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
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed: anyLoading ? null : _signUpWithGoogle,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: AppColors.whiteWith(0.8),
                              side: BorderSide(color: AppColors.whiteWith(0.3)),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isGoogleLoading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      color: AppColors.primary,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Image.asset(
                                        'assets/icons/google.png',
                                        width: 20,
                                        height: 20,
                                      ),
                                      const SizedBox(width: 10),
                                      const Text(
                                        'Sign Up with Google',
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
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              "Already have an account? ",
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.dark,
                              ),
                            ),
                            GestureDetector(
                              // CLEAN NAVIGATE BACK: Linisin ang validation at i-unfocus
                              onTap: anyLoading
                                  ? null
                                  : () {
                                      _formKey.currentState?.reset();
                                      setState(() {
                                        _emailError = null;
                                        _autovalidateMode = AutovalidateMode
                                            .disabled; // I-reset sa disabled!
                                      });

                                      FocusScope.of(context).unfocus();

                                      Navigator.pop(context);
                                    },
                              child: const Text(
                                'Sign In',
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
    );
  }
}
