import 'dart:ui' show ImageFilter;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:smart_university_bus_tracking_app/features/auth/data/auth_repository_impl.dart';
import 'package:smart_university_bus_tracking_app/features/auth/data/phone_auth_service.dart';
import 'package:smart_university_bus_tracking_app/features/auth/data/session_manager.dart';
import 'package:smart_university_bus_tracking_app/features/auth/domain/auth_repository.dart';
import 'package:smart_university_bus_tracking_app/features/auth/domain/user_role.dart';
import 'package:smart_university_bus_tracking_app/features/auth/presentation/driver_otp_screen.dart';
import 'package:smart_university_bus_tracking_app/features/student/presentation/student_home_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.selectedRole,
    this.authRepository,
    this.phoneAuthService,
  });

  final UserRole selectedRole;
  final AuthRepository? authRepository;
  final PhoneAuthService? phoneAuthService;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();

  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isPasswordVisible = false;
  bool _isLoading = false;

  late final AuthRepository _authRepository;
  late final PhoneAuthService _phoneAuthService;

  bool get _isStudent => widget.selectedRole == UserRole.student;

  String get _identifierLabel => _isStudent ? 'College Email' : 'Phone Number';

  String get _identifierHint =>
      _isStudent ? 'Enter your college email' : 'Enter your phone number';

  IconData get _identifierIcon =>
      _isStudent ? Icons.email_outlined : Icons.phone_outlined;

  @override
  void initState() {
    super.initState();

    _authRepository = widget.authRepository ?? AuthRepositoryImpl();
    _phoneAuthService = widget.phoneAuthService ?? PhoneAuthService();
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // Frosted-glass container for the login input fields.
  Widget _glassField({required Widget child}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.22),
                Colors.white.withValues(alpha: 0.08),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.65),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final identifier = _identifierController.text.trim();

    // Driver login uses phone OTP.
    if (widget.selectedRole == UserRole.driver) {
      setState(() {
        _isLoading = true;
      });

      try {
        final rawPhone = identifier.replaceAll(RegExp(r'\D'), '');

        final phoneNumber = rawPhone.length == 10 ? '+91$rawPhone' : identifier;

        final verificationId = await _phoneAuthService.sendOtp(
          phoneNumber: phoneNumber,
        );

        if (!mounted) {
          return;
        }

        setState(() {
          _isLoading = false;
        });

        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DriverOtpScreen(
              phoneNumber: phoneNumber,
              verificationId: verificationId,
            ),
          ),
        );
      } on FirebaseAuthException catch (error) {
        if (!mounted) {
          return;
        }

        setState(() {
          _isLoading = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${error.code}: '
              '${error.message ?? 'Unable to send OTP.'}',
            ),
            duration: const Duration(seconds: 6),
          ),
        );
      }

      return;
    }

    // Student and admin authentication.
    setState(() {
      _isLoading = true;
    });

    final user = await _authRepository.login(
      role: widget.selectedRole,
      identifier: identifier,
      password: _passwordController.text,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _isLoading = false;
    });

    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Login failed. Please check your details.'),
        ),
      );
      return;
    }

    await SessionManager.saveRole(widget.selectedRole);

    if (!mounted) {
      return;
    }

    switch (widget.selectedRole) {
      case UserRole.student:
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const StudentHomeScreen()),
        );

      case UserRole.driver:
        // Driver authentication is handled through OTP above.
        break;

      case UserRole.admin:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Admin dashboard is not available yet.'),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF2386D5),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // MBU campus background.
          Container(
            color: const Color(0xFF2386D5),
            child: Image.asset(
              'assets/images/mbu_login_background.png',
              fit: BoxFit.cover,
              alignment: Alignment.center,
              errorBuilder: (context, error, stackTrace) {
                return const SizedBox.expand();
              },
            ),
          ),

          // Subtle dark tint for readable foreground content.
          Container(color: Colors.black.withValues(alpha: 0.10)),

          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Bus icon.
                        Center(
                          child: Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.24),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.55),
                              ),
                            ),
                            child: const Icon(
                              Icons.directions_bus_rounded,
                              size: 54,
                              color: Colors.white,
                            ),
                          ),
                        ),

                        const SizedBox(height: 22),

                        const Text(
                          'Smart University Bus',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            shadows: [
                              Shadow(color: Colors.black45, blurRadius: 10),
                            ],
                          ),
                        ),

                        const SizedBox(height: 10),

                        Text(
                          _isStudent ? 'Student Login' : 'Driver Login',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 18,
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                            shadows: [
                              Shadow(color: Colors.black45, blurRadius: 8),
                            ],
                          ),
                        ),

                        const SizedBox(height: 38),

                        // College email or phone number.
                        _glassField(
                          child: TextFormField(
                            controller: _identifierController,
                            keyboardType: _isStudent
                                ? TextInputType.emailAddress
                                : TextInputType.phone,
                            textInputAction: _isStudent
                                ? TextInputAction.next
                                : TextInputAction.done,
                            onFieldSubmitted: _isStudent
                                ? null
                                : (_) => _login(),
                            style: const TextStyle(
                              color: Color(0xFF17345C),
                              fontSize: 16,
                            ),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: Colors.transparent,
                              labelText: _identifierLabel,
                              hintText: _identifierHint,
                              prefixIcon: Icon(
                                _identifierIcon,
                                color: const Color(0xFF174EA6),
                              ),
                              labelStyle: const TextStyle(
                                color: Color(0xFF344A65),
                              ),
                              hintStyle: const TextStyle(
                                color: Color(0xFF65758A),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 20,
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(18),
                                borderSide: const BorderSide(
                                  color: Color(0xFF174EA6),
                                  width: 1.5,
                                ),
                              ),
                              errorBorder: InputBorder.none,
                              focusedErrorBorder: InputBorder.none,
                            ),
                            validator: (value) {
                              final identifier = value?.trim() ?? '';

                              if (identifier.isEmpty) {
                                return 'Please enter $_identifierLabel';
                              }

                              if (_isStudent) {
                                final normalizedEmail = identifier
                                    .toLowerCase();

                                if (!normalizedEmail.endsWith('@mbu.asia')) {
                                  return 'Use your college email (@mbu.asia)';
                                }
                              } else {
                                final digitsOnly = identifier.replaceAll(
                                  RegExp(r'\D'),
                                  '',
                                );

                                if (digitsOnly.length < 10) {
                                  return 'Please enter a valid phone number';
                                }
                              }

                              return null;
                            },
                          ),
                        ),

                        if (_isStudent) ...[
                          const SizedBox(height: 20),

                          // Password field.
                          _glassField(
                            child: TextFormField(
                              controller: _passwordController,
                              obscureText: !_isPasswordVisible,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) => _login(),
                              style: const TextStyle(
                                color: Color(0xFF17345C),
                                fontSize: 16,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: Colors.transparent,
                                labelText: 'Password',
                                hintText: 'Enter your password',
                                prefixIcon: const Icon(
                                  Icons.lock_outline_rounded,
                                  color: Color(0xFF174EA6),
                                ),
                                suffixIcon: IconButton(
                                  onPressed: () {
                                    setState(() {
                                      _isPasswordVisible = !_isPasswordVisible;
                                    });
                                  },
                                  icon: Icon(
                                    _isPasswordVisible
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                    color: const Color(0xFF174EA6),
                                  ),
                                ),
                                labelStyle: const TextStyle(
                                  color: Color(0xFF344A65),
                                ),
                                hintStyle: const TextStyle(
                                  color: Color(0xFF65758A),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 20,
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  borderSide: const BorderSide(
                                    color: Color(0xFF174EA6),
                                    width: 1.5,
                                  ),
                                ),
                                errorBorder: InputBorder.none,
                                focusedErrorBorder: InputBorder.none,
                              ),
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return 'Please enter your password';
                                }

                                if (value.length < 6) {
                                  return 'Password must be at least 6 characters';
                                }

                                return null;
                              },
                            ),
                          ),
                        ],

                        const SizedBox(height: 30),

                        // Sign In / Send OTP button.
                        SizedBox(
                          height: 58,
                          child: FilledButton(
                            onPressed: _isLoading ? null : _login,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(
                                0xFF174EA6,
                              ).withValues(alpha: 0.94),
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: const Color(
                                0xFF174EA6,
                              ).withValues(alpha: 0.6),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(30),
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.75),
                                  width: 1,
                                ),
                              ),
                              elevation: 8,
                            ),
                            child: _isLoading
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.5,
                                    ),
                                  )
                                : Text(
                                    _isStudent ? 'Sign In' : 'Send OTP',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ),

                        const SizedBox(height: 24),

                        const Text(
                          'MOHAN BABU UNIVERSITY',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 2,
                            shadows: [
                              Shadow(color: Colors.black54, blurRadius: 8),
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
        ],
      ),
    );
  }
}
