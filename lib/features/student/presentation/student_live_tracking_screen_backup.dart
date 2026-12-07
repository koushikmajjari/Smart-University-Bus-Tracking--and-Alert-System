import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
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

  LatLng? _busLocation;
  LatLng? _lastRouteOrigin;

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

  void _listenToBusLocation() {
    _busSubscription = FirebaseFirestore.instance
        .collection('bus_locations')
        .doc(widget.busId)
        .snapshots()
        .listen(
          (snapshot) {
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

            if (latitude == null ||
                longitude == null ||
                latitude < -90 ||
                latitude > 90 ||
                longitude < -180 ||
                longitude > 180) {
              setState(() {
                _isLoading = false;
                _busLocation = null;
                _isBusActive = isActive;
                _routePoints = [];
                _stopEtas = {};
              });
              return;
            }

            final newLocation = LatLng(latitude, longitude);

            setState(() {
              _isLoading = false;
              _busLocation = newLocation;
              _isBusActive = isActive;
            });

            _scheduleRouteRefresh();
          },
          onError: (Object error) {
            debugPrint('Bus location error: $error');

            if (mounted) {
              setState(() => _isLoading = false);
            }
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

    final stops = _validStops;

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

  Future<void> _checkFiveMinuteAlert() async {
    if (_hasBoarded) return;

    final selectedStopId = _selectedPickupStopId;

    if (selectedStopId == null) return;

    final etaSeconds = _stopEtas[selectedStopId];

    if (etaSeconds == null) return;

    if (etaSeconds > 0 && etaSeconds <= 5 * 60) {
      if (_fiveMinuteAlertSent && _alertedPickupStopId == selectedStopId) {
        return;
      }

      final selectedStop = _getSelectedPickupStop();

      if (selectedStop == null) return;

      final stopName = selectedStop['name'] as String? ?? 'your pickup stop';

      final minutes = (etaSeconds / 60).ceil();

      final etaText = minutes <= 1 ? '1 minute' : '$minutes minutes';

      _fiveMinuteAlertSent = true;
      _alertedPickupStopId = selectedStopId;

      await NotificationService.showBusArrivalNotification(
        stopName: stopName,
        etaText: etaText,
      );

      await Vibration.vibrate(duration: 1000);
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
    if (_busLocation == null || _stops.isEmpty) {
      return StopStatus.upcoming;
    }

    int nextStopIndex = -1;

    for (int i = 0; i < _stops.length; i++) {
      final stop = _stops[i];

      final latitude = (stop['latitude'] as num?)?.toDouble();
      final longitude = (stop['longitude'] as num?)?.toDouble();

      if (latitude == null || longitude == null) {
        continue;
      }

      final distance = _distanceMeters(
        _busLocation!,
        LatLng(latitude, longitude),
      );

      if (distance <= 100) {
        nextStopIndex = i;
        break;
      }

      final documentId = stop['documentId'] as String? ?? '';

      final eta = _stopEtas[documentId];

      if (eta != null && eta > 60) {
        nextStopIndex = i;
        break;
      }
    }

    if (nextStopIndex == -1) {
      return StopStatus.passed;
    }

    if (index < nextStopIndex) {
      return StopStatus.passed;
    }

    if (index == nextStopIndex) {
      return StopStatus.current;
    }

    return StopStatus.upcoming;
  }

  IconData _stopStatusIcon(StopStatus status) {
    switch (status) {
      case StopStatus.passed:
        return Icons.check_circle;

      case StopStatus.current:
        return Icons.directions_bus;

      case StopStatus.upcoming:
        return Icons.schedule;
    }
  }

  Color _stopStatusColor(StopStatus status) {
    switch (status) {
      case StopStatus.passed:
        return Colors.green;

      case StopStatus.current:
        return Colors.orange;

      case StopStatus.upcoming:
        return Colors.blue;
    }
  }

  String _stopStatusText(StopStatus status) {
    switch (status) {
      case StopStatus.passed:
        return 'Passed';

      case StopStatus.current:
        return 'Next stop';

      case StopStatus.upcoming:
        return 'Upcoming';
    }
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
                    ..._stops.map((stop) {
                      final stopId = stop['documentId'] as String? ?? '';
                      final stopName = stop['name'] as String? ?? 'Bus Stop';

                      final sequence = (stop['sequence'] as num?)?.toInt() ?? 0;

                      return RadioListTile<String>(
                        value: stopId,
                        groupValue: temporarySelection,
                        onChanged: (value) {
                          setModalState(() {
                            temporarySelection = value;
                          });
                        },
                        title: Text(
                          stopName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text('Stop $sequence'),
                        secondary: const Icon(
                          Icons.location_on,
                          color: Colors.red,
                        ),
                        contentPadding: EdgeInsets.zero,
                      );
                    }),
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

  String _getSelectedPickupStopEta() {
    if (_selectedPickupStopId == null) {
      return '--';
    }

    final eta = _stopEtas[_selectedPickupStopId];

    return _formatEta(eta);
  }

  @override
  void dispose() {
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
      appBar: AppBar(title: const Text('Live Bus Tracking')),
      body: Stack(
        children: [
          GoogleMap(
            mapType: _mapType,
            initialCameraPosition: const CameraPosition(
              target: LatLng(13.629939, 79.425808),
              zoom: 12,
            ),
            myLocationButtonEnabled: false,
            zoomControlsEnabled: true,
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

          Positioned(
            top: 155,
            right: 12,
            child: FloatingActionButton.small(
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
                _mapType == MapType.hybrid ? Icons.map : Icons.satellite_alt,
              ),
            ),
          ),

          Positioned(
            top: 215,
            right: 12,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton.small(
                  heroTag: 'zoomInButton',
                  tooltip: 'Zoom in',
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black87,
                  onPressed: _zoomIn,
                  child: const Icon(Icons.add, size: 28),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'zoomOutButton',
                  tooltip: 'Zoom out',
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black87,
                  onPressed: _zoomOut,
                  child: const Icon(Icons.remove, size: 28),
                ),
              ],
            ),
          ),

          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Card(
              elevation: 5,
              child: InkWell(
                onTap: _focusBus,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(
                        _isBusActive
                            ? Icons.directions_bus
                            : Icons.directions_bus_outlined,
                        size: 32,
                        color: Colors.blue,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.busId,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _isLoading
                                  ? 'Loading bus location...'
                                  : _busLocation == null
                                  ? 'Bus location unavailable'
                                  : _isBusActive
                                  ? '🟢 Bus is live'
                                  : '⚪ Bus is offline',
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _isLoadingStops
                                  ? 'Loading stops...'
                                  : _stopsError ??
                                        '${_stops.length} stops loaded',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _isLoadingRoute
                                  ? 'Calculating road route...'
                                  : _routeError ??
                                        (_routePoints.isNotEmpty
                                            ? 'Road route ready'
                                            : 'Waiting for route'),
                              style: TextStyle(
                                fontSize: 12,
                                color: _routeError != null
                                    ? Colors.red
                                    : Colors.green.shade700,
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
                ),
              ),
            ),
          ),

          Positioned(
            top: 150,
            left: 12,
            right: 12,
            child: Card(
              elevation: 5,
              child: InkWell(
                onTap: _selectPickupStop,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.blue.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.location_on,
                          color: Colors.blue,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'My Pickup Stop',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 2),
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
                      const Icon(Icons.chevron_right, color: Colors.grey),
                    ],
                  ),
                ),
              ),
            ),
          ),

          Positioned(
            top: 215,
            left: 12,
            right: 12,
            child: Builder(
              builder: (context) {
                final selectedStop = _getSelectedPickupStop();

                if (selectedStop == null) {
                  return const SizedBox.shrink();
                }

                final stopName =
                    selectedStop['name'] as String? ?? 'Selected Stop';

                final sequence =
                    (selectedStop['sequence'] as num?)?.toInt() ?? 0;
                return Card(
                  elevation: 5,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.1),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.directions_bus,
                            color: Colors.green,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Your Pickup Stop',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Stop $sequence • $stopName',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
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
                                fontSize: 11,
                                color: Colors.grey,
                              ),
                            ),
                            Text(
                              _getSelectedPickupStopEta(),
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: Colors.green,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          Positioned(
            left: 12,
            right: 12,
            bottom: 190,
            child: SafeArea(
              child: ElevatedButton.icon(
                onPressed: _hasBoarded ? null : _markAsBoarded,
                icon: Icon(
                  _hasBoarded ? Icons.check_circle : Icons.directions_bus,
                ),
                label: Text(
                  _hasBoarded
                      ? 'Boarded • Tracking to University 3rd Gate'
                      : "I've Boarded",
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ),

          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Card(
              elevation: 6,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.schedule, color: Colors.blue),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Estimated arrival times',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        if (_isLoadingRoute)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_stops.isEmpty)
                      const Text('No stops available.')
                    else
                      SizedBox(
                        height: 220,
                        child: ListView.separated(
                          padding: EdgeInsets.zero,
                          itemCount: _stops.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final stop = _stops[index];
                            final stopId = stop['documentId'] as String? ?? '';
                            final stopName =
                                stop['name'] as String? ?? 'Bus Stop';
                            final sequence =
                                (stop['sequence'] as num?)?.toInt() ??
                                index + 1;
                            final eta = _stopEtas[stopId];
                            final isPickup = stopId == _selectedPickupStopId;

                            final status = _getStopStatus(index);

                            final statusText = status == StopStatus.passed
                                ? 'Passed'
                                : status == StopStatus.current
                                ? 'Near bus'
                                : 'Upcoming';

                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              leading: CircleAvatar(
                                radius: 17,
                                backgroundColor: isPickup
                                    ? Colors.green.withValues(alpha: 0.12)
                                    : Colors.blue.withValues(alpha: 0.10),
                                child: Text(
                                  '$sequence',
                                  style: TextStyle(
                                    color: isPickup
                                        ? Colors.green.shade700
                                        : Colors.blue,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      stopName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: isPickup
                                            ? FontWeight.bold
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  if (isPickup)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 4),
                                      child: Icon(
                                        Icons.person_pin_circle,
                                        color: Colors.green,
                                        size: 18,
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Text(
                                isPickup ? 'Your pickup stop' : statusText,
                              ),
                              trailing: Text(
                                status == StopStatus.passed
                                    ? 'Passed'
                                    : _formatEta(eta),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: status == StopStatus.passed
                                      ? Colors.grey
                                      : isPickup
                                      ? Colors.green.shade700
                                      : Colors.blue.shade700,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 8),
                    const Row(
                      children: [
                        Icon(Icons.circle, color: Color(0xFF1565C0), size: 12),
                        SizedBox(width: 5),
                        Text('Road route', style: TextStyle(fontSize: 11)),
                        SizedBox(width: 14),
                        Icon(Icons.location_on, color: Colors.red, size: 16),
                        SizedBox(width: 3),
                        Text('Bus stops', style: TextStyle(fontSize: 11)),
                        SizedBox(width: 14),
                        Icon(
                          Icons.directions_bus,
                          color: Colors.blue,
                          size: 16,
                        ),
                        SizedBox(width: 3),
                        Text('Live bus', style: TextStyle(fontSize: 11)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
