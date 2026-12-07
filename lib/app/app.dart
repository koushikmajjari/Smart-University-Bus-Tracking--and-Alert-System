import 'package:flutter/material.dart';

import 'router.dart';
import 'theme/app_theme.dart';

class MBUSmartBusApp extends StatelessWidget {
  const MBUSmartBusApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MBU SmartBus',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(),
      initialRoute: '/',
      onGenerateRoute: AppRouter.onGenerateRoute,
    );
  }
}
