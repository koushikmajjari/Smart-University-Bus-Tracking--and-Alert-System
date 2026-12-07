import 'package:shared_preferences/shared_preferences.dart';

class PickupStopManager {
  static const String _pickupStopIdKey = 'selected_pickup_stop_id';

  static Future<void> savePickupStop(String stopId) async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(_pickupStopIdKey, stopId);
  }

  static Future<String?> getPickupStop() async {
    final prefs = await SharedPreferences.getInstance();

    return prefs.getString(_pickupStopIdKey);
  }

  static Future<void> clearPickupStop() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove(_pickupStopIdKey);
  }
}
