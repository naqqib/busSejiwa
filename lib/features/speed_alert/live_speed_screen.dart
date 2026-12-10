import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../../core/utils/app_transitions.dart';
import '../../core/services/firestore_service.dart';
import '../../core/services/auth_service.dart';

import '../lookup/qr_scan_screen.dart';
import 'active_bus_session_controller.dart';
import 'alert_feedback_service.dart';
import 'overpass_service.dart';
import 'speed_alert_repository.dart';

class LiveSpeedScreen extends StatefulWidget {
  const LiveSpeedScreen({super.key});

  @override
  State<LiveSpeedScreen> createState() => _LiveSpeedScreenState();
}

class _LiveSpeedScreenState extends State<LiveSpeedScreen> {
  final AlertFeedbackService _feedbackService = AlertFeedbackService();
  final OverpassService _overpassService = OverpassService();
  final SpeedAlertRepository _repository = SpeedAlertRepository();
  final MapController _mapController = MapController();

  StreamSubscription<Position>? _positionStream;

  bool _isDemoMode = false;
  double _currentSpeedKmh = 0.0;
  double _currentLimitKmh = 80.0;
  String _currentRoadName = 'Unknown Road';
  Severity? _currentSeverity;
  LatLng _currentLocation = const LatLng(3.1390, 101.6869); // KL Default

  String? _currentTripId;
  int _violationsThisTrip = 0;
  bool _hasLocationPermission = true;

  // --- live position for the operator dashboard ---
  Timer? _heartbeat;
  DateTime? _tripStart;
  bool _hasFix = false; // true after the first real GPS position
  bool _tripEnded = false;
  double _maxSpeedKmh = 0;
  double _speedSum = 0;
  int _speedCount = 0;
  double _distanceM = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ActiveBusSessionController.instance.init().then((_) {
        _startTrip();
      });
      _checkPermissionsAndStartGPS();
    });
  }

  @override
  void dispose() {
    _positionStream?.cancel();
    _heartbeat?.cancel();
    _endTrip(); // close the trip so it leaves the dashboard's live map
    super.dispose();
  }

  Future<void> _startTrip() async {
    final bus = ActiveBusSessionController.instance.activeBus;
    final user = AuthService().currentUser;
    if (bus != null && user != null) {
      _currentTripId = await _repository.startTrip(bus.id, user.uid);
      _tripStart = DateTime.now();
      if (!mounted) {
        // screen was closed while the trip was being created
        await _endTrip();
        return;
      }
      // every 2 s: send the latest position and speed to the dashboard
      _heartbeat = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _publishProgress(),
      );
    }
  }

  Future<void> _checkPermissionsAndStartGPS() async {
    bool serviceEnabled;
    LocationPermission permission;

    serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      setState(() => _hasLocationPermission = false);
      return;
    }

    permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        setState(() => _hasLocationPermission = false);
        return;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      setState(() => _hasLocationPermission = false);
      return;
    }

    setState(() => _hasLocationPermission = true);
    if (!_isDemoMode) {
      _startRealGPSStream();
    }
  }

  void _startRealGPSStream() async {
    _positionStream?.cancel();

    // 1. Try to grab the phone's last known location instantly (0 seconds)
    try {
      Position? initialPosition = await Geolocator.getLastKnownPosition();
      if (initialPosition != null && mounted && !_isDemoMode) {
        _updateLocationAndSpeed(initialPosition);
      }

      // 2. Then ask for a fresh, highly accurate location (give it 10 seconds to lock onto satellites)
      initialPosition = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 10),
      );
      if (mounted && !_isDemoMode) {
        _updateLocationAndSpeed(initialPosition);
      }
    } catch (e) {
      debugPrint('Failed to get initial location: $e');
    }

    // 3. Start streaming updates when the user moves
    _positionStream = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
      ),
    ).listen((Position position) {
      if (!mounted || _isDemoMode) return;
      _updateLocationAndSpeed(position);
    });
  }

  Future<void> _updateLocationAndSpeed(Position position) async {
    final latLng = LatLng(position.latitude, position.longitude);
    final speed = (position.speed * 3.6).clamp(0.0, 999.0); // m/s to km/h

    _mapController.move(latLng, 16.0);

    if (_hasFix) {
      _distanceM += Geolocator.distanceBetween(
        _currentLocation.latitude,
        _currentLocation.longitude,
        latLng.latitude,
        latLng.longitude,
      );
    }

    setState(() {
      _currentLocation = latLng;
      _currentSpeedKmh = speed;
      _hasFix = true;
    });

    // Check speed limit
    final roadData = await _overpassService.getRoadData(position.latitude, position.longitude);
    if (roadData != null) {
      setState(() {
        _currentRoadName = roadData.name;
        if (roadData.maxspeed != null) {
          _currentLimitKmh = roadData.maxspeed!;
        }
      });
    }

    _checkViolation();
  }

  /// Sends the latest position and speed to the trip document so the operator
  /// dashboard can show this bus live. Called every 2 seconds by the
  /// heartbeat, so it also works when the bus is stopped and in demo mode
  /// (speed slider).
  void _publishProgress() {
    final id = _currentTripId;
    if (id == null || !_hasFix || _tripEnded) return;

    if (_currentSpeedKmh > _maxSpeedKmh) _maxSpeedKmh = _currentSpeedKmh;
    _speedSum += _currentSpeedKmh;
    _speedCount++;

    FirestoreService()
        .updateTripProgress(
          id,
          location: GeoPoint(
            _currentLocation.latitude,
            _currentLocation.longitude,
          ),
          speedKmh: _currentSpeedKmh,
        )
        .catchError((Object e) {
      debugPrint('Trip progress update failed: $e');
    });
  }

  /// Closes the trip: status completed (or discarded if there was never a GPS
  /// fix) with the trip summary. Rating only counts completed trips.
  Future<void> _endTrip() async {
    final id = _currentTripId;
    final bus = ActiveBusSessionController.instance.activeBus;
    final user = AuthService().currentUser;
    if (id == null || _tripEnded) return;
    _tripEnded = true;
    _heartbeat?.cancel();
    if (bus == null || user == null) return;

    try {
      await FirestoreService().endTrip(
        Trip(
          id: id,
          busId: bus.id,
          userId: user.uid,
          startTime: _tripStart ?? DateTime.now(),
          endTime: DateTime.now(),
          status: _hasFix ? TripStatus.completed : TripStatus.discarded,
          distanceKm: _distanceM / 1000,
          maxSpeedKmh: _maxSpeedKmh,
          avgSpeedKmh: _speedCount == 0 ? 0 : _speedSum / _speedCount,
          violationCount: _violationsThisTrip,
          lastLocation: _hasFix
              ? GeoPoint(_currentLocation.latitude, _currentLocation.longitude)
              : null,
          lastSpeedKmh: _currentSpeedKmh,
        ),
      );
    } catch (e) {
      debugPrint('Failed to end trip: $e');
    }
  }

  void _checkViolation() {
    final diff = _currentSpeedKmh - _currentLimitKmh;
    Severity? severity;
    if (diff > 20) {
      severity = Severity.critical;
    } else if (diff > 10) {
      severity = Severity.danger;
    } else if (diff > 0) {
      severity = Severity.warning;
    }

    if (severity != _currentSeverity) {
      setState(() {
        _currentSeverity = severity;
      });
      if (severity != null) {
        _feedbackService.triggerAlert(
          title: 'Speed Warning',
          message: 'Speed limit ${_currentLimitKmh.toInt()} km/h. Please slow down.',
          isSevere: severity == Severity.critical,
        );
        _logViolation(severity);
      }
    }
  }

  Future<void> _logViolation(Severity severity) async {
    final bus = ActiveBusSessionController.instance.activeBus;
    final user = AuthService().currentUser;
    if (bus == null || user == null || _currentTripId == null) return;

    final violation = Violation(
      id: '',
      busId: bus.id,
      userId: user.uid,
      tripId: _currentTripId!,
      timestamp: DateTime.now(),
      location: GeoPoint(_currentLocation.latitude, _currentLocation.longitude),
      speedKmh: _currentSpeedKmh,
      limitKmh: _currentLimitKmh,
      severity: severity,
      roadName: _currentRoadName,
    );

    await _repository.logViolation(violation);
    setState(() {
      _violationsThisTrip++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ActiveBusSessionController.instance,
      builder: (context, _) {
        final isLoading = ActiveBusSessionController.instance.isLoading;
        final activeBus = ActiveBusSessionController.instance.activeBus;

        if (isLoading) {
          return const Scaffold(
            backgroundColor: Color(0xFFF4FBF8),
            body: Center(
              child: CircularProgressIndicator(color: Color(0xFF1F6E5C)),
            ),
          );
        }

        if (activeBus == null) {
          return _buildEmptyState(context);
        }

        return _buildLiveSpeedMonitor(context, activeBus);
      },
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4FBF8),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF0B2E26)),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.bus_alert_rounded,
                size: 80,
                color: Color(0xFF1F6E5C),
              ),
              const SizedBox(height: 24),
              const Text(
                'No Active Bus Selected',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0B2E26),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Scan a bus QR code or select a demo bus to start monitoring live speed.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  color: Color(0xFF5F7A72),
                ),
              ),
              const SizedBox(height: 32),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1F6E5C),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  minimumSize: const Size(double.infinity, 54),
                  elevation: 2,
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text(
                  'Scan Bus QR',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const QrScanScreen(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 24),
              const Divider(height: 32),
              const Text(
                'Demo Buses',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0B2E26),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  _DemoChip(plate: 'PEA 4821'),
                  _DemoChip(plate: 'JTR 9012'),
                  _DemoChip(plate: 'WXY 3345'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiveSpeedMonitor(BuildContext context, Bus bus) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4FBF8),
      body: SafeArea(
        child: Column(
          children: [
            _buildCompactHeader(context, bus),
            if (!_hasLocationPermission)
              _buildPermissionWarning(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  _buildHeroSpeedometer(),
                  const SizedBox(height: 16),
                  _buildMapCard(),
                ],
              ),
            ),
            _buildFooter(),
          ],
        ),
      ),
      bottomSheet: _buildDemoControls(),
    );
  }

  Widget _buildPermissionWarning() {
    return Container(
      color: Colors.red.shade50,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Icon(Icons.location_off, color: Colors.red.shade700),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Location permission denied. GPS disabled. Use Demo mode.',
              style: TextStyle(color: Colors.red.shade900, fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: () => Geolocator.openAppSettings(),
            child: const Text('Settings'),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactHeader(BuildContext context, Bus bus) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Color(0xFF0B2E26)),
            onPressed: () => Navigator.pop(context),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      bus.plateNumber,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0B2E26),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_isDemoMode)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade100,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'DEMO',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                  ],
                ),
                Text(
                  bus.operatorName,
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF1F6E5C),
              side: const BorderSide(color: Color(0xFF1F6E5C)),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(60, 36),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              Navigator.pop(context);
            },
            child: const Text('Switch', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Color _getSeverityColor() {
    switch (_currentSeverity) {
      case null: return const Color(0xFF10B981);
      case Severity.warning: return const Color(0xFFFBBF24);
      case Severity.danger: return const Color(0xFFF59E0B);
      case Severity.critical: return const Color(0xFFEF4444);
    }
  }

  String _getSeverityLabel() {
    switch (_currentSeverity) {
      case null: return 'Safe';
      case Severity.warning: return 'Mild';
      case Severity.danger: return 'Moderate';
      case Severity.critical: return 'Severe';
    }
  }

  Widget _buildHeroSpeedometer() {
    final color = _getSeverityColor();

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: _currentSeverity != null ? color : Colors.transparent,
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Current Speed',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF5F7A72),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _currentSpeedKmh.toStringAsFixed(0),
                        style: const TextStyle(
                          fontSize: 64,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0B2E26),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'km/h',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  border: Border.all(color: Colors.red, width: 6),
                ),
                child: Center(
                  child: Text(
                    _currentLimitKmh.toStringAsFixed(0),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _getSeverityLabel(),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _currentRoadName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0B2E26),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: Icon(
                  _feedbackService.isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: const Color(0xFF1F6E5C)
                ),
                onPressed: () {
                  setState(() {
                    _feedbackService.toggleMute();
                  });
                },
                tooltip: 'Toggle mute',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMapCard() {
    return Container(
      height: 240,
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFD6E4DF), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _currentLocation,
              initialZoom: 16.0,
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.bussejiwa',
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _currentLocation,
                    width: 40,
                    height: 40,
                    child: const Icon(
                      Icons.navigation,
                      color: Colors.blue,
                      size: 30,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: FloatingActionButton.small(
              backgroundColor: Colors.white,
              onPressed: () {
                _mapController.move(_currentLocation, 16.0);
              },
              child: const Icon(Icons.my_location, color: Color(0xFF1F6E5C)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter() {
    return Container(
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 64, top: 16),
      color: Colors.white,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.info_outline, size: 16, color: Color(0xFF5F7A72)),
          const SizedBox(width: 8),
          Text(
            '$_violationsThisTrip violations recorded this trip',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF5F7A72),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDemoControls() {
    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, -2))],
        ),
        child: ExpansionTile(
        title: const Text('Demo & Override Controls', style: TextStyle(fontWeight: FontWeight.w700)),
        leading: const Icon(Icons.settings_suggest, color: Color(0xFF1F6E5C)),
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  title: const Text('Demo Mode (Simulated GPS)'),
                  value: _isDemoMode,
                  onChanged: (val) {
                    setState(() {
                      _isDemoMode = val;
                      if (!val) {
                        _startRealGPSStream();
                      } else {
                        _positionStream?.cancel();
                      }
                    });
                  },
                ),
                if (_isDemoMode) ...[
                  const Text('Simulate Speed (km/h)'),
                  Slider(
                    value: _currentSpeedKmh,
                    min: 0,
                    max: 120,
                    divisions: 120,
                    label: _currentSpeedKmh.round().toString(),
                    onChanged: (val) {
                      setState(() {
                        _currentSpeedKmh = val;
                        _checkViolation();
                      });
                    },
                  ),
                ],
                const Text('Override Speed Limit (km/h)'),
                Wrap(
                  spacing: 8,
                  children: [50.0, 70.0, 80.0, 90.0, 110.0].map((limit) {
                    return ChoiceChip(
                      label: Text(limit.toStringAsFixed(0)),
                      selected: _currentLimitKmh == limit,
                      onSelected: (val) {
                        if (val) {
                          setState(() {
                            _currentLimitKmh = limit;
                            _checkViolation();
                          });
                        }
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    ));
  }
}

class _DemoChip extends StatelessWidget {
  final String plate;

  const _DemoChip({required this.plate});

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(plate),
      labelStyle: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF1F6E5C)),
      backgroundColor: const Color(0xFFE6F7F1),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onPressed: () async {
        final bus = await FirestoreService().getBusByPlate(plate);
        if (bus != null && context.mounted) {
          ActiveBusSessionController.instance.setActiveBus(bus);
        }
      },
    );
  }
}
