import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_university_bus_tracking_app/features/student/data/pickup_stop_manager.dart';
import 'package:smart_university_bus_tracking_app/features/student/data/notification_service.dart';
import 'package:vibration/vibration.dart';

enum StopStatus { passed, current, upcoming }

class StudentLiveTrackingScreen extends StatefulWidget {
  const StudentLiveTrackingScreen({super.key, this.busId = 'BUS_001'});

  final String busId;

  @override
  State<StudentLiveTrackingScreen> createState() =>
      _StudentLiveTrackingScreenState();
}

class _StudentLiveTrackingScreenState extends State<StudentLiveTrackingScreen> {
  GoogleMapController? _mapController;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _busSubscription;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _stopsSubscription;

  Timer? _routeDebounce;
  Timer? _etaRefreshTimer;

  LatLng? _busLocation;
  LatLng? _lastRouteOrigin;

  // GPS freshness monitoring.
  DateTime? _lastLocationReceivedAt;
  bool _hasLocationError = false;

  List<Map<String, dynamic>> _stops = [];
  List<LatLng> _routePoints = [];

  String? _selectedPickupStopId;

  bool _hasBoarded = false;

  static const String _universityGateStopId = 'STOP_005';

  Map<String, int> _stopEtas = {};

  bool _fiveMinuteAlertSent = false;
  String? _alertedPickupStopId;

  bool _isBusActive = false;
  bool _isLoading = true;
  bool _isLoadingStops = true;
  bool _isLoadingRoute = false;

  String? _stopsError;
  String? _routeError;

  int _routeRequestId = 0;

  MapType _mapType = MapType.hybrid;

  BitmapDescriptor? _busIcon;

  // Index of the next bus stop that has not yet been passed.
  int _nextStopIndex = 0;

  // Full road route used only to detect passed stops.
  LatLng? _tripStartLocation;
  List<LatLng> _fullTripRoutePoints = [];
  List<double> _stopRouteDistances = [];

  String? _fullTripRouteTripId;
  bool _isLoadingProgressRoute = false;

  int _progressRouteRequestId = 0;
  double? _lastMatchedRouteDistance;
  int? _lastMatchedRouteSegmentIndex;

  // Require the bus to travel beyond a stop before marking it passed.
  static const double _stopPassBufferMeters = 25.0;

  // Reject GPS points too far from the expected road route.
  static const double _maxRouteMatchDistanceMeters = 100.0;

  String? _currentTripId;
  int _tripProgressRequestId = 0;

  String get _tripIdStorageKey => 'student_trip_id_${widget.busId}';

  String get _progressStorageKey => 'student_trip_progress_${widget.busId}';

  // A stop is considered passed when the bus comes within this distance.
  static const double _stopPassRadiusMeters = 60.0;

  @override
  void initState() {
    super.initState();

    _loadBusIcon();
    _loadSelectedPickupStop();
    _listenToBusLocation();
    _listenToBusStops();
  }

  Future<void> _loadBusIcon() async {
    try {
      final icon = await BitmapDescriptor.asset(
        const ImageConfiguration(size: Size(48, 32)),
        'assets/images/bus_icon.png',
      );

      if (!mounted) return;

      setState(() {
        _busIcon = icon;
      });
    } catch (error) {
      debugPrint('Could not load bus icon: $error');
    }
  }

  Future<void> _loadSelectedPickupStop() async {
    final stopId = await PickupStopManager.getPickupStop();

    if (!mounted) return;

    setState(() {
      _selectedPickupStopId = stopId;
    });

    _scheduleRouteRefresh(force: true);
  }

  void _startEtaRefreshTimer() {
    // Do not restart the timer for every GPS update.
    if (_etaRefreshTimer?.isActive == true) {
      return;
    }

    _etaRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !_isBusActive || _busLocation == null) {
        return;
      }

      debugPrint('ETA refresh timer triggered');

      _scheduleRouteRefresh(force: true);
    });
  }

  Future<void> _handleTripChange(
    String tripId, {
    required double? startLatitude,
    required double? startLongitude,
  }) async {
    if (_currentTripId == tripId) return;

    // Set immediately so repeated GPS snapshots don't reset progress.
    _currentTripId = tripId;

    final requestId = ++_tripProgressRequestId;

    final prefs = await SharedPreferences.getInstance();

    if (!mounted ||
        requestId != _tripProgressRequestId ||
        _currentTripId != tripId) {
      return;
    }

    final savedTripId = prefs.getString(_tripIdStorageKey);
    final savedIndex = prefs.getInt(_progressStorageKey) ?? 0;

    final isSameTrip = savedTripId == tripId;

    setState(() {
      _nextStopIndex = isSameTrip ? (savedIndex < 0 ? 0 : savedIndex) : 0;

      _stopEtas = {};
      _routePoints = [];

      _fiveMinuteAlertSent = false;
      _alertedPickupStopId = null;
      _hasBoarded = false;

      _tripStartLocation = startLatitude != null && startLongitude != null
          ? LatLng(startLatitude, startLongitude)
          : null;

      _fullTripRoutePoints = [];
      _stopRouteDistances = [];
      _fullTripRouteTripId = null;

      _lastMatchedRouteDistance = null;
      _lastMatchedRouteSegmentIndex = null;
    });

    await prefs.setString(_tripIdStorageKey, tripId);

    if (!isSameTrip) {
      await prefs.setInt(_progressStorageKey, 0);
    }

    if (_validStops.isNotEmpty) {
      await _loadFullTripProgressRoute();
    }

    debugPrint(
      'Student app trip: $tripId, '
      'restored progress: $_nextStopIndex',
    );
  }

  void _listenToBusLocation() {
    _busSubscription = FirebaseFirestore.instance
        .collection('bus_locations')
        .doc(widget.busId)
        .snapshots()
        .listen(
          (snapshot) async {
            if (!mounted) return;

            final data = snapshot.data();

            if (data == null) {
              setState(() {
                _isLoading = false;
                _busLocation = null;
                _isBusActive = false;
                _routePoints = [];
                _stopEtas = {};
              });
              return;
            }

            final latitude = (data['latitude'] as num?)?.toDouble();
            final longitude = (data['longitude'] as num?)?.toDouble();
            final isActive = data['isActive'] as bool? ?? false;

            // A stopped trip may not contain fresh GPS metadata. Process the
            // trip status first so the student screen does not stay "live".
            if (!isActive) {
              _etaRefreshTimer?.cancel();

              setState(() {
                _isLoading = false;
                _isBusActive = false;
                _hasLocationError = false;
              });
              return;
            }

            final tripId = data['tripId'] as String?;

            final tripStartLatitude = (data['tripStartLatitude'] as num?)
                ?.toDouble();

            final tripStartLongitude = (data['tripStartLongitude'] as num?)
                ?.toDouble();

            if (tripId != null && tripId.isNotEmpty) {
              await _handleTripChange(
                tripId,
                startLatitude: tripStartLatitude,
                startLongitude: tripStartLongitude,
              );

              if (!mounted) return;
            }

            if (latitude == null ||
                longitude == null ||
                latitude < -90 ||
                latitude > 90 ||
                longitude < -180 ||
                longitude > 180) {
              setState(() {
                _isLoading = false;
                _isBusActive = true;
                _hasLocationError = true;
              });
              debugPrint('Ignoring invalid bus coordinates.');
              return;
            }

            final accuracy = (data['accuracyMeters'] as num?)?.toDouble();
            final gpsTimestamp = data['gpsCapturedAt'] as Timestamp?;

            if (accuracy == null ||
                accuracy <= 0 ||
                accuracy > 50 ||
                gpsTimestamp == null) {
              setState(() {
                _isLoading = false;
                _isBusActive = true;
                _hasLocationError = true;
              });
              debugPrint(
                'Ignoring unreliable GPS location or missing metadata.',
              );
              return;
            }

            final capturedAt = gpsTimestamp.toDate();
            final locationAge = DateTime.now().difference(capturedAt);

            if (locationAge.inSeconds > 20 || locationAge.inSeconds < -5) {
              setState(() {
                _isLoading = false;
                _isBusActive = true;
                _hasLocationError = true;
              });
              debugPrint('Ignoring outdated GPS location.');
              return;
            }

            final newLocation = LatLng(latitude, longitude);
            _updateRouteProgress(newLocation);

            setState(() {
              _isLoading = false;
              _busLocation = newLocation;
              _isBusActive = true;
              _lastLocationReceivedAt = capturedAt;
              _hasLocationError = false;
            });

            _startEtaRefreshTimer();
            _scheduleRouteRefresh();
          },
          onError: (Object error) {
            debugPrint('Bus location error: $error');

            if (!mounted) return;

            setState(() {
              _isLoading = false;
              _hasLocationError = true;
            });
          },
        );
  }

  void _listenToBusStops() {
    _stopsSubscription = FirebaseFirestore.instance
        .collection('bus_stops')
        .where('routeId', isEqualTo: 'ROUTE_001')
        .snapshots()
        .listen(
          (snapshot) {
            if (!mounted) return;

            final stops = snapshot.docs.map((doc) {
              return <String, dynamic>{...doc.data(), 'documentId': doc.id};
            }).toList();

            stops.sort((a, b) {
              final sequenceA = (a['sequence'] as num?)?.toInt() ?? 0;
              final sequenceB = (b['sequence'] as num?)?.toInt() ?? 0;

              return sequenceA.compareTo(sequenceB);
            });

            setState(() {
              _stops = stops;
              _isLoadingStops = false;
              _stopsError = null;
            });

            _loadFullTripProgressRoute();

            if (_nextStopIndex > _validStops.length) {
              _nextStopIndex = _validStops.length;
            }

            if (_busLocation != null && _isBusActive) {
              _updateRouteProgress(_busLocation!);
            }

            _scheduleRouteRefresh(force: true);
          },
          onError: (Object error) {
            debugPrint('Bus stops error: $error');

            if (!mounted) return;

            setState(() {
              _isLoadingStops = false;
              _stopsError = 'Could not load bus stops.';
            });
          },
        );
  }

  List<Map<String, dynamic>> get _validStops {
    return _stops.where((stop) {
      final latitude = (stop['latitude'] as num?)?.toDouble();
      final longitude = (stop['longitude'] as num?)?.toDouble();

      return latitude != null &&
          longitude != null &&
          latitude >= -90 &&
          latitude <= 90 &&
          longitude >= -180 &&
          longitude <= 180;
    }).toList();
  }

  double _distanceMeters(LatLng a, LatLng b) {
    const earthRadius = 6371000.0;

    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final deltaLat = (b.latitude - a.latitude) * math.pi / 180;
    final deltaLng = (b.longitude - a.longitude) * math.pi / 180;

    final value =
        math.pow(math.sin(deltaLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(deltaLng / 2), 2);

    final boundedValue = value.clamp(0.0, 1.0);

    return earthRadius *
        2 *
        math.atan2(math.sqrt(boundedValue), math.sqrt(1 - boundedValue));
  }

  Future<void> _loadFullTripProgressRoute() async {
    final tripId = _currentTripId;
    final origin = _tripStartLocation;
    final stops = _validStops;

    if (tripId == null || origin == null || stops.isEmpty) {
      debugPrint('Full trip route waiting for trip origin or bus stops.');
      return;
    }

    if (_fullTripRouteTripId == tripId &&
        _fullTripRoutePoints.length >= 2 &&
        _stopRouteDistances.length == stops.length) {
      return;
    }

    if (_isLoadingProgressRoute) return;

    final requestId = ++_progressRouteRequestId;

    _isLoadingProgressRoute = true;

    try {
      final coordinates = <String>[
        '${origin.longitude},${origin.latitude}',
        ...stops.map((stop) {
          final latitude = (stop['latitude'] as num).toDouble();
          final longitude = (stop['longitude'] as num).toDouble();

          return '$longitude,$latitude';
        }),
      ].join(';');

      final uri = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '$coordinates'
        '?overview=full&geometries=geojson&steps=false',
      );

      final response = await http.get(uri).timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception('OSRM returned HTTP ${response.statusCode}');
      }

      final result = jsonDecode(response.body) as Map<String, dynamic>;

      if (result['code'] != 'Ok') {
        throw Exception(
          result['message'] as String? ?? 'Full trip route was not found.',
        );
      }

      final routes = result['routes'] as List<dynamic>;

      if (routes.isEmpty) {
        throw Exception('OSRM returned no full trip route.');
      }

      final route = routes.first as Map<String, dynamic>;

      final geometry = route['geometry'] as Map<String, dynamic>;
      final coordinatesList = geometry['coordinates'] as List<dynamic>;

      final points = coordinatesList.map((coordinate) {
        final pair = coordinate as List<dynamic>;

        return LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble());
      }).toList();

      final legs = route['legs'] as List<dynamic>;

      if (legs.length != stops.length) {
        throw Exception(
          'Expected ${stops.length} route legs, '
          'but received ${legs.length}.',
        );
      }

      final stopDistances = <double>[];
      var cumulativeDistance = 0.0;

      for (final legData in legs) {
        final leg = legData as Map<String, dynamic>;
        final distance = (leg['distance'] as num).toDouble();

        cumulativeDistance += distance;
        stopDistances.add(cumulativeDistance);
      }

      if (!mounted ||
          requestId != _progressRouteRequestId ||
          tripId != _currentTripId) {
        return;
      }

      _fullTripRoutePoints = points;
      _stopRouteDistances = stopDistances;
      _fullTripRouteTripId = tripId;

      _lastMatchedRouteDistance = null;
      _lastMatchedRouteSegmentIndex = null;

      debugPrint(
        'Full trip route loaded: '
        '${points.length} points, '
        '${stopDistances.length} stops.',
      );

      final currentLocation = _busLocation;

      if (currentLocation != null && _isBusActive) {
        _updateRouteProgress(currentLocation);
      }
    } catch (error) {
      debugPrint('Full trip progress route error: $error');
    } finally {
      if (requestId == _progressRouteRequestId) {
        _isLoadingProgressRoute = false;
      }
    }
  }

  double _distanceAlongSegment(LatLng point, LatLng start, LatLng end) {
    const earthRadius = 6371000.0;

    final referenceLatitude =
        (start.latitude + end.latitude + point.latitude) / 3 * math.pi / 180;

    double x(LatLng p) =>
        earthRadius * p.longitude * math.pi / 180 * math.cos(referenceLatitude);

    double y(LatLng p) => earthRadius * p.latitude * math.pi / 180;

    final px = x(point);
    final py = y(point);
    final sx = x(start);
    final sy = y(start);
    final ex = x(end);
    final ey = y(end);

    final dx = ex - sx;
    final dy = ey - sy;
    final lengthSquared = dx * dx + dy * dy;

    if (lengthSquared == 0) {
      return _distanceMeters(point, start);
    }

    final t = (((px - sx) * dx + (py - sy) * dy) / lengthSquared).clamp(
      0.0,
      1.0,
    );

    final projected = LatLng(
      start.latitude + (end.latitude - start.latitude) * t,
      start.longitude + (end.longitude - start.longitude) * t,
    );

    return _distanceMeters(point, projected);
  }

  ({double distance, double routeDistance, int segmentIndex})?
  _matchLocationToFullRoute(LatLng location) {
    final points = _fullTripRoutePoints;

    if (points.length < 2) return null;

    final segmentLengths = <double>[];
    var cumulativeDistance = 0.0;

    for (var i = 0; i < points.length - 1; i++) {
      final length = _distanceMeters(points[i], points[i + 1]);
      segmentLengths.add(length);
    }

    final lastSegment = _lastMatchedRouteSegmentIndex;

    // On first match, search the entire route. Later, search near
    // the previously matched segment to avoid jumping to another
    // nearby section of a winding road.
    final startIndex = lastSegment == null ? 0 : math.max(0, lastSegment - 10);

    final endIndex = lastSegment == null
        ? points.length - 2
        : math.min(points.length - 2, lastSegment + 100);

    ({double distance, double routeDistance, int segmentIndex})? best;

    for (var i = 0; i < points.length - 1; i++) {
      final segmentLength = segmentLengths[i];

      if (i >= startIndex && i <= endIndex) {
        final distance = _distanceAlongSegment(
          location,
          points[i],
          points[i + 1],
        );

        // Calculate the projected distance along this segment.
        final segmentDistance = segmentLength == 0
            ? 0.0
            : (_distanceMeters(points[i], location) <= 0
                      ? 0.0
                      : _projectedSegmentFraction(
                          location,
                          points[i],
                          points[i + 1],
                        )) *
                  segmentLength;

        final routeDistance = cumulativeDistance + segmentDistance;

        if (best == null || distance < best.distance) {
          best = (
            distance: distance,
            routeDistance: routeDistance,
            segmentIndex: i,
          );
        }
      }

      cumulativeDistance += segmentLength;
    }

    return best;
  }

  double _projectedSegmentFraction(LatLng point, LatLng start, LatLng end) {
    const earthRadius = 6371000.0;

    final referenceLatitude =
        (start.latitude + end.latitude + point.latitude) / 3 * math.pi / 180;

    double x(LatLng p) =>
        earthRadius * p.longitude * math.pi / 180 * math.cos(referenceLatitude);

    double y(LatLng p) => earthRadius * p.latitude * math.pi / 180;

    final dx = x(end) - x(start);
    final dy = y(end) - y(start);

    final lengthSquared = dx * dx + dy * dy;

    if (lengthSquared == 0) return 0;

    return (((x(point) - x(start)) * dx + (y(point) - y(start)) * dy) /
            lengthSquared)
        .clamp(0.0, 1.0);
  }

  void _updateRouteProgress(LatLng currentLocation) {
    if (_fullTripRouteTripId != _currentTripId ||
        _fullTripRoutePoints.length < 2 ||
        _stopRouteDistances.length != _validStops.length) {
      return;
    }

    final match = _matchLocationToFullRoute(currentLocation);

    if (match == null || match.distance > _maxRouteMatchDistanceMeters) {
      debugPrint('GPS point is too far from the full trip route.');
      return;
    }

    final previousDistance = _lastMatchedRouteDistance;

    // Ignore GPS jumps backwards along the route.
    if (previousDistance != null &&
        match.routeDistance < previousDistance - 50) {
      debugPrint('Ignoring backwards route-position jump.');
      return;
    }

    _lastMatchedRouteDistance = previousDistance == null
        ? match.routeDistance
        : math.max(previousDistance, match.routeDistance);

    _lastMatchedRouteSegmentIndex = match.segmentIndex;

    final previousIndex = _nextStopIndex;

    while (_nextStopIndex < _stopRouteDistances.length) {
      final stopDistance = _stopRouteDistances[_nextStopIndex];

      if (_lastMatchedRouteDistance! <= stopDistance + _stopPassBufferMeters) {
        break;
      }

      debugPrint('Bus passed stop: ${_validStops[_nextStopIndex]['name']}');

      _nextStopIndex++;
    }

    if (_nextStopIndex != previousIndex) {
      _saveRouteProgress();
    }
  }

  Future<void> _saveRouteProgress() async {
    final tripId = _currentTripId;

    if (tripId == null) return;

    final prefs = await SharedPreferences.getInstance();

    // Do not save progress for an old trip if a new trip started.
    if (_currentTripId != tripId) return;

    await prefs.setString(_tripIdStorageKey, tripId);
    await prefs.setInt(_progressStorageKey, _nextStopIndex);
  }

  void _scheduleRouteRefresh({bool force = false}) {
    final origin = _busLocation;

    if (origin == null || _validStops.isEmpty) return;

    if (!force && _lastRouteOrigin != null) {
      final distance = _distanceMeters(origin, _lastRouteOrigin!);

      if (distance < 150) return;
    }

    _routeDebounce?.cancel();

    _routeDebounce = Timer(
      const Duration(milliseconds: 1200),
      () => _loadRoadRoute(),
    );
  }

  Future<void> _loadRoadRoute() async {
    final origin = _busLocation;

    if (origin == null || _validStops.isEmpty) return;

    final allStops = _validStops;

    if (_nextStopIndex >= allStops.length) {
      if (!mounted) return;

      setState(() {
        _routePoints = [];
        _stopEtas = {};
        _isLoadingRoute = false;
        _routeError = null;
      });

      return;
    }

    final stops = allStops.skip(_nextStopIndex).toList();

    if (stops.isEmpty) {
      debugPrint('No valid bus stops are available.');
      return;
    }

    final requestId = ++_routeRequestId;

    _lastRouteOrigin = origin;

    setState(() {
      _isLoadingRoute = true;
      _routeError = null;
    });

    try {
      final coordinates = <String>[
        '${origin.longitude},${origin.latitude}',
        ...stops.map((stop) {
          final latitude = (stop['latitude'] as num).toDouble();
          final longitude = (stop['longitude'] as num).toDouble();

          return '$longitude,$latitude';
        }),
      ].join(';');

      final uri = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '$coordinates'
        '?overview=full&geometries=geojson&steps=false',
      );

      final response = await http.get(uri).timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        throw Exception('Routing service returned ${response.statusCode}');
      }

      final result = jsonDecode(response.body) as Map<String, dynamic>;

      if (result['code'] != 'Ok') {
        throw Exception(
          result['message'] as String? ?? 'No road route was found.',
        );
      }

      final routes = result['routes'] as List<dynamic>;

      if (routes.isEmpty) {
        throw Exception('No road route was found.');
      }

      final route = routes.first as Map<String, dynamic>;
      final geometry = route['geometry'] as Map<String, dynamic>;
      final coordinatesList = geometry['coordinates'] as List<dynamic>;
      final points = coordinatesList.map((coordinate) {
        final pair = coordinate as List<dynamic>;

        return LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble());
      }).toList();

      final legs = route['legs'] as List<dynamic>;

      final newEtas = <String, int>{};
      var cumulativeSeconds = 0;

      for (var i = 0; i < stops.length; i++) {
        if (i >= legs.length) break;

        final leg = legs[i] as Map<String, dynamic>;
        final duration = (leg['duration'] as num).toDouble();

        cumulativeSeconds += duration.round();

        final documentId = stops[i]['documentId'] as String?;

        if (documentId != null) {
          newEtas[documentId] = cumulativeSeconds;
        }
      }

      if (!mounted || requestId != _routeRequestId) return;

      setState(() {
        _routePoints = points;
        _stopEtas = newEtas;
        _isLoadingRoute = false;
        _routeError = null;
      });

      await _checkFiveMinuteAlert();
    } catch (error) {
      debugPrint('Road route error: $error');

      if (!mounted || requestId != _routeRequestId) return;

      setState(() {
        _isLoadingRoute = false;
        _routeError = 'Route unavailable. Retry shortly.';
      });
    }
  }

  Future<void> _runPickupAlertTest() async {
    if (!kDebugMode) return;

    final selectedStop = _getSelectedPickupStop();
    final stopName = selectedStop?['name'] as String? ?? 'Selected pickup stop';

    try {
      await NotificationService.showBusArrivalNotification(
        stopName: 'TEST MODE — $stopName',
        etaText: 'TEST ONLY',
      );

      final hasVibrator = await Vibration.hasVibrator();

      if (hasVibrator == true) {
        await Vibration.vibrate(duration: 1000);
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            hasVibrator == true
                ? 'Test alert sent; vibration requested.'
                : 'Test alert sent; no vibrator detected.',
          ),
        ),
      );
    } catch (error) {
      debugPrint('Pickup alert test failed: $error');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Test alert failed. Check the debug console.'),
        ),
      );
    }
  }

  Future<void> _checkFiveMinuteAlert() async {
    if (!_isBusActive || _hasBoarded) return;

    final selectedStopId = _selectedPickupStopId;
    if (selectedStopId == null) return;

    final etaSeconds = _stopEtas[selectedStopId];
    if (etaSeconds == null || etaSeconds < 0 || etaSeconds > 5 * 60) {
      return;
    }

    if (_fiveMinuteAlertSent && _alertedPickupStopId == selectedStopId) {
      return;
    }

    final selectedStop = _getSelectedPickupStop();
    if (selectedStop == null) return;

    final stopName = selectedStop['name'] as String? ?? 'your pickup stop';
    final minutes = (etaSeconds / 60).ceil();
    final etaText = minutes <= 1 ? '1 minute' : '$minutes minutes';

    // Mark the alert as sent only after Android accepts the notification.
    // This allows a later route refresh to retry if notification delivery fails.
    try {
      await NotificationService.showBusArrivalNotification(
        stopName: stopName,
        etaText: etaText,
      );
    } catch (error) {
      debugPrint('Five-minute notification failed: $error');
      return;
    }

    _fiveMinuteAlertSent = true;
    _alertedPickupStopId = selectedStopId;

    try {
      await Vibration.vibrate(duration: 1000);
    } catch (error) {
      debugPrint('Arrival vibration failed: $error');
    }
  }

  String _formatEta(int? seconds) {
    if (seconds == null) return '--';

    if (seconds <= 60) return 'Arriving soon';

    final minutes = (seconds / 60).ceil();

    if (minutes < 60) {
      return '$minutes min';
    }

    final hours = minutes ~/ 60;
    final remainingMinutes = minutes % 60;

    if (remainingMinutes == 0) {
      return '$hours hr';
    }

    return '$hours hr $remainingMinutes min';
  }

  Set<Polyline> _buildPolylines() {
    if (_routePoints.length < 2) return {};

    return {
      Polyline(
        polylineId: const PolylineId('road_route'),
        points: _routePoints,
        color: const Color(0xFF1565C0),
        width: 6,
        startCap: Cap.roundCap,
        endCap: Cap.roundCap,
        jointType: JointType.round,
      ),
    };
  }

  Set<Marker> _buildMarkers() {
    final markers = <Marker>{};

    final busLocation = _busLocation;

    if (busLocation != null) {
      markers.add(
        Marker(
          markerId: MarkerId(widget.busId),
          position: busLocation,
          icon:
              _busIcon ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
          anchor: const Offset(0.5, 0.5),
          infoWindow: InfoWindow(
            title: widget.busId,
            snippet: _isBusActive
                ? 'Bus is currently active'
                : 'Bus trip has stopped',
          ),
        ),
      );
    }

    final stopsToShow = _stops;

    for (int index = 0; index < stopsToShow.length; index++) {
      final stop = stopsToShow[index];

      final latitude = (stop['latitude'] as num?)?.toDouble();
      final longitude = (stop['longitude'] as num?)?.toDouble();

      if (latitude == null || longitude == null) continue;

      final stopName = stop['name'] as String? ?? 'Bus Stop';
      final sequence = (stop['sequence'] as num?)?.toInt() ?? 0;
      final documentId = stop['documentId'] as String? ?? stopName;
      final eta = _stopEtas[documentId];

      markers.add(
        Marker(
          markerId: MarkerId(documentId),
          position: LatLng(latitude, longitude),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(
            title: stopName,
            snippet: 'Stop $sequence • ETA: ${_formatEta(eta)}',
          ),
        ),
      );
    }

    return markers;
  }

  void _focusBus() {
    final location = _busLocation;

    if (location != null) {
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(location, 15));
    }
  }

  void _zoomIn() {
    _mapController?.animateCamera(CameraUpdate.zoomIn());
  }

  void _zoomOut() {
    _mapController?.animateCamera(CameraUpdate.zoomOut());
  }

  StopStatus _getStopStatus(int index) {
    if (index < 0 || index >= _stops.length) {
      return StopStatus.upcoming;
    }

    final stopId = _stops[index]['documentId'];

    final validIndex = _validStops.indexWhere(
      (stop) => stop['documentId'] == stopId,
    );

    if (validIndex == -1) {
      return StopStatus.upcoming;
    }

    if (validIndex < _nextStopIndex) {
      return StopStatus.passed;
    }

    if (validIndex == _nextStopIndex) {
      return StopStatus.current;
    }

    return StopStatus.upcoming;
  }

  Future<void> _selectPickupStop() async {
    if (_stops.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bus stops are still loading.')),
      );
      return;
    }

    String? temporarySelection = _selectedPickupStopId;

    final selectedStopId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Select Your Pickup Stop',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Choose the stop where you want to board the bus.',
                      style: TextStyle(color: Colors.grey),
                    ),
                    const SizedBox(height: 16),
                    RadioGroup<String>(
                      groupValue: temporarySelection,
                      onChanged: (value) {
                        setModalState(() {
                          temporarySelection = value;
                        });
                      },
                      child: Column(
                        children: _stops.map((stop) {
                          final stopId = stop['documentId'] as String? ?? '';
                          final stopName =
                              stop['name'] as String? ?? 'Bus Stop';

                          final sequence =
                              (stop['sequence'] as num?)?.toInt() ?? 0;

                          return RadioListTile<String>(
                            value: stopId,
                            title: Text(
                              stopName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text('Stop $sequence'),
                            secondary: const Icon(
                              Icons.location_on,
                              color: Colors.red,
                            ),
                            contentPadding: EdgeInsets.zero,
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: temporarySelection == null
                            ? null
                            : () {
                                Navigator.pop(context, temporarySelection);
                              },
                        icon: const Icon(Icons.check),
                        label: const Text('Save Pickup Stop'),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (selectedStopId == null) return;

    await PickupStopManager.savePickupStop(selectedStopId);

    if (!mounted) return;

    setState(() {
      _selectedPickupStopId = selectedStopId;
      _fiveMinuteAlertSent = false;
      _alertedPickupStopId = null;
    });

    _scheduleRouteRefresh(force: true);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Pickup stop saved successfully.')),
    );
  }

  String _getSelectedPickupStopName() {
    if (_selectedPickupStopId == null) {
      return 'Select Pickup Stop';
    }

    for (final stop in _stops) {
      final documentId = stop['documentId'] as String? ?? '';

      if (documentId == _selectedPickupStopId) {
        return stop['name'] as String? ?? 'Selected Stop';
      }
    }

    return 'Select Pickup Stop';
  }

  Map<String, dynamic>? _getSelectedPickupStop() {
    if (_selectedPickupStopId == null) {
      return null;
    }

    for (final stop in _stops) {
      final documentId = stop['documentId'] as String? ?? '';

      if (documentId == _selectedPickupStopId) {
        return stop;
      }
    }

    return null;
  }

  String _getGpsStatusText() {
    if (_hasLocationError) {
      return 'Location connection error';
    }

    if (_isLoading) {
      return 'Connecting to bus...';
    }

    if (_busLocation == null) {
      return 'Bus location unavailable';
    }

    if (!_isBusActive) {
      return 'Bus is offline';
    }

    final lastUpdate = _lastLocationReceivedAt;

    if (lastUpdate == null) {
      return 'Waiting for GPS update';
    }

    final age = DateTime.now().difference(lastUpdate);

    if (age.inSeconds > 90) {
      return 'Location may be outdated';
    }

    return 'Live location updating';
  }

  Color _getGpsStatusColor() {
    if (_hasLocationError) {
      return Colors.red;
    }

    if (_busLocation == null || !_isBusActive) {
      return Colors.grey;
    }

    final lastUpdate = _lastLocationReceivedAt;

    if (lastUpdate == null ||
        DateTime.now().difference(lastUpdate).inSeconds > 90) {
      return Colors.orange;
    }

    return Colors.green;
  }

  String _getGpsLastUpdatedText() {
    final lastUpdate = _lastLocationReceivedAt;

    if (lastUpdate == null) {
      return 'No location update received yet';
    }

    final time = lastUpdate.toLocal();
    final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.hour >= 12 ? 'PM' : 'AM';

    return 'Last update received at $hour:$minute $period';
  }

  String _getSelectedPickupStopEta() {
    if (_selectedPickupStopId == null) {
      return '--';
    }

    final eta = _stopEtas[_selectedPickupStopId];

    return _formatEta(eta);
  }

  @override
  void dispose() {
    _etaRefreshTimer?.cancel();
    _routeDebounce?.cancel();
    _busSubscription?.cancel();
    _stopsSubscription?.cancel();
    _mapController?.dispose();

    super.dispose();
  }

  Future<void> _markAsBoarded() async {
    if (_hasBoarded) return;

    final gateExists = _validStops.any(
      (stop) => stop['documentId'] == _universityGateStopId,
    );

    if (!gateExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('University 3rd Gate was not found in bus stops.'),
        ),
      );
      return;
    }

    setState(() {
      _hasBoarded = true;
      _fiveMinuteAlertSent = false;
      _alertedPickupStopId = null;
    });

    _scheduleRouteRefresh(force: true);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Boarded successfully. Tracking to University 3rd Gate.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Bus Tracking'),
        actions: [
          if (kDebugMode)
            IconButton(
              tooltip: 'Test pickup notification and vibration',
              icon: const Icon(Icons.notifications_active),
              onPressed: _runPickupAlertTest,
            ),
        ],
      ),
      body: Stack(
        children: [
          // Full-screen live map.
          GoogleMap(
            mapType: _mapType,
            initialCameraPosition: const CameraPosition(
              target: LatLng(13.629939, 79.425808),
              zoom: 12,
            ),
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            markers: _buildMarkers(),
            polylines: _buildPolylines(),
            onMapCreated: (controller) {
              _mapController = controller;

              if (_busLocation != null) {
                controller.animateCamera(
                  CameraUpdate.newLatLngZoom(_busLocation!, 15),
                );
              }
            },
          ),

          // Compact bus and pickup summary.
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Card(
                elevation: 5,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              _isBusActive
                                  ? Icons.directions_bus
                                  : Icons.directions_bus_outlined,
                              color: Colors.blue.shade700,
                              size: 27,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.busId,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _isLoading
                                      ? 'Loading bus location...'
                                      : _busLocation == null
                                      ? 'Bus location unavailable'
                                      : _isBusActive
                                      ? '● Bus is live'
                                      : 'Bus is offline',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: _isBusActive
                                        ? Colors.green.shade700
                                        : Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh road route',
                            onPressed: () => _scheduleRouteRefresh(force: true),
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 10,
                            color: _getGpsStatusColor(),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _getGpsStatusText(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _getGpsStatusColor(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _getGpsLastUpdatedText(),
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(height: 1),
                      ),
                      InkWell(
                        onTap: _selectPickupStop,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.location_on,
                                color: Colors.blue,
                                size: 25,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'YOUR PICKUP · CHANGE',
                                      style: TextStyle(
                                        fontSize: 10,
                                        letterSpacing: 0.5,
                                        color: Colors.grey.shade600,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _getSelectedPickupStopName(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  const Text(
                                    'ETA',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                    ),
                                  ),
                                  Text(
                                    _getSelectedPickupStopEta(),
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.green.shade700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.chevron_right,
                                color: Colors.grey,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_routeError != null) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _routeError!,
                            style: const TextStyle(
                              color: Colors.red,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Map controls remain accessible beneath the summary.
          Positioned(
            top: 155,
            right: 12,
            child: SafeArea(
              child: Column(
                children: [
                  FloatingActionButton.small(
                    heroTag: 'mapTypeToggle',
                    tooltip: 'Switch map view',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.blue.shade800,
                    onPressed: () {
                      setState(() {
                        _mapType = _mapType == MapType.hybrid
                            ? MapType.normal
                            : MapType.hybrid;
                      });
                    },
                    child: Icon(
                      _mapType == MapType.hybrid
                          ? Icons.map
                          : Icons.satellite_alt,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FloatingActionButton.small(
                    heroTag: 'focusBusButton',
                    tooltip: 'Focus on bus',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.blue.shade800,
                    onPressed: _focusBus,
                    child: const Icon(Icons.my_location),
                  ),
                  const SizedBox(height: 8),
                  FloatingActionButton.small(
                    heroTag: 'zoomInButton',
                    tooltip: 'Zoom in',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    onPressed: _zoomIn,
                    child: const Icon(Icons.add),
                  ),
                  const SizedBox(height: 8),
                  FloatingActionButton.small(
                    heroTag: 'zoomOutButton',
                    tooltip: 'Zoom out',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    onPressed: _zoomOut,
                    child: const Icon(Icons.remove),
                  ),
                ],
              ),
            ),
          ),

          // Expandable route-stop panel.
          DraggableScrollableSheet(
            initialChildSize: 0.27,
            minChildSize: 0.18,
            maxChildSize: 0.65,
            snap: true,
            snapSizes: const [0.27, 0.65],
            builder: (context, scrollController) {
              return Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(22),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 12,
                      offset: const Offset(0, -3),
                    ),
                  ],
                ),
                child: ListView.builder(
                  controller: scrollController,
                  padding: EdgeInsets.zero,
                  itemCount: _stops.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade400,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                const Icon(Icons.schedule, color: Colors.blue),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'Route stops',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${_stops.length} stops',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                                if (_isLoadingRoute) ...[
                                  const SizedBox(width: 8),
                                  const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Expand to see every stop and its ETA',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 6),
                          ],
                        ),
                      );
                    }

                    final stopIndex = index - 1;
                    final stop = _stops[stopIndex];
                    final stopId = stop['documentId'] as String? ?? '';
                    final stopName = stop['name'] as String? ?? 'Bus Stop';
                    final sequence =
                        (stop['sequence'] as num?)?.toInt() ?? stopIndex + 1;
                    final isPickup = stopId == _selectedPickupStopId;
                    final eta = _stopEtas[stopId];
                    final status = _getStopStatus(stopIndex);

                    final statusLabel = status == StopStatus.passed
                        ? 'Passed'
                        : status == StopStatus.current
                        ? 'Near bus'
                        : 'Upcoming';

                    final statusColor = status == StopStatus.passed
                        ? Colors.grey
                        : isPickup
                        ? Colors.green.shade700
                        : status == StopStatus.current
                        ? Colors.orange.shade700
                        : Colors.blue.shade700;

                    return Container(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isPickup
                            ? Colors.green.withValues(alpha: 0.07)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        border: isPickup
                            ? Border.all(
                                color: Colors.green.withValues(alpha: 0.30),
                              )
                            : null,
                      ),
                      child: ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 17,
                          backgroundColor: isPickup
                              ? Colors.green.withValues(alpha: 0.13)
                              : statusColor.withValues(alpha: 0.10),
                          child: Text(
                            '$sequence',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: statusColor,
                            ),
                          ),
                        ),
                        title: Text(
                          stopName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isPickup
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          isPickup ? 'Your pickup stop' : statusLabel,
                          style: TextStyle(
                            fontSize: 11,
                            color: isPickup
                                ? Colors.green.shade700
                                : Colors.grey.shade600,
                          ),
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text(
                              'ETA',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.grey,
                              ),
                            ),
                            Text(
                              status == StopStatus.passed
                                  ? 'Passed'
                                  : _formatEta(eta),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: statusColor,
                              ),
                            ),
                          ],
                        ),
                        onTap: () {
                          if (stopId.isEmpty) return;

                          _mapController?.animateCamera(
                            CameraUpdate.newLatLngZoom(
                              LatLng(
                                (stop['latitude'] as num).toDouble(),
                                (stop['longitude'] as num).toDouble(),
                              ),
                              15,
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
