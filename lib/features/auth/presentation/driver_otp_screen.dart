import 'package:flutter/material.dart';

import 'package:smart_university_bus_tracking_app/features/auth/data/phone_auth_service.dart';
import 'package:smart_university_bus_tracking_app/features/driver/presentation/driver_home_screen.dart';
import 'package:smart_university_bus_tracking_app/features/auth/data/session_manager.dart';
import 'package:smart_university_bus_tracking_app/features/auth/domain/user_role.dart';

class DriverOtpScreen extends StatefulWidget {
  const DriverOtpScreen({
    super.key,
    required this.phoneNumber,
    required this.verificationId,
    this.phoneAuthService,
  });

  final String phoneNumber;
  final String verificationId;
  final PhoneAuthService? phoneAuthService;

  @override
  State<DriverOtpScreen> createState() => _DriverOtpScreenState();
}

class _DriverOtpScreenState extends State<DriverOtpScreen> {
  final _formKey = GlobalKey<FormState>();
  final _otpController = TextEditingController();

  late final PhoneAuthService _phoneAuthService;

  bool _isLoading = false;
  bool _isOtpVisible = false;

  @override
  void initState() {
    super.initState();

    _phoneAuthService = widget.phoneAuthService ?? PhoneAuthService();
  }

  @override
  void dispose() {
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _verifyOtp() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      await _phoneAuthService.verifyOtp(
        verificationId: widget.verificationId,
        otp: _otpController.text.trim(),
      );
      await SessionManager.saveRole(UserRole.driver);

      if (!mounted) {
        return;
      }

      setState(() {
        _isLoading = false;
      });

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const DriverHomeScreen()),
        (route) => false,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isLoading = false;
      });

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_getErrorMessage(error))));
    }
  }

  String _getErrorMessage(Object error) {
    final message = error.toString();

    if (message.contains('invalid-verification-code')) {
      return 'Invalid OTP. Please try again.';
    }

    if (message.contains('session-expired')) {
      return 'OTP expired. Please request a new OTP.';
    }

    return 'OTP verification failed. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Driver Verification')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.verified_user_outlined, size: 72),

                    const SizedBox(height: 24),

                    Text(
                      'Verify Your Phone',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),

                    const SizedBox(height: 12),

                    Text(
                      'Enter the 6-digit OTP sent to',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),

                    const SizedBox(height: 4),

                    Text(
                      widget.phoneNumber,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 32),

                    TextFormField(
                      controller: _otpController,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      maxLength: 6,
                      obscureText: !_isOtpVisible,
                      onFieldSubmitted: (_) => _verifyOtp(),
                      decoration: InputDecoration(
                        labelText: 'OTP',
                        hintText: 'Enter 6-digit OTP',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          onPressed: () {
                            setState(() {
                              _isOtpVisible = !_isOtpVisible;
                            });
                          },
                          icon: Icon(
                            _isOtpVisible
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                        ),
                        border: const OutlineInputBorder(),
                      ),
                      validator: (value) {
                        final otp = value?.trim() ?? '';

                        if (otp.isEmpty) {
                          return 'Please enter the OTP';
                        }

                        if (otp.length != 6) {
                          return 'OTP must be 6 digits';
                        }

                        if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
                          return 'OTP must contain only numbers';
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: 16),

                    SizedBox(
                      height: 52,
                      child: FilledButton(
                        onPressed: _isLoading ? null : _verifyOtp,
                        child: _isLoading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Verify OTP'),
                      ),
                    ),

                    const SizedBox(height: 16),

                    TextButton(
                      onPressed: _isLoading
                          ? null
                          : () {
                              Navigator.of(context).pop();
                            },
                      child: const Text('Change Phone Number'),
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
