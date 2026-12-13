import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../rating/rating_config.dart';
import '../rating/rating_engine.dart';
import 'destination_resolver.dart';
import 'speed_compliance_tracker.dart';

/// Route-accurate configuration and seeded baseline rating for a featured demo bus.
class FeaturedDemoBusPreset {
  final String busId;
  final String plateNumber;
  final String operatorId;
  final String operatorName;
  final String model;
  final String route;
  final BusType busType;
  final double baselineScore;
  final Map<String, double> baselinePenalties;
  final int baselineTripsCounted;
  final int baselineViolationsLast30Days;
  final DestinationPin origin;
  final DestinationPin destination;

  const FeaturedDemoBusPreset({
    required this.busId,
    required this.plateNumber,
    required this.operatorId,
    required this.operatorName,
    required this.model,
    required this.route,
    required this.busType,
    required this.baselineScore,
    required this.baselinePenalties,
    required this.baselineTripsCounted,
    required this.baselineViolationsLast30Days,
    required this.origin,
    required this.destination,
  });

  /// Offline fallback [Bus] model when Firestore lookup is unavailable.
  Bus toFallbackBus() => Bus(
        id: busId,
        plateNumber: plateNumber,
        operatorId: operatorId,
        operatorName: operatorName,
        model: model,
        route: route,
        busType: busType,
        permitStatus: 'Active',
        inspectionStatus: 'Passed',
        createdAt: DateTime(2026, 1, 1),
      );

  /// Seeded baseline [Rating] restored on every fresh app launch.
  Rating toBaselineRating(DateTime now) => Rating(
        busId: busId,
        score: baselineScore,
        penalties: Map<String, double>.from(baselinePenalties),
        tripsCounted: baselineTripsCounted,
        violationsLast30Days: baselineViolationsLast30Days,
        trend: [RatingPoint(date: now, score: baselineScore)],
        updatedAt: now,
      );
}

/// Registry of the three featured interactive demo buses.
class FeaturedDemoBuses {
  FeaturedDemoBuses._();

  static const wxy1234 = FeaturedDemoBusPreset(
    busId: 'demo_bus_01',
    plateNumber: 'WXY 1234',
    operatorId: 'op_transnasional',
    operatorName: 'Konsortium Bas Ekspres',
    model: 'Scania K410IB',
    route: 'Penang Sentral → TBS Kuala Lumpur (PLUS Highway)',
    busType: BusType.express,
    baselineScore: 89.0,
    baselinePenalties: {
      PenaltyKey.frequency: 6.0,
      PenaltyKey.duration: 2.0,
      PenaltyKey.magnitude: 3.0,
    },
    baselineTripsCounted: 24,
    baselineViolationsLast30Days: 1,
    origin: DestinationPin(
      label: 'Penang Sentral',
      lat: 5.3945,
      lng: 100.3652,
    ),
    destination: DestinationPin(
      label: 'TBS Kuala Lumpur',
      lat: 3.0772,
      lng: 101.7114,
    ),
  );

  static const pnq5678 = FeaturedDemoBusPreset(
    busId: 'demo_bus_02',
    plateNumber: 'PNQ 5678',
    operatorId: 'op_usm_charter',
    operatorName: 'Utara Liner Express',
    model: 'Volvo B11R',
    route: 'Jertih → Tanjung Malim (East-West Highway)',
    busType: BusType.charter,
    baselineScore: 94.0,
    baselinePenalties: {
      PenaltyKey.frequency: 4.5,
      PenaltyKey.duration: 1.5,
      PenaltyKey.magnitude: 0.0,
    },
    baselineTripsCounted: 12,
    baselineViolationsLast30Days: 1,
    origin: DestinationPin(
      label: 'Jertih',
      lat: 5.7366,
      lng: 102.4926,
    ),
    destination: DestinationPin(
      label: 'Tanjung Malim',
      lat: 3.6836,
      lng: 101.5205,
    ),
  );

  static const jdt9012 = FeaturedDemoBusPreset(
    busId: 'demo_bus_03',
    plateNumber: 'JDT 9012',
    operatorId: 'op_causeway_link',
    operatorName: 'Selatan Trans',
    model: 'Hino RM2P',
    route: 'TBS Kuala Lumpur → Larkin Sentral (PLUS Highway)',
    busType: BusType.express,
    baselineScore: 46.0,
    baselinePenalties: {
      PenaltyKey.frequency: 24.0,
      PenaltyKey.duration: 10.0,
      PenaltyKey.magnitude: 20.0,
    },
    baselineTripsCounted: 6,
    baselineViolationsLast30Days: 9,
    origin: DestinationPin(
      label: 'TBS Kuala Lumpur',
      lat: 3.0772,
      lng: 101.7114,
    ),
    destination: DestinationPin(
      label: 'Larkin Sentral',
      lat: 1.4951,
      lng: 103.7429,
    ),
  );

  static const List<FeaturedDemoBusPreset> all = [
    wxy1234,
    pnq5678,
    jdt9012,
  ];

  /// Returns the matching preset for [bus] by ID or normalized plate, or `null`.
  static FeaturedDemoBusPreset? forBus(Bus? bus) {
    if (bus == null) return null;
    final normalizedPlate = Bus.normalizePlate(bus.plateNumber);
    for (final preset in all) {
      if (preset.busId == bus.id ||
          Bus.normalizePlate(preset.plateNumber) == normalizedPlate) {
        return preset;
      }
    }
    return null;
  }

  /// Returns the matching preset by license [plate], or `null`.
  static FeaturedDemoBusPreset? byPlate(String plate) {
    final normalized = Bus.normalizePlate(plate);
    for (final preset in all) {
      if (Bus.normalizePlate(preset.plateNumber) == normalized) {
        return preset;
      }
    }
    return null;
  }
}

/// Ephemeral in-memory rating recalculator for Demo Mode driven strictly by
/// [RatingEngine] and [RatingConfig] formulas without mutating persistent logs.
class DemoRatingCalculator {
  final RatingEngine engine;
  final Rating baselineRating;
  final List<Violation> _demoViolations = [];
  double? _lowestDeductedScore;

  DemoRatingCalculator({
    required this.baselineRating,
    this.engine = const RatingEngine(RatingConfig.standard),
  });

  List<Violation> get demoViolations => List.unmodifiable(_demoViolations);

  Violation _toViolation(
    CompletedViolationEpisode episode, {
    required String id,
    required String busId,
    String userId = 'demo_user',
  }) =>
      Violation(
        id: id,
        tripId: 'ephemeral_demo_trip',
        busId: busId,
        userId: userId,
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

  /// Records a completed simulated overspeed episode in memory only.
  void addEpisode(
    CompletedViolationEpisode episode, {
    required String busId,
    String userId = 'demo_user',
  }) {
    _demoViolations.add(
      _toViolation(
        episode,
        id: 'demo_v_${_demoViolations.length + 1}',
        busId: busId,
        userId: userId,
      ),
    );
  }

  /// Recalculates the live [Rating] using [RatingEngine] over the current
  /// simulated trip combined with [baselineRating].
  Rating recalculate({
    required double demoDistanceKm,
    required Duration demoDuration,
    int harshEventCount = 0,
    CompletedViolationEpisode? activeEpisode,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final safeDistance = math.max(0.0, demoDistanceKm);
    final effectiveDuration = demoDuration >= engine.config.minTripDuration
        ? demoDuration
        : engine.config.minTripDuration;
    final effectiveDistance =
        math.max(safeDistance, engine.config.minTripDistanceKm);

    final allViolations = <Violation>[
      ..._demoViolations,
      if (activeEpisode != null)
        _toViolation(
          activeEpisode,
          id: 'demo_v_active',
          busId: baselineRating.busId,
        ),
    ];

    final demoTrip = Trip(
      id: 'ephemeral_demo_trip',
      busId: baselineRating.busId,
      userId: 'demo_user',
      startTime: at.subtract(effectiveDuration),
      endTime: at,
      status: TripStatus.completed,
      distanceKm: effectiveDistance,
      avgGpsAccuracyM: 5.0,
      violationCount: allViolations.length,
      harshEventCount: harshEventCount,
    );

    final demoRes = engine.calculate(
      busId: baselineRating.busId,
      trips: [demoTrip],
      violations: allViolations,
      now: at,
    );

    final hasDeductedViolation =
        demoRes.violationsCounted > 0 || _lowestDeductedScore != null;
    final baselineExposure = math.max(
      baselineRating.tripsCounted * 25.0,
      engine.config.minExposureKm,
    );
    final dilution = hasDeductedViolation
        ? 1.0
        : baselineExposure / (baselineExposure + safeDistance);

    final basePenalties = _resolveBasePenalties();
    final capByKey = <String, double>{
      PenaltyKey.frequency: engine.config.frequencyCap,
      PenaltyKey.duration: engine.config.durationCap,
      PenaltyKey.magnitude: engine.config.magnitudeCap,
    };

    final combinedPenalties = <String, double>{};
    var totalPenalty = 0.0;
    for (final key in PenaltyKey.all) {
      final basePts = basePenalties[key] ?? 0.0;
      final demoPts = demoRes.details[key]?.points ?? 0.0;
      final cap = capByKey[key] ?? 100.0;
      final pts = math.min(cap, basePts * dilution + demoPts);
      combinedPenalties[key] = (pts * 10).roundToDouble() / 10;
      totalPenalty += pts;
    }

    var score = ((engine.config.baseScore - totalPenalty)
                .clamp(0.0, engine.config.baseScore) *
            10)
        .roundToDouble() /
        10;

    if (hasDeductedViolation) {
      if (_lowestDeductedScore != null && score > _lowestDeductedScore!) {
        score = _lowestDeductedScore!;
      }
      _lowestDeductedScore = _lowestDeductedScore == null
          ? score
          : math.min(_lowestDeductedScore!, score);
    }

    final hasActivity = safeDistance > 0.0 || allViolations.isNotEmpty;
    final updatedTripsCounted = hasActivity
        ? baselineRating.tripsCounted + 1
        : baselineRating.tripsCounted;
    final harshRecent = baselineRating.harshEventsRecent + harshEventCount;

    return Rating(
      busId: baselineRating.busId,
      score: score,
      penalties: combinedPenalties,
      tripsCounted: updatedTripsCounted,
      violationsLast30Days:
          baselineRating.violationsLast30Days + demoRes.violationsCounted,
      trend: RatingEngine.appendTrend(
        baselineRating.trend,
        RatingPoint(date: at, score: score),
      ),
      updatedAt: at,
      harshEventsRecent: harshRecent,
      harshFlagged: harshRecent >= engine.config.harshFlagCount,
    );
  }

  Map<String, double> _resolveBasePenalties() {
    if (baselineRating.penalties.isNotEmpty ||
        baselineRating.score >= engine.config.baseScore) {
      return baselineRating.penalties;
    }
    final deficit = math.max(0.0, engine.config.baseScore - baselineRating.score);
    return {
      PenaltyKey.frequency: deficit * 0.45,
      PenaltyKey.duration: deficit * 0.25,
      PenaltyKey.magnitude: deficit * 0.30,
    };
  }

  /// Clears all ephemeral demo violations recorded during the session.
  void reset() {
    _demoViolations.clear();
    _lowestDeductedScore = null;
  }
}
