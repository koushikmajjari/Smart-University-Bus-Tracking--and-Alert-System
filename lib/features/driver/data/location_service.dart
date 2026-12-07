import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

class LocationService {
  static const double maximumAccuracyMeters = 50.0;

  Future<bool> checkAndRequestPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      debugPrint('ERROR: Enable GPS location services.');
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      debugPrint('ERROR: Location permission denied.');
      return false;
    }

    return permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always;
  }

  Future<Position?> getCurrentLocation() async {
    try {
      if (!await checkAndRequestPermission()) return null;

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 0,
          timeLimit: Duration(seconds: 30),
        ),
      );

      debugPrint('GPS: ${position.latitude}, ${position.longitude}');
      debugPrint('Accuracy: ${position.accuracy} metres');
      debugPrint('Captured: ${position.timestamp}');

      return position;
    } catch (e) {
      debugPrint('GPS ERROR: $e');
      return null;
    }
  }

  Stream<Position> getPositionStream() {
    return Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'MBU SmartBus - Trip Active',
          notificationText: 'Your bus location is being shared with students.',
          notificationChannelName: 'Bus Location Tracking',
          enableWakeLock: true,
        ),
      ),
    );
  }

  bool isReliablePosition(Position position) {
    final age = DateTime.now().difference(position.timestamp);

    return position.accuracy > 0 &&
        position.accuracy <= maximumAccuracyMeters &&
        age.inSeconds >= -5 &&
        age.inSeconds <= 20;
  }
}
