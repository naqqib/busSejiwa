import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/firestore_service.dart';
import '../lookup/qr_scan_screen.dart';
import '../test_data/demo_route.dart';
import '../test_data/gps_sample.dart';
import '../test_data/gps_trace_simulator.dart';
import '../test_data/trace_replayer.dart';
import 'active_bus_session_controller.dart';
import 'alert_feedback_service.dart';
import 'gps_speed_filter.dart';
import 'local_zone_repository.dart';
import 'osrm_routing_service.dart';
import 'overpass_service.dart';
import 'route_navigation_state.dart';
import 'speed_alert_repository.dart';
import 'speed_compliance_tracker.dart';
import 'speed_limit_resolver.dart';
import 'speed_zone.dart';
import 'widgets/live_speed_hud_widgets.dart';

class LiveSpeedScreen extends StatefulWidget {
  const LiveSpeedScreen({super.key});

  @override
  State<LiveSpeedScreen> createState() => _LiveSpeedScreenState();
}

class _LiveSpeedScreenState extends State<LiveSpeedScreen> {
  final AlertFeedbackService _feedbackService = AlertFeedbackService();
  final OverpassService _overpassService = OverpassService();
  final SpeedAlertRepository _repository = SpeedAlertRepository();
  final LocalZoneRepository _zoneRepository = LocalZoneRepository();
  late final SpeedLimitResolver _resolver = SpeedLimitResolver(
    zoneRepository: _zoneRepository,
  );
  final SpeedComplianceTracker _complianceTracker = SpeedComplianceTracker();
  final GpsSpeedFilter _gpsFilter = GpsSpeedFilter();
  final OsrmRoutingService _osrmService = OsrmRoutingService();
  final MapController _mapController = MapController();

  StreamSubscription<Position>? _positionStream;
  StreamSubscription<GpsSample>? _simSubscription;

  bool _isSimulationMode = false;
  bool _isDemoMode = false;
  bool _followBus = true;
  bool _isOverspeedAlertActive = false;
  double _currentSpeedKmh = 0.0;
  double _currentLimitKmh = 80.0;
  double _currentHeadingDeg = 0.0;
  String _currentRoadName = 'Acquiring road...';
  Severity? _currentSeverity;
  ComplianceState _complianceState = ComplianceState.normal;
  LatLng _currentLocation = const LatLng(3.1342, 101.6865);

  SimRoute _activeRoute = klSentralToTbsRoute;
  SimRoute? _liveDynamicRoute;
  LatLng? _liveStartLocation;
  static const String _liveStartLabel = 'Current Location';
  List<LatLng>? _roadGeometry;
  SimRoute? _roadSnappedSimRoute;
  int _routeFetchGeneration = 0;
  bool _isFetchingRoute = false;
  bool _routeFetchFailed = false;
  LatLng? _snappedOffRouteLocation;
  final List<LatLng> _recordedSnappedPath = [];
  DateTime? _lastRerouteAt;
  bool _isSimulating = false;
  bool _isSimPaused = false;
  DriverProfile _simProfile = DriverProfile.moderate;
  double _simSpeedFactor = 15.0;
  List<GpsSample> _simTrace = const [];
  int _simIndex = 0;
  double? _simDistanceKm;
  double? _simTotalKm;
  final ValueNotifier<int> _controlsSheetTick = ValueNotifier<int>(0);

  RoadData? _lastRoadData;
  String? _lastValidRoadName;
  LatLng? _lastValidRoadPoint;
  ResolvedSpeedLimit? _resolvedLimit;
  double? _manualLimitOverride;
  String? _activeBusId;
  DateTime? _lastProgressSyncAt;

  String? _currentTripId;
  int _violationsThisTrip = 0;
  bool _hasLocationPermission = true;
  String? _permissionErrorText;
  bool _isMapReady = false;
  bool _hasGpsFix = false;
  String? _gpsStatusText;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ActiveBusSessionController.instance.init().then((_) {
        _startTrip();
      });
      if (_isSimulationMode) {
        _loadRoadGeometryForRoute(_activeRoute);
      } else {
        _checkPermissionsAndStartGPS();
      }
    });
  }

  @override
  void dispose() {
    final pending = _complianceTracker.flush(DateTime.now());
    if (pending != null) {
      _logCompletedEpisode(pending, updateUi: false);
    }
    if (_currentTripId != null && !_isDemoMode && !_isSimulationMode) {
      _repository.completeTrip(
        _currentTripId!,
        distanceKm: _complianceTracker.distanceKm,
        maxSpeedKmh: _complianceTracker.maxSpeedKmh,
        violationCount: _complianceTracker.violationCount,
        harshEventCount: _complianceTracker.harshEventCount,
      );
    }
    _positionStream?.cancel();
    _simSubscription?.cancel();
    _feedbackService.stop();
    _controlsSheetTick.dispose();
    super.dispose();
  }

  Future<void> _startTrip() async {
    final bus = ActiveBusSessionController.instance.activeBus;
    final user = AuthService().currentUser;
    if (bus != null) {
      if (_activeBusId != bus.id) {
        final matchedRoute = defaultDemoRouteForRouteName(bus.route);
        final startWp = matchedRoute.waypoints.first;
        setState(() {
          _activeBusId = bus.id;
          _activeRoute = matchedRoute;
          _roadGeometry = null;
          _roadSnappedSimRoute = null;
          _liveDynamicRoute = null;
          _liveStartLocation = null;
          _routeFetchFailed = false;
          _snappedOffRouteLocation = null;
          _recordedSnappedPath.clear();
          if (!_hasGpsFix && !_isSimulating) {
            _currentLocation = LatLng(startWp.lat, startWp.lng);
            _currentRoadName = _isSimulationMode
                ? startWp.roadName
                : 'Waiting for GPS...';
            _currentLimitKmh = startWp.limitKmh;
          }
        });
        _complianceTracker.reset();
        _gpsFilter.reset();
        _isOverspeedAlertActive = false;
        _recomputeResolvedLimit(bus.busType);
        if (_isSimulationMode) {
          _loadRoadGeometryForRoute(matchedRoute);
        }
        if (_followBus && !_hasGpsFix) {
          _safeMoveMap(_currentLocation, 15.5);
        }
      }
      if (user != null) {
        _currentTripId = await _repository.startTrip(bus.id, user.uid);
      }
    }
  }

  SimRoute _buildLiveDynamicRoute(LatLng origin) {
    final destWp = _activeRoute.waypoints.last;
    return SimRoute(
      '$_liveStartLabel → ${destWp.name}',
      [
        RouteWaypoint(
          _liveStartLabel,
          origin.latitude,
          origin.longitude,
          limitKmh: _currentLimitKmh,
          roadName: _currentRoadName,
        ),
        destWp,
      ],
    );
  }

  void _setSimulationMode(bool enableSimulation) {
    _feedbackService.stop();
    if (enableSimulation) {
      _positionStream?.cancel();
      setState(() {
        _isSimulationMode = true;
        _isDemoMode = true;
        _liveStartLocation = null;
        _liveDynamicRoute = null;
        _roadGeometry = null;
        _roadSnappedSimRoute = null;
        _routeFetchFailed = false;
        _snappedOffRouteLocation = null;
        _recordedSnappedPath.clear();
        _gpsStatusText = null;
      });
      _gpsFilter.reset();
      _complianceTracker.reset();
      _startRouteSimulation();
    } else {
      _simSubscription?.cancel();
      final endWp = _activeRoute.waypoints.last;
      setState(() {
        _isSimulationMode = false;
        _isDemoMode = false;
        _isSimulating = false;
        _isSimPaused = false;
        _simTrace = const [];
        _simIndex = 0;
        _simDistanceKm = null;
        _simTotalKm = null;
        _hasGpsFix = false;
        _liveStartLocation = null;
        _liveDynamicRoute = null;
        _roadGeometry = null;
        _roadSnappedSimRoute = null;
        _routeFetchFailed = false;
        _snappedOffRouteLocation = null;
        _recordedSnappedPath.clear();
        _currentSpeedKmh = 0.0;
        _currentSeverity = null;
        _complianceState = ComplianceState.normal;
        _isOverspeedAlertActive = false;
        _currentRoadName = 'Waiting for GPS...';
        _currentLimitKmh = endWp.limitKmh;
      });
      _gpsFilter.reset();
      _complianceTracker.reset();
      _controlsSheetTick.value++;
      _checkPermissionsAndStartGPS();
    }
  }

  Future<void> _fetchLiveRouteToEndpoint(
    LatLng origin, {
    bool isReroute = false,
  }) async {
    if (isReroute) {
      final now = DateTime.now();
      if (_lastRerouteAt != null &&
          now.difference(_lastRerouteAt!) < const Duration(seconds: 8)) {
        return;
      }
      _lastRerouteAt = now;
    }

    final generation = ++_routeFetchGeneration;
    _isFetchingRoute = true;
    final endWp = _activeRoute.waypoints.last;
    final endpoint = LatLng(endWp.lat, endWp.lng);

    try {
      final result = await _osrmService.fetchRoute([origin, endpoint]);
      if (!mounted ||
          generation != _routeFetchGeneration ||
          _isSimulationMode) {
        return;
      }

      if (result != null && result.points.length >= 2) {
        setState(() {
          _roadGeometry = result.points;
          _routeFetchFailed = false;
          _liveStartLocation ??= result.points.first;
          _liveDynamicRoute = _buildLiveDynamicRoute(_liveStartLocation!);
        });
      } else {
        setState(() {
          _routeFetchFailed = true;
        });
      }
    } finally {
      if (generation == _routeFetchGeneration) {
        _isFetchingRoute = false;
      }
    }
  }

  Future<void> _loadRoadGeometryForRoute(SimRoute route) async {
    final generation = ++_routeFetchGeneration;
    _isFetchingRoute = true;
    final waypoints = [
      for (final wp in route.waypoints) LatLng(wp.lat, wp.lng),
    ];

    try {
      final result = await _osrmService.fetchRoute(waypoints);
      if (!mounted || generation != _routeFetchGeneration) return;

      if (result != null && result.points.length >= 2) {
        final snappedSim = RouteNavigationCalculator.buildRoadSnappedSimRoute(
          route,
          result.points,
        );
        setState(() {
          _roadGeometry = result.points;
          _roadSnappedSimRoute = snappedSim;
          _routeFetchFailed = false;
          if (!_hasGpsFix && !_isSimulating) {
            _currentLocation = result.points.first;
            _currentHeadingDeg = bearingDeg(
              result.points[0].latitude,
              result.points[0].longitude,
              result.points[1].latitude,
              result.points[1].longitude,
            );
          }
        });
      } else {
        setState(() {
          _roadGeometry = null;
          _roadSnappedSimRoute = null;
          _routeFetchFailed = true;
        });
      }
    } finally {
      if (generation == _routeFetchGeneration) {
        _isFetchingRoute = false;
      }
    }
  }

  void _recordSnappedTrailPoint(LatLng pt) {
    if (_recordedSnappedPath.isEmpty ||
        haversineMeters(
              _recordedSnappedPath.last.latitude,
              _recordedSnappedPath.last.longitude,
              pt.latitude,
              pt.longitude,
            ) >=
            3.0) {
      _recordedSnappedPath.add(pt);
    }
  }

  String _resolveDisplayRoadName(String candidateName) {
    if (candidateName.isNotEmpty && candidateName != 'Unknown Road') {
      _lastValidRoadName = candidateName;
      _lastValidRoadPoint = _currentLocation;
      return candidateName;
    }

    if (_lastValidRoadName != null && _lastValidRoadPoint != null) {
      final dist = haversineMeters(
        _currentLocation.latitude,
        _currentLocation.longitude,
        _lastValidRoadPoint!.latitude,
        _lastValidRoadPoint!.longitude,
      );
      if (dist <= 500.0) {
        return _lastValidRoadName!;
      }
    }

    final snapshot = RouteNavigationCalculator.fromGpsPosition(
      _activeRoute,
      currentLocation: _currentLocation,
      currentSpeedKmh: _currentSpeedKmh,
    );
    var minDistToRoute = double.infinity;
    for (final wp in _activeRoute.waypoints) {
      final d = haversineMeters(
        _currentLocation.latitude,
        _currentLocation.longitude,
        wp.lat,
        wp.lng,
      );
      if (d < minDistToRoute) minDistToRoute = d;
    }
    if (minDistToRoute <= 300.0 && snapshot.currentLeg.roadName.isNotEmpty) {
      return snapshot.currentLeg.roadName;
    }

    return 'Local Road';
  }

  void _recomputeResolvedLimit(BusType busType) {
    final resolved = _resolver.resolve(
      busType: busType,
      lat: _currentLocation.latitude,
      lng: _currentLocation.longitude,
      roadData: _lastRoadData,
      manualOverrideKmh: _manualLimitOverride,
    );
    if (!mounted) return;
    setState(() {
      _resolvedLimit = resolved;
      _currentLimitKmh = resolved.effectiveLimitKmh;
      if (_lastRoadData != null || _manualLimitOverride != null) {
        _currentRoadName = _resolveDisplayRoadName(resolved.roadName);
      }
    });
  }

  Future<void> _checkPermissionsAndStartGPS() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          setState(() {
            _hasLocationPermission = false;
            _permissionErrorText =
                'Device location services are off. Enable Location or tap Simulate.';
          });
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (kIsWeb && permission == LocationPermission.deniedForever) {
          // geolocator_web returns deniedForever if getCurrentPosition times out
          // even when browser permission was actually granted.
          final rechecked = await Geolocator.checkPermission();
          if (rechecked == LocationPermission.whileInUse ||
              rechecked == LocationPermission.always) {
            permission = rechecked;
          }
        }
      }

      if (permission == LocationPermission.denied) {
        if (mounted) {
          setState(() {
            _hasLocationPermission = false;
            _permissionErrorText = kIsWeb
                ? 'Browser location permission denied. Allow Location in site settings or tap Simulate.'
                : 'Location permission denied. Grant access or tap Simulate.';
          });
        }
        return;
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _hasLocationPermission = false;
            _permissionErrorText = kIsWeb
                ? 'Browser location is blocked or unavailable. Allow Location for this site or tap Simulate.'
                : 'Location permission permanently denied. Open Settings or tap Simulate.';
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _hasLocationPermission = true;
          _permissionErrorText = null;
        });
      }
      if (!_isDemoMode) {
        _startRealGPSStream();
      }
    } catch (e) {
      debugPrint('Permission check failed: $e');
      if (!mounted) return;
      setState(() {
        _hasLocationPermission = false;
        _permissionErrorText =
            'Location unavailable on this device ($e). Tap Simulate to test route.';
      });
    }
  }

  void _safeMoveMap(LatLng target, [double zoom = 16.0]) {
    if (!_isMapReady) return;
    try {
      _mapController.move(target, zoom);
    } catch (_) {}
  }

  void _fitFullRoute(RouteProgressSnapshot progress) {
    if (!_isMapReady || progress.fullPoints.length < 2) return;
    setState(() => _followBus = false);
    try {
      final bounds = LatLngBounds.fromPoints(progress.fullPoints);
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.fromLTRB(48, 170, 72, 260),
        ),
      );
    } catch (_) {}
  }

  LocationSettings _buildLocationSettings({
    bool forceLocationManager = false,
    bool useLowAccuracy = false,
    Duration? timeLimit,
  }) {
    if (kIsWeb) {
      return WebSettings(
        accuracy:
            useLowAccuracy ? LocationAccuracy.low : LocationAccuracy.medium,
        distanceFilter: 0,
        maximumAge: const Duration(seconds: 5),
        timeLimit: timeLimit,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 2),
        forceLocationManager: forceLocationManager,
        timeLimit: timeLimit,
      );
    }
    return LocationSettings(
      accuracy:
          useLowAccuracy ? LocationAccuracy.medium : LocationAccuracy.high,
      distanceFilter: 0,
      timeLimit: timeLimit,
    );
  }

  bool get _isDesktopOrWeb =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  void _startRealGPSStream({
    bool forceLocationManager = false,
    bool useLowAccuracyFallback = false,
  }) async {
    await _positionStream?.cancel();
    if (!mounted || _isDemoMode) return;

    if (!_hasGpsFix) {
      setState(() {
        _gpsStatusText = _isDesktopOrWeb
            ? 'Acquiring laptop/browser location...'
            : 'Acquiring GPS fix...';
      });
    }

    if (!kIsWeb) {
      try {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null && mounted && !_isDemoMode) {
          await _updateLocationAndSpeed(lastKnown);
        }
      } catch (e) {
        debugPrint('Failed to get last known location: $e');
      }
    }

    var useFallbackManager = forceLocationManager;
    var useLowAccuracy = useLowAccuracyFallback;
    final initialTimeout =
        _isDesktopOrWeb ? const Duration(seconds: 12) : const Duration(seconds: 8);
    Position? initialPosition;

    try {
      initialPosition = await Geolocator.getCurrentPosition(
        locationSettings: _buildLocationSettings(
          forceLocationManager: useFallbackManager,
          useLowAccuracy: useLowAccuracy,
          timeLimit: initialTimeout,
        ),
      );
    } catch (e) {
      debugPrint(
        'getCurrentPosition failed (fallback=$useFallbackManager, lowAcc=$useLowAccuracy): $e',
      );
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          !useFallbackManager) {
        useFallbackManager = true;
        try {
          initialPosition = await Geolocator.getCurrentPosition(
            locationSettings: _buildLocationSettings(
              forceLocationManager: true,
              timeLimit: const Duration(seconds: 8),
            ),
          );
        } catch (fallbackError) {
          debugPrint('Fallback getCurrentPosition failed: $fallbackError');
        }
      } else if (_isDesktopOrWeb && !useLowAccuracy) {
        useLowAccuracy = true;
        try {
          initialPosition = await Geolocator.getCurrentPosition(
            locationSettings: _buildLocationSettings(
              useLowAccuracy: true,
              timeLimit: const Duration(seconds: 15),
            ),
          );
        } catch (desktopFallbackError) {
          debugPrint(
            'Desktop/Web low-accuracy location failed: $desktopFallbackError',
          );
        }
      }
    }

    if (!mounted || _isDemoMode) return;
    if (initialPosition != null) {
      await _updateLocationAndSpeed(initialPosition);
    } else if (!_hasGpsFix) {
      setState(() {
        _gpsStatusText = _isDesktopOrWeb
            ? 'Laptop/browser location unavailable • Tap to simulate route'
            : 'Waiting for GPS fix • Open Demo Controls to simulate route';
      });
    }

    if (!mounted || _isDemoMode) return;
    _positionStream = Geolocator.getPositionStream(
      locationSettings: _buildLocationSettings(
        forceLocationManager: useFallbackManager,
        useLowAccuracy: useLowAccuracy,
      ),
    ).listen(
      (Position position) {
        if (!mounted || _isDemoMode) return;
        _updateLocationAndSpeed(position);
      },
      onError: (Object error) {
        debugPrint('GPS stream error: $error');
        if (!mounted || _isDemoMode) return;
        if (!kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android &&
            !useFallbackManager) {
          _startRealGPSStream(forceLocationManager: true);
        } else if (_isDesktopOrWeb && !useLowAccuracy) {
          _startRealGPSStream(useLowAccuracyFallback: true);
        } else if (!_hasGpsFix) {
          setState(() {
            _gpsStatusText = _isDesktopOrWeb
                ? 'Laptop/browser location unavailable • Tap to simulate route'
                : 'Waiting for GPS fix • Open Demo Controls to simulate route';
          });
        }
      },
    );
  }

  Future<void> _updateLocationAndSpeed(Position position) async {
    if (_isSimulationMode || _isDemoMode) return;

    final filtered = _gpsFilter.process(
      lat: position.latitude,
      lng: position.longitude,
      timestamp: position.timestamp,
      accuracyM: position.accuracy,
      reportedSpeedMs: position.speed,
      reportedHeadingDeg: position.heading >= 0 ? position.heading : null,
    );

    if (!filtered.accepted) {
      if (filtered.rejectReason == GpsRejectReason.poorAccuracy && mounted) {
        final approxRaw = LatLng(position.latitude, position.longitude);
        final shouldCenterApprox = !_hasGpsFix &&
            position.accuracy.isFinite &&
            position.accuracy <= 150.0;
        if (mounted) {
          setState(() {
            _gpsStatusText =
                'Weak GPS accuracy (${position.accuracy.round()} m > 30 m) • Speed paused';
          });
        }
        if (shouldCenterApprox) {
          final nearest = await _osrmService.snapToNearestRoad(approxRaw);
          if (!mounted || _isSimulationMode || _isDemoMode) return;
          final approxPoint = nearest?.snappedPoint ?? approxRaw;
          setState(() {
            _currentLocation = approxPoint;
            _liveStartLocation ??= approxPoint;
            _liveDynamicRoute ??= _buildLiveDynamicRoute(_liveStartLocation!);
            if (nearest?.roadName != null) {
              _currentRoadName = nearest!.roadName!;
            }
          });
          if (_followBus) {
            _safeMoveMap(approxPoint, 15.5);
          }
          if (_roadGeometry == null && !_isFetchingRoute) {
            _fetchLiveRouteToEndpoint(approxPoint);
          }
          final busType =
              ActiveBusSessionController.instance.activeBus?.busType ??
                  BusType.express;
          final roadData = await _overpassService.getRoadData(
            approxPoint.latitude,
            approxPoint.longitude,
          );
          if (roadData != null && mounted && !_isDemoMode) {
            _lastRoadData = roadData;
            _recomputeResolvedLimit(busType);
          }
        }
      }
      return;
    }

    final rawLatLng = LatLng(filtered.lat, filtered.lng);
    LatLng displayPoint = rawLatLng;
    double displayHeading = filtered.headingDeg ?? _currentHeadingDeg;

    if (_liveStartLocation == null) {
      final nearest = await _osrmService.snapToNearestRoad(rawLatLng);
      if (!mounted || _isSimulationMode || _isDemoMode) return;
      final originPoint = nearest?.snappedPoint ?? rawLatLng;
      displayPoint = originPoint;
      setState(() {
        _liveStartLocation = originPoint;
        _liveDynamicRoute = _buildLiveDynamicRoute(originPoint);
        if (nearest?.roadName != null) {
          _lastValidRoadName = nearest!.roadName;
          _lastValidRoadPoint = originPoint;
        }
      });
      _recordSnappedTrailPoint(originPoint);
      _fetchLiveRouteToEndpoint(originPoint);
    } else if (_roadGeometry != null && _roadGeometry!.length >= 2) {
      final roadSnap = RouteNavigationCalculator.snapToPolyline(
        rawLatLng,
        _roadGeometry!,
      );
      if (roadSnap.distanceMeters <= 40.0) {
        displayPoint = roadSnap.snappedPoint;
        displayHeading = filtered.headingDeg ?? roadSnap.segmentBearingDeg;
        _snappedOffRouteLocation = null;
        _recordSnappedTrailPoint(displayPoint);
      } else {
        final nearest = await _osrmService.snapToNearestRoad(rawLatLng);
        if (!mounted || _isSimulationMode || _isDemoMode) return;
        displayPoint = nearest?.snappedPoint ?? rawLatLng;
        _snappedOffRouteLocation = displayPoint;
        if (nearest?.roadName != null && _lastRoadData == null) {
          _lastValidRoadName = nearest!.roadName;
          _lastValidRoadPoint = displayPoint;
        }
        _recordSnappedTrailPoint(displayPoint);
        _fetchLiveRouteToEndpoint(displayPoint, isReroute: true);
      }
    } else {
      final nearest = await _osrmService.snapToNearestRoad(rawLatLng);
      if (!mounted || _isSimulationMode || _isDemoMode) return;
      displayPoint = nearest?.snappedPoint ?? rawLatLng;
      _recordSnappedTrailPoint(displayPoint);
      if (!_isFetchingRoute) {
        _fetchLiveRouteToEndpoint(displayPoint, isReroute: true);
      }
    }

    final speed = filtered.smoothedSpeedKmh;
    final busType =
        ActiveBusSessionController.instance.activeBus?.busType ?? BusType.express;

    if (mounted) {
      setState(() {
        _currentLocation = displayPoint;
        _currentSpeedKmh = speed;
        _currentHeadingDeg = displayHeading;
        _hasGpsFix = true;
        _gpsStatusText = null;
      });
    }
    if (_followBus) {
      _safeMoveMap(displayPoint, 16.0);
    }

    final roadData = await _overpassService.getRoadData(
      displayPoint.latitude,
      displayPoint.longitude,
      headingDeg: displayHeading,
    );
    if (!mounted || _isSimulationMode || _isDemoMode) return;

    if (roadData != null) {
      _lastRoadData = roadData;
    }

    final resolved = _resolver.resolve(
      busType: busType,
      lat: displayPoint.latitude,
      lng: displayPoint.longitude,
      roadData: _lastRoadData,
      manualOverrideKmh: _manualLimitOverride,
    );

    _evaluateCompliance(
      lat: displayPoint.latitude,
      lng: displayPoint.longitude,
      speedKmh: speed,
      accuracyM: position.accuracy,
      resolved: resolved,
      timestamp: filtered.timestamp,
    );

    final now = DateTime.now();
    if (_currentTripId != null &&
        (_lastProgressSyncAt == null ||
            now.difference(_lastProgressSyncAt!) >=
                const Duration(seconds: 10))) {
      _lastProgressSyncAt = now;
      _repository.updateTripProgress(
        _currentTripId!,
        location: GeoPoint(displayPoint.latitude, displayPoint.longitude),
        speedKmh: speed,
      );
    }
  }

  void _evaluateCompliance({
    required double lat,
    required double lng,
    required double speedKmh,
    required ResolvedSpeedLimit resolved,
    double accuracyM = 5.0,
    bool skipSmoothing = false,
    bool suppressAudio = false,
    DateTime? timestamp,
  }) {
    final update = _complianceTracker.processSample(
      lat: lat,
      lng: lng,
      speedKmh: speedKmh,
      resolvedLimit: resolved,
      timestamp: timestamp ?? DateTime.now(),
      accuracyM: accuracyM,
      skipSmoothing: skipSmoothing,
    );

    if (!mounted) return;
    final isDebouncedOverspeed = update.isDebouncedOverspeed;
    final displayState =
        (update.state == ComplianceState.overspeed && !isDebouncedOverspeed)
            ? ComplianceState.approaching
            : update.state;
    final displaySeverity =
        isDebouncedOverspeed ? update.currentSeverity : null;
    final displayRoadName = _resolveDisplayRoadName(resolved.roadName);

    setState(() {
      _resolvedLimit = resolved;
      _currentLimitKmh = resolved.effectiveLimitKmh;
      _currentRoadName = displayRoadName;
      _currentSeverity = displaySeverity;
      _complianceState = displayState;
      _isOverspeedAlertActive = isDebouncedOverspeed;
    });

    if (!suppressAudio && update.alertToTrigger != null) {
      final zonePrefix = resolved.activeZoneLabel != null
          ? '${resolved.activeZoneLabel}: '
          : (resolved.isHighRiskZone ? 'High-risk road: ' : '');
      _feedbackService.triggerAlert(
        title: 'Speed Warning',
        message:
            '${zonePrefix}Speed limit ${resolved.effectiveLimitKmh.toInt()} km/h. Please slow down.',
        isSevere: update.alertToTrigger == Severity.critical,
      );
    }

    if (update.completedEpisode != null) {
      _logCompletedEpisode(update.completedEpisode!);
    }
  }

  Future<void> _logCompletedEpisode(
    CompletedViolationEpisode episode, {
    bool updateUi = true,
  }) async {
    if (updateUi && mounted) {
      setState(() {
        _violationsThisTrip++;
      });
    }
    if (_isDemoMode) return;

    final bus = ActiveBusSessionController.instance.activeBus;
    final user = AuthService().currentUser;
    if (bus == null || user == null || _currentTripId == null) return;

    final violation = Violation(
      id: '',
      busId: bus.id,
      userId: user.uid,
      tripId: _currentTripId!,
      timestamp: episode.timestamp,
      location: GeoPoint(episode.lat, episode.lng),
      speedKmh: episode.peakSpeedKmh,
      limitKmh: episode.limitKmh,
      durationSec: episode.durationSec,
      severity: episode.severity,
      roadName: episode.roadName,
      highRiskZone: episode.highRiskZone,
    );

    await _repository.logViolation(violation);
  }

  // --- Route Simulation Controls ---

  Future<void> _startRouteSimulation({bool resumeFromIndex = false}) async {
    _positionStream?.cancel();
    _simSubscription?.cancel();

    if (!resumeFromIndex || _simTrace.isEmpty || _simIndex >= _simTrace.length) {
      if (_roadGeometry == null && !_isFetchingRoute) {
        await _loadRoadGeometryForRoute(_activeRoute)
            .timeout(const Duration(seconds: 3), onTimeout: () {});
        if (!mounted) return;
      }
      _complianceTracker.reset();
      _gpsFilter.reset();
      _isOverspeedAlertActive = false;
      _snappedOffRouteLocation = null;
      _recordedSnappedPath.clear();
      final simRoute = _roadSnappedSimRoute ?? _activeRoute;
      _simTotalKm = simRoute.lengthKm;
      _simTrace = GpsTraceSimulator(
        route: simRoute,
        profile: _simProfile,
        start: DateTime.now(),
        seed: 42,
        poorSignalPer100Km: 0,
      ).generate();
      _simIndex = 0;
      _violationsThisTrip = 0;
    }

    if (_simTrace.isEmpty) return;

    final slice = _simTrace.sublist(_simIndex);
    var offset = 0;
    final startIdx = _simIndex;

    setState(() {
      _isSimulationMode = true;
      _isDemoMode = true;
      _isSimulating = true;
      _isSimPaused = false;
      _followBus = true;
      _gpsStatusText = null;
      _manualLimitOverride = null;
    });
    _controlsSheetTick.value++;

    _simSubscription =
        TraceReplayer(slice, speedFactor: _simSpeedFactor).stream().listen(
      (GpsSample sample) {
        if (!mounted || !_isSimulating || _isSimPaused) return;
        final traceIdx = (startIdx + offset).clamp(0, _simTrace.length - 1);
        final unscaledTimestamp = _simTrace[traceIdx].timestamp;
        offset++;
        _simIndex = traceIdx + 1;

        final rawLatLng = LatLng(sample.lat, sample.lng);
        final simPolyline = _roadGeometry ??
            [for (final wp in _activeRoute.waypoints) LatLng(wp.lat, wp.lng)];
        final snap = RouteNavigationCalculator.snapToPolyline(
          rawLatLng,
          simPolyline,
        );
        final latLng =
            snap.distanceMeters <= 40.0 ? snap.snappedPoint : rawLatLng;
        final busType =
            ActiveBusSessionController.instance.activeBus?.busType ??
                BusType.express;

        final simRoadData = RoadData(
          name: sample.roadName,
          highway: sample.limitKmh >= 80
              ? 'motorway'
              : (sample.limitKmh >= 60 ? 'primary' : 'tertiary'),
          maxspeedKmh: sample.limitKmh,
          hasSharpCurve: sample.highRisk,
          fetchedAt: unscaledTimestamp,
          queryLat: sample.lat,
          queryLng: sample.lng,
        );

        setState(() {
          _currentLocation = latLng;
          _currentSpeedKmh = sample.speedKmh;
          _currentHeadingDeg = sample.headingDeg;
          _simDistanceKm = sample.distanceKm;
          _lastRoadData = simRoadData;
          _currentRoadName = sample.roadName;
        });
        _controlsSheetTick.value++;

        if (_followBus) {
          _safeMoveMap(latLng, 16.0);
        }

        final resolved = _resolver.resolve(
          busType: busType,
          lat: sample.lat,
          lng: sample.lng,
          roadData: simRoadData,
          now: unscaledTimestamp,
          manualOverrideKmh: _manualLimitOverride,
        );

        _evaluateCompliance(
          lat: sample.lat,
          lng: sample.lng,
          speedKmh: sample.speedKmh,
          accuracyM: sample.accuracyM,
          resolved: resolved,
          timestamp: unscaledTimestamp,
        );
      },
      onDone: () {
        if (!mounted || _isSimPaused) return;
        final flushed = _complianceTracker.flush(
          _simTrace.isNotEmpty ? _simTrace.last.timestamp : DateTime.now(),
        );
        if (flushed != null) {
          _logCompletedEpisode(flushed);
        }
        setState(() {
          _isSimulating = false;
          _isSimPaused = false;
          _simIndex = 0;
        });
        _controlsSheetTick.value++;
      },
    );
  }

  void _pauseOrResumeSimulation() {
    if (!_isSimulating) {
      _startRouteSimulation();
      return;
    }
    if (_isSimPaused) {
      _startRouteSimulation(resumeFromIndex: true);
    } else {
      _simSubscription?.cancel();
      setState(() {
        _isSimPaused = true;
      });
      _controlsSheetTick.value++;
    }
  }

  void _stopRouteSimulation() {
    _simSubscription?.cancel();
    final startWp = _activeRoute.waypoints.first;
    setState(() {
      _isSimulating = false;
      _isSimPaused = false;
      _simIndex = 0;
      _simDistanceKm = null;
      _simTotalKm = null;
      _currentSpeedKmh = 0.0;
      _currentHeadingDeg = 0.0;
      _currentLocation = LatLng(startWp.lat, startWp.lng);
      _currentRoadName = startWp.roadName;
      _currentLimitKmh = startWp.limitKmh;
      _currentSeverity = null;
      _complianceState = ComplianceState.normal;
      _isOverspeedAlertActive = false;
      _snappedOffRouteLocation = null;
      _recordedSnappedPath.clear();
    });
    _complianceTracker.reset();
    _gpsFilter.reset();
    if (_followBus) {
      _safeMoveMap(_currentLocation, 15.5);
    }
    _controlsSheetTick.value++;
  }

  void _selectRoute(SimRoute route) {
    _simSubscription?.cancel();
    final startWp = route.waypoints.first;
    final nextWp = route.waypoints.length > 1 ? route.waypoints[1] : startWp;
    setState(() {
      _activeRoute = route;
      _roadGeometry = null;
      _roadSnappedSimRoute = null;
      _routeFetchFailed = false;
      _snappedOffRouteLocation = null;
      _recordedSnappedPath.clear();
      _isSimulating = false;
      _isSimPaused = false;
      _simTrace = const [];
      _simIndex = 0;
      _simDistanceKm = _isSimulationMode ? 0.0 : null;
      _simTotalKm = null;
      _currentSeverity = null;
      _complianceState = ComplianceState.normal;
      _isOverspeedAlertActive = false;
      if (_isSimulationMode) {
        _currentLocation = LatLng(startWp.lat, startWp.lng);
        _currentHeadingDeg =
            bearingDeg(startWp.lat, startWp.lng, nextWp.lat, nextWp.lng);
        _currentRoadName = startWp.roadName;
        _currentLimitKmh = startWp.limitKmh;
        _currentSpeedKmh = 0.0;
      } else if (_liveStartLocation != null) {
        _liveDynamicRoute = _buildLiveDynamicRoute(_liveStartLocation!);
      }
    });
    _complianceTracker.reset();
    _gpsFilter.reset();
    if (_isSimulationMode) {
      _loadRoadGeometryForRoute(route);
      _fitFullRoute(
        RouteNavigationCalculator.fromDistanceKm(
          route,
          distanceKm: 0.0,
          currentLocation: _currentLocation,
          currentSpeedKmh: 0.0,
          localZones: defaultMalaysianZones,
        ),
      );
    } else if (_liveStartLocation != null) {
      _fetchLiveRouteToEndpoint(_currentLocation);
    }
    _controlsSheetTick.value++;
  }

  SimRoute get _effectiveRoute =>
      (!_isSimulationMode && _liveDynamicRoute != null)
          ? _liveDynamicRoute!
          : _activeRoute;

  RouteProgressSnapshot _computeProgress() {
    final route = _effectiveRoute;
    if (_isSimulationMode && _simDistanceKm != null) {
      return RouteNavigationCalculator.fromDistanceKm(
        route,
        distanceKm: _simDistanceKm!,
        currentLocation: _currentLocation,
        currentSpeedKmh: _currentSpeedKmh,
        localZones: defaultMalaysianZones,
        roadGeometry: _roadGeometry,
        totalDistanceOverrideKm: _simTotalKm,
      );
    }
    return RouteNavigationCalculator.fromGpsPosition(
      route,
      currentLocation: _currentLocation,
      currentSpeedKmh: _currentSpeedKmh,
      localZones: defaultMalaysianZones,
      roadGeometry: _roadGeometry,
    );
  }

  List<_ZoneOverlayData> _collectVisibleZones(RouteProgressSnapshot progress) {
    final zones = <_ZoneOverlayData>[];

    bool isNearExisting(double lat, double lng) {
      for (final z in zones) {
        if (haversineMeters(lat, lng, z.lat, z.lng) < 80.0) {
          return true;
        }
      }
      return false;
    }

    for (final wp in _activeRoute.waypoints) {
      if (!wp.highRisk) continue;
      zones.add(_ZoneOverlayData(
        lat: wp.lat,
        lng: wp.lng,
        radiusMeters: 220.0,
        limitKmh: wp.limitKmh,
        zoneType: ZoneType.highRiskCurve,
      ));
    }

    final now = DateTime.now();
    for (final zone in defaultMalaysianZones) {
      final routeBounds = LatLngBounds.fromPoints(progress.fullPoints);
      final nearRoute = routeBounds.contains(LatLng(zone.lat, zone.lng)) ||
          haversineMeters(
                _currentLocation.latitude,
                _currentLocation.longitude,
                zone.lat,
                zone.lng,
              ) <=
              5000.0;
      if (!nearRoute || isNearExisting(zone.lat, zone.lng)) continue;
      zones.add(_ZoneOverlayData(
        lat: zone.lat,
        lng: zone.lng,
        radiusMeters: zone.radiusMeters,
        limitKmh: zone.effectiveLimitAt(now) ?? zone.activeLimitKmh,
        zoneType: zone.type,
      ));
    }

    for (final poi in _lastRoadData?.nearbyPois ?? const <OsmPoi>[]) {
      if (isNearExisting(poi.lat, poi.lng)) continue;
      final sz = poi.toSpeedZone();
      zones.add(_ZoneOverlayData(
        lat: sz.lat,
        lng: sz.lng,
        radiusMeters: sz.radiusMeters,
        limitKmh: sz.activeLimitKmh,
        zoneType: sz.type,
      ));
    }

    return zones;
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
            backgroundColor: Color(0xFF111318),
            body: Center(
              child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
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
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 24,
                  ),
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
              const Wrap(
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
    final progress = _computeProgress();
    final visibleZones = _collectVisibleZones(progress);
    final isOverspeed = _isOverspeedAlertActive;
    final topInset = MediaQuery.paddingOf(context).top;

    final showNextPill = progress.nextWaypoint.name != progress.startLabel &&
        progress.nextWaypoint.name != progress.endLabel;
    final showRoutePolyline = _isSimulationMode ||
        _roadGeometry != null ||
        (_routeFetchFailed && _liveStartLocation != null);
    final showLiveMarker =
        _isSimulationMode || _hasGpsFix || _liveStartLocation != null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        body: Stack(
          children: [
            // Layer 1: Full-screen light navigation map
            Positioned.fill(
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: _currentLocation,
                  initialZoom: 15.5,
                  onMapReady: () {
                    _isMapReady = true;
                    _safeMoveMap(_currentLocation, 15.5);
                  },
                  onPositionChanged: (camera, hasGesture) {
                    if (hasGesture && _followBus && mounted) {
                      setState(() => _followBus = false);
                    }
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.group20.bussejiwa',
                  ),
                  CircleLayer(
                    circles: [
                      for (final z in visibleZones)
                        CircleMarker(
                          point: LatLng(z.lat, z.lng),
                          radius: z.radiusMeters,
                          useRadiusInMeter: true,
                          color: const Color(0xFF38BDF8).withValues(alpha: 0.14),
                          borderColor:
                              const Color(0xFF0284C7).withValues(alpha: 0.42),
                          borderStrokeWidth: 1.5,
                        ),
                      if (progress.upcomingSpeedZone != null)
                        CircleMarker(
                          point: LatLng(
                            progress.upcomingSpeedZone!.lat,
                            progress.upcomingSpeedZone!.lng,
                          ),
                          radius: progress.upcomingSpeedZone!.radiusMeters,
                          useRadiusInMeter: true,
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                          borderColor:
                              const Color(0xFFD97706).withValues(alpha: 0.72),
                          borderStrokeWidth: 2.0,
                        ),
                    ],
                  ),
                  PolylineLayer(
                    polylines: [
                      if (showRoutePolyline) ...[
                        if (!_isSimulating &&
                            _snappedOffRouteLocation != null &&
                            _recordedSnappedPath.length >= 2)
                          Polyline(
                            points: _recordedSnappedPath,
                            strokeWidth: 6.5,
                            color: const Color(0xFF94A3B8),
                            borderStrokeWidth: 1.5,
                            borderColor: const Color(0xFF64748B),
                          )
                        else if (progress.completedPoints.length >= 2)
                          Polyline(
                            points: progress.completedPoints,
                            strokeWidth: 6.5,
                            color: const Color(0xFF94A3B8),
                            borderStrokeWidth: 1.5,
                            borderColor: const Color(0xFF64748B),
                          ),
                        if (progress.remainingPoints.length >= 2)
                          Polyline(
                            points: progress.remainingPoints,
                            strokeWidth: 7.5,
                            color: const Color(0xFF4F46E5),
                            borderStrokeWidth: 2.5,
                            borderColor: const Color(0xFF312E81),
                          ),
                      ],
                    ],
                  ),
                  MarkerLayer(
                    markers: [
                      for (final z in visibleZones)
                        Marker(
                          point: LatLng(z.lat, z.lng),
                          width: 66,
                          height: 30,
                          child: Center(
                            child: SpeedZonePinMarker(
                              limitKmh: z.limitKmh,
                              zoneType: z.zoneType,
                              isHighlighted: progress.upcomingSpeedZone !=
                                      null &&
                                  haversineMeters(
                                        z.lat,
                                        z.lng,
                                        progress.upcomingSpeedZone!.lat,
                                        progress.upcomingSpeedZone!.lng,
                                      ) <
                                      50.0,
                            ),
                          ),
                        ),
                      if (_isSimulationMode || _liveStartLocation != null)
                        Marker(
                          point: _isSimulationMode
                              ? LatLng(
                                  _activeRoute.waypoints.first.lat,
                                  _activeRoute.waypoints.first.lng,
                                )
                              : _liveStartLocation!,
                          width: 140,
                          height: 50,
                          alignment: Alignment.topCenter,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: StartRouteMarker(
                              label: _isSimulationMode
                                  ? progress.startLabel
                                  : _liveStartLabel,
                            ),
                          ),
                        ),
                      Marker(
                        point: LatLng(
                          _activeRoute.waypoints.last.lat,
                          _activeRoute.waypoints.last.lng,
                        ),
                        width: 148,
                        height: 58,
                        alignment: Alignment.topCenter,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: EndpointRouteMarker(label: progress.endLabel),
                        ),
                      ),
                      if (_isSimulationMode && showNextPill)
                        Marker(
                          point: LatLng(
                            progress.nextWaypoint.lat,
                            progress.nextWaypoint.lng,
                          ),
                          width: 168,
                          height: 32,
                          alignment: Alignment.topCenter,
                          child: Center(
                            child: MapRoadPillBadge(
                              text: progress.nextWaypoint.roadName,
                              isUpcoming: true,
                            ),
                          ),
                        ),
                      if (showLiveMarker) ...[
                        Marker(
                          point: _currentLocation,
                          width: 170,
                          height: 36,
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Center(
                              child: MapRoadPillBadge(text: _currentRoadName),
                            ),
                          ),
                        ),
                        Marker(
                          point: _currentLocation,
                          width: 52,
                          height: 52,
                          child: LiveBusChevronMarker(
                            headingDeg: _currentHeadingDeg,
                            isOverspeed: isOverspeed,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            // Layer 2: Top Navigation Banner + Floating Status Pills
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TopNavigationBanner(
                    bus: bus,
                    turnDirection: progress.nextTurnDirection,
                    distanceToNextMeters: progress.distanceToNextWaypointMeters,
                    roadName: _currentRoadName,
                    nextWaypointName: progress.nextWaypoint.name,
                    isDemoMode: _isDemoMode,
                    isSimulating: _isSimulating || _isSimulationMode,
                    onBack: () => Navigator.pop(context),
                    onSwitchBus: () => Navigator.pop(context),
                    onToggleSimulationMode: () =>
                        _setSimulationMode(!_isSimulationMode),
                  ),
                  if (!_hasLocationPermission) _buildPermissionPill(),
                  if (!_isDemoMode && _gpsStatusText != null)
                    _buildGpsStatusPill(),
                ],
              ),
            ),

            // Layer 3: Right-Side Map Action Buttons
            Positioned(
              right: 14,
              top: topInset + 132,
              child: MapActionButtons(
                isFollowingBus: _followBus,
                isMuted: _feedbackService.isMuted,
                isSimulating: _isSimulating && !_isSimPaused,
                onFitRoute: () => _fitFullRoute(progress),
                onRecenter: () {
                  setState(() => _followBus = true);
                  _safeMoveMap(_currentLocation, 16.0);
                  if (!_isDemoMode) {
                    _checkPermissionsAndStartGPS();
                  }
                },
                onToggleMute: () {
                  setState(() {
                    _feedbackService.toggleMute();
                  });
                },
                onOpenControls: () => _showDemoAndSimSheet(context),
              ),
            ),

            // Layer 4: Bottom-Left Speedometer HUD + Bottom Trip Progress Sheet
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 14, bottom: 12),
                      child: FloatingSpeedHud(
                        currentSpeedKmh: _currentSpeedKmh,
                        speedLimitKmh: _currentLimitKmh,
                        complianceState: _complianceState,
                        severity: _currentSeverity,
                        isOverspeedAlert: _isOverspeedAlertActive,
                        onSpeedLimitTap: () => _showDemoAndSimSheet(context),
                      ),
                    ),
                  ),
                  TripProgressAlertSheet(
                    progress: progress,
                    currentSpeedKmh: _currentSpeedKmh,
                    speedLimitKmh: _currentLimitKmh,
                    complianceState: _complianceState,
                    severity: _currentSeverity,
                    isOverspeedAlert: _isOverspeedAlertActive,
                    resolvedLimit: _resolvedLimit,
                    violationsCount: _violationsThisTrip,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionPill() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Material(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(14),
        elevation: 3,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              const Icon(
                Icons.location_off_rounded,
                color: Color(0xFFDC2626),
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _permissionErrorText ??
                      'Location unavailable. Grant permission or run Simulator.',
                  style: const TextStyle(
                    color: Color(0xFF7F1D1D),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _setSimulationMode(true),
                child: const Text('Simulate'),
              ),
              TextButton(
                onPressed: _checkPermissionsAndStartGPS,
                child: const Text('Retry'),
              ),
              if (!kIsWeb)
                TextButton(
                  onPressed: () => Geolocator.openAppSettings(),
                  child: const Text('Settings'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGpsStatusPill() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 68, 0),
      child: Material(
        color: const Color(0xFF1E2229).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(14),
        elevation: 3,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _showDemoAndSimSheet(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Icon(
                  Icons.gps_not_fixed_rounded,
                  color: Color(0xFFFBBF24),
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _gpsStatusText!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF38BDF8),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _setSimulationMode(true),
                  child: const Text(
                    'Simulate',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showDemoAndSimSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return ValueListenableBuilder<int>(
          valueListenable: _controlsSheetTick,
          builder: (_, _, _) {
            return StatefulBuilder(
              builder: (context, setModalState) {
                void refreshBoth(VoidCallback fn) {
                  setState(fn);
                  setModalState(() {});
                }

                return DraggableScrollableSheet(
                  expand: false,
                  initialChildSize: 0.72,
                  minChildSize: 0.45,
                  maxChildSize: 0.9,
                  builder: (_, scrollController) {
                    return ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            margin: const EdgeInsets.only(bottom: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE2E8F0),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            const Icon(
                              Icons.route_rounded,
                              color: Color(0xFF4F46E5),
                            ),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Route Simulation & Demo Controls',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => Navigator.pop(sheetContext),
                            ),
                          ],
                        ),
                        const Divider(height: 20),

                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Simulation Mode',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          subtitle: const Text(
                            'OFF: routes from live GPS to destination • ON: simulated bus trace',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _isSimulationMode,
                          onChanged: (val) {
                            _setSimulationMode(val);
                            setModalState(() {});
                          },
                        ),
                        const Divider(height: 16),

                        // Route Simulator Section
                        Text(
                          _isSimulationMode
                              ? 'Simulated Route'
                              : 'Destination Route',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final route in demoRoutes)
                              ChoiceChip(
                                label: Text(route.name),
                                selected: _activeRoute.name == route.name,
                                onSelected: (selected) {
                                  if (selected) {
                                    _selectRoute(route);
                                    setModalState(() {});
                                  }
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Driver Profile & Playback Speed',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final profile in DriverProfile.all)
                              ChoiceChip(
                                label: Text(
                                  profile.name[0].toUpperCase() +
                                      profile.name.substring(1),
                                ),
                                selected: _simProfile == profile,
                                onSelected: (selected) {
                                  if (selected) {
                                    refreshBoth(() => _simProfile = profile);
                                  }
                                },
                              ),
                            for (final factor in const [5.0, 15.0, 30.0])
                              ChoiceChip(
                                label: Text('${factor.toInt()}x'),
                                selected: _simSpeedFactor == factor,
                                onSelected: (selected) {
                                  if (selected) {
                                    refreshBoth(() => _simSpeedFactor = factor);
                                  }
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF4F46E5),
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 13),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: Icon(
                                  (_isSimulating && !_isSimPaused)
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                ),
                                label: Text(
                                  (_isSimulating && !_isSimPaused)
                                      ? 'Pause Simulation'
                                      : (_isSimPaused
                                          ? 'Resume Simulation'
                                          : 'Simulate Route'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onPressed: () {
                                  _pauseOrResumeSimulation();
                                  setModalState(() {});
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF334155),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              icon: const Icon(Icons.stop_rounded),
                              label: const Text('Reset'),
                              onPressed: () {
                                _stopRouteSimulation();
                                setModalState(() {});
                              },
                            ),
                          ],
                        ),
                        const Divider(height: 28),

                        // Manual Demo Override Controls
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Manual Demo Mode (Disable Live GPS)',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          value: _isDemoMode,
                          onChanged: (val) {
                            if (!val) {
                              _setSimulationMode(false);
                              setModalState(() {});
                            } else {
                              refreshBoth(() {
                                _isDemoMode = true;
                                _positionStream?.cancel();
                                _gpsFilter.reset();
                              });
                            }
                          },
                        ),
                        if (_isDemoMode) ...[
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Manual Speed Override',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF334155),
                                ),
                              ),
                              Text(
                                '${_currentSpeedKmh.round()} km/h',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF4F46E5),
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: _currentSpeedKmh.clamp(0.0, 120.0),
                            min: 0,
                            max: 120,
                            divisions: 120,
                            label: _currentSpeedKmh.round().toString(),
                            onChanged: (val) {
                              final busType = ActiveBusSessionController
                                      .instance.activeBus?.busType ??
                                  BusType.express;
                              final resolved = _resolver.resolve(
                                busType: busType,
                                lat: _currentLocation.latitude,
                                lng: _currentLocation.longitude,
                                roadData: _lastRoadData,
                                manualOverrideKmh: _manualLimitOverride,
                              );
                              refreshBoth(() {
                                _currentSpeedKmh = val;
                              });
                              _evaluateCompliance(
                                lat: _currentLocation.latitude,
                                lng: _currentLocation.longitude,
                                speedKmh: val,
                                resolved: resolved,
                                skipSmoothing: true,
                                suppressAudio: true,
                              );
                            },
                            onChangeEnd: (val) {
                              final busType = ActiveBusSessionController
                                      .instance.activeBus?.busType ??
                                  BusType.express;
                              final resolved = _resolver.resolve(
                                busType: busType,
                                lat: _currentLocation.latitude,
                                lng: _currentLocation.longitude,
                                roadData: _lastRoadData,
                                manualOverrideKmh: _manualLimitOverride,
                              );
                              _evaluateCompliance(
                                lat: _currentLocation.latitude,
                                lng: _currentLocation.longitude,
                                speedKmh: val,
                                resolved: resolved,
                                skipSmoothing: true,
                              );
                            },
                          ),
                        ],
                        const SizedBox(height: 8),
                        const Text(
                          'Quick Road Scenarios',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              label: const Text('Expressway 110'),
                              onPressed: () {
                                _applyDemoScenario(
                                  lat: 3.0587,
                                  lng: 101.7034,
                                  roadData: RoadData(
                                    name: 'PLUS North-South Expy',
                                    highway: 'motorway',
                                    maxspeedKmh: 110,
                                    isOneway: true,
                                    fetchedAt: DateTime.now(),
                                    queryLat: 3.0587,
                                    queryLng: 101.7034,
                                  ),
                                );
                                setModalState(() {});
                              },
                            ),
                            ActionChip(
                              label: const Text('School Zone'),
                              onPressed: () {
                                _applyDemoScenario(
                                  lat: 5.4024,
                                  lng: 100.3046,
                                  now: DateTime(2026, 12, 7, 7, 30),
                                  roadData: RoadData(
                                    name: 'Jalan Masjid Negeri',
                                    highway: 'primary',
                                    maxspeedKmh: 70,
                                    nearbyPois: const [
                                      OsmPoi(
                                        id: 'demo_school',
                                        name: 'SMK Penang Free',
                                        amenity: 'school',
                                        lat: 5.4024,
                                        lng: 100.3046,
                                      ),
                                    ],
                                    fetchedAt: DateTime.now(),
                                    queryLat: 5.4024,
                                    queryLng: 100.3046,
                                  ),
                                );
                                setModalState(() {});
                              },
                            ),
                            ActionChip(
                              label: const Text('Hospital Zone'),
                              onPressed: () {
                                _applyDemoScenario(
                                  lat: 3.1715,
                                  lng: 101.7010,
                                  roadData: RoadData(
                                    name: 'Jalan Pahang',
                                    highway: 'primary',
                                    maxspeedKmh: 70,
                                    fetchedAt: DateTime.now(),
                                    queryLat: 3.1715,
                                    queryLng: 101.7010,
                                  ),
                                );
                                setModalState(() {});
                              },
                            ),
                            ActionChip(
                              label: const Text('Unmapped Urban'),
                              onPressed: () {
                                _applyDemoScenario(
                                  lat: 3.1478,
                                  lng: 101.7117,
                                  roadData: RoadData(
                                    name: 'Jalan Bukit Bintang',
                                    highway: 'tertiary',
                                    isLit: true,
                                    hasSidewalk: true,
                                    inUrbanLanduse: true,
                                    nearbyCrossingCount: 3,
                                    fetchedAt: DateTime.now(),
                                    queryLat: 3.1478,
                                    queryLng: 101.7117,
                                  ),
                                );
                                setModalState(() {});
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Override Speed Limit (km/h)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              label: const Text('Auto'),
                              selected: _manualLimitOverride == null,
                              onSelected: (val) {
                                if (val) {
                                  _manualLimitOverride = null;
                                  final busType = ActiveBusSessionController
                                          .instance.activeBus?.busType ??
                                      BusType.express;
                                  _recomputeResolvedLimit(busType);
                                  setModalState(() {});
                                }
                              },
                            ),
                            ...[30.0, 50.0, 60.0, 70.0, 80.0, 90.0].map((limit) {
                              return ChoiceChip(
                                label: Text(limit.toStringAsFixed(0)),
                                selected: _manualLimitOverride == limit,
                                onSelected: (val) {
                                  if (val) {
                                    _manualLimitOverride = limit;
                                    final busType = ActiveBusSessionController
                                            .instance.activeBus?.busType ??
                                        BusType.express;
                                    final resolved = _resolver.resolve(
                                      busType: busType,
                                      lat: _currentLocation.latitude,
                                      lng: _currentLocation.longitude,
                                      roadData: _lastRoadData,
                                      manualOverrideKmh: _manualLimitOverride,
                                    );
                                    _evaluateCompliance(
                                      lat: _currentLocation.latitude,
                                      lng: _currentLocation.longitude,
                                      speedKmh: _currentSpeedKmh,
                                      resolved: resolved,
                                      skipSmoothing: true,
                                    );
                                    setModalState(() {});
                                  }
                                },
                              );
                            }),
                          ],
                        ),
                      ],
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  void _applyDemoScenario({
    required double lat,
    required double lng,
    required RoadData roadData,
    DateTime? now,
  }) {
    _positionStream?.cancel();
    _simSubscription?.cancel();
    _gpsFilter.reset();
    final busType =
        ActiveBusSessionController.instance.activeBus?.busType ?? BusType.express;
    final target = LatLng(lat, lng);
    _safeMoveMap(target, 16.0);

    setState(() {
      _isDemoMode = true;
      _isSimulating = false;
      _isSimPaused = false;
      _gpsStatusText = null;
      _manualLimitOverride = null;
      _currentLocation = target;
      _lastRoadData = roadData;
    });

    final resolved = _resolver.resolve(
      busType: busType,
      lat: lat,
      lng: lng,
      roadData: roadData,
      now: now,
    );

    _evaluateCompliance(
      lat: lat,
      lng: lng,
      speedKmh: _currentSpeedKmh,
      resolved: resolved,
      skipSmoothing: true,
    );
  }
}

class _ZoneOverlayData {
  final double lat;
  final double lng;
  final double radiusMeters;
  final double limitKmh;
  final ZoneType? zoneType;

  const _ZoneOverlayData({
    required this.lat,
    required this.lng,
    required this.radiusMeters,
    required this.limitKmh,
    this.zoneType,
  });
}

class _DemoChip extends StatelessWidget {
  final String plate;

  const _DemoChip({required this.plate});

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(plate),
      labelStyle: const TextStyle(
        fontWeight: FontWeight.w700,
        color: Color(0xFF1F6E5C),
      ),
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
