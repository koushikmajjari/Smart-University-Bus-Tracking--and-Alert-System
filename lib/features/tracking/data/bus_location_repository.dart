import 'package:cloud_firestore/cloud_firestore.dart';

class BusLocationRepository {
  BusLocationRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  Future<void> updateBusLocation({
    required String busId,
    required double latitude,
    required double longitude,
    required bool isActive,
    double? accuracyMeters,
    DateTime? capturedAt,
  }) async {
    final Map<String, dynamic> data = {
      'busId': busId,
      'latitude': latitude,
      'longitude': longitude,
      'isActive': isActive,
      'updatedAt': FieldValue.serverTimestamp(),
    };

    if (accuracyMeters != null) {
      data['accuracyMeters'] = accuracyMeters;
    }

    if (capturedAt != null) {
      data['gpsCapturedAt'] = Timestamp.fromDate(capturedAt);
    }

    await _firestore
        .collection('bus_locations')
        .doc(busId)
        .set(data, SetOptions(merge: true));
  }

  Future<String> startTrip({
    required String busId,
    required double latitude,
    required double longitude,
    double? accuracyMeters,
    DateTime? capturedAt,
  }) async {
    // Generate a fresh ID for every new trip.
    final tripId = _firestore.collection('trip_ids').doc().id;

    final Map<String, dynamic> data = {
      'busId': busId,
      'latitude': latitude,
      'longitude': longitude,
      'isActive': true,
      'tripId': tripId,
      'tripStartedAt': FieldValue.serverTimestamp(),
      'tripEndedAt': FieldValue.delete(),
      'tripStartLatitude': latitude,
      'tripStartLongitude': longitude,
      'updatedAt': FieldValue.serverTimestamp(),
    };

    if (accuracyMeters != null) {
      data['accuracyMeters'] = accuracyMeters;
    }

    if (capturedAt != null) {
      data['gpsCapturedAt'] = Timestamp.fromDate(capturedAt);
    }

    await _firestore
        .collection('bus_locations')
        .doc(busId)
        .set(data, SetOptions(merge: true));

    return tripId;
  }

  Future<void> stopTrip({
    required String busId,
    double? latitude,
    double? longitude,
  }) async {
    final Map<String, dynamic> data = {
      'isActive': false,
      'tripEndedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    if (latitude != null && longitude != null) {
      data['latitude'] = latitude;
      data['longitude'] = longitude;
    }

    await _firestore
        .collection('bus_locations')
        .doc(busId)
        .set(data, SetOptions(merge: true));
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchBusLocation(
    String busId,
  ) {
    return _firestore.collection('bus_locations').doc(busId).snapshots();
  }
}
