import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'login_screen.dart';
import '../domain/user_role.dart';

class RoleSelectionScreen extends StatelessWidget {
  const RoleSelectionScreen({super.key});

  void _selectRole(BuildContext context, UserRole role) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => LoginScreen(selectedRole: role)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Campus background image.
          Container(
            color: const Color(0xFF1685D9),
            child: Image.asset(
              'assets/images/mbu_campus_background.png',
              fit: BoxFit.cover,
              alignment: Alignment.center,
            ),
          ),

          // Light overlay keeps text readable while showing the campus.
          Container(color: Colors.black.withValues(alpha: 0.12)),

          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(
                        Icons.directions_bus_rounded,
                        size: 68,
                        color: Colors.white,
                        shadows: [
                          Shadow(color: Colors.black45, blurRadius: 12),
                        ],
                      ),

                      const SizedBox(height: 18),

                      const Text(
                        'SMART UNIVERSITY',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1,
                          color: Colors.white,
                          shadows: [
                            Shadow(color: Colors.black54, blurRadius: 10),
                          ],
                        ),
                      ),

                      const SizedBox(height: 8),

                      const Text(
                        'BUS TRACKING & ETA SYSTEM',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.3,
                          color: Colors.white,
                          shadows: [
                            Shadow(color: Colors.black54, blurRadius: 8),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      const Text(
                        'Select your role to continue',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          shadows: [
                            Shadow(color: Colors.black54, blurRadius: 8),
                          ],
                        ),
                      ),

                      const SizedBox(height: 34),

                      _RoleCard(
                        icon: Icons.school_rounded,
                        title: 'Student',
                        subtitle: 'Track buses and view arrival times',
                        onTap: () => _selectRole(context, UserRole.student),
                      ),

                      const SizedBox(height: 18),

                      _RoleCard(
                        icon: Icons.directions_bus_rounded,
                        title: 'Driver',
                        subtitle: 'Start trips and share live location',
                        onTap: () => _selectRole(context, UserRole.driver),
                      ),

                      const SizedBox(height: 18),

                      _RoleCard(
                        icon: Icons.admin_panel_settings_rounded,
                        title: 'Admin',
                        subtitle: 'Manage buses, routes and users',
                        onTap: () => _selectRole(context, UserRole.admin),
                      ),

                      const SizedBox(height: 28),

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
        ],
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        // Blur the campus image behind the glass card.
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
              decoration: BoxDecoration(
                // Low opacity lets the campus remain visible.
                color: Colors.white.withValues(alpha: 0.20),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.65),
                  width: 1.4,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.10),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Translucent icon panel.
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.30),
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.45)),
                    ),
                    child: Icon(icon, size: 31, color: const Color(0xFF174EA6)),
                  ),

                  const SizedBox(width: 16),

                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            shadows: [
                              Shadow(color: Colors.black54, blurRadius: 7),
                            ],
                          ),
                        ),

                        const SizedBox(height: 6),

                        Text(
                          subtitle,
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            shadows: [
                              Shadow(color: Colors.black54, blurRadius: 6),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Glass-style arrow button.
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.24),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.50)),
                    ),
                    child: const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 17,
                      color: Colors.white,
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
