import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import '../../core/services/seed_data_service.dart';
import 'alert_feedback_service.dart';
import 'demo_bus_presets.dart';
import 'demo_road_route_simulator.dart';
import 'destination_resolver.dart';
import 'local_zone_repository.dart';
import 'overpass_service.dart';
import 'speed_compliance_tracker.dart';
import 'speed_limit_resolver.dart';
import 'speed_zone.dart';

typedef FetchRatingCallback = Future<Rating?> Function(String busId);
typedef SaveRatingCallback = Future<void> Function(Rating rating);
typedef ResetBaselinesCallback = Future<void> Function();

/// Persistent in-memory session controller for Demo Mode simulations.
///
/// Owns active simulation playback, route progress, live speed compliance,
/// ephemeral violation history, and live safety score deductions across
/// screen navigation (e.g., navigating back to `BusProfileScreen` and
/// re-entering `LiveSpeedScreen`). Resets cleanly on cold app restart.
class DemoSimulationSessionController extends ChangeNotifier {
  DemoSimulationSessionController._internal({
    DemoRoadRouteGenerator? routeGenerator,
    OverpassService? overpassService,
    DestinationResolver? destinationResolver,
    SpeedLimitResolver? limitResolver,
    AlertFeedbackService? feedbackService,
    FetchRatingCallback? fetchRating,
    SaveRatingCallback? saveRating,
    ResetBaselinesCallback? resetBaselines,
    DateTime Function()? clock,
  })  : _routeGenerator = routeGenerator ?? DemoRoadRouteGenerator(),
        _overpassService = overpassService ?? OverpassService(),
        _destinationResolver = destinationResolver ?? DestinationResolver(),
        _resolver = limitResolver ??
            SpeedLimitResolver(zoneRepository: LocalZoneRepository()),
        _feedbackService = feedbackService ?? AlertFeedbackService.instance,
        _fetchRating = fetchRating ?? _defaultFetchRating,
        _saveRating = saveRating ?? _defaultSaveRating,
        _resetBaselines = resetBaselines ?? _defaultResetBaselines,
        _clock = clock ?? DateTime.now;

  /// Process-wide singleton used by `LiveSpeedScreen` and `BusProfileScreen`.
  static final DemoSimulationSessionController instance =
      DemoSimulationSessionController._internal();

  /// Isolated constructor for unit tests with mockable services and clocks.
  @visibleForTesting
  factory DemoSimulationSessionController.testable({
    DemoRoadRouteGenerator? routeGenerator,
    OverpassService? overpassService,
    DestinationResolver? destinationResolver,
    SpeedLimitResolver? limitResolver,
    AlertFeedbackService? feedbackService,
    FetchRatingCallback? fetchRating,
    SaveRatingCallback? saveRating,
    ResetBaselinesCallback? resetBaselines,
    DateTime Function()? clock,
  }) =>
      DemoSimulationSessionController._internal(
        routeGenerator: routeGenerator,
        overpassService: overpassService,
        destinationResolver: destinationResolver,
        limitResolver: limitResolver,
        feedbackService: feedbackService,
        fetchRating: fetchRating,
        saveRating: saveRating,
        resetBaselines: resetBaselines,
        clock: clock,
      );

  static Future<Rating?> _defaultFetchRating(String busId) async {
    try {
      return await FirestoreService().getRating(busId);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _defaultSaveRating(Rating rating) async {
    try {
      await FirestoreService().saveRating(rating);
    } catch (e) {
      debugPrint('Demo rating sync error: $e');
    }
  }

  static Future<void> _defaultResetBaselines() async {
    try {
      await SeedDataService().resetDemoBusBaselines();
    } catch (_) {}
  }

  final DemoRoadRouteGenerator _routeGenerator;
  final OverpassService _overpassService;
  final DestinationResolver _destinationResolver;
  final SpeedLimitResolver _resolver;
  final AlertFeedbackService _feedbackService;
  final FetchRatingCallback _fetchRating;
  final SaveRatingCallback _saveRating;
  final ResetBaselinesCallback _resetBaselines;
  final DateTime Function() _clock;

  final SpeedComplianceTracker _complianceTracker = SpeedComplianceTracker(
    maxGpsAccuracyM: 60.0,
  );

  final Map<String, Rating> _sessionDemoRatings = {};
  final Map<String, Rating> _sessionInitialBaselines = {};
  final Map<String, List<Violation>> _sessionViolationsByBus = {};
  final Map<String, double> _lastRecordedSpeedByBus = {};
  final Map<String, DateTime> _lastRecordedSpeedAtByBus = {};

  /// Bumped whenever demo violations are added, updated, or cleared.
  final ValueNotifier<int> violationsRevision = ValueNotifier<int>(0);

  Timer? _playbackTimer;
  AlertFeedbackService? _attachedFeedback;

  bool _isDemoActive = false;
  Bus? _activeBus;
  SimulatedRoadRoute? _simulatedRoute;
  SimulatedRouteSample? _simSample;
  DestinationPin? _destinationPin;
  bool _isGeneratingRoute = false;
  String? _routeError;
  bool _isRunning = false;
  bool _isPaused = false;
  int _routeGeneration = 0;

  double _distanceMeters = 0.0;
  double _elapsedSec = 0.0;
  double? _manualSpeedKmh;
  double? _manualLimitOverride;
  DateTime? _lastPipelineWallAt;
  DateTime? _simClock;
  DateTime? _startedAt;
  Duration _tripDuration = Duration.zero;

  bool _isFetchingRoadData = false;
  LatLng? _lastOverpassPoint;
  DateTime? _lastOverpassAt;
  RoadData? _lastRoadData;
  String? _lastValidRoadName;
  LatLng? _lastValidRoadPoint;
  ResolvedSpeedLimit? _resolvedLimit;

  double _currentSpeedKmh = 0.0;
  double _currentLimitKmh = 60.0;
  double _currentHeadingDeg = 0.0;
  LatLng? _currentLocation;
  String _currentRoadName = 'Searching for road...';
  String? _detailNote;
  Severity? _currentSeverity;
  ComplianceState _complianceState = ComplianceState.normal;
  bool _isOverspeedAlertActive = false;
  int _violationsThisTrip = 0;

  DemoRatingCalculator? _ratingCalculator;
  Rating? _initialBaseline;
  double? _liveScore;
  double? _lastSavedScore;
  int? _lastSavedViolations;
  DateTime? _lastScoreSyncAt;

  bool get isDemoActive => _isDemoActive;
  Bus? get activeBus => _activeBus;
  String? get activeBusId => _activeBus?.id;
  bool isDemoActiveForBus(String? busId) =>
      _isDemoActive && busId != null && _activeBus?.id == busId;

  SimulatedRoadRoute? get simulatedRoute => _simulatedRoute;
  SimulatedRouteSample? get simSample => _simSample;
  DestinationPin? get destinationPin => _destinationPin;
  bool get isGeneratingRoute => _isGeneratingRoute;
  String? get routeError => _routeError;
  bool get isRunning => _isRunning;
  bool get isPaused => _isPaused;
  double get distanceMeters => _distanceMeters;
  double get elapsedSec => _elapsedSec;
  double? get manualSpeedKmh => _manualSpeedKmh;
  double? get manualLimitOverride => _manualLimitOverride;
  RoadData? get lastRoadData => _lastRoadData;
  ResolvedSpeedLimit? get resolvedLimit => _resolvedLimit;

  double get currentSpeedKmh => _currentSpeedKmh;
  double get currentLimitKmh => _currentLimitKmh;
  double get currentHeadingDeg => _currentHeadingDeg;
  LatLng? get currentLocation => _currentLocation;
  String get currentRoadName => _currentRoadName;
  String? get detailNote => _detailNote;
  Severity? get currentSeverity => _currentSeverity;
  ComplianceState get complianceState => _complianceState;
  bool get isOverspeedAlertActive => _isOverspeedAlertActive;
  int get violationsThisTrip => _violationsThisTrip;
  Duration get tripDuration => _tripDuration;
  double get distanceTraveledKm => _complianceTracker.distanceKm;
  double get maxSpeedKmh => _complianceTracker.maxSpeedKmh;

  double? get liveScore => _liveScore;
  double? get initialBaselineScore => _initialBaseline?.score;

  bool hasSessionRatingFor(String busId) =>
      _sessionDemoRatings.containsKey(busId);

  Rating? sessionRatingFor(String busId) => _sessionDemoRatings[busId];

  Rating? initialBaselineFor(String busId) => _sessionInitialBaselines[busId];

  double? lastRecordedSpeedFor(String busId) => _lastRecordedSpeedByBus[busId];

  DateTime? lastRecordedSpeedAtFor(String busId) =>
      _lastRecordedSpeedAtByBus[busId];

  /// Returns newest-first ephemeral demo violations for [busId], including any
  /// live debounced ongoing episode so Bus Profile shows active alerts right away.
  List<Violation> violationsForBus(String busId) {
    final completed = _sessionViolationsByBus[busId] ?? const <Violation>[];
    final combined = <Violation>[];

    if (_isDemoActive && _activeBus?.id == busId) {
      final activeEp =
          _complianceTracker.activeEpisodeSnapshot(_simClock ?? _clock());
      if (activeEp != null) {
        combined.add(
          _episodeToViolation(
            activeEp,
            id: 'demo_live_$busId',
            busId: busId,
            timestampOverride: _clock(),
          ),
        );
      }
    }

    combined.addAll(completed);
    combined.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return List.unmodifiable(combined);
  }

  /// Attaches live audio ringtone feedback while `LiveSpeedScreen` is mounted.
  void attachAlertFeedback(AlertFeedbackService feedback) {
    _attachedFeedback = feedback;
  }

  /// Detaches audio feedback on `LiveSpeedScreen.dispose()` without stopping simulation.
  void detachAlertFeedback(AlertFeedbackService feedback) {
    if (identical(_attachedFeedback, feedback)) {
      _attachedFeedback?.stop();
      _attachedFeedback = null;
    }
  }

  /// Allows user long-press pin updates in Demo Mode to persist across screens.
  void setCustomDestinationPin(DestinationPin? pin) {
    _destinationPin = pin;
    notifyListeners();
  }

  /// Starts (or restarts from origin) Demo Mode for [bus].
  Future<void> startSimulation({
    required Bus bus,
    Future<LatLng> Function()? resolveFallbackOrigin,
    DestinationPin? existingDestinationPin,
  }) async {
    final gen = ++_routeGeneration;
    _playbackTimer?.cancel();
    _playbackTimer = null;
    _attachedFeedback?.stop();

    _complianceTracker.reset();
    _overpassService.clearCache();
    _lastRoadData = null;
    _lastValidRoadName = null;
    _lastValidRoadPoint = null;
    _lastPipelineWallAt = null;
    _isFetchingRoadData = false;
    _lastOverpassPoint = null;
    _lastOverpassAt = null;
    _lastSavedScore = null;
    _lastSavedViolations = null;
    _manualSpeedKmh = null;

    final now = _clock();
    _isDemoActive = true;
    _activeBus = bus;
    _isGeneratingRoute = true;
    _routeError = null;
    _simulatedRoute = null;
    _simSample = null;
    _isRunning = false;
    _isPaused = false;
    _distanceMeters = 0.0;
    _elapsedSec = 0.0;
    _currentSpeedKmh = 0.0;
    _currentSeverity = null;
    _complianceState = ComplianceState.normal;
    _isOverspeedAlertActive = false;
    _violationsThisTrip = 0;
    _startedAt = now;
    _simClock = now;
    _lastScoreSyncAt = null;
    _tripDuration = Duration.zero;
    _detailNote = 'Locating current position...';
    notifyListeners();
    unawaited(_feedbackService.requestPermission());

    final featuredPreset = FeaturedDemoBuses.forBus(bus);
    await _initRatingCalculator(bus, featuredPreset);
    if (!_isDemoActive || gen != _routeGeneration) return;

    final LatLng origin;
    DestinationPin? targetDestination = existingDestinationPin;
    LatLng? fallbackOrigin;

    if (featuredPreset != null) {
      origin = LatLng(featuredPreset.origin.lat, featuredPreset.origin.lng);
      targetDestination = featuredPreset.destination;
      fallbackOrigin = origin;
      _destinationPin = targetDestination;
    } else {
      origin = resolveFallbackOrigin != null
          ? await resolveFallbackOrigin()
          : const LatLng(3.1390, 101.6869);
      if (!_isDemoActive || gen != _routeGeneration) return;

      if (targetDestination == null) {
        targetDestination = await _destinationResolver.resolveForRoute(
          bus.route,
          nearLat: origin.latitude,
          nearLng: origin.longitude,
        );
        if (!_isDemoActive || gen != _routeGeneration) return;
      }
      _destinationPin = targetDestination;

      final busOriginPin =
          await _destinationResolver.resolveOriginForRoute(bus.route);
      if (!_isDemoActive || gen != _routeGeneration) return;
      if (busOriginPin != null) {
        fallbackOrigin = LatLng(busOriginPin.lat, busOriginPin.lng);
      }
    }

    _currentLocation = origin;
    _detailNote = targetDestination != null
        ? 'Building road route to ${targetDestination.label}...'
        : 'Building road route from your location...';
    notifyListeners();

    final result = await _routeGenerator.generateRouteFrom(
      origin,
      destination: targetDestination,
      fallbackOrigin: fallbackOrigin,
    );
    if (!_isDemoActive || gen != _routeGeneration) return;

    if (!result.isSuccess || result.route == null) {
      _isGeneratingRoute = false;
      _routeError =
          result.errorMessage ?? 'Unable to build road route from your location.';
      _detailNote = 'Route generation failed';
      notifyListeners();
      return;
    }

    final route = result.route!;
    final initialSample = route.sampleAtDistance(0.0);
    _simulatedRoute = route;
    _simSample = initialSample;
    _isGeneratingRoute = false;
    _routeError = null;
    _isRunning = true;
    _isPaused = false;
    _currentLocation = initialSample.position;
    _currentHeadingDeg = initialSample.headingDeg;
    _currentRoadName = initialSample.roadName ?? 'Local Road';
    _lastRecordedSpeedByBus[bus.id] = 0.0;
    _lastRecordedSpeedAtByBus[bus.id] = _clock();
    _detailNote = featuredPreset != null
        ? '${featuredPreset.plateNumber} • ${(route.totalDistanceMeters / 1000.0).toStringAsFixed(1)} km'
        : 'Road Simulation • ${(route.totalDistanceMeters / 1000.0).toStringAsFixed(1)} km';

    evaluateSimulationTick(initialSample, 0.0, timestamp: _simClock);
    _startPlaybackTimer();
    notifyListeners();
  }

  /// Pauses or resumes playback at the current route progress without resetting.
  void pauseOrResume({
    required Bus bus,
    Future<LatLng> Function()? resolveFallbackOrigin,
  }) {
    if (!_isDemoActive || _simulatedRoute == null || !_isRunning) {
      unawaited(
        startSimulation(
          bus: bus,
          resolveFallbackOrigin: resolveFallbackOrigin,
          existingDestinationPin: _destinationPin,
        ),
      );
      return;
    }

    if (_isPaused) {
      _isPaused = false;
      _startPlaybackTimer();
    } else {
      _playbackTimer?.cancel();
      _playbackTimer = null;
      _syncEphemeralDemoRating(force: true);
      _isPaused = true;
    }
    notifyListeners();
  }

  /// Explicitly restarts the simulation back at the route's origin.
  Future<void> restartSimulation({
    required Bus bus,
    Future<LatLng> Function()? resolveFallbackOrigin,
  }) =>
      startSimulation(
        bus: bus,
        resolveFallbackOrigin: resolveFallbackOrigin,
        existingDestinationPin: _destinationPin,
      );

  /// Explicitly stops Demo Mode playback while retaining recorded session
  /// violations and deducted scores so `BusProfileScreen` still reflects them.
  void stopSimulation() {
    _playbackTimer?.cancel();
    _playbackTimer = null;
    _routeGeneration++;
    _attachedFeedback?.stop();

    if (_isDemoActive && _activeBus != null) {
      final flushAt = _simClock ?? _clock();
      final pending = _complianceTracker.flush(flushAt);
      if (pending != null) {
        _recordCompletedEpisode(_activeBus!.id, pending);
      } else {
        _syncEphemeralDemoRating(force: true);
      }
    }

    _isDemoActive = false;
    _isGeneratingRoute = false;
    _isRunning = false;
    _isPaused = false;
    _simulatedRoute = null;
    _simSample = null;
    _routeError = null;
    _manualSpeedKmh = null;
    _manualLimitOverride = null;
    _isFetchingRoadData = false;
    _lastOverpassPoint = null;
    _lastOverpassAt = null;
    _lastRoadData = null;
    _lastValidRoadName = null;
    _lastValidRoadPoint = null;
    _resolvedLimit = null;
    _complianceTracker.reset();
    notifyListeners();
  }

  /// Clears demo violations, recorded demo speed, and restores [bus]'s baseline score.
  Future<void> resetBusDemoData(Bus bus) async {
    final now = _clock();
    final preset = FeaturedDemoBuses.forBus(bus);
    final base = preset?.toBaselineRating(now) ??
        _sessionInitialBaselines[bus.id] ??
        _initialBaseline ??
        Rating(
          busId: bus.id,
          score: 100.0,
          tripsCounted: 3,
          updatedAt: now,
        );

    _sessionDemoRatings.remove(bus.id);
    _sessionViolationsByBus.remove(bus.id);
    _lastRecordedSpeedByBus.remove(bus.id);
    _lastRecordedSpeedAtByBus.remove(bus.id);

    if (_activeBus?.id == bus.id) {
      _complianceTracker.reset();
      _ratingCalculator = DemoRatingCalculator(baselineRating: base);
      _initialBaseline = base;
      _liveScore = base.score;
      _lastSavedScore = null;
      _lastSavedViolations = null;
      _violationsThisTrip = 0;
      _currentSeverity = null;
      _complianceState = ComplianceState.normal;
      _isOverspeedAlertActive = false;
    }

    violationsRevision.value++;
    notifyListeners();

    await _saveRating(base);
    if (preset != null) {
      await _resetBaselines();
    }
  }

  /// Applies a manual speed override (`null` returns to automatic curve).
  void setManualSpeedOverride(
    double? speedKmh, {
    bool suppressAudio = false,
    bool forceRatingSync = false,
  }) {
    _manualSpeedKmh = speedKmh;
    if (speedKmh == null) {
      notifyListeners();
      return;
    }

    final bus = _activeBus;
    final loc = _currentLocation ?? const LatLng(3.1390, 101.6869);
    final resolved = _resolver.resolve(
      busType: bus?.busType ?? BusType.express,
      lat: loc.latitude,
      lng: loc.longitude,
      roadData: _lastRoadData,
      manualOverrideKmh: _manualLimitOverride,
    );

    _currentSpeedKmh = speedKmh;
    if (bus != null) {
      _lastRecordedSpeedByBus[bus.id] = speedKmh;
      _lastRecordedSpeedAtByBus[bus.id] = _clock();
    }

    _evaluateCompliance(
      lat: loc.latitude,
      lng: loc.longitude,
      speedKmh: speedKmh,
      resolved: resolved,
      skipSmoothing: true,
      suppressAudio: suppressAudio,
      timestamp: _simClock ?? _clock(),
    );
    if (forceRatingSync) {
      _syncEphemeralDemoRating(force: true);
    }
    notifyListeners();
  }

  /// Overrides road speed limit in Demo Mode (`null` resumes auto OSM/class resolution).
  void setManualLimitOverride(double? limitKmh) {
    _manualLimitOverride = limitKmh;
    final bus = _activeBus;
    final loc = _currentLocation ?? const LatLng(3.1390, 101.6869);
    final resolved = _resolver.resolve(
      busType: bus?.busType ?? BusType.express,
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
      timestamp: _simClock ?? _clock(),
    );
    _syncEphemeralDemoRating(force: true);
    notifyListeners();
  }

  /// Advances route simulation by [dtSimSec] seconds (visible to deterministic unit tests).
  @visibleForTesting
  void advancePlaybackStep({
    double dtSimSec = 0.2,
    bool forceComplianceEvaluation = false,
  }) {
    if (!_isDemoActive ||
        !_isRunning ||
        _isPaused ||
        _simulatedRoute == null ||
        _activeBus == null) {
      return;
    }

    final route = _simulatedRoute!;
    final bus = _activeBus!;
    final currentProgress = route.totalDistanceMeters <= 0
        ? 1.0
        : (_distanceMeters / route.totalDistanceMeters).clamp(0.0, 1.0);
    final speedKmh = _manualSpeedKmh ??
        DemoRoadRouteGenerator.demoSpeedKmh(
          effectiveLimitKmh: _currentLimitKmh,
          progress: currentProgress,
          elapsedSec: _elapsedSec,
        );

    _elapsedSec += dtSimSec;
    _distanceMeters += (speedKmh / 3.6) * dtSimSec;
    _simClock = (_simClock ?? _clock()).add(
      Duration(milliseconds: (dtSimSec * 1000).round()),
    );
    if (_startedAt != null) {
      _tripDuration = _simClock!.difference(_startedAt!);
    }

    if (_distanceMeters >= route.totalDistanceMeters) {
      final endSample = route.sampleAtDistance(route.totalDistanceMeters);
      _playbackTimer?.cancel();
      _playbackTimer = null;
      final flushed = _complianceTracker.flush(_simClock ?? _clock());
      if (flushed != null) {
        _recordCompletedEpisode(bus.id, flushed);
      }
      _distanceMeters = route.totalDistanceMeters;
      _simSample = endSample;
      _isRunning = false;
      _isPaused = false;
      _currentLocation = endSample.position;
      _currentHeadingDeg = endSample.headingDeg;
      _currentSpeedKmh = 0.0;
      _lastRecordedSpeedByBus[bus.id] = 0.0;
      _lastRecordedSpeedAtByBus[bus.id] = _clock();
      _currentRoadName = endSample.roadName ?? _currentRoadName;
      _detailNote = 'Simulation complete';

      evaluateSimulationTick(endSample, 0.0, timestamp: _simClock);
      _syncEphemeralDemoRating(force: true);
      notifyListeners();
      return;
    }

    final sample = route.sampleAtDistance(_distanceMeters);
    final stepRoadName = sample.roadName;
    final nextDisplayRoad = (stepRoadName != null && stepRoadName.isNotEmpty)
        ? stepRoadName
        : _currentRoadName;

    _simSample = sample;
    _currentLocation = sample.position;
    _currentHeadingDeg = sample.headingDeg;
    _currentSpeedKmh = speedKmh;
    _lastRecordedSpeedByBus[bus.id] = speedKmh;
    _lastRecordedSpeedAtByBus[bus.id] = _clock();
    _currentRoadName = nextDisplayRoad;

    final wallNow = _clock();
    if (forceComplianceEvaluation ||
        _lastPipelineWallAt == null ||
        wallNow.difference(_lastPipelineWallAt!) >=
            const Duration(seconds: 1)) {
      _lastPipelineWallAt = wallNow;
      evaluateSimulationTick(sample, speedKmh, timestamp: _simClock);
    }

    notifyListeners();
  }

  /// Synchronously evaluates one route sample against road limits & compliance.
  @visibleForTesting
  void evaluateSimulationTick(
    SimulatedRouteSample sample,
    double speedKmh, {
    DateTime? timestamp,
  }) {
    if (!_isDemoActive || _activeBus == null) return;

    final simNow = timestamp ?? _simClock ?? _clock();
    final busType = _activeBus!.busType;
    final stepName = sample.roadName?.trim();
    final effectiveRoadData = _lastRoadData ??
        ((stepName != null && stepName.isNotEmpty)
            ? RoadData(
                name: stepName,
                fetchedAt: simNow,
                queryLat: sample.position.latitude,
                queryLng: sample.position.longitude,
              )
            : null);

    final resolved = _resolver.resolve(
      busType: busType,
      lat: sample.position.latitude,
      lng: sample.position.longitude,
      roadData: effectiveRoadData,
      manualOverrideKmh: _manualLimitOverride,
    );

    _evaluateCompliance(
      lat: sample.position.latitude,
      lng: sample.position.longitude,
      speedKmh: speedKmh,
      resolved: resolved,
      timestamp: simNow,
    );
    _syncEphemeralDemoRating();
    _maybeRefreshDemoRoadData(sample, busType);
  }

  void _startPlaybackTimer() {
    _playbackTimer?.cancel();
    _playbackTimer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => advancePlaybackStep(dtSimSec: 0.2),
    );
  }

  Future<void> _initRatingCalculator(
    Bus activeBus,
    FeaturedDemoBusPreset? preset,
  ) async {
    final now = _clock();
    Rating? originalBaseline = _sessionInitialBaselines[activeBus.id];
    if (originalBaseline == null) {
      if (preset != null) {
        originalBaseline = preset.toBaselineRating(now);
      } else {
        originalBaseline = await _fetchRating(activeBus.id);
        originalBaseline ??= Rating(
          busId: activeBus.id,
          score: 100.0,
          tripsCounted: 3,
          updatedAt: now,
        );
      }
      _sessionInitialBaselines[activeBus.id] = originalBaseline;
    }
    _initialBaseline = originalBaseline;

    final startingBaseline =
        _sessionDemoRatings[activeBus.id] ?? originalBaseline;
    _ratingCalculator = DemoRatingCalculator(baselineRating: startingBaseline);
    _liveScore = startingBaseline.score;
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
      timestamp: timestamp ?? _clock(),
      accuracyM: accuracyM,
      skipSmoothing: skipSmoothing,
    );

    final isDebouncedOverspeed = update.isDebouncedOverspeed;
    final displayState =
        (update.state == ComplianceState.overspeed && !isDebouncedOverspeed)
            ? ComplianceState.approaching
            : update.state;
    final displaySeverity =
        isDebouncedOverspeed ? update.currentSeverity : null;

    _resolvedLimit = resolved;
    _currentLimitKmh = resolved.effectiveLimitKmh;
    _currentRoadName = _resolveDisplayRoadName(resolved.roadName);
    _currentSeverity = displaySeverity;
    _complianceState = displayState;
    _isOverspeedAlertActive = isDebouncedOverspeed;

    if (!suppressAudio && update.alertToTrigger != null) {
      final feedback = _attachedFeedback ?? _feedbackService;
      final plate = _activeBus?.plateNumber ?? '';
      debugPrint(
        '[DemoAlert] Speed violation triggered: bus=$plate severity=${update.alertToTrigger} speed=${update.smoothedSpeedKmh.toStringAsFixed(1)} limit=${resolved.effectiveLimitKmh.toStringAsFixed(0)} muted=${feedback.isMuted}',
      );
      unawaited(
        feedback.triggerViolationAlert(
          severity: update.alertToTrigger!,
          busPlate: plate,
          speedKmh: update.smoothedSpeedKmh,
          limitKmh: resolved.effectiveLimitKmh,
          roadName: _currentRoadName,
          zoneLabel: resolved.activeZoneLabel ??
              (resolved.isHighRiskZone ? 'High-risk road' : null),
        ),
      );
    }

    final busId = _activeBus?.id;
    if (update.completedEpisode != null && busId != null) {
      _recordCompletedEpisode(busId, update.completedEpisode!);
    } else if (update.alertToTrigger != null) {
      violationsRevision.value++;
      _syncEphemeralDemoRating(force: true);
    } else if (isDebouncedOverspeed) {
      _syncEphemeralDemoRating();
    }
  }

  void _recordCompletedEpisode(
    String busId,
    CompletedViolationEpisode episode,
  ) {
    _violationsThisTrip++;
    final list = _sessionViolationsByBus.putIfAbsent(busId, () => []);
    list.add(
      _episodeToViolation(
        episode,
        id: 'demo_v_${busId}_${list.length + 1}',
        busId: busId,
        timestampOverride: _clock(),
      ),
    );
    violationsRevision.value++;
    _ratingCalculator?.addEpisode(episode, busId: busId);
    _syncEphemeralDemoRating(force: true);
  }

  Violation _episodeToViolation(
    CompletedViolationEpisode episode, {
    required String id,
    required String busId,
    DateTime? timestampOverride,
  }) =>
      Violation(
        id: id,
        tripId: 'ephemeral_demo_trip',
        busId: busId,
        userId: 'demo_user',
        timestamp: timestampOverride ?? episode.timestamp,
        location: GeoPoint(episode.lat, episode.lng),
        speedKmh: episode.peakSpeedKmh,
        limitKmh: episode.limitKmh,
        durationSec: episode.durationSec,
        severity: episode.severity,
        roadName: episode.roadName,
        highRiskZone: episode.highRiskZone,
        roadClass: episode.roadClass,
      );

  void _syncEphemeralDemoRating({bool force = false}) {
    final calc = _ratingCalculator;
    if (calc == null || !_isDemoActive) return;

    final simNow = _simClock ?? _clock();
    final activeEpisode = _complianceTracker.activeEpisodeSnapshot(simNow);
    final wallNow = _clock();
    final minInterval = activeEpisode != null
        ? const Duration(seconds: 1)
        : const Duration(seconds: 4);
    if (!force &&
        _lastScoreSyncAt != null &&
        wallNow.difference(_lastScoreSyncAt!) < minInterval) {
      return;
    }
    _lastScoreSyncAt = wallNow;

    final updated = calc.recalculate(
      demoDistanceKm: _complianceTracker.distanceKm,
      demoDuration: _tripDuration,
      harshEventCount: _complianceTracker.harshEventCount,
      activeEpisode: activeEpisode,
      now: simNow,
    );

    _sessionDemoRatings[updated.busId] = updated;
    _liveScore = updated.score;

    final shouldSave = force ||
        _lastSavedScore != updated.score ||
        _lastSavedViolations != updated.violationsLast30Days;
    if (shouldSave) {
      _lastSavedScore = updated.score;
      _lastSavedViolations = updated.violationsLast30Days;
      unawaited(_saveRating(updated));
    }
  }

  void _maybeRefreshDemoRoadData(
    SimulatedRouteSample sample,
    BusType busType,
  ) {
    if (_isFetchingRoadData || !_isDemoActive) return;
    final now = _clock();
    final movedEnough = _lastOverpassPoint == null ||
        haversineMeters(
              sample.position.latitude,
              sample.position.longitude,
              _lastOverpassPoint!.latitude,
              _lastOverpassPoint!.longitude,
            ) >=
            60.0;
    final staleEnough = _lastOverpassAt == null ||
        now.difference(_lastOverpassAt!) >= const Duration(seconds: 5);
    if (!movedEnough && !staleEnough) return;

    _isFetchingRoadData = true;
    _lastOverpassPoint = sample.position;
    _lastOverpassAt = now;
    final gen = _routeGeneration;
    unawaited(_refreshDemoRoadData(sample, busType, gen));
  }

  Future<void> _refreshDemoRoadData(
    SimulatedRouteSample sample,
    BusType busType,
    int gen,
  ) async {
    try {
      final roadData = await _overpassService.getRoadData(
        sample.position.latitude,
        sample.position.longitude,
        headingDeg: sample.headingDeg,
      );
      if (!_isDemoActive || gen != _routeGeneration) return;
      if (roadData != null) {
        _lastRoadData = roadData;
        final resolved = _resolver.resolve(
          busType: busType,
          lat: sample.position.latitude,
          lng: sample.position.longitude,
          roadData: roadData,
          manualOverrideKmh: _manualLimitOverride,
        );
        _resolvedLimit = resolved;
        _currentLimitKmh = resolved.effectiveLimitKmh;
        _currentRoadName = _resolveDisplayRoadName(resolved.roadName);
        notifyListeners();
      }
    } catch (_) {
      // Non-blocking fallback: existing _lastRoadData and OSRM step name remain active.
    } finally {
      _isFetchingRoadData = false;
    }
  }

  String _resolveDisplayRoadName(String candidateName) {
    if (candidateName.isNotEmpty && candidateName != 'Unknown Road') {
      _lastValidRoadName = candidateName;
      _lastValidRoadPoint = _currentLocation;
      return candidateName;
    }

    if (_simSample?.roadName != null && _simSample!.roadName!.isNotEmpty) {
      _lastValidRoadName = _simSample!.roadName;
      _lastValidRoadPoint = _currentLocation;
      return _simSample!.roadName!;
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

    return 'Local Road';
  }

  /// Clears all cached baselines, demo scores, and violations (useful in tests).
  @visibleForTesting
  void resetAllForTest() {
    stopSimulation();
    _sessionDemoRatings.clear();
    _sessionInitialBaselines.clear();
    _sessionViolationsByBus.clear();
    _lastRecordedSpeedByBus.clear();
    _lastRecordedSpeedAtByBus.clear();
    _ratingCalculator = null;
    _initialBaseline = null;
    _liveScore = null;
    _activeBus = null;
    violationsRevision.value++;
    notifyListeners();
  }
}
