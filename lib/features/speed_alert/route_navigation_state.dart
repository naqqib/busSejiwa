import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../test_data/demo_route.dart';
import '../test_data/gps_sample.dart';
import 'speed_zone.dart';

/// Navigation turn cue derived from the route's upcoming leg geometry.
enum TurnDirection { straight, slightLeft, left, slightRight, right, arrive }

/// Nearest active or upcoming speed-monitored zone along the route.
class UpcomingSpeedZone {
  final String name;
  final double limitKmh;
  final double distanceMeters;
  final double lat;
  final double lng;
  final double radiusMeters;
  final bool isInside;
  final ZoneType? zoneType;

  const UpcomingSpeedZone({
    required this.name,
    required this.limitKmh,
    required this.distanceMeters,
    required this.lat,
    required this.lng,
    required this.radiusMeters,
    required this.isInside,
    this.zoneType,
  });
}

/// Result of projecting (map-matching) a raw GPS coordinate onto a road polyline.
class RoadSnapResult {
  final LatLng snappedPoint;
  final double distanceMeters;
  final int segmentIndex;
  final double distanceAlongKm;
  final double totalLengthKm;
  final double segmentBearingDeg;

  const RoadSnapResult({
    required this.snappedPoint,
    required this.distanceMeters,
    required this.segmentIndex,
    required this.distanceAlongKm,
    required this.totalLengthKm,
    required this.segmentBearingDeg,
  });
}

/// Complete navigation & progress state for the active route at a moment in time.
class RouteProgressSnapshot {
  final List<LatLng> completedPoints;
  final List<LatLng> remainingPoints;
  final List<LatLng> fullPoints;
  final double progress;
  final double distanceTraveledKm;
  final double remainingDistanceKm;
  final double totalDistanceKm;
  final Duration remainingDuration;
  final DateTime eta;
  final RouteWaypoint currentLeg;
  final RouteWaypoint nextWaypoint;
  final double distanceToNextWaypointMeters;
  final TurnDirection nextTurnDirection;
  final UpcomingSpeedZone? upcomingSpeedZone;
  final String startLabel;
  final String endLabel;
  final LatLng? snappedLocation;
  final double deviationFromRouteMeters;
  final double? roadBearingDeg;

  const RouteProgressSnapshot({
    required this.completedPoints,
    required this.remainingPoints,
    required this.fullPoints,
    required this.progress,
    required this.distanceTraveledKm,
    required this.remainingDistanceKm,
    required this.totalDistanceKm,
    required this.remainingDuration,
    required this.eta,
    required this.currentLeg,
    required this.nextWaypoint,
    required this.distanceToNextWaypointMeters,
    required this.nextTurnDirection,
    this.upcomingSpeedZone,
    required this.startLabel,
    required this.endLabel,
    this.snappedLocation,
    this.deviationFromRouteMeters = 0.0,
    this.roadBearingDeg,
  });
}

/// Pure route-progress, ETA, map-matching, turn-cue, and proximity-zone calculator.
class RouteNavigationCalculator {
  const RouteNavigationCalculator._();

  /// Computes cumulative distance in km for each waypoint of [route].
  static List<double> cumulativeKm(SimRoute route) {
    final cum = <double>[0.0];
    var total = 0.0;
    for (var i = 0; i < route.waypoints.length - 1; i++) {
      final a = route.waypoints[i];
      final b = route.waypoints[i + 1];
      total += haversineKm(a.lat, a.lng, b.lat, b.lng);
      cum.add(total);
    }
    return cum;
  }

  /// Computes cumulative distance in km for each vertex of a [polyline].
  static List<double> cumulativeKmForPoints(List<LatLng> polyline) {
    if (polyline.isEmpty) return const [0.0];
    final cum = <double>[0.0];
    var total = 0.0;
    for (var i = 0; i < polyline.length - 1; i++) {
      final a = polyline[i];
      final b = polyline[i + 1];
      total += haversineKm(a.latitude, a.longitude, b.latitude, b.longitude);
      cum.add(total);
    }
    return cum;
  }

  /// Projects [point] onto the closest segment of [polyline] (map-matching).
  static RoadSnapResult snapToPolyline(LatLng point, List<LatLng> polyline) {
    assert(polyline.isNotEmpty, 'Polyline must have at least one point');
    if (polyline.length == 1) {
      final only = polyline.first;
      return RoadSnapResult(
        snappedPoint: only,
        distanceMeters: haversineMeters(
          point.latitude,
          point.longitude,
          only.latitude,
          only.longitude,
        ),
        segmentIndex: 0,
        distanceAlongKm: 0.0,
        totalLengthKm: 0.0,
        segmentBearingDeg: 0.0,
      );
    }

    final cumKm = cumulativeKmForPoints(polyline);
    var bestDistanceMeters = double.infinity;
    var bestSegmentIndex = 0;
    var bestT = 0.0;

    for (var i = 0; i < polyline.length - 1; i++) {
      final a = polyline[i];
      final b = polyline[i + 1];
      final proj = _projectOntoSegment(
        point.latitude,
        point.longitude,
        a.latitude,
        a.longitude,
        b.latitude,
        b.longitude,
      );
      if (proj.distanceMeters < bestDistanceMeters) {
        bestDistanceMeters = proj.distanceMeters;
        bestSegmentIndex = i;
        bestT = proj.t;
      }
    }

    final a = polyline[bestSegmentIndex];
    final b = polyline[bestSegmentIndex + 1];
    final snappedPoint = LatLng(
      a.latitude + (b.latitude - a.latitude) * bestT,
      a.longitude + (b.longitude - a.longitude) * bestT,
    );
    final segLenKm = cumKm[bestSegmentIndex + 1] - cumKm[bestSegmentIndex];
    final distanceAlongKm = cumKm[bestSegmentIndex] + segLenKm * bestT;
    final segBearing = bearingDeg(
      a.latitude,
      a.longitude,
      b.latitude,
      b.longitude,
    );

    return RoadSnapResult(
      snappedPoint: snappedPoint,
      distanceMeters: bestDistanceMeters,
      segmentIndex: bestSegmentIndex,
      distanceAlongKm: distanceAlongKm,
      totalLengthKm: cumKm.last,
      segmentBearingDeg: segBearing,
    );
  }

  /// Builds a dense road-snapped [SimRoute] by combining OSRM [roadGeometry]
  /// with the speed limits and risk metadata from [baseRoute].
  static SimRoute buildRoadSnappedSimRoute(
    SimRoute baseRoute,
    List<LatLng> roadGeometry, {
    double minStepMeters = 12.0,
  }) {
    if (roadGeometry.length < 2) return baseRoute;

    final mappedIndices = _mapWaypointsToGeometryIndices(
      baseRoute.waypoints,
      roadGeometry,
    );

    final keptIndices = <int>{0, roadGeometry.length - 1, ...mappedIndices};
    var lastKeptPoint = roadGeometry.first;
    for (var i = 1; i < roadGeometry.length - 1; i++) {
      if (keptIndices.contains(i)) {
        lastKeptPoint = roadGeometry[i];
        continue;
      }
      final prev = roadGeometry[i - 1];
      final curr = roadGeometry[i];
      final next = roadGeometry[i + 1];
      final dist = haversineMeters(
        lastKeptPoint.latitude,
        lastKeptPoint.longitude,
        curr.latitude,
        curr.longitude,
      );
      final b1 = bearingDeg(
        prev.latitude,
        prev.longitude,
        curr.latitude,
        curr.longitude,
      );
      final b2 = bearingDeg(
        curr.latitude,
        curr.longitude,
        next.latitude,
        next.longitude,
      );
      final turnAngle = (((b2 - b1 + 540.0) % 360.0) - 180.0).abs();
      if (dist >= minStepMeters || turnAngle >= 20.0) {
        keptIndices.add(i);
        lastKeptPoint = curr;
      }
    }

    final sortedIndices = keptIndices.toList()..sort();
    final denseWaypoints = <RouteWaypoint>[];
    var legIndex = 0;

    for (final idx in sortedIndices) {
      while (legIndex + 1 < mappedIndices.length - 1 &&
          idx >= mappedIndices[legIndex + 1]) {
        legIndex++;
      }
      final leg = baseRoute.waypoints[legIndex];
      String name = leg.roadName;
      if (idx == 0) {
        name = baseRoute.waypoints.first.name;
      } else if (idx == roadGeometry.length - 1) {
        name = baseRoute.waypoints.last.name;
      } else {
        for (var w = 1; w < mappedIndices.length - 1; w++) {
          if (mappedIndices[w] == idx) {
            name = baseRoute.waypoints[w].name;
            break;
          }
        }
      }
      final pt = roadGeometry[idx];
      denseWaypoints.add(
        RouteWaypoint(
          name,
          pt.latitude,
          pt.longitude,
          limitKmh: leg.limitKmh,
          highRisk: leg.highRisk,
          roadName: leg.roadName,
        ),
      );
    }

    if (denseWaypoints.length < 2) return baseRoute;
    return SimRoute(baseRoute.name, denseWaypoints);
  }

  /// Builds a [RouteProgressSnapshot] from a known [distanceKm] along [route].
  static RouteProgressSnapshot fromDistanceKm(
    SimRoute route, {
    required double distanceKm,
    required LatLng currentLocation,
    required double currentSpeedKmh,
    DateTime? now,
    List<SpeedZone> localZones = const [],
    List<LatLng>? roadGeometry,
    double? totalDistanceOverrideKm,
  }) {
    final currentTime = now ?? DateTime.now();

    if (roadGeometry != null && roadGeometry.length >= 2) {
      final snap = snapToPolyline(currentLocation, roadGeometry);
      final roadCum = cumulativeKmForPoints(roadGeometry);
      final roadTotalKm = roadCum.last;
      final routeCum = cumulativeKm(route);
      final denomKm = totalDistanceOverrideKm ?? routeCum.last;
      final ratio = denomKm <= 0
          ? 0.0
          : (distanceKm / denomKm).clamp(0.0, 1.0);
      final targetRoadKm = ratio * roadTotalKm;

      var segIndex = 0;
      for (var i = 0; i < roadCum.length - 1; i++) {
        if (targetRoadKm >= roadCum[i]) {
          segIndex = i;
        }
      }

      return _buildFromRoadGeometry(
        route,
        roadGeometry: roadGeometry,
        roadCumKm: roadCum,
        distanceAlongRoadKm: targetRoadKm,
        snappedPoint: snap.distanceMeters <= 120.0
            ? snap.snappedPoint
            : currentLocation,
        segmentIndex: segIndex,
        deviationMeters: snap.distanceMeters,
        roadBearingDeg: snap.segmentBearingDeg,
        currentSpeedKmh: currentSpeedKmh,
        now: currentTime,
        localZones: localZones,
      );
    }

    final cumKm = cumulativeKm(route);
    final totalKm = cumKm.last;
    final clampedKm = distanceKm.clamp(0.0, totalKm).toDouble();
    final remainingKm = math.max(0.0, totalKm - clampedKm);
    final progress = totalKm <= 0 ? 1.0 : (clampedKm / totalKm).clamp(0.0, 1.0);

    final fullPoints = [
      for (final wp in route.waypoints) LatLng(wp.lat, wp.lng),
    ];

    final completed = <LatLng>[];
    final remaining = <LatLng>[currentLocation];
    var nextIndex = route.waypoints.length - 1;
    var foundNext = false;

    for (var i = 0; i < route.waypoints.length; i++) {
      final pt = LatLng(route.waypoints[i].lat, route.waypoints[i].lng);
      if (cumKm[i] <= clampedKm + 1e-6) {
        completed.add(pt);
      } else {
        if (!foundNext) {
          nextIndex = i;
          foundNext = true;
        }
        remaining.add(pt);
      }
    }

    if (completed.isEmpty && fullPoints.isNotEmpty) {
      completed.add(fullPoints.first);
    }
    completed.add(currentLocation);
    if (remaining.length < 2 && fullPoints.isNotEmpty) {
      remaining.add(fullPoints.last);
    }

    final currentLegIndex = (nextIndex - 1).clamp(0, route.waypoints.length - 2);
    final currentLeg = route.waypoints[currentLegIndex];
    final nextWaypoint = route.waypoints[nextIndex];
    final distanceToNextMeters =
        math.max(0.0, (cumKm[nextIndex] - clampedKm) * 1000.0);

    final nextTurn = _computeTurnDirection(
      route,
      currentLegIndex: currentLegIndex,
      nextIndex: nextIndex,
      remainingKm: remainingKm,
    );

    final effectiveSpeedKmh = currentSpeedKmh >= 15.0
        ? currentSpeedKmh
        : math.max(30.0, currentLeg.limitKmh * 0.75);
    final remainingSeconds = (remainingKm / effectiveSpeedKmh * 3600.0).round();
    final remainingDuration = Duration(seconds: math.max(0, remainingSeconds));
    final eta = currentTime.add(remainingDuration);

    final upcomingZone = _findUpcomingSpeedZone(
      route,
      cumKm: cumKm,
      clampedKm: clampedKm,
      currentLocation: currentLocation,
      now: currentTime,
      localZones: localZones,
    );

    return RouteProgressSnapshot(
      completedPoints: completed,
      remainingPoints: remaining,
      fullPoints: fullPoints,
      progress: progress,
      distanceTraveledKm: clampedKm,
      remainingDistanceKm: remainingKm,
      totalDistanceKm: totalKm,
      remainingDuration: remainingDuration,
      eta: eta,
      currentLeg: currentLeg,
      nextWaypoint: nextWaypoint,
      distanceToNextWaypointMeters: distanceToNextMeters,
      nextTurnDirection: nextTurn,
      upcomingSpeedZone: upcomingZone,
      startLabel: route.waypoints.first.name,
      endLabel: route.waypoints.last.name,
    );
  }

  /// Projects a live GPS [currentLocation] onto [roadGeometry] (when available)
  /// or [route] waypoints and computes road-aligned progress.
  static RouteProgressSnapshot fromGpsPosition(
    SimRoute route, {
    required LatLng currentLocation,
    required double currentSpeedKmh,
    DateTime? now,
    List<SpeedZone> localZones = const [],
    List<LatLng>? roadGeometry,
  }) {
    if (roadGeometry != null && roadGeometry.length >= 2) {
      final snap = snapToPolyline(currentLocation, roadGeometry);
      final roadCum = cumulativeKmForPoints(roadGeometry);
      return _buildFromRoadGeometry(
        route,
        roadGeometry: roadGeometry,
        roadCumKm: roadCum,
        distanceAlongRoadKm: snap.distanceAlongKm,
        snappedPoint: snap.snappedPoint,
        segmentIndex: snap.segmentIndex,
        deviationMeters: snap.distanceMeters,
        roadBearingDeg: snap.segmentBearingDeg,
        currentSpeedKmh: currentSpeedKmh,
        now: now ?? DateTime.now(),
        localZones: localZones,
      );
    }

    final cumKm = cumulativeKm(route);
    var bestDistanceMeters = double.infinity;
    var bestKmAlong = 0.0;

    for (var i = 0; i < route.waypoints.length - 1; i++) {
      final a = route.waypoints[i];
      final b = route.waypoints[i + 1];
      final projection = _projectOntoSegment(
        currentLocation.latitude,
        currentLocation.longitude,
        a.lat,
        a.lng,
        b.lat,
        b.lng,
      );
      if (projection.distanceMeters < bestDistanceMeters) {
        bestDistanceMeters = projection.distanceMeters;
        final segLenKm = cumKm[i + 1] - cumKm[i];
        bestKmAlong = cumKm[i] + segLenKm * projection.t;
      }
    }

    return fromDistanceKm(
      route,
      distanceKm: bestKmAlong,
      currentLocation: currentLocation,
      currentSpeedKmh: currentSpeedKmh,
      now: now,
      localZones: localZones,
    );
  }

  static RouteProgressSnapshot _buildFromRoadGeometry(
    SimRoute route, {
    required List<LatLng> roadGeometry,
    required List<double> roadCumKm,
    required double distanceAlongRoadKm,
    required LatLng snappedPoint,
    required int segmentIndex,
    required double deviationMeters,
    required double roadBearingDeg,
    required double currentSpeedKmh,
    required DateTime now,
    required List<SpeedZone> localZones,
  }) {
    final totalKm = roadCumKm.last;
    final clampedKm = distanceAlongRoadKm.clamp(0.0, totalKm).toDouble();
    final remainingKm = math.max(0.0, totalKm - clampedKm);
    final progress = totalKm <= 0 ? 1.0 : (clampedKm / totalKm).clamp(0.0, 1.0);

    final completed = <LatLng>[
      ...roadGeometry.sublist(0, (segmentIndex + 1).clamp(1, roadGeometry.length)),
      snappedPoint,
    ];
    final remaining = <LatLng>[
      snappedPoint,
      ...roadGeometry.sublist((segmentIndex + 1).clamp(0, roadGeometry.length - 1)),
    ];
    if (remaining.length < 2) {
      remaining.add(roadGeometry.last);
    }

    final mappedIndices = _mapWaypointsToGeometryIndices(
      route.waypoints,
      roadGeometry,
    );
    final wpRoadCum = [
      for (final idx in mappedIndices) roadCumKm[idx],
    ];

    var nextIndex = route.waypoints.length - 1;
    for (var i = 0; i < wpRoadCum.length; i++) {
      if (wpRoadCum[i] > clampedKm + 1e-6) {
        nextIndex = i;
        break;
      }
    }

    final currentLegIndex = (nextIndex - 1).clamp(0, route.waypoints.length - 2);
    final currentLeg = route.waypoints[currentLegIndex];
    final nextWaypoint = route.waypoints[nextIndex];
    final distanceToNextMeters =
        math.max(0.0, (wpRoadCum[nextIndex] - clampedKm) * 1000.0);

    final nextTurn = _computeTurnDirection(
      route,
      currentLegIndex: currentLegIndex,
      nextIndex: nextIndex,
      remainingKm: remainingKm,
    );

    final effectiveSpeedKmh = currentSpeedKmh >= 15.0
        ? currentSpeedKmh
        : math.max(30.0, currentLeg.limitKmh * 0.75);
    final remainingSeconds = (remainingKm / effectiveSpeedKmh * 3600.0).round();
    final remainingDuration = Duration(seconds: math.max(0, remainingSeconds));
    final eta = now.add(remainingDuration);

    final upcomingZone = _findUpcomingSpeedZone(
      route,
      cumKm: wpRoadCum,
      clampedKm: clampedKm,
      currentLocation: snappedPoint,
      now: now,
      localZones: localZones,
    );

    return RouteProgressSnapshot(
      completedPoints: completed,
      remainingPoints: remaining,
      fullPoints: roadGeometry,
      progress: progress,
      distanceTraveledKm: clampedKm,
      remainingDistanceKm: remainingKm,
      totalDistanceKm: totalKm,
      remainingDuration: remainingDuration,
      eta: eta,
      currentLeg: currentLeg,
      nextWaypoint: nextWaypoint,
      distanceToNextWaypointMeters: distanceToNextMeters,
      nextTurnDirection: nextTurn,
      upcomingSpeedZone: upcomingZone,
      startLabel: route.waypoints.first.name,
      endLabel: route.waypoints.last.name,
      snappedLocation: snappedPoint,
      deviationFromRouteMeters: deviationMeters,
      roadBearingDeg: roadBearingDeg,
    );
  }

  static List<int> _mapWaypointsToGeometryIndices(
    List<RouteWaypoint> waypoints,
    List<LatLng> roadGeometry,
  ) {
    final mapped = <int>[];
    var minSearchIdx = 0;
    for (var w = 0; w < waypoints.length; w++) {
      if (w == 0) {
        mapped.add(0);
        continue;
      }
      if (w == waypoints.length - 1) {
        mapped.add(roadGeometry.length - 1);
        continue;
      }
      final wp = waypoints[w];
      var bestIdx = minSearchIdx;
      var bestDist = double.infinity;
      for (var i = minSearchIdx; i < roadGeometry.length; i++) {
        final d = haversineMeters(
          wp.lat,
          wp.lng,
          roadGeometry[i].latitude,
          roadGeometry[i].longitude,
        );
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      mapped.add(bestIdx);
      minSearchIdx = bestIdx;
    }
    return mapped;
  }

  static TurnDirection _computeTurnDirection(
    SimRoute route, {
    required int currentLegIndex,
    required int nextIndex,
    required double remainingKm,
  }) {
    if (nextIndex >= route.waypoints.length - 1 && remainingKm <= 0.35) {
      return TurnDirection.arrive;
    }
    if (nextIndex >= route.waypoints.length - 1) {
      return TurnDirection.straight;
    }

    final a = route.waypoints[currentLegIndex];
    final b = route.waypoints[nextIndex];
    final c = route.waypoints[nextIndex + 1];

    final bearing1 = bearingDeg(a.lat, a.lng, b.lat, b.lng);
    final bearing2 = bearingDeg(b.lat, b.lng, c.lat, c.lng);
    final signedDelta = ((bearing2 - bearing1 + 540.0) % 360.0) - 180.0;
    final absDelta = signedDelta.abs();

    if (absDelta < 18.0) return TurnDirection.straight;
    if (absDelta <= 55.0) {
      return signedDelta < 0
          ? TurnDirection.slightLeft
          : TurnDirection.slightRight;
    }
    return signedDelta < 0 ? TurnDirection.left : TurnDirection.right;
  }

  static UpcomingSpeedZone? _findUpcomingSpeedZone(
    SimRoute route, {
    required List<double> cumKm,
    required double clampedKm,
    required LatLng currentLocation,
    required DateTime now,
    required List<SpeedZone> localZones,
  }) {
    UpcomingSpeedZone? best;

    void consider(UpcomingSpeedZone candidate) {
      if (best == null) {
        best = candidate;
        return;
      }
      if (candidate.isInside && !best!.isInside) {
        best = candidate;
        return;
      }
      if (candidate.isInside == best!.isInside &&
          candidate.distanceMeters < best!.distanceMeters) {
        best = candidate;
      }
    }

    // 1. Check route high-risk waypoints ahead (or currently passing through).
    for (var i = 0; i < route.waypoints.length; i++) {
      final wp = route.waypoints[i];
      if (!wp.highRisk) continue;
      final deltaMeters = (cumKm[i] - clampedKm) * 1000.0;
      final directMeters = haversineMeters(
        currentLocation.latitude,
        currentLocation.longitude,
        wp.lat,
        wp.lng,
      );
      final isInside = directMeters <= 250.0;
      if (isInside || (deltaMeters >= 0 && deltaMeters <= 1200.0)) {
        consider(UpcomingSpeedZone(
          name: wp.name,
          limitKmh: wp.limitKmh,
          distanceMeters: isInside ? directMeters : deltaMeters,
          lat: wp.lat,
          lng: wp.lng,
          radiusMeters: 250.0,
          isInside: isInside,
        ));
      }
    }

    // 2. Check geofenced local zones (schools, hospitals, high-risk curves).
    for (final zone in localZones) {
      final limit = zone.effectiveLimitAt(now);
      if (limit == null) continue;
      final dist = haversineMeters(
        currentLocation.latitude,
        currentLocation.longitude,
        zone.lat,
        zone.lng,
      );
      final isInside = dist <= zone.radiusMeters;
      if (isInside || dist <= zone.radiusMeters + 600.0) {
        consider(UpcomingSpeedZone(
          name: zone.displayLabel,
          limitKmh: limit,
          distanceMeters: math.max(0.0, isInside ? dist : dist - zone.radiusMeters),
          lat: zone.lat,
          lng: zone.lng,
          radiusMeters: zone.radiusMeters,
          isInside: isInside,
          zoneType: zone.type,
        ));
      }
    }

    return best;
  }

  static ({double t, double distanceMeters}) _projectOntoSegment(
    double lat,
    double lng,
    double aLat,
    double aLng,
    double bLat,
    double bLng,
  ) {
    final cosLat = math.cos(lat * math.pi / 180.0);
    const metersPerDegLat = 111320.0;
    final metersPerDegLon = 111320.0 * cosLat;

    final ax = (aLng - lng) * metersPerDegLon;
    final ay = (aLat - lat) * metersPerDegLat;
    final bx = (bLng - lng) * metersPerDegLon;
    final by = (bLat - lat) * metersPerDegLat;

    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    if (lenSq == 0) {
      return (t: 0.0, distanceMeters: math.sqrt(ax * ax + ay * ay));
    }
    final t = (-(ax * dx + ay * dy) / lenSq).clamp(0.0, 1.0);
    final px = ax + t * dx;
    final py = ay + t * dy;
    return (t: t, distanceMeters: math.sqrt(px * px + py * py));
  }
}

/// Formats distance for top navigation banners and alert strips (`400 m`, `4.8 km`).
String formatDistanceMeters(double meters) {
  final safeMeters = math.max(0.0, meters);
  if (safeMeters < 1000.0) {
    if (safeMeters >= 100.0) {
      final rounded = (safeMeters / 10.0).round() * 10;
      return '$rounded m';
    }
    return '${safeMeters.round()} m';
  }
  final km = safeMeters / 1000.0;
  if (km < 10.0) {
    return '${km.toStringAsFixed(1)} km';
  }
  return '${km.round()} km';
}

/// Formats remaining trip duration (`< 1 min`, `11 min`, `1 hr 12 min`).
String formatEtaDuration(Duration duration) {
  final totalMinutes = duration.inMinutes;
  if (totalMinutes <= 0) return '< 1 min';
  if (totalMinutes < 60) return '$totalMinutes min';
  final hours = totalMinutes ~/ 60;
  final mins = totalMinutes % 60;
  if (mins == 0) return '$hours hr';
  return '$hours hr $mins min';
}

/// Formats clock ETA in 12-hour format (`9:53 AM`, `12:05 PM`).
String formatClockTime(DateTime time) {
  final hour24 = time.hour;
  final suffix = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour12:$minute $suffix';
}
