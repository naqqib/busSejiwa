import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'destination_resolver.dart';
import 'speed_zone.dart';

/// Driving speed profile used in Simulation / Demo Mode.
enum SimulationSpeedProfile {
  safe,
  moderate,
  overspeed;

  /// Human-readable label for UI chips.
  String get label => switch (this) {
        SimulationSpeedProfile.safe => 'Safe',
        SimulationSpeedProfile.moderate => 'Moderate',
        SimulationSpeedProfile.overspeed => 'Overspeed',
      };
}

/// A named road segment along a simulated OSRM route.
class SimulatedRoadStep {
  final String roadName;
  final double startDistanceMeters;
  final double endDistanceMeters;

  const SimulatedRoadStep({
    required this.roadName,
    required this.startDistanceMeters,
    required this.endDistanceMeters,
  });
}

/// Instantaneous sampled position, bearing, split polylines, and road name
/// along a [SimulatedRoadRoute].
class SimulatedRouteSample {
  final LatLng position;
  final double headingDeg;
  final double distanceMeters;
  final double progress;
  final List<LatLng> traveledPoints;
  final List<LatLng> remainingPoints;
  final String? roadName;

  const SimulatedRouteSample({
    required this.position,
    required this.headingDeg,
    required this.distanceMeters,
    required this.progress,
    required this.traveledPoints,
    required this.remainingPoints,
    this.roadName,
  });
}

/// Road-snapped OpenStreetMap geometry and street metadata for Simulation Mode.
class SimulatedRoadRoute {
  final List<LatLng> points;
  final List<double> cumulativeMeters;
  final double totalDistanceMeters;
  final double durationSeconds;
  final List<SimulatedRoadStep> roadSteps;
  final String destinationLabel;

  const SimulatedRoadRoute({
    required this.points,
    required this.cumulativeMeters,
    required this.totalDistanceMeters,
    required this.durationSeconds,
    required this.roadSteps,
    required this.destinationLabel,
  });

  /// Returns the street/road name at [distanceMeters] along the route.
  String? roadNameAt(double distanceMeters) {
    if (roadSteps.isEmpty) return null;
    final clamped = distanceMeters.clamp(0.0, totalDistanceMeters);

    for (final step in roadSteps) {
      if (clamped >= step.startDistanceMeters &&
          clamped <= step.endDistanceMeters) {
        if (step.roadName.isNotEmpty) return step.roadName;
        break;
      }
    }

    // Fall back to the nearest named step when traversing an unnamed link.
    String? bestName;
    var bestGap = double.infinity;
    for (final step in roadSteps) {
      if (step.roadName.isEmpty) continue;
      final gap = clamped < step.startDistanceMeters
          ? step.startDistanceMeters - clamped
          : (clamped > step.endDistanceMeters
              ? clamped - step.endDistanceMeters
              : 0.0);
      if (gap < bestGap) {
        bestGap = gap;
        bestName = step.roadName;
      }
    }
    return bestName;
  }

  /// Samples interpolated position, heading, split polylines, and street name
  /// at [distanceMeters] along this road route.
  SimulatedRouteSample sampleAtDistance(double distanceMeters) {
    assert(points.length >= 2, 'SimulatedRoadRoute requires >= 2 points');
    final d = distanceMeters.clamp(0.0, totalDistanceMeters).toDouble();

    var segIndex = 0;
    for (var i = 0; i < cumulativeMeters.length - 1; i++) {
      if (d >= cumulativeMeters[i]) {
        segIndex = i;
      }
    }

    final a = points[segIndex];
    final b = points[segIndex + 1];
    final segLen = cumulativeMeters[segIndex + 1] - cumulativeMeters[segIndex];
    final t = segLen <= 0.0
        ? 0.0
        : ((d - cumulativeMeters[segIndex]) / segLen).clamp(0.0, 1.0);

    final pos = LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );

    final traveled = <LatLng>[
      ...points.sublist(0, segIndex + 1),
      pos,
    ];
    final remaining = <LatLng>[
      pos,
      ...points.sublist(segIndex + 1),
    ];

    final heading = _segmentHeading(segIndex);
    final progress = totalDistanceMeters <= 0.0
        ? 1.0
        : (d / totalDistanceMeters).clamp(0.0, 1.0);

    return SimulatedRouteSample(
      position: pos,
      headingDeg: heading,
      distanceMeters: d,
      progress: progress,
      traveledPoints: traveled,
      remainingPoints: remaining,
      roadName: roadNameAt(d),
    );
  }

  double _segmentHeading(int segIndex) {
    final a = points[segIndex];
    final b = points[segIndex + 1];
    if (haversineMeters(a.latitude, a.longitude, b.latitude, b.longitude) >
        0.5) {
      return _bearingDeg(a, b);
    }
    for (var j = segIndex + 1; j < points.length - 1; j++) {
      if (haversineMeters(
            points[j].latitude,
            points[j].longitude,
            points[j + 1].latitude,
            points[j + 1].longitude,
          ) >
          0.5) {
        return _bearingDeg(points[j], points[j + 1]);
      }
    }
    return 0.0;
  }

  static double _bearingDeg(LatLng a, LatLng b) {
    final lat1 = a.latitude * math.pi / 180.0;
    final lat2 = b.latitude * math.pi / 180.0;
    final dLng = (b.longitude - a.longitude) * math.pi / 180.0;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (math.atan2(y, x) * 180.0 / math.pi + 360.0) % 360.0;
  }
}

/// Outcome of generating a road-snapped simulation route from an origin point.
class DemoRouteResult {
  final SimulatedRoadRoute? route;
  final String? errorMessage;

  const DemoRouteResult({this.route, this.errorMessage});

  bool get isSuccess => route != null;
}

/// Builds realistic OpenStreetMap road-snapped driving routes starting from the
/// user's current coordinate via OSRM, strictly for Simulation / Demo Mode.
class DemoRoadRouteGenerator {
  static const bool _isWeb = identical(0, 0.0);
  static const String _baseUrl = 'https://router.project-osrm.org';
  static const List<double> _candidateBearings = [45.0, 225.0, 135.0, 315.0];
  static const double _defaultOffsetMeters = 2600.0;

  final http.Client _client;

  DemoRoadRouteGenerator({http.Client? client})
      : _client = client ?? http.Client();

  /// Computes a destination point [distanceMeters] away along [bearingDeg]
  /// from [origin] on a spherical Earth (`R = 6,371,000 m`).
  static LatLng destinationOffset(
    LatLng origin, {
    required double distanceMeters,
    required double bearingDeg,
  }) {
    const earthRadiusM = 6371000.0;
    final delta = distanceMeters / earthRadiusM;
    final theta = bearingDeg * math.pi / 180.0;
    final lat1 = origin.latitude * math.pi / 180.0;
    final lon1 = origin.longitude * math.pi / 180.0;

    final sinLat1 = math.sin(lat1);
    final cosLat1 = math.cos(lat1);
    final sinDelta = math.sin(delta);
    final cosDelta = math.cos(delta);

    final lat2 = math.asin(
      sinLat1 * cosDelta + cosLat1 * sinDelta * math.cos(theta),
    );
    final lon2 = lon1 +
        math.atan2(
          math.sin(theta) * sinDelta * cosLat1,
          cosDelta - sinLat1 * math.sin(lat2),
        );

    return LatLng(
      lat2 * 180.0 / math.pi,
      ((lon2 * 180.0 / math.pi + 540.0) % 360.0) - 180.0,
    );
  }

  /// Builds the OSRM GeoJSON + step metadata URI connecting [origin] to [destination].
  static Uri buildRouteUri(LatLng origin, LatLng destination) {
    return Uri.parse(
      '$_baseUrl/route/v1/driving/'
      '${origin.longitude},${origin.latitude};'
      '${destination.longitude},${destination.latitude}'
      '?overview=full&geometries=geojson&steps=true',
    );
  }

  /// Parses an OSRM `/route/v1/driving` JSON payload with `steps=true`.
  static SimulatedRoadRoute? parseRouteResponse(
    Map<String, dynamic> data, {
    String? destinationLabelOverride,
  }) {
    final routes = data['routes'];
    if (routes is! List || routes.isEmpty) return null;
    final first = routes.first;
    if (first is! Map<String, dynamic>) return null;

    final geometry = first['geometry'];
    if (geometry is! Map<String, dynamic>) return null;
    final coords = geometry['coordinates'];
    if (coords is! List || coords.length < 2) return null;

    final points = <LatLng>[];
    for (final item in coords) {
      if (item is List && item.length >= 2) {
        final lon = (item[0] as num?)?.toDouble();
        final lat = (item[1] as num?)?.toDouble();
        if (lat != null && lon != null && lat.isFinite && lon.isFinite) {
          points.add(LatLng(lat, lon));
        }
      }
    }
    if (points.length < 2) return null;

    final cumulativeMeters = <double>[0.0];
    var totalMeters = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      totalMeters += haversineMeters(
        a.latitude,
        a.longitude,
        b.latitude,
        b.longitude,
      );
      cumulativeMeters.add(totalMeters);
    }

    final rawSteps = <({String name, double dist})>[];
    var rawStepTotal = 0.0;
    final legs = first['legs'];
    if (legs is List) {
      for (final leg in legs) {
        if (leg is! Map<String, dynamic>) continue;
        final steps = leg['steps'];
        if (steps is! List) continue;
        for (final step in steps) {
          if (step is! Map<String, dynamic>) continue;
          final rawName = (step['name'] ?? '').toString().trim();
          final rawRef = (step['ref'] ?? '').toString().trim();
          final roadName = rawName.isNotEmpty ? rawName : rawRef;
          final dist = (step['distance'] as num?)?.toDouble() ?? 0.0;
          if (dist >= 0) {
            rawSteps.add((name: roadName, dist: dist));
            rawStepTotal += dist;
          }
        }
      }
    }

    final scale = (rawStepTotal > 0.0 && totalMeters > 0.0)
        ? totalMeters / rawStepTotal
        : 1.0;
    final roadSteps = <SimulatedRoadStep>[];
    var cursor = 0.0;
    for (final s in rawSteps) {
      final start = cursor;
      final end = cursor + s.dist * scale;
      roadSteps.add(
        SimulatedRoadStep(
          roadName: s.name,
          startDistanceMeters: start,
          endDistanceMeters: end,
        ),
      );
      cursor = end;
    }

    String? lastNamedStep;
    for (final step in roadSteps.reversed) {
      if (step.roadName.isNotEmpty) {
        lastNamedStep = step.roadName;
        break;
      }
    }

    final durationSeconds = (first['duration'] as num?)?.toDouble() ?? 0.0;
    final cleanOverride = destinationLabelOverride?.trim();
    final destinationLabel =
        (cleanOverride != null && cleanOverride.isNotEmpty)
            ? cleanOverride
            : (lastNamedStep ??
                'Simulated Route (${(totalMeters / 1000.0).toStringAsFixed(1)} km)');

    return SimulatedRoadRoute(
      points: points,
      cumulativeMeters: cumulativeMeters,
      totalDistanceMeters: totalMeters,
      durationSeconds: durationSeconds,
      roadSteps: roadSteps,
      destinationLabel: destinationLabel,
    );
  }

  Future<SimulatedRoadRoute?> _fetchSingleRoute(
    LatLng from,
    LatLng to, {
    String? destinationLabelOverride,
    double minMeters = 100.0,
    double? maxMeters,
    int minPoints = 4,
  }) async {
    try {
      final response = await _client
          .get(
            buildRouteUri(from, to),
            headers: _isWeb
                ? null
                : const {
                    'User-Agent': 'BusSejiwa/1.0 (com.group20.bussejiwa)',
                    'Accept': 'application/json',
                  },
          )
          .timeout(const Duration(seconds: 7));

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = parseRouteResponse(
            decoded,
            destinationLabelOverride: destinationLabelOverride,
          );
          if (parsed != null &&
              parsed.points.length >= minPoints &&
              parsed.totalDistanceMeters >= minMeters &&
              (maxMeters == null || parsed.totalDistanceMeters <= maxMeters)) {
            return parsed;
          }
        }
      }
    } catch (_) {
      // Gracefully return null so callers can try fallback bearings/origins.
    }
    return null;
  }

  /// Queries OSRM for a real road-snapped route starting at [origin].
  ///
  /// When [destination] is provided, routes dynamically to [destination] from
  /// [origin] first, then falls back to [fallbackOrigin] → [destination], or a
  /// real-road approach to [destination]. Never returns a straight-line fallback.
  Future<DemoRouteResult> generateRouteFrom(
    LatLng origin, {
    DestinationPin? destination,
    LatLng? fallbackOrigin,
    int bearingVariant = 0,
  }) async {
    final totalBearings = _candidateBearings.length;
    final startIdx =
        ((bearingVariant % totalBearings) + totalBearings) % totalBearings;

    if (destination != null) {
      final destPoint = LatLng(destination.lat, destination.lng);
      final directGap = haversineMeters(
        origin.latitude,
        origin.longitude,
        destPoint.latitude,
        destPoint.longitude,
      );
      if (directGap >= 150.0) {
        final direct = await _fetchSingleRoute(
          origin,
          destPoint,
          destinationLabelOverride: destination.label,
          minMeters: 100.0,
          minPoints: 2,
        );
        if (direct != null) {
          return DemoRouteResult(route: direct);
        }
      }

      if (fallbackOrigin != null) {
        final fallbackGap = haversineMeters(
          fallbackOrigin.latitude,
          fallbackOrigin.longitude,
          destPoint.latitude,
          destPoint.longitude,
        );
        if (fallbackGap >= 150.0) {
          final fromHub = await _fetchSingleRoute(
            fallbackOrigin,
            destPoint,
            destinationLabelOverride: destination.label,
            minMeters: 100.0,
            minPoints: 2,
          );
          if (fromHub != null) {
            return DemoRouteResult(route: fromHub);
          }
        }
      }

      for (var offset = 0; offset < totalBearings; offset++) {
        final bearing = _candidateBearings[(startIdx + offset) % totalBearings];
        final approachStart = destinationOffset(
          destPoint,
          distanceMeters: _defaultOffsetMeters,
          bearingDeg: bearing,
        );
        final approach = await _fetchSingleRoute(
          approachStart,
          destPoint,
          destinationLabelOverride: destination.label,
          minMeters: 100.0,
          minPoints: 2,
        );
        if (approach != null) {
          return DemoRouteResult(route: approach);
        }
      }

      return DemoRouteResult(
        errorMessage:
            'Unable to build road route to ${destination.label}. Check internet connection and tap Retry.',
      );
    }

    for (var offset = 0; offset < totalBearings; offset++) {
      final bearing = _candidateBearings[(startIdx + offset) % totalBearings];
      final localDestination = destinationOffset(
        origin,
        distanceMeters: _defaultOffsetMeters,
        bearingDeg: bearing,
      );

      final parsed = await _fetchSingleRoute(
        origin,
        localDestination,
        minMeters: 800.0,
        maxMeters: 12000.0,
        minPoints: 4,
      );
      if (parsed != null) {
        return DemoRouteResult(route: parsed);
      }
    }

    return const DemoRouteResult(
      errorMessage:
          'Unable to build road route from your location. Check internet connection and tap Retry.',
    );
  }

  /// Computes the single streamlined Demo Mode speed (`km/h`) that smoothly
  /// progresses through safe cruising, acceleration into a critical overspeed
  /// burst (`>= 50%` over limit so [RatingEngine] deductions trigger naturally
  /// under [RatingConfig.standard]), deceleration, and safe recovery cruising.
  static double demoSpeedKmh({
    required double effectiveLimitKmh,
    required double progress,
    required double elapsedSec,
  }) {
    final cruise = (effectiveLimitKmh - 6.0).clamp(25.0, 84.0).toDouble();
    final peak =
        math.max(effectiveLimitKmh * 1.56, effectiveLimitKmh + 32.0).clamp(0.0, 150.0).toDouble();
    final ripple = math.sin(elapsedSec * 0.9) * 1.5;

    final cycle = elapsedSec % 30.0;
    final double baseTarget;
    if (cycle < 7.0) {
      baseTarget = (cruise + ripple).clamp(20.0, effectiveLimitKmh - 2.0).toDouble();
    } else if (cycle < 11.0) {
      final t = (cycle - 7.0) / 4.0;
      baseTarget = cruise + (peak - cruise) * t;
    } else if (cycle < 18.0) {
      baseTarget = (peak + ripple * 0.6)
          .clamp(effectiveLimitKmh * 1.52, 150.0)
          .toDouble();
    } else if (cycle < 22.0) {
      final t = (cycle - 18.0) / 4.0;
      baseTarget = peak - (peak - cruise) * t;
    } else {
      baseTarget = (cruise + ripple).clamp(20.0, effectiveLimitKmh - 2.0).toDouble();
    }

    var speed = baseTarget;
    if (elapsedSec < 3.5) {
      final ramp = (elapsedSec / 3.5).clamp(0.0, 1.0);
      speed = 15.0 + (baseTarget - 15.0) * ramp;
    }
    if (progress > 0.94) {
      final decel = ((1.0 - progress) / 0.06).clamp(0.0, 1.0);
      speed = math.max(15.0, speed * (0.3 + 0.7 * decel));
    }
    return speed.clamp(0.0, 150.0).toDouble();
  }

  /// Computes a smooth simulated vehicle speed (`km/h`) for the current step.
  static double targetSpeedKmh({
    required SimulationSpeedProfile profile,
    required double effectiveLimitKmh,
    required double progress,
    required double elapsedSec,
  }) {
    final double baseTarget = switch (profile) {
      SimulationSpeedProfile.safe =>
        (effectiveLimitKmh - 8.0).clamp(20.0, 85.0).toDouble(),
      SimulationSpeedProfile.moderate => () {
          final cycle = elapsedSec % 24.0;
          if (cycle >= 14.0 && cycle < 22.0) {
            return effectiveLimitKmh + 12.0;
          }
          return (effectiveLimitKmh - 5.0).clamp(25.0, 85.0).toDouble();
        }(),
      SimulationSpeedProfile.overspeed => effectiveLimitKmh + 18.0,
    };

    var speed = baseTarget;
    if (elapsedSec < 5.0) {
      final ramp = (elapsedSec / 5.0).clamp(0.25, 1.0);
      speed = baseTarget * ramp;
    }
    if (progress > 0.94) {
      final decel = ((1.0 - progress) / 0.06).clamp(0.0, 1.0);
      speed = math.max(15.0, speed * (0.3 + 0.7 * decel));
    }
    return speed.clamp(0.0, 150.0).toDouble();
  }
}
