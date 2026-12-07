import 'package:shared_preferences/shared_preferences.dart';

import '../domain/user_role.dart';

class SessionManager {
  static const String _roleKey = 'signed_in_role';

  static Future<void> saveRole(UserRole role) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_roleKey, role.name);
  }

  static Future<UserRole?> getRole() async {
    final prefs = await SharedPreferences.getInstance();
    final savedRole = prefs.getString(_roleKey);

    for (final role in UserRole.values) {
      if (role.name == savedRole) {
        return role;
      }
    }

    return null;
  }

  static Future<void> clearRole() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_roleKey);
  }
}
