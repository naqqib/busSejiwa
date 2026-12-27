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
import 'active_bus_session_controller.dart';
import 'alert_feedback_service.dart';
import 'demo_bus_presets.dart';
import 'demo_simulation_session_controller.dart';
import 'destination_resolver.dart';
import 'gps_speed_filter.dart';
import 'local_zone_repository.dart';
import '../rating/rating_service.dart';
import 'overpass_service.dart';
import 'speed_alert_repository.dart';
import 'speed_compliance_tracker.dart';
import 'speed_limit_resolver.dart';
import 'speed_zone.dart';
import 'widgets/live_speed_hud_widgets.dart';

class LiveSpeedScreen extends StatefulWidget {
  const LiveSpeedScreen({super.key, this.isActive = true});

  final bool isActive;

  @override
  State<LiveSpeedScreen> createState() => _LiveSpeedScreenState();
}

class _LiveSpeedScreenState extends State<LiveSpeedScreen>
    with WidgetsBindingObserver {
  // Backdrop center used only while waiting for the first real GPS fix.
  // No marker is rendered until a real GPS position is acquired.
  static const LatLng _defaultMapBackdropCenter = LatLng(3.1390, 101.6869);

  final AlertFeedbackService _feedbackService = AlertFeedbackService.instance;
  final OverpassService _overpassService = OverpassService();
  final SpeedAlertRepository _repository = SpeedAlertRepository();
  final LocalZoneRepository _zoneRepository = LocalZoneRepository();
  late final SpeedLimitResolver _resolver = SpeedLimitResolver(
    zoneRepository: _zoneRepository,
  );
  final SpeedComplianceTracker _complianceTracker = SpeedComplianceTracker(
    maxGpsAccuracyM: 60.0,
  );
  final GpsSpeedFilter _gpsFilter = GpsSpeedFilter(
    maxAccuracyMeters: 60.0,
  );
  final DestinationResolver _destinationResolver = DestinationResolver();
  final DemoSimulationSessionController _demoSession =
      DemoSimulationSessionController.instance;
  final ValueNotifier<int> _controlsSheetTick = ValueNotifier<int>(0);
  final MapController _mapController = MapController();

  StreamSubscription<Position>? _positionStream;
  Timer? _fusedFallbackTimer;
  Timer? _tripTickTimer;

  bool _isDemoMode = false;
  bool _followBus = true;
  bool _isOverspeedAlertActive = false;
  double _currentSpeedKmh = 0.0;
  double _currentLimitKmh = 60.0;
  double _currentHeadingDeg = 0.0;
  String _currentRoadName = 'Searching for road...';
  Severity? _currentSeverity;
  ComplianceState _complianceState = ComplianceState.normal;
  LatLng? _currentLocation;
  DestinationPin? _destinationPin;
  int _destinationResolveGeneration = 0;

  RoadData? _lastRoadData;
  String? _lastValidRoadName;
  LatLng? _lastValidRoadPoint;
  ResolvedSpeedLimit? _resolvedLimit;
  double? _manualLimitOverride;
  String? _activeBusId;
  DateTime? _lastProgressSyncAt;
  DateTime? _tripStartedAt;
  Duration _tripDuration = Duration.zero;

  String? _currentTripId;
  int _violationsThisTrip = 0;
  double? _liveScore; // bus score, updates during the ride
  double? _startScore; // bus score when this ride started
  bool _rideCountsNow = false; // ride passed 1.5 min + 1 km
  final List<int> _alertDelaysMs = []; // GPS fix -> alert shown (latency)
  bool _isMapReady = false;
  bool _hasGpsFix = false;
  bool _receivedLiveStreamFix = false;
  bool _usingLocationManagerFallback = false;
  GpsTrackingStatus _gpsStatus = GpsTrackingStatus.searching;
  LocationPermission? _lastPermission;
  String? _gpsErrorMessage;
  String? _gpsDetailNote;
  double? _lastAccuracyM;
  bool _usedFallbackSpeed = false;
  int _gpsSessionId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ActiveBusSessionController.instance.addListener(_onActiveBusChanged);
    _demoSession.addListener(_onDemoSessionChanged);
    _startTripTickTimer();

    if (widget.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isActive) {
          _activateMonitor();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant LiveSpeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _activateMonitor();
    } else if (oldWidget.isActive && !widget.isActive) {
      _deactivateLiveGps();
    }
  }

  void _activateMonitor() {
    if (!mounted || !widget.isActive) return;
    _demoSession.attachAlertFeedback(_feedbackService);
    unawaited(_feedbackService.requestPermission());

    ActiveBusSessionController.instance.init().then((_) {
      if (!mounted || !widget.isActive) return;
      final bus = ActiveBusSessionController.instance.activeBus;
      if (bus != null && _demoSession.isDemoActiveForBus(bus.id)) {
        setState(() {
          _isDemoMode = true;
          _activeBusId = bus.id;
          _gpsStatus = GpsTrackingStatus.demoMode;
        });
        if (_demoSession.currentLocation != null) {
          _safeMoveMap(_demoSession.currentLocation!, 16.0);
        }
        return;
      }
      final busChanged = bus != null && _activeBusId != bus.id;
      _startTrip();
      if (bus != null &&
          !busChanged &&
          !_isDemoMode &&
          _positionStream == null) {
        _checkPermissionsAndStartGPS();
      }
    });
  }

  void _deactivateLiveGps() {
    _demoSession.detachAlertFeedback(_feedbackService);
    _fusedFallbackTimer?.cancel();
    _fusedFallbackTimer = null;
    _positionStream?.cancel();
    _positionStream = null;
    _gpsSessionId++;
    if (!_isDemoMode) {
      _feedbackService.stop();
    }
  }

  void _onDemoSessionChanged() {
    if (!mounted) return;
    setState(() {});
    _controlsSheetTick.value++;
    if (widget.isActive &&
        _isDemoMode &&
        _followBus &&
        _demoSession.currentLocation != null) {
      _safeMoveMap(_demoSession.currentLocation!, 16.0);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.isActive &&
        !_isDemoMode &&
        ActiveBusSessionController.instance.activeBus != null &&
        (_gpsStatus == GpsTrackingStatus.locationDisabled ||
            _gpsStatus == GpsTrackingStatus.permissionRequired)) {
      _checkPermissionsAndStartGPS();
    }
  }

  void _onActiveBusChanged() {
    if (!mounted || !widget.isActive) return;
    _startTrip();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ActiveBusSessionController.instance.removeListener(_onActiveBusChanged);
    _demoSession.removeListener(_onDemoSessionChanged);
    _demoSession.detachAlertFeedback(_feedbackService);
    _tripTickTimer?.cancel();
    _fusedFallbackTimer?.cancel();
    _positionStream?.cancel();
    _controlsSheetTick.dispose();

    // Keep persistent Demo Mode running across Back navigation; only flush Live GPS trips.
    if (!_isDemoMode) {
      final pending = _complianceTracker.flush(DateTime.now());
      if (pending != null) {
        _logCompletedEpisode(pending, updateUi: false);
      }
      if (_currentTripId != null) {
        _repository.completeTrip(
          _currentTripId!,
          distanceKm: _complianceTracker.distanceKm,
          maxSpeedKmh: _complianceTracker.maxSpeedKmh,
          violationCount: _complianceTracker.violationCount,
          harshEventCount: _complianceTracker.harshEventCount,
        ).then((_) {
          // trip saved, update the bus rating (naqqib)
          final busId = _activeBusId;
          if (busId != null && !_demoSession.hasSessionRatingFor(busId)) {
            RatingService().refreshRating(busId);
          }
        });
      }
      _feedbackService.stop();
    }
    super.dispose();
  }

  void _startTripTickTimer() {
    _tripTickTimer?.cancel();
    _tripTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !widget.isActive) return;
      final now = DateTime.now();

      // speeding in the first minutes only counts once the ride is 1.5 min + 1 km.
      // checked every second (not on gps) so it works even if the bus stopped
      final started = _tripStartedAt;
      if (!_isDemoMode &&
          !_rideCountsNow &&
          _currentTripId != null &&
          _violationsThisTrip > 0 &&
          started != null &&
          now.difference(started) >= const Duration(seconds: 90) &&
          _complianceTracker.distanceKm >= 1) {
        _rideCountsNow = true;
        unawaited(_refreshLiveScore());
      }

      var decayed = false;
      if (!_isDemoMode) {
        decayed = _gpsFilter.decayIfStationary(now);
      }

      if (decayed) {
        final busType =
            ActiveBusSessionController.instance.activeBus?.busType ??
                BusType.express;
        final loc = _currentLocation;
        final resolved = _resolvedLimit ??
            (loc != null
                ? _resolver.resolve(
                    busType: busType,
                    lat: loc.latitude,
                    lng: loc.longitude,
                    roadData: _lastRoadData,
                    manualOverrideKmh: _manualLimitOverride,
                  )
                : null);

        if (loc != null && resolved != null) {
          _evaluateCompliance(
            lat: loc.latitude,
            lng: loc.longitude,
            speedKmh: 0.0,
            accuracyM: _lastAccuracyM ?? 5.0,
            resolved: resolved,
            skipSmoothing: true,
            suppressAudio: true,
            timestamp: now,
          );
        }
      }

      setState(() {
        if (decayed) {
          _currentSpeedKmh = 0.0;
        }
        if (!_isDemoMode && _tripStartedAt != null) {
          _tripDuration = now.difference(_tripStartedAt!);
        }
      });
    });
  }

  Future<void> _startTrip() async {
    final bus = ActiveBusSessionController.instance.activeBus;
    final user = AuthService().currentUser;
    if (bus == null) return;

    if (_demoSession.isDemoActiveForBus(bus.id)) {
      if (!_isDemoMode && mounted) {
        setState(() {
          _isDemoMode = true;
          _activeBusId = bus.id;
          _gpsStatus = GpsTrackingStatus.demoMode;
        });
      }
      return;
    }

    if (_activeBusId != bus.id) {
      final prevBusId = _activeBusId;
      final prevTripId = _currentTripId;
      if (prevBusId != null && prevTripId != null) {
        final pending = _complianceTracker.flush(DateTime.now());
        if (pending != null) {
          _logCompletedEpisode(pending, updateUi: false);
        }
        _currentTripId = null;
        if (!_isDemoMode) {
          _repository
              .completeTrip(
            prevTripId,
            distanceKm: _complianceTracker.distanceKm,
            maxSpeedKmh: _complianceTracker.maxSpeedKmh,
            violationCount: _complianceTracker.violationCount,
            harshEventCount: _complianceTracker.harshEventCount,
          )
              .then((_) {
            if (!_demoSession.hasSessionRatingFor(prevBusId)) {
              RatingService().refreshRating(prevBusId);
            }
          });
        }
      }

      setState(() {
        _activeBusId = bus.id;
        _tripStartedAt = DateTime.now();
        _tripDuration = Duration.zero;
        _lastProgressSyncAt = null;
        _violationsThisTrip = 0;
        if (!_hasGpsFix && !_isDemoMode) {
          _currentRoadName = 'Searching for road...';
        }
      });
      _complianceTracker.reset();
      _gpsFilter.reset();
      _overpassService.resetMatching(); // new trip, forget old road path
      _loadStartScore(bus.id);
      _isOverspeedAlertActive = false;
      _recomputeResolvedLimit(bus.busType);
      unawaited(
        _loadDestinationForBus(bus).then((_) {
          if (mounted && _isDemoMode) {
            _startRoadSimulation();
          }
        }),
      );
      if (!_isDemoMode && _positionStream == null) {
        _checkPermissionsAndStartGPS();
      }
    }

    if (!_isDemoMode && user != null && _currentTripId == null) {
      _currentTripId = await _repository.startTrip(bus.id, user.uid);
    }
  }

  // score at the start of the ride, so the sheet can show how much it dropped
  void _loadStartScore(String busId) {
    _liveScore = null;
    _startScore = null;
    _rideCountsNow = false;
    FirestoreService().getRating(busId).then((r) {
      if (!mounted || _activeBusId != busId) return;
      setState(() {
        _startScore = r?.score;
        _liveScore = r?.score;
      });
    }).catchError((_) {});
  }

  // recalc the bus score with the ride so far (bus still moving)
  Future<void> _refreshLiveScore() async {
    final busId = _activeBusId;
    final tripId = _currentTripId;
    final started = _tripStartedAt;
    final user = AuthService().currentUser;
    if (_isDemoMode || busId == null || tripId == null || started == null ||
        user == null) {
      return;
    }
    try {
      final r = await RatingService().refreshRatingLive(
        busId: busId,
        tripId: tripId,
        userId: user.uid,
        startedAt: started,
        distanceKm: _complianceTracker.distanceKm,
      );
      if (!mounted || r.notRated || _activeBusId != busId) return;
      setState(() => _liveScore = r.score);
    } catch (e) {
      debugPrint('live score failed: $e');
    }
  }

  // passenger got off: save the trip and update the bus score right away
  // (before this the trip only ended when the app closed or the bus changed)
  Future<void> _endTrip() async {
    final tripId = _currentTripId;
    final busId = _activeBusId;
    if (tripId == null || busId == null || _isDemoMode) return;
    final pending = _complianceTracker.flush(DateTime.now());
    if (pending != null) {
      _logCompletedEpisode(pending, updateUi: false);
    }
    _currentTripId = null;
    // same minimum as the rating (1.5 min and 1 km), shorter rides dont count
    final rideTime = DateTime.now().difference(_tripStartedAt ?? DateTime.now());
    final tooShort = rideTime < const Duration(seconds: 90) ||
        _complianceTracker.distanceKm < 1;
    try {
      await _repository.completeTrip(
        tripId,
        distanceKm: _complianceTracker.distanceKm,
        maxSpeedKmh: _complianceTracker.maxSpeedKmh,
        violationCount: _complianceTracker.violationCount,
        harshEventCount: _complianceTracker.harshEventCount,
      );
      final result = await RatingService().refreshRating(busId);
      if (!mounted) return;
      if (!result.notRated) setState(() => _liveScore = result.score);
      final msg = tooShort || result.notRated
          ? 'Trip saved, but too short to count (need 1.5 min and 1 km).'
          : 'Trip saved. Bus score is now ${result.score.toStringAsFixed(0)}.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not save trip: $e')));
    }
    _complianceTracker.reset();
    if (mounted) {
      setState(() {
        _tripStartedAt = null;
        _tripDuration = Duration.zero;
        _violationsThisTrip = 0;
        _isOverspeedAlertActive = false;
      });
    }
    _feedbackService.stop();
  }

  // same bus, new ride
  Future<void> _startNewTrip() async {
    if (_isDemoMode || _currentTripId != null) return;
    _activeBusId = null; // so _startTrip resets everything
    await _startTrip();
    if (mounted) setState(() {});
  }

  Future<void> _loadDestinationForBus(Bus bus) async {
    final gen = ++_destinationResolveGeneration;
    setState(() => _destinationPin = null);

    final pin = await _destinationResolver.resolveForRoute(
      bus.route,
      nearLat: _currentLocation?.latitude,
      nearLng: _currentLocation?.longitude,
    );
    if (!mounted || gen != _destinationResolveGeneration) return;
    setState(() => _destinationPin = pin);
  }

  String _resolveDisplayRoadName(String candidateName) {
    if (candidateName.isNotEmpty && candidateName != 'Unknown Road') {
      _lastValidRoadName = candidateName;
      _lastValidRoadPoint = _currentLocation;
      return candidateName;
    }

    final loc = _currentLocation;
    if (loc != null &&
        _lastValidRoadName != null &&
        _lastValidRoadPoint != null) {
      final dist = haversineMeters(
        loc.latitude,
        loc.longitude,
        _lastValidRoadPoint!.latitude,
        _lastValidRoadPoint!.longitude,
      );
      if (dist <= 500.0) {
        return _lastValidRoadName!;
      }
    }

    if (!_hasGpsFix && loc == null && !_isDemoMode) {
      return 'Searching for road...';
    }
    return 'Local Road';
  }

  void _recomputeResolvedLimit(BusType busType) {
    final loc = _currentLocation;
    if (loc == null && _manualLimitOverride == null && _lastRoadData == null) {
      final fallback = _resolver.resolve(
        busType: busType,
        lat: _defaultMapBackdropCenter.latitude,
        lng: _defaultMapBackdropCenter.longitude,
      );
      if (!mounted) return;
      setState(() {
        _resolvedLimit = fallback;
        _currentLimitKmh = fallback.effectiveLimitKmh;
      });
      return;
    }

    final resolved = _resolver.resolve(
      busType: busType,
      lat: (loc ?? _defaultMapBackdropCenter).latitude,
      lng: (loc ?? _defaultMapBackdropCenter).longitude,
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
    if (!mounted ||
        !widget.isActive ||
        _isDemoMode ||
        ActiveBusSessionController.instance.activeBus == null) {
      return;
    }
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (!mounted || _isDemoMode) return;
        setState(() {
          _gpsStatus = GpsTrackingStatus.locationDisabled;
          _gpsErrorMessage =
              'Location services are disabled. Turn on GPS to track live speed.';
        });
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (kIsWeb && permission == LocationPermission.deniedForever) {
          // geolocator_web can report deniedForever after a prompt timeout even
          // when the browser actually granted access.
          final rechecked = await Geolocator.checkPermission();
          if (rechecked == LocationPermission.whileInUse ||
              rechecked == LocationPermission.always) {
            permission = rechecked;
          }
        }
      }

      if (permission == LocationPermission.denied) {
        if (!mounted || _isDemoMode) return;
        setState(() {
          _gpsStatus = GpsTrackingStatus.permissionRequired;
          _lastPermission = LocationPermission.denied;
          _gpsErrorMessage = kIsWeb
              ? 'Browser location permission is required for live GPS tracking.'
              : 'Location permission is required for live GPS speed tracking.';
        });
        return;
      }

      if (permission == LocationPermission.deniedForever) {
        if (!mounted || _isDemoMode) return;
        setState(() {
          _gpsStatus = GpsTrackingStatus.permissionRequired;
          _lastPermission = LocationPermission.deniedForever;
          _gpsErrorMessage = kIsWeb
              ? 'Browser location is blocked. Allow Location access in site settings and retry.'
              : 'Location permission is permanently denied. Enable it in App Settings.';
        });
        return;
      }

      if (!mounted || _isDemoMode) return;
      setState(() {
        _lastPermission = permission;
        _gpsStatus =
            _hasGpsFix ? GpsTrackingStatus.active : GpsTrackingStatus.searching;
        _gpsErrorMessage = null;
      });
      await _startRealGPSStream();
    } catch (e) {
      debugPrint('Permission check failed: $e');
      if (!mounted || _isDemoMode) return;
      setState(() {
        _gpsStatus = GpsTrackingStatus.permissionRequired;
        _gpsErrorMessage = 'Unable to access GPS on this device ($e).';
      });
    }
  }

  void _safeMoveMap(LatLng target, [double zoom = 16.0]) {
    if (!_isMapReady) return;
    try {
      _mapController.move(target, zoom);
    } catch (_) {}
  }

  LocationSettings _buildLocationSettings({
    bool forceLocationManager = false,
    Duration? timeLimit,
  }) {
    if (kIsWeb) {
      return WebSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        maximumAge: const Duration(seconds: 5),
        timeLimit: timeLimit,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
        forceLocationManager: forceLocationManager,
        timeLimit: timeLimit,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: 0,
        timeLimit: timeLimit,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
      timeLimit: timeLimit,
    );
  }

  Future<void> _startRealGPSStream({bool forceLocationManager = false}) async {
    final sessionId = ++_gpsSessionId;
    await _positionStream?.cancel();
    _positionStream = null;
    _fusedFallbackTimer?.cancel();
    _fusedFallbackTimer = null;

    if (!mounted || _isDemoMode) return;

    setState(() {
      _receivedLiveStreamFix = false;
      _usingLocationManagerFallback = forceLocationManager;
      _gpsStatus =
          _hasGpsFix ? GpsTrackingStatus.active : GpsTrackingStatus.searching;
      _gpsErrorMessage = null;
      _gpsDetailNote = forceLocationManager
          ? 'LocationManager fallback'
          : 'Fused/Native GPS';
    });

    // 1. Start the continuous live stream immediately so emulator GPS injections
    //    and real-device fixes flow without waiting on a blocking initial fix.
    _positionStream = Geolocator.getPositionStream(
      locationSettings: _buildLocationSettings(
        forceLocationManager: forceLocationManager,
      ),
    ).listen(
      (Position position) {
        if (!mounted || _isDemoMode || sessionId != _gpsSessionId) return;
        _receivedLiveStreamFix = true;
        _fusedFallbackTimer?.cancel();
        _fusedFallbackTimer = null;
        _handleLivePosition(position);
      },
      onError: (Object error) {
        debugPrint('GPS stream error: $error');
        if (!mounted || _isDemoMode || sessionId != _gpsSessionId) return;
        if (!kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android &&
            !forceLocationManager) {
          _startRealGPSStream(forceLocationManager: true);
        } else if (!_hasGpsFix) {
          setState(() {
            _gpsStatus = GpsTrackingStatus.searching;
            _gpsDetailNote = 'Retrying GPS fix...';
          });
        }
      },
    );

    // 2. On Android, Fused Location Provider can stall on emulators using
    //    Extended Controls; fall back automatically after 9s if silent.
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        !forceLocationManager) {
      _fusedFallbackTimer = Timer(const Duration(seconds: 9), () {
        if (!mounted ||
            _isDemoMode ||
            sessionId != _gpsSessionId ||
            _receivedLiveStreamFix) {
          return;
        }
        debugPrint(
          'Fused Location Provider timed out waiting for fix; falling back to LocationManager.',
        );
        _startRealGPSStream(forceLocationManager: true);
      });
    }

    // 3. Concurrently show cached last-known position (for instant map center)
    //    and attempt a bounded getCurrentPosition() without blocking the UI.
    if (!kIsWeb) {
      unawaited(_tryPopulateLastKnownPosition(sessionId));
    }
    unawaited(
      _tryBoundedCurrentPosition(
        sessionId,
        forceLocationManager: forceLocationManager,
      ),
    );
  }

  Future<void> _tryPopulateLastKnownPosition(int sessionId) async {
    try {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown == null ||
          !mounted ||
          _isDemoMode ||
          sessionId != _gpsSessionId ||
          _receivedLiveStreamFix ||
          _hasGpsFix) {
        return;
      }
      _applyCachedLastKnownPosition(lastKnown);
    } catch (e) {
      debugPrint('Failed to read last known GPS position: $e');
    }
  }

  Future<void> _tryBoundedCurrentPosition(
    int sessionId, {
    required bool forceLocationManager,
  }) async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: _buildLocationSettings(
          forceLocationManager: forceLocationManager,
          timeLimit: const Duration(seconds: 6),
        ),
      );
      if (!mounted ||
          _isDemoMode ||
          sessionId != _gpsSessionId ||
          _receivedLiveStreamFix) {
        return;
      }
      _receivedLiveStreamFix = true;
      _fusedFallbackTimer?.cancel();
      _fusedFallbackTimer = null;
      await _handleLivePosition(pos);
    } catch (e) {
      debugPrint('Bounded getCurrentPosition did not complete: $e');
    }
  }

  void _applyCachedLastKnownPosition(Position lastKnown) {
    if (!lastKnown.latitude.isFinite || !lastKnown.longitude.isFinite) return;
    final target = LatLng(lastKnown.latitude, lastKnown.longitude);
    setState(() {
      _currentLocation ??= target;
      _lastAccuracyM ??= lastKnown.accuracy;
      if (lastKnown.heading.isFinite && lastKnown.heading >= 0) {
        _currentHeadingDeg = lastKnown.heading % 360.0;
      }
      _currentRoadName = 'Acquiring road...';
      _gpsDetailNote = 'Last known fix • Waiting for live stream';
    });
    if (_followBus) {
      _safeMoveMap(target, 15.5);
    }
    _refreshRoadContext(target);
  }

  Future<void> _refreshRoadContext(LatLng point) async {
    final roadData = await _overpassService.getRoadData(
      point.latitude,
      point.longitude,
      headingDeg: _currentHeadingDeg,
    );
    if (!mounted || _isDemoMode || roadData == null) return;
    _lastRoadData = roadData;
    final busType =
        ActiveBusSessionController.instance.activeBus?.busType ?? BusType.express;
    _recomputeResolvedLimit(busType);
  }

  String _buildGpsDetailNote() {
    final sourceLabel = _usingLocationManagerFallback
        ? 'LocationManager'
        : (kIsWeb ? 'Browser GPS' : 'Fused/Native GPS');
    final speedLabel = _usedFallbackSpeed ? 'Δpos speed' : 'Doppler speed';
    return '$sourceLabel • $speedLabel';
  }

  Future<void> _handleLivePosition(Position position) async {
    if (!mounted ||
        !widget.isActive ||
        _isDemoMode ||
        ActiveBusSessionController.instance.activeBus == null) {
      return;
    }
    if (!position.latitude.isFinite || !position.longitude.isFinite) return;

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
        final approxPoint = LatLng(position.latitude, position.longitude);
        setState(() {
          _lastAccuracyM = position.accuracy;
          _gpsDetailNote =
              'Weak GPS accuracy (±${position.accuracy.round()} m) • Speed paused';
        });
        if (_currentLocation == null &&
            position.accuracy.isFinite &&
            position.accuracy <= 250.0) {
          if (_followBus) {
            _safeMoveMap(approxPoint, 15.0);
          }
          if (_lastRoadData == null) {
            unawaited(_refreshRoadContext(approxPoint));
          }
        }
      }
      return;
    }

    final livePoint = LatLng(filtered.lat, filtered.lng);
    final resolvedHeading = filtered.headingDeg ?? _currentHeadingDeg;
    final busType =
        ActiveBusSessionController.instance.activeBus?.busType ?? BusType.express;

    if (mounted) {
      setState(() {
        _currentLocation = livePoint;
        _currentSpeedKmh = filtered.smoothedSpeedKmh;
        _currentHeadingDeg = resolvedHeading;
        _lastAccuracyM = filtered.accuracyM;
        _usedFallbackSpeed = filtered.usedFallbackSpeed;
        _hasGpsFix = true;
        _gpsStatus = GpsTrackingStatus.active;
        _gpsErrorMessage = null;
        _gpsDetailNote = _buildGpsDetailNote();
      });
    }
    if (_followBus) {
      _safeMoveMap(livePoint, 16.0);
    }

    final roadData = await _overpassService.getRoadData(
      livePoint.latitude,
      livePoint.longitude,
      headingDeg: resolvedHeading,
    );
    if (!mounted || _isDemoMode) return;

    if (roadData != null) {
      _lastRoadData = roadData;
    }

    final resolved = _resolver.resolve(
      busType: busType,
      lat: livePoint.latitude,
      lng: livePoint.longitude,
      roadData: _lastRoadData,
      manualOverrideKmh: _manualLimitOverride,
    );

    _evaluateCompliance(
      lat: livePoint.latitude,
      lng: livePoint.longitude,
      speedKmh: filtered.smoothedSpeedKmh,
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
        location: GeoPoint(livePoint.latitude, livePoint.longitude),
        speedKmh: filtered.smoothedSpeedKmh,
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

    final activeBus = ActiveBusSessionController.instance.activeBus;
    if (!suppressAudio &&
        widget.isActive &&
        activeBus != null &&
        update.alertToTrigger != null) {
      final plate = activeBus.plateNumber;
      // alert latency: time from the GPS fix to the alert (proposal outcome 2)
      final delayMs =
          DateTime.now().difference(timestamp ?? DateTime.now()).inMilliseconds;
      if (delayMs >= 0 && delayMs < 60000) _alertDelaysMs.add(delayMs);
      debugPrint('[LiveAlert] alert delay ${delayMs}ms');
      debugPrint(
        '[LiveAlert] Speed violation triggered: bus=$plate severity=${update.alertToTrigger} speed=${update.smoothedSpeedKmh.toStringAsFixed(1)} limit=${resolved.effectiveLimitKmh.toStringAsFixed(0)} muted=${_feedbackService.isMuted}',
      );
      unawaited(
        _feedbackService.triggerViolationAlert(
          severity: update.alertToTrigger!,
          busPlate: plate,
          speedKmh: update.smoothedSpeedKmh,
          limitKmh: resolved.effectiveLimitKmh,
          roadName: displayRoadName,
          zoneLabel: resolved.activeZoneLabel,
        ),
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
      roadClass: episode.roadClass,
    );

    await _repository.logViolation(violation);
    // take marks off now, while the bus is still moving
    if (updateUi) unawaited(_refreshLiveScore());
  }

  Future<LatLng> _resolveSimulationOrigin() async {
    if (_hasGpsFix && _currentLocation != null) {
      return _currentLocation!;
    }

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always) {
          try {
            final current = await Geolocator.getCurrentPosition(
              locationSettings: _buildLocationSettings(
                timeLimit: const Duration(seconds: 5),
              ),
            );
            return LatLng(current.latitude, current.longitude);
          } catch (_) {}
        }
      }

      if (!kIsWeb) {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null) {
          return LatLng(lastKnown.latitude, lastKnown.longitude);
        }
      }
    } catch (_) {}

    if (_isMapReady) {
      try {
        return _mapController.camera.center;
      } catch (_) {}
    }
    return _defaultMapBackdropCenter;
  }

  Future<void> _startRoadSimulation() async {
    final activeBus = ActiveBusSessionController.instance.activeBus;
    if (activeBus == null) return;

    _fusedFallbackTimer?.cancel();
    _fusedFallbackTimer = null;
    _positionStream?.cancel();
    _positionStream = null;
    _gpsSessionId++;
    await _feedbackService.stop();
    if (!mounted) return;

    _gpsFilter.reset();
    _complianceTracker.reset();
    _currentTripId = null;

    setState(() {
      _isDemoMode = true;
      _activeBusId = activeBus.id;
      _gpsStatus = GpsTrackingStatus.demoMode;
      _gpsErrorMessage = null;
      _followBus = true;
    });
    _controlsSheetTick.value++;

    await _demoSession.startSimulation(
      bus: activeBus,
      resolveFallbackOrigin: _resolveSimulationOrigin,
      existingDestinationPin: _destinationPin,
    );
    if (mounted && _isDemoMode && _followBus && _demoSession.currentLocation != null) {
      _safeMoveMap(_demoSession.currentLocation!, 16.0);
    }
  }

  void _pauseOrResumeRoadSimulation() {
    final activeBus = ActiveBusSessionController.instance.activeBus;
    if (activeBus == null) return;
    _demoSession.pauseOrResume(
      bus: activeBus,
      resolveFallbackOrigin: _resolveSimulationOrigin,
    );
    _controlsSheetTick.value++;
  }

  void _setDemoMode(bool enableDemo) {
    _feedbackService.stop();
    if (enableDemo) {
      unawaited(_startRoadSimulation());
    } else {
      _demoSession.stopSimulation();
      _gpsFilter.reset();
      _complianceTracker.reset();
      _overpassService.clearCache();
      setState(() {
        _isDemoMode = false;
        _lastRoadData = null;
        _lastValidRoadName = null;
        _lastValidRoadPoint = null;
        _manualLimitOverride = null;
        _currentLocation = null;
        _hasGpsFix = false;
        _receivedLiveStreamFix = false;
        _currentSpeedKmh = 0.0;
        _currentHeadingDeg = 0.0;
        _currentSeverity = null;
        _complianceState = ComplianceState.normal;
        _isOverspeedAlertActive = false;
        _currentRoadName = 'Searching for road...';
        _gpsStatus = GpsTrackingStatus.searching;
        _gpsErrorMessage = null;
        _gpsDetailNote = null;
        _lastAccuracyM = null;
        _usedFallbackSpeed = false;
      });
      _controlsSheetTick.value++;
      final busType =
          ActiveBusSessionController.instance.activeBus?.busType ??
              BusType.express;
      _recomputeResolvedLimit(busType);
      _checkPermissionsAndStartGPS();
    }
  }

  List<_ZoneOverlayData> _collectVisibleZones() {
    final anchor = _isDemoMode ? _demoSession.currentLocation : _currentLocation;
    if (anchor == null) return const [];

    final zones = <_ZoneOverlayData>[];

    bool isNearExisting(double lat, double lng) {
      for (final z in zones) {
        if (haversineMeters(lat, lng, z.lat, z.lng) < 80.0) {
          return true;
        }
      }
      return false;
    }

    final now = DateTime.now();
    for (final zone in defaultMalaysianZones) {
      final dist = haversineMeters(
        anchor.latitude,
        anchor.longitude,
        zone.lat,
        zone.lng,
      );
      if (dist > 5000.0 || isNearExisting(zone.lat, zone.lng)) continue;
      zones.add(_ZoneOverlayData(
        lat: zone.lat,
        lng: zone.lng,
        radiusMeters: zone.radiusMeters,
        limitKmh: zone.effectiveLimitAt(now) ?? zone.activeLimitKmh,
        zoneType: zone.type,
        isInside: dist <= zone.radiusMeters,
      ));
    }

    final roadData = _isDemoMode ? _demoSession.lastRoadData : _lastRoadData;
    for (final poi in roadData?.nearbyPois ?? const <OsmPoi>[]) {
      if (isNearExisting(poi.lat, poi.lng)) continue;
      final sz = poi.toSpeedZone();
      final dist = haversineMeters(
        anchor.latitude,
        anchor.longitude,
        sz.lat,
        sz.lng,
      );
      zones.add(_ZoneOverlayData(
        lat: sz.lat,
        lng: sz.lng,
        radiusMeters: sz.radiusMeters,
        limitKmh: sz.activeLimitKmh,
        zoneType: sz.type,
        isInside: dist <= sz.radiusMeters,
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
                  _DemoChip(plate: 'PKV 2101'),
                  _DemoChip(plate: 'PKV 2102'),
                  _DemoChip(plate: 'PKV 2103'),
                  _DemoChip(plate: 'WXY 1234'),
                  _DemoChip(plate: 'WPE 7788'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiveSpeedMonitor(BuildContext context, Bus bus) {
    final visibleZones = _collectVisibleZones();
    final simulatedRoute = _demoSession.simulatedRoute;
    final simSample = _demoSession.simSample;
    final effectiveLocation =
        _isDemoMode ? _demoSession.currentLocation : _currentLocation;
    final effectiveDestination =
        _isDemoMode ? _demoSession.destinationPin : _destinationPin;
    final effectiveSpeedKmh =
        _isDemoMode ? _demoSession.currentSpeedKmh : _currentSpeedKmh;
    final effectiveLimitKmh =
        _isDemoMode ? _demoSession.currentLimitKmh : _currentLimitKmh;
    final effectiveHeadingDeg =
        _isDemoMode ? _demoSession.currentHeadingDeg : _currentHeadingDeg;
    final effectiveRoadName =
        _isDemoMode ? _demoSession.currentRoadName : _currentRoadName;
    final effectiveSeverity =
        _isDemoMode ? _demoSession.currentSeverity : _currentSeverity;
    final effectiveCompliance =
        _isDemoMode ? _demoSession.complianceState : _complianceState;
    final isOverspeed = _isDemoMode
        ? _demoSession.isOverspeedAlertActive
        : _isOverspeedAlertActive;
    final effectiveResolvedLimit =
        _isDemoMode ? _demoSession.resolvedLimit : _resolvedLimit;
    final effectiveDistanceKm = _isDemoMode
        ? _demoSession.distanceTraveledKm
        : _complianceTracker.distanceKm;
    final effectiveMaxSpeed =
        _isDemoMode ? _demoSession.maxSpeedKmh : _complianceTracker.maxSpeedKmh;
    final effectiveDuration =
        _isDemoMode ? _demoSession.tripDuration : _tripDuration;
    final effectiveViolationsCount =
        _isDemoMode ? _demoSession.violationsThisTrip : _violationsThisTrip;
    final effectiveAccuracyM = _isDemoMode ? null : _lastAccuracyM;
    final effectiveDetailNote =
        _isDemoMode ? _demoSession.detailNote : _gpsDetailNote;

    final topInset = MediaQuery.paddingOf(context).top;
    final mapInitialCenter = effectiveLocation ?? _defaultMapBackdropCenter;
    final showActionBanner = !_isDemoMode &&
        (_gpsStatus == GpsTrackingStatus.locationDisabled ||
            _gpsStatus == GpsTrackingStatus.permissionRequired);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        body: Stack(
          children: [
            // Layer 1: Clean OpenStreetMap live monitoring view
            Positioned.fill(
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: mapInitialCenter,
                  initialZoom: 15.5,
                  onMapReady: () {
                    _isMapReady = true;
                    _safeMoveMap(mapInitialCenter, 15.5);
                  },
                  onPositionChanged: (camera, hasGesture) {
                    if (hasGesture && _followBus && mounted) {
                      setState(() => _followBus = false);
                    }
                  },
                  onLongPress: (_, latLng) {
                    final customPin = DestinationPin(
                      label: 'Pinned Destination',
                      lat: latLng.latitude,
                      lng: latLng.longitude,
                    );
                    if (_isDemoMode) {
                      _demoSession.setCustomDestinationPin(customPin);
                    } else {
                      setState(() => _destinationPin = customPin);
                    }
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.group20.bussejiwa',
                  ),
                  if (_isDemoMode &&
                      simulatedRoute != null &&
                      simSample != null)
                    PolylineLayer(
                      polylines: [
                        if (simSample.traveledPoints.length >= 2)
                          Polyline(
                            points: simSample.traveledPoints,
                            strokeWidth: 6.0,
                            color: const Color(0xFF94A3B8),
                            borderStrokeWidth: 1.5,
                            borderColor: const Color(0xFF64748B),
                          ),
                        if (simSample.remainingPoints.length >= 2)
                          Polyline(
                            points: simSample.remainingPoints,
                            strokeWidth: 7.5,
                            color: const Color(0xFF4F46E5),
                            borderStrokeWidth: 2.5,
                            borderColor: const Color(0xFF312E81),
                          ),
                      ],
                    ),
                  CircleLayer(
                    circles: [
                      if (effectiveLocation != null &&
                          effectiveAccuracyM != null &&
                          effectiveAccuracyM > 0 &&
                          effectiveAccuracyM.isFinite)
                        CircleMarker(
                          point: effectiveLocation,
                          radius: effectiveAccuracyM.clamp(5.0, 120.0),
                          useRadiusInMeter: true,
                          color:
                              const Color(0xFF06B6D4).withValues(alpha: 0.10),
                          borderColor:
                              const Color(0xFF06B6D4).withValues(alpha: 0.35),
                          borderStrokeWidth: 1.5,
                        ),
                      if (_isDemoMode)
                        for (final z in visibleZones)
                          CircleMarker(
                            point: LatLng(z.lat, z.lng),
                            radius: z.radiusMeters,
                            useRadiusInMeter: true,
                            color: (z.isInside
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFF38BDF8))
                                .withValues(alpha: z.isInside ? 0.18 : 0.12),
                            borderColor: (z.isInside
                                    ? const Color(0xFFD97706)
                                    : const Color(0xFF0284C7))
                                .withValues(alpha: z.isInside ? 0.72 : 0.42),
                            borderStrokeWidth: z.isInside ? 2.0 : 1.5,
                          ),
                    ],
                  ),
                  MarkerLayer(
                    markers: [
                      if (_isDemoMode)
                        for (final z in visibleZones)
                          Marker(
                            point: LatLng(z.lat, z.lng),
                            width: 66,
                            height: 30,
                            child: Center(
                              child: SpeedZonePinMarker(
                                limitKmh: z.limitKmh,
                                zoneType: z.zoneType,
                                isHighlighted: z.isInside,
                              ),
                            ),
                          ),
                      if (_isDemoMode && simulatedRoute != null)
                        Marker(
                          point: simulatedRoute.points.last,
                          width: 156,
                          height: 58,
                          alignment: Alignment.topCenter,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: DestinationPinMarker(
                              label: simulatedRoute.destinationLabel,
                            ),
                          ),
                        )
                      else if (!_isDemoMode && effectiveDestination != null)
                        Marker(
                          point: LatLng(
                            effectiveDestination.lat,
                            effectiveDestination.lng,
                          ),
                          width: 156,
                          height: 58,
                          alignment: Alignment.topCenter,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: DestinationPinMarker(
                              label: effectiveDestination.label,
                            ),
                          ),
                        ),
                      if (effectiveLocation != null) ...[
                        Marker(
                          point: effectiveLocation,
                          width: 170,
                          height: 36,
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Center(
                              child: MapRoadPillBadge(text: effectiveRoadName),
                            ),
                          ),
                        ),
                        Marker(
                          point: effectiveLocation,
                          width: 52,
                          height: 52,
                          child: LiveBusChevronMarker(
                            headingDeg: effectiveHeadingDeg,
                            isOverspeed: isOverspeed,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            // Layer 2: Top Live Monitor Header + Actionable Permission / GPS Banner
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LiveMonitorHeader(
                    bus: bus,
                    roadName: effectiveRoadName,
                    limitRuleSubtitle: effectiveResolvedLimit?.reason ??
                        'Limit ${effectiveLimitKmh.round()} km/h',
                    gpsStatus: _gpsStatus,
                    onBack: () => Navigator.pop(context),
                    onSwitchBus: () => Navigator.pop(context),
                    onStatusTap: () => _showControlsSheet(context),
                  ),
                  if (showActionBanner) _buildGpsActionBanner(),
                  if (_isDemoMode &&
                      (_demoSession.isGeneratingRoute ||
                          _demoSession.routeError != null))
                    _buildSimulationBanner(),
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
                isDemoMode: _isDemoMode,
                onRecenter: () {
                  setState(() => _followBus = true);
                  if (effectiveLocation != null) {
                    _safeMoveMap(effectiveLocation, 16.0);
                  }
                  if (!_isDemoMode) {
                    _checkPermissionsAndStartGPS();
                  }
                },
                onToggleMute: () {
                  setState(() {
                    _feedbackService.toggleMute();
                  });
                },
                onOpenControls: () => _showControlsSheet(context),
              ),
            ),

            // Layer 4: Bottom-Left Speedometer HUD + Bottom Live Status Sheet
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                  Padding(
                      padding: const EdgeInsets.only(left: 14, bottom: 12),
                      child: FloatingSpeedHud(
                        currentSpeedKmh: effectiveSpeedKmh,
                        speedLimitKmh: effectiveLimitKmh,
                        complianceState: effectiveCompliance,
                        severity: effectiveSeverity,
                        isOverspeedAlert: isOverspeed,
                        onSpeedLimitTap: () => _showControlsSheet(context),
                      ),
                    ),
                  const Spacer(),
                  // end / start ride button (live gps only)
                  if (!_isDemoMode &&
                      ActiveBusSessionController.instance.activeBus != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 14, bottom: 12),
                      child: _currentTripId != null
                          ? FilledButton.icon(
                              onPressed: _endTrip,
                              style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFDC2626)),
                              icon: const Icon(Icons.stop_rounded),
                              label: const Text('End trip'),
                            )
                          : FilledButton.icon(
                              onPressed: _startNewTrip,
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text('Start trip'),
                            ),
                    ),
                    ],
                  ),
                  LiveSpeedStatusSheet(
                    currentSpeedKmh: effectiveSpeedKmh,
                    speedLimitKmh: effectiveLimitKmh,
                    complianceState: effectiveCompliance,
                    severity: effectiveSeverity,
                    isOverspeedAlert: isOverspeed,
                    resolvedLimit: effectiveResolvedLimit,
                    distanceTraveledKm: effectiveDistanceKm,
                    maxSpeedKmh: effectiveMaxSpeed,
                    tripDuration: effectiveDuration,
                    violationsCount: effectiveViolationsCount,
                    safetyScore:
                        _isDemoMode ? _demoSession.liveScore : _liveScore,
                    baselineSafetyScore: _isDemoMode
                        ? _demoSession.initialBaselineScore
                        : _startScore,
                    gpsStatus: _gpsStatus,
                    latitude: effectiveLocation?.latitude,
                    longitude: effectiveLocation?.longitude,
                    accuracyMeters: effectiveAccuracyM,
                    gpsDetailNote: effectiveDetailNote,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGpsActionBanner() {
    final isDisabled = _gpsStatus == GpsTrackingStatus.locationDisabled;
    final isPermanent = _lastPermission == LocationPermission.deniedForever;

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
                  _gpsErrorMessage ??
                      'Location access is required for live GPS tracking.',
                  style: const TextStyle(
                    color: Color(0xFF7F1D1D),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!kIsWeb && isDisabled)
                TextButton(
                  onPressed: Geolocator.openLocationSettings,
                  child: const Text('Location Settings'),
                ),
              if (!kIsWeb && !isDisabled && isPermanent)
                TextButton(
                  onPressed: Geolocator.openAppSettings,
                  child: const Text('App Settings'),
                ),
              TextButton(
                onPressed: _checkPermissionsAndStartGPS,
                child: Text(
                  !isDisabled && !isPermanent ? 'Grant Permission' : 'Retry',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSimulationBanner() {
    if (_demoSession.isGeneratingRoute) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
        child: Material(
          color: const Color(0xFF1E2229).withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(14),
          elevation: 3,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Color(0xFF38BDF8),
                  ),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Building real road route from your location...',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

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
                Icons.wrong_location_rounded,
                color: Color(0xFFDC2626),
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _demoSession.routeError ??
                      'Unable to build simulated road route.',
                  style: const TextStyle(
                    color: Color(0xFF7F1D1D),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: _startRoadSimulation,
                child: const Text('Retry'),
              ),
              TextButton(
                onPressed: () => _setDemoMode(false),
                child: const Text('Live GPS'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showControlsSheet(BuildContext context) {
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

                final activeLocation = _isDemoMode
                    ? _demoSession.currentLocation
                    : _currentLocation;
                final coordText = activeLocation != null
                    ? '${activeLocation.latitude.toStringAsFixed(5)}, ${activeLocation.longitude.toStringAsFixed(5)}'
                    : 'Waiting for first fix';
                final accText = !_isDemoMode &&
                        _lastAccuracyM != null &&
                        _lastAccuracyM!.isFinite
                    ? '±${_lastAccuracyM!.round()} m'
                    : '—';
                final activeDetailNote =
                    _isDemoMode ? _demoSession.detailNote : _gpsDetailNote;
                final activeDestination =
                    _isDemoMode ? _demoSession.destinationPin : _destinationPin;
                final effectiveDisplaySpeed = _isDemoMode
                    ? (_demoSession.manualSpeedKmh ??
                        _demoSession.currentSpeedKmh)
                    : _currentSpeedKmh;
                final activeLimitOverride = _isDemoMode
                    ? _demoSession.manualLimitOverride
                    : _manualLimitOverride;

                return DraggableScrollableSheet(
                  expand: false,
                  initialChildSize: 0.72,
                  minChildSize: 0.44,
                  maxChildSize: 0.90,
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
                              Icons.gps_fixed_rounded,
                              color: Color(0xFF4F46E5),
                            ),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'GPS Diagnostics & Simulation Controls',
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

                        // Live GPS Diagnostics Card
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Status: ${_gpsStatus.label}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Coords: $coordText  •  Accuracy: $accText',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF475569),
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              if (_alertDelaysMs.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  'Alert delay: last ${_alertDelaysMs.last} ms • avg ${(_alertDelaysMs.reduce((a, b) => a + b) / _alertDelaysMs.length).round()} ms (${_alertDelaysMs.length} alerts)',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                              if (activeDetailNote != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  activeDetailNote,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Destination: ${activeDestination?.label ?? 'None (long-press map to pin)'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                  if (activeDestination != null)
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 28),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () {
                                        if (_isDemoMode) {
                                          _demoSession
                                              .setCustomDestinationPin(null);
                                          setModalState(() {});
                                        } else {
                                          refreshBoth(
                                            () => _destinationPin = null,
                                          );
                                        }
                                      },
                                      child: const Text('Clear'),
                                    )
                                  else if (ActiveBusSessionController
                                          .instance.activeBus !=
                                      null)
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 28),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () {
                                        final activeBus =
                                            ActiveBusSessionController
                                                .instance.activeBus;
                                        if (activeBus != null) {
                                          _loadDestinationForBus(activeBus)
                                              .then((_) {
                                            if (mounted) setModalState(() {});
                                          });
                                        }
                                      },
                                      child: const Text('Reset'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                  label: const Text('Restart Live GPS'),
                                  onPressed: () {
                                    _setDemoMode(false);
                                    setModalState(() {});
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 24),

                        // Isolated Simulation / Demo Mode Toggle (OFF by default)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Simulation / Demo Mode',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: const Text(
                            'Simulates the active bus route & live speed alerts • OFF resumes Live GPS',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _isDemoMode,
                          onChanged: (val) {
                            _setDemoMode(val);
                            setModalState(() {});
                          },
                        ),

                        if (_isDemoMode) ...[
                          if (_demoSession.liveScore != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Live Demo Score: ${_demoSession.liveScore!.toStringAsFixed(1)} / 100',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      minimumSize: const Size(0, 26),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () {
                                      final activeBus =
                                          ActiveBusSessionController
                                              .instance.activeBus;
                                      if (activeBus == null) return;
                                      unawaited(
                                        _demoSession.resetBusDemoData(activeBus),
                                      );
                                      setModalState(() {});
                                    },
                                    child: const Text('Reset Score'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          if (_demoSession.isGeneratingRoute)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                    ),
                                  ),
                                  SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Fetching OpenStreetMap road route from your location...',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else if (_demoSession.routeError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                _demoSession.routeError!,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFB91C1C),
                                ),
                              ),
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF4F46E5),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  icon: Icon(
                                    (_demoSession.isRunning &&
                                            !_demoSession.isPaused)
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                  label: Text(
                                    (_demoSession.isRunning &&
                                            !_demoSession.isPaused)
                                        ? 'Pause'
                                        : (_demoSession.isPaused
                                            ? 'Resume'
                                            : 'Start'),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  onPressed: _demoSession.isGeneratingRoute
                                      ? null
                                      : () {
                                          _pauseOrResumeRoadSimulation();
                                          setModalState(() {});
                                        },
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.replay_rounded, size: 18),
                                label: const Text('Restart'),
                                onPressed: _demoSession.isGeneratingRoute
                                    ? null
                                    : () {
                                        _startRoadSimulation();
                                        setModalState(() {});
                                      },
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Simulated Speed Override',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF334155),
                                ),
                              ),
                              Row(
                                children: [
                                  if (_demoSession.manualSpeedKmh != null)
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 26),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () {
                                        _demoSession
                                            .setManualSpeedOverride(null);
                                        setModalState(() {});
                                      },
                                      child: const Text('Auto'),
                                    ),
                                  Text(
                                    '${effectiveDisplaySpeed.round()} km/h',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF4F46E5),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Slider(
                            value: effectiveDisplaySpeed.clamp(0.0, 150.0),
                            min: 0,
                            max: 150,
                            divisions: 150,
                            label: effectiveDisplaySpeed.round().toString(),
                            onChanged: (val) {
                              _demoSession.setManualSpeedOverride(
                                val,
                                suppressAudio: true,
                              );
                              setModalState(() {});
                            },
                            onChangeEnd: (val) {
                              _demoSession.setManualSpeedOverride(
                                val,
                                forceRatingSync: true,
                              );
                              setModalState(() {});
                            },
                          ),
                        ],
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
                              selected: activeLimitOverride == null,
                              onSelected: (val) {
                                if (val) {
                                  if (_isDemoMode) {
                                    _demoSession.setManualLimitOverride(null);
                                  } else {
                                    _manualLimitOverride = null;
                                    final busType = ActiveBusSessionController
                                            .instance.activeBus?.busType ??
                                        BusType.express;
                                    _recomputeResolvedLimit(busType);
                                  }
                                  setModalState(() {});
                                }
                              },
                            ),
                            ...[30.0, 50.0, 60.0, 70.0, 80.0, 90.0].map((limit) {
                              return ChoiceChip(
                                label: Text(limit.toStringAsFixed(0)),
                                selected: activeLimitOverride == limit,
                                onSelected: (val) {
                                  if (val) {
                                    if (_isDemoMode) {
                                      _demoSession.setManualLimitOverride(limit);
                                    } else {
                                      _manualLimitOverride = limit;
                                      final loc = _currentLocation ??
                                          _defaultMapBackdropCenter;
                                      final busType = ActiveBusSessionController
                                              .instance.activeBus?.busType ??
                                          BusType.express;
                                      final resolved = _resolver.resolve(
                                        busType: busType,
                                        lat: loc.latitude,
                                        lng: loc.longitude,
                                        roadData: _lastRoadData,
                                        manualOverrideKmh: _manualLimitOverride,
                                      );
                                      _evaluateCompliance(
                                        lat: loc.latitude,
                                        lng: loc.longitude,
                                        speedKmh: _currentSpeedKmh,
                                        resolved: resolved,
                                        skipSmoothing: true,
                                      );
                                    }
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
}

class _ZoneOverlayData {
  final double lat;
  final double lng;
  final double radiusMeters;
  final double limitKmh;
  final ZoneType? zoneType;
  final bool isInside;

  const _ZoneOverlayData({
    required this.lat,
    required this.lng,
    required this.radiusMeters,
    required this.limitKmh,
    this.zoneType,
    this.isInside = false,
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
        Bus? bus;
        try {
          bus = await FirestoreService().getBusByPlate(plate);
        } catch (_) {}
        bus ??= FeaturedDemoBuses.byPlate(plate)?.toFallbackBus();
        if (bus != null && context.mounted) {
          ActiveBusSessionController.instance.setActiveBus(bus);
        }
      },
    );
  }
}