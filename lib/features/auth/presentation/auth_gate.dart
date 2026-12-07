import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/session_manager.dart';
import '../domain/user_role.dart';
import 'role_selection_screen.dart';
import '../../driver/presentation/driver_home_screen.dart';
import '../../student/presentation/student_home_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final Future<User?> _userFuture;
  Future<UserRole?>? _roleFuture;

  @override
  void initState() {
    super.initState();

    _userFuture = FirebaseAuth.instance.authStateChanges().first;

    debugPrint('DEBUG: AuthGate initialized');
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<User?>(
      future: _userFuture,
      builder: (context, userSnapshot) {
        debugPrint(
          'DEBUG: Auth state = ${userSnapshot.connectionState}, '
          'user = ${userSnapshot.data?.uid}',
        );

        if (userSnapshot.connectionState != ConnectionState.done) {
          return const _LoadingScreen(message: 'Checking authentication...');
        }

        if (userSnapshot.hasError) {
          return _ErrorScreen(
            title: 'Authentication Error',
            message: userSnapshot.error.toString(),
          );
        }

        final User? user = userSnapshot.data;

        // No signed-in user: show role selection.
        if (user == null) {
          return const RoleSelectionScreen();
        }

        // Load the saved role only once for this AuthGate instance.
        _roleFuture ??= SessionManager.getRole();

        return FutureBuilder<UserRole?>(
          future: _roleFuture,
          builder: (context, roleSnapshot) {
            debugPrint(
              'DEBUG: Saved role = ${roleSnapshot.data}, '
              'state = ${roleSnapshot.connectionState}',
            );

            if (roleSnapshot.connectionState != ConnectionState.done) {
              return const _LoadingScreen(message: 'Loading your dashboard...');
            }

            if (roleSnapshot.hasError) {
              return _ErrorScreen(
                title: 'Role Loading Error',
                message: roleSnapshot.error.toString(),
              );
            }

            final UserRole? role = roleSnapshot.data;

            if (role == UserRole.driver) {
              return const DriverHomeScreen();
            } else if (role == UserRole.student) {
              return const StudentHomeScreen();
            } else {
              return const RoleSelectionScreen();
            }
          },
        );
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  final String message;

  const _LoadingScreen({required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              message,
              style: const TextStyle(color: Colors.black87, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorScreen extends StatelessWidget {
  final String title;
  final String message;

  const _ErrorScreen({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black87, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
