import 'package:flutter/material.dart';

import '../features/auth/presentation/auth_gate.dart';
import '../features/tracking/presentation/tracking_screen.dart';

abstract final class AppRouter {
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    switch (settings.name) {
      case '/':
        return MaterialPageRoute<void>(builder: (_) => const AuthGate());

      case '/tracking':
        return MaterialPageRoute<void>(builder: (_) => const TrackingScreen());

      default:
        return MaterialPageRoute<void>(
          builder: (_) => const _PageNotFoundScreen(),
        );
    }
  }
}

class _PageNotFoundScreen extends StatelessWidget {
  const _PageNotFoundScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('Page Not Found')));
  }
}
