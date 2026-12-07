import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../data/pickup_stop_manager.dart';
import 'student_live_tracking_screen.dart';

class StudentHomeScreen extends StatefulWidget {
  const StudentHomeScreen({super.key});

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  static const String _busId = 'BUS_001';
  static const String _routeId = 'ROUTE_001';

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _busLocationSubscription;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _stopsSubscription;

  bool _isBusActive = false;
  bool _isLoadingBus = true;

  String? _selectedPickupStopId;
  String _pickupStopName = 'Not selected';

  int _totalStops = 0;

  @override
  void initState() {
    super.initState();

    _loadPickupStop();
    _listenToBusLocation();
    _listenToBusStops();
  }

  Future<void> _loadPickupStop() async {
    final stopId = await PickupStopManager.getPickupStop();

    if (!mounted) return;

    setState(() {
      _selectedPickupStopId = stopId;
    });

    _updatePickupStopName();
  }

  void _listenToBusLocation() {
    _busLocationSubscription = FirebaseFirestore.instance
        .collection('bus_locations')
        .doc(_busId)
        .snapshots()
        .listen(
          (snapshot) {
            if (!mounted) return;

            if (!snapshot.exists) {
              setState(() {
                _isBusActive = false;
                _isLoadingBus = false;
              });
              return;
            }

            final data = snapshot.data();

            setState(() {
              _isBusActive = data?['isActive'] == true;
              _isLoadingBus = false;
            });
          },
          onError: (_) {
            if (!mounted) return;

            setState(() {
              _isBusActive = false;
              _isLoadingBus = false;
            });
          },
        );
  }

  void _listenToBusStops() {
    _stopsSubscription = FirebaseFirestore.instance
        .collection('bus_stops')
        .where('routeId', isEqualTo: _routeId)
        .snapshots()
        .listen((snapshot) {
          if (!mounted) return;

          setState(() {
            _totalStops = snapshot.docs.length;
          });

          _updatePickupStopName(snapshot.docs);
        }, onError: (_) {});
  }

  void _updatePickupStopName([
    List<QueryDocumentSnapshot<Map<String, dynamic>>>? stopDocuments,
  ]) {
    if (_selectedPickupStopId == null) {
      if (mounted) {
        setState(() {
          _pickupStopName = 'Not selected';
        });
      }
      return;
    }

    if (stopDocuments != null) {
      for (final document in stopDocuments) {
        if (document.id == _selectedPickupStopId) {
          final data = document.data();

          if (mounted) {
            setState(() {
              _pickupStopName = data['name']?.toString() ?? 'Selected stop';
            });
          }

          return;
        }
      }
    }

    _loadPickupStopNameFromFirestore();
  }

  Future<void> _loadPickupStopNameFromFirestore() async {
    if (_selectedPickupStopId == null) return;

    try {
      final document = await FirebaseFirestore.instance
          .collection('bus_stops')
          .doc(_selectedPickupStopId)
          .get();

      if (!mounted || !document.exists) return;

      final data = document.data();

      setState(() {
        _pickupStopName = data?['name']?.toString() ?? 'Selected stop';
      });
    } catch (_) {
      // Keep the default text if the stop cannot be loaded.
    }
  }

  Future<void> _openTracking() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const StudentLiveTrackingScreen(busId: _busId),
      ),
    );

    // Refresh pickup stop after returning from tracking screen.
    await _loadPickupStop();
  }

  Future<void> _selectPickupStop() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const StudentLiveTrackingScreen(busId: _busId),
      ),
    );

    await _loadPickupStop();
  }

  @override
  void dispose() {
    _busLocationSubscription?.cancel();
    _stopsSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        elevation: 0,
        titleSpacing: 20,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('MBU SmartBus', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(
              'Student Dashboard',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.normal),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Notifications',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Bus arrival notifications are enabled.'),
                ),
              );
            },
            icon: const Icon(Icons.notifications_none_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadPickupStop();
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildWelcomeSection(theme),

              const SizedBox(height: 24),

              _buildBusStatusCard(theme),

              const SizedBox(height: 16),

              _buildPickupStopCard(theme),

              const SizedBox(height: 16),

              _buildTrackBusCard(theme),

              const SizedBox(height: 28),

              _buildQuickActionsSection(theme),

              const SizedBox(height: 16),

              _buildRouteInfoCard(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcomeSection(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Welcome 👋',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Track your university bus and reach your pickup stop on time.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildBusStatusCard(ThemeData theme) {
    final bool isLive = _isBusActive;

    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(
                Icons.directions_bus_rounded,
                size: 30,
                color: theme.colorScheme.primary,
              ),
            ),

            const SizedBox(width: 16),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BUS_001',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'University Main Route',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _isLoadingBus
                              ? theme.colorScheme.outline
                              : isLive
                              ? Colors.green
                              : theme.colorScheme.outline,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        _isLoadingBus
                            ? 'Checking bus status...'
                            : isLive
                            ? 'Bus is Live'
                            : 'Bus is Offline',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: _isLoadingBus
                              ? theme.colorScheme.onSurfaceVariant
                              : isLive
                              ? Colors.green.shade700
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            Icon(
              isLive ? Icons.wifi_rounded : Icons.wifi_off_rounded,
              color: isLive ? Colors.green.shade700 : theme.colorScheme.outline,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPickupStopCard(ThemeData theme) {
    final bool hasPickupStop =
        _selectedPickupStopId != null && _pickupStopName != 'Not selected';

    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.location_on_rounded,
                color: theme.colorScheme.secondary,
              ),
            ),

            const SizedBox(width: 14),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'My Pickup Stop',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _pickupStopName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hasPickupStop
                        ? 'Your selected pickup location'
                        : 'Select your pickup stop',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),

            IconButton(
              tooltip: 'Change pickup stop',
              onPressed: _selectPickupStop,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackBusCard(ThemeData theme) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.primary,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _openTracking,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onPrimary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.map_rounded,
                  color: theme.colorScheme.onPrimary,
                  size: 28,
                ),
              ),

              const SizedBox(width: 16),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Track My Bus',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'View live location and ETA to your pickup stop.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onPrimary.withValues(
                          alpha: 0.85,
                        ),
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),

              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 18,
                color: theme.colorScheme.onPrimary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionsSection(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick Actions',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),

        const SizedBox(height: 12),

        Row(
          children: [
            Expanded(
              child: _buildQuickAction(
                theme,
                icon: Icons.location_on_outlined,
                title: 'My Stop',
                subtitle: 'View pickup',
                onTap: _selectPickupStop,
              ),
            ),

            const SizedBox(width: 12),

            Expanded(
              child: _buildQuickAction(
                theme,
                icon: Icons.notifications_none_rounded,
                title: 'Alerts',
                subtitle: 'Bus notifications',
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Bus arrival alerts are active.'),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildQuickAction(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 28, color: theme.colorScheme.primary),
              const SizedBox(height: 14),
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRouteInfoCard(ThemeData theme) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Icon(
              Icons.route_rounded,
              color: theme.colorScheme.primary,
              size: 28,
            ),

            const SizedBox(width: 14),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'University Main Route',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '$_totalStops pickup stops available',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),

            Icon(
              Icons.check_circle_outline_rounded,
              color: theme.colorScheme.primary,
            ),
          ],
        ),
      ),
    );
  }
}
