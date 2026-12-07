import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'package:smart_university_bus_tracking_app/features/auth/presentation/role_selection_screen.dart';
import 'package:smart_university_bus_tracking_app/features/driver/data/location_service.dart';
import 'package:smart_university_bus_tracking_app/features/tracking/data/bus_location_repository.dart';

class DriverHomeScreen extends StatefulWidget {
  const DriverHomeScreen({
    super.key,
    this.locationService,
    this.busLocationRepository,
    this.busId = 'BUS_001',
  });

  final LocationService? locationService;
  final BusLocationRepository? busLocationRepository;
  final String busId;

  @override
  State<DriverHomeScreen> createState() => _DriverHomeScreenState();
}

class _DriverHomeScreenState extends State<DriverHomeScreen> {
  late final LocationService _locationService;
  late final BusLocationRepository _busLocationRepository;

  StreamSubscription<Position>? _locationSubscription;
  Timer? _locationUploadTimer;

  Position? _currentPosition;
  DateTime? _lastGpsUpdate;
  String? _gpsError;

  bool _isTripActive = false;
  bool _isLoading = false;
  bool _isStartingTrip = false;
  bool _isUploadingLocation = false;

  @override
  void initState() {
    super.initState();

    _locationService = widget.locationService ?? LocationService();

    _busLocationRepository =
        widget.busLocationRepository ?? BusLocationRepository();
  }

  @override
  void dispose() {
    _locationUploadTimer?.cancel();
    _locationSubscription?.cancel();
    super.dispose();
  }

  void _startLocationUploadTimer() {
    _locationUploadTimer?.cancel();

    _locationUploadTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _uploadLatestLocation(),
    );
  }

  Future<void> _uploadLatestLocation() async {
    if (!mounted || !_isTripActive || _isUploadingLocation) {
      return;
    }

    final position = _currentPosition;
    final lastGpsUpdate = _lastGpsUpdate;

    if (position == null || lastGpsUpdate == null) {
      return;
    }

    // Do not publish old GPS coordinates as if they were current.
    if (DateTime.now().difference(lastGpsUpdate) >
        const Duration(seconds: 15)) {
      if (mounted) {
        setState(() {
          _gpsError = 'GPS location is stale. Checking GPS signal...';
        });
      }
      return;
    }

    _isUploadingLocation = true;

    try {
      await _busLocationRepository.updateBusLocation(
        busId: widget.busId,
        latitude: position.latitude,
        longitude: position.longitude,
        isActive: true,
        accuracyMeters: position.accuracy,
        capturedAt: position.timestamp,
      );

      debugPrint(
        'FIRESTORE UPLOAD SUCCESS: ${DateTime.now().toIso8601String()}',
      );

      if (mounted) {
        setState(() {
          _gpsError = null;
        });
      }
    } catch (error) {
      debugPrint('Failed to upload bus location: $error');

      if (mounted) {
        setState(() {
          _gpsError = 'Unable to upload location. Retrying...';
        });
      }
    } finally {
      _isUploadingLocation = false;
    }
  }

  Future<void> _startTrip() async {
    if (_isLoading || _isTripActive || _isStartingTrip) {
      return;
    }

    setState(() {
      _isLoading = true;
      _isStartingTrip = true;
      _gpsError = null;
    });

    try {
      final hasPermission = await _locationService.checkAndRequestPermission();

      if (!mounted) {
        return;
      }

      if (!hasPermission) {
        setState(() {
          _isLoading = false;
          _isStartingTrip = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location permission or GPS is disabled. Please enable it.',
            ),
            duration: Duration(seconds: 5),
          ),
        );

        return;
      }

      final position = await _locationService.getCurrentLocation();

      if (!mounted) {
        return;
      }

      if (position == null) {
        setState(() {
          _isLoading = false;
          _isStartingTrip = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to get your current location.')),
        );

        return;
      }

      if (!_locationService.isReliablePosition(position)) {
        setState(() {
          _isLoading = false;
          _isStartingTrip = false;
          _gpsError = 'GPS accuracy is weak. Move outdoors and try again.';
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'GPS accuracy: ${position.accuracy.toStringAsFixed(1)} m. '
              'Please get a better GPS signal.',
            ),
          ),
        );

        return;
      }

      // First location is immediately saved to Firestore as a new trip.
      final tripId = await _busLocationRepository.startTrip(
        busId: widget.busId,
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy,
        capturedAt: position.timestamp,
      );

      debugPrint('NEW TRIP STARTED: $tripId');

      if (!mounted) {
        return;
      }

      setState(() {
        _currentPosition = position;
        _lastGpsUpdate = position.timestamp;
        _isTripActive = true;
        _isLoading = false;
        _isStartingTrip = false;
      });

      // Start continuous GPS tracking (updates the screen only).
      _locationSubscription = _locationService.getPositionStream().listen(
        (Position position) {
          if (!mounted || !_isTripActive) return;
          debugPrint('========== GPS DEBUG ==========');
          debugPrint('GPS STREAM RECEIVED');
          debugPrint('Latitude: ${position.latitude}');
          debugPrint('Longitude: ${position.longitude}');
          debugPrint('Accuracy: ${position.accuracy}');
          debugPrint('Timestamp: ${position.timestamp}');
          debugPrint(
            'Reliable: ${_locationService.isReliablePosition(position)}',
          );

          if (!_locationService.isReliablePosition(position)) {
            setState(() {
              _gpsError =
                  'GPS signal weak or outdated. Waiting for a reliable reading.';
            });
            return;
          }

          setState(() {
            _currentPosition = position;
            _lastGpsUpdate = position.timestamp;
            _gpsError = null;
          });
        },
        onError: (Object error) {
          debugPrint('GPS stream error: $error');

          if (mounted) {
            setState(() {
              _gpsError = 'GPS updates interrupted. Check location settings.';
            });
          }
        },
      );

      // Start periodic Firestore uploads.
      _startLocationUploadTimer();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Trip started and location is now being shared.'),
        ),
      );
    } catch (error) {
      debugPrint('START TRIP ERROR: $error');

      if (!mounted) {
        return;
      }

      setState(() {
        _isLoading = false;
        _isStartingTrip = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Start trip failed: $error'),
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  Future<void> _stopTrip() async {
    _locationUploadTimer?.cancel();
    _locationUploadTimer = null;

    final position = _currentPosition;

    await _locationSubscription?.cancel();
    _locationSubscription = null;

    try {
      await _busLocationRepository.stopTrip(
        busId: widget.busId,
        latitude: position?.latitude,
        longitude: position?.longitude,
      );
    } catch (error) {
      debugPrint('Failed to update trip status: $error');
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _isTripActive = false;
    });

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Trip stopped.')));
  }

  String _formatCoordinate(double? value) {
    if (value == null) {
      return '--';
    }

    return value.toStringAsFixed(6);
  }

  String _formatLastGpsUpdate() {
    final updatedAt = _lastGpsUpdate;

    if (updatedAt == null) {
      return 'No GPS update received';
    }

    final difference = DateTime.now().difference(updatedAt);

    if (difference.inSeconds < 5) {
      return 'Just now';
    }

    if (difference.inSeconds < 60) {
      return '${difference.inSeconds} seconds ago';
    }

    return '${difference.inMinutes} minutes ago';
  }

  @override
  Widget build(BuildContext context) {
    final latitude = _currentPosition?.latitude;
    final longitude = _currentPosition?.longitude;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Driver Dashboard'),
        leading: IconButton(
          icon: const Icon(Icons.home_outlined),
          tooltip: 'Back to Home',
          onPressed: () {
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute<void>(
                builder: (_) => const RoleSelectionScreen(),
              ),
              (route) => false,
            );
          },
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.directions_bus_rounded, size: 72),
              const SizedBox(height: 16),
              const Text(
                'Welcome to Driver Dashboard',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 24),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _isTripActive
                                ? Icons.circle
                                : Icons.circle_outlined,
                            size: 16,
                            color: _isTripActive ? Colors.green : Colors.grey,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _isTripActive ? 'Trip Active' : 'Trip Not Started',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'Bus ID: ${widget.busId}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Current Location',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.location_on_outlined),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Latitude: '
                              '${_formatCoordinate(latitude)}',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Icon(Icons.location_on_outlined),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Longitude: '
                              '${_formatCoordinate(longitude)}',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'GPS Monitoring',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Icon(Icons.sensors_outlined),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Tracking: ${_isTripActive ? "Active" : "Stopped"}',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.access_time),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Last GPS update: ${_formatLastGpsUpdate()}',
                            ),
                          ),
                        ],
                      ),
                      if (_currentPosition != null) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Icon(Icons.gps_fixed),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'GPS accuracy: '
                                '${_currentPosition!.accuracy.toStringAsFixed(1)} metres',
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_gpsError != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _gpsError!,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                height: 54,
                child: FilledButton.icon(
                  onPressed: _isLoading
                      ? null
                      : (_isTripActive ? _stopTrip : _startTrip),
                  icon: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _isTripActive
                              ? Icons.stop_circle_outlined
                              : Icons.play_circle_outline,
                        ),
                  label: Text(
                    _isLoading
                        ? 'Getting Location...'
                        : (_isTripActive ? 'Stop Trip' : 'Start Trip'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
