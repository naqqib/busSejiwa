import 'dart:math' as math;

import '../../core/models/bus.dart';
import 'local_zone_repository.dart';
import 'speed_limit_overrides.dart';
import 'speed_zone.dart';

/// simpleTable (default): one limit per road type for all buses
///   90 expressway, 80 federal/state, 60 town, 50 taman, 30 station
/// advanced: hafiz's full rules (bus type, urban, school zone, curves)
enum LimitPolicy { simpleTable, advanced }

/// Resolves the effective bus speed limit by intersecting road limits,
/// bus-classification caps (APAD/JPJ SLD), urban heuristics, and sensitive zones.
class SpeedLimitResolver {
  final LimitPolicy policy;
  final LocalZoneRepository zoneRepository;
  final List<TimeWindow>? schoolWindows;
  final bool alwaysOnSchoolCaution;
  final double freshCacheDistanceMeters;
  final Duration freshCacheAge;
  final double maxCacheDistanceMeters;
  final Duration maxCacheAge;

  SpeedLimitResolver({
    this.policy = LimitPolicy.simpleTable,
    LocalZoneRepository? zoneRepository,
    this.schoolWindows,
    this.alwaysOnSchoolCaution = false,
    this.freshCacheDistanceMeters = 250,
    this.freshCacheAge = const Duration(seconds: 30),
    this.maxCacheDistanceMeters = 500,
    this.maxCacheAge = const Duration(seconds: 60),
  }) : zoneRepository = zoneRepository ?? LocalZoneRepository();

  /// Normalizes OSM `highway=*` values (e.g. `motorway_link` -> `motorway`).
  static String? normalizeRoadClass(String? highway) {
    if (highway == null) return null;
    final clean = highway.toLowerCase().trim();
    if (clean.endsWith('_link')) {
      return clean.substring(0, clean.length - '_link'.length);
    }
    return clean;
  }

  /// bus limit by road type (same for every bus)
  static double simpleBusLimitFor(String? highway) {
    final roadClass = normalizeRoadClass(highway);
    return switch (roadClass) {
      'motorway' => 90.0,
      'trunk' || 'primary' || 'secondary' => 80.0,
      'tertiary' || 'unclassified' || 'busway' || 'road' => 60.0,
      'residential' => 50.0,
      'living_street' || 'service' => 30.0,
      _ => 60.0,
    };
  }

  /// no road found / no internet
  static const double simpleFallbackKmh = 60.0;

  /// Legal / operational speed cap (km/h) for [busType] on OSM [highway].
  ///
  /// Express, Excursion, and Charter buses are hard-capped at 90 km/h (SLD),
  /// while Stage buses have lower operational caps due to frequent stops.
  double busClassCapFor(
    BusType busType,
    String? highway, {
    bool isOneway = true,
  }) {
    if (policy == LimitPolicy.simpleTable) return simpleBusLimitFor(highway);
    final roadClass = normalizeRoadClass(highway);
    final isStage = busType == BusType.stage;

    return switch (roadClass) {
      'motorway' => isStage ? 80.0 : 90.0,
      'trunk' => isStage
          ? 70.0
          : (busType == BusType.express && isOneway ? 90.0 : 80.0),
      'primary' => isStage ? 60.0 : 80.0,
      'secondary' => isStage ? 60.0 : 70.0,
      'tertiary' || 'unclassified' => isStage ? 50.0 : 60.0,
      'residential' => isStage ? 40.0 : 50.0,
      'living_street' || 'service' => 30.0,
      _ => isStage ? 60.0 : 80.0,
    };
  }

  /// Parses OSM `maxspeed` / `zone:maxspeed` values into km/h.
  static double? parseOsmSpeed(String? raw) {
    if (raw == null) return null;
    final normalized = raw.toLowerCase().trim();
    if (normalized.isEmpty ||
        normalized == 'none' ||
        normalized == 'signals' ||
        normalized == 'variable') {
      return null;
    }

    const symbolicLimits = <String, double>{
      'my:motorway': 110,
      'my:rural': 90,
      'my:urban': 50,
      'walk': 20,
      'living_street': 20,
    };
    if (symbolicLimits.containsKey(normalized)) {
      return symbolicLimits[normalized];
    }

    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(normalized);
    if (match == null) return null;
    var value = double.tryParse(match.group(1)!);
    if (value == null) return null;

    if (normalized.contains('mph')) {
      value = ((value * 1.60934) / 5.0).round() * 5.0;
    }
    if (value < 5 || value > 150) return null;
    return value;
  }

  /// Parses OSM `maxspeed:conditional` (e.g. `30 @ (Mo-Fr 06:30-08:00,12:30-14:30)`).
  static double? parseConditionalSpeed(String? raw, DateTime now) {
    if (raw == null || raw.trim().isEmpty) return null;
    double? lowestActive;

    for (final clause in raw.split(';')) {
      final atIndex = clause.indexOf('@');
      if (atIndex <= 0) continue;

      final speed = parseOsmSpeed(clause.substring(0, atIndex));
      if (speed == null) continue;

      var condition = clause.substring(atIndex + 1).trim();
      if (condition.startsWith('(') && condition.endsWith(')')) {
        condition = condition.substring(1, condition.length - 1).trim();
      }
      if (_matchesOsmCondition(condition, now)) {
        if (lowestActive == null || speed < lowestActive) {
          lowestActive = speed;
        }
      }
    }
    return lowestActive;
  }

  static bool _matchesOsmCondition(String condition, DateTime now) {
    if (condition.isEmpty) return false;
    final dayMatch = RegExp(
      r'\b(Mo|Tu|We|Th|Fr|Sa|Su)(?:-(Mo|Tu|We|Th|Fr|Sa|Su))?\b',
      caseSensitive: false,
    ).firstMatch(condition);

    if (dayMatch != null) {
      final weekdays = _parseWeekdaySpan(
        dayMatch.group(1)!,
        dayMatch.group(2),
      );
      if (!weekdays.contains(now.weekday)) return false;
    }

    final timeMatches = RegExp(
      r'(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})',
    ).allMatches(condition).toList();

    if (timeMatches.isEmpty) {
      // Day-only condition matched above.
      return dayMatch != null;
    }

    final minuteOfDay = now.hour * 60 + now.minute;
    for (final m in timeMatches) {
      final start = int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
      final end = int.parse(m.group(3)!) * 60 + int.parse(m.group(4)!);
      if (minuteOfDay >= start && minuteOfDay <= end) {
        return true;
      }
    }
    return false;
  }

  static Set<int> _parseWeekdaySpan(String startDay, String? endDay) {
    const dayMap = <String, int>{
      'mo': DateTime.monday,
      'tu': DateTime.tuesday,
      'we': DateTime.wednesday,
      'th': DateTime.thursday,
      'fr': DateTime.friday,
      'sa': DateTime.saturday,
      'su': DateTime.sunday,
    };
    final start = dayMap[startDay.toLowerCase()];
    if (start == null) return const {};
    if (endDay == null) return {start};
    final end = dayMap[endDay.toLowerCase()];
    if (end == null) return {start};

    final days = <int>{};
    var cur = start;
    for (var i = 0; i < 7; i++) {
      days.add(cur);
      if (cur == end) break;
      cur = cur == 7 ? 1 : cur + 1;
    }
    return days;
  }

  /// Resolves the active speed limit for [busType] at ([lat], [lng]).
  ResolvedSpeedLimit resolve({
    required BusType busType,
    required double lat,
    required double lng,
    RoadData? roadData,
    DateTime? now,
    double? manualOverrideKmh,
    int nearbyBusStopCount = 0,
  }) {
    final currentTime = now ?? DateTime.now();

    if (manualOverrideKmh != null) {
      return ResolvedSpeedLimit(
        effectiveLimitKmh: manualOverrideKmh,
        roadLimitKmh: manualOverrideKmh,
        busClassCapKmh: manualOverrideKmh,
        source: LimitSource.manualOverride,
        roadName: roadData?.name ?? 'Manual Override',
        roadClass: normalizeRoadClass(roadData?.highway),
        reason: 'Manual Override (${manualOverrideKmh.toInt()} km/h)',
        busClassRule: '${_busLabel(busType)} • Manual Override',
        isHighRiskZone: roadData?.isHighRiskGeometry ?? false,
        confidence: 1.0,
      );
    }

    final distanceFromCache = roadData == null
        ? double.infinity
        : haversineMeters(lat, lng, roadData.queryLat, roadData.queryLng);
    final ageFromCache = roadData == null
        ? const Duration(days: 1)
        : currentTime.difference(roadData.fetchedAt).abs();

    final isWithinHysteresis = roadData != null &&
        distanceFromCache <= maxCacheDistanceMeters &&
        ageFromCache <= maxCacheAge;
    final isFresh = roadData != null &&
        distanceFromCache <= freshCacheDistanceMeters &&
        ageFromCache <= freshCacheAge;

    final isStale = !isWithinHysteresis;
    final retainedByHysteresis = isWithinHysteresis && !isFresh;
    final effectiveRoad = isStale ? null : roadData;
    final roadClass = normalizeRoadClass(effectiveRoad?.highway);

    final busClassCap = effectiveRoad == null
        ? _conservativeFallbackFor(busType)
        : busClassCapFor(
            busType,
            effectiveRoad.highway,
            isOneway: effectiveRoad.isOneway,
          );

    double roadLimit = busClassCap;
    LimitSource source = effectiveRoad == null
        ? LimitSource.defaultFallback
        : LimitSource.highwayFallback;
    var hasExplicitTag = false;
    final advanced = policy == LimitPolicy.advanced;

    if (effectiveRoad != null) {
      if (effectiveRoad.busMaxspeedKmh != null) {
        roadLimit = effectiveRoad.busMaxspeedKmh!;
        source = LimitSource.explicitBusTag;
        hasExplicitTag = true;
      } else {
        // school hours limit, advanced only
        final conditional = advanced
            ? parseConditionalSpeed(effectiveRoad.conditionalMaxspeed, currentTime)
            : null;
        final posted = effectiveRoad.maxspeedKmh ??
            parseOsmSpeed(effectiveRoad.sourceMaxspeed);
        if (conditional != null && posted != null) {
          roadLimit = math.min(conditional, posted);
          source = LimitSource.explicitMaxspeed;
          hasExplicitTag = true;
        } else if (conditional != null) {
          roadLimit = conditional;
          source = LimitSource.explicitMaxspeed;
          hasExplicitTag = true;
        } else if (posted != null) {
          roadLimit = posted;
          source = LimitSource.explicitMaxspeed;
          hasExplicitTag = true;
        }
      }

      final zoneMax = parseOsmSpeed(effectiveRoad.zoneMaxspeed);
      if (zoneMax != null && zoneMax < roadLimit) {
        roadLimit = zoneMax;
        if (!hasExplicitTag) {
          source = LimitSource.explicitMaxspeed;
          hasExplicitTag = true;
        }
      }

      final federalCap = zoneRepository.globalFederalCapKmh;
      if (federalCap != null &&
          (roadClass == 'trunk' ||
              roadClass == 'primary' ||
              roadClass == 'secondary') &&
          federalCap < roadLimit) {
        roadLimit = federalCap;
      }

      if (advanced && !hasExplicitTag) {
        final isUrban = _isUrbanContext(
          effectiveRoad,
          nearbyBusStopCount: nearbyBusStopCount,
        );
        if (isUrban) {
          final urbanCap = (roadClass == 'trunk' ||
                  roadClass == 'primary' ||
                  roadClass == 'secondary')
              ? 60.0
              : 50.0;
          roadLimit = math.min(roadLimit, urbanCap);
          source = LimitSource.urbanHeuristic;
        }
      }

      if (advanced && effectiveRoad.isUnpaved) {
        roadLimit = math.min(roadLimit, 40.0);
      }
      if (advanced && effectiveRoad.hasTrafficCalming) {
        roadLimit = math.min(roadLimit, 30.0);
      }
      if (advanced &&
          (effectiveRoad.hasSharpCurve || effectiveRoad.hasSteepIncline) &&
          source != LimitSource.explicitBusTag) {
        roadLimit = math.max(30.0, math.min(roadLimit, busClassCap - 10.0));
      }
    } else if (advanced && nearbyBusStopCount >= 3) {
      roadLimit = math.min(roadLimit, 50.0);
      source = LimitSource.urbanHeuristic;
    }

    // our own fixes for known roads (speed_limit_overrides.dart)
    final override = SpeedLimitOverrides.limitFor(effectiveRoad?.name);
    if (override != null) {
      roadLimit = math.min(override, 90.0);
      source = LimitSource.manualOverride;
    }

    // Merge offline geofences and OSM POIs into strictest sensitive zone cap.
    // school / hospital zones, advanced only
    final osmZones = effectiveRoad?.nearbyPois.map((p) => p.toSpeedZone(
              schoolWindows: schoolWindows,
              alwaysOnSchoolCaution: alwaysOnSchoolCaution,
            )) ??
        const <SpeedZone>[];
    final strictestZone = advanced
        ? zoneRepository.strictestZoneAt(
            lat,
            lng,
            currentTime,
            extraZones: osmZones,
          )
        : null;
    final zoneCap = strictestZone?.effectiveLimitAt(currentTime);

    var effectiveLimit =
        override != null ? roadLimit : math.min(roadLimit, busClassCap);
    String? activeZoneLabel;
    if (zoneCap != null && zoneCap <= effectiveLimit) {
      effectiveLimit = zoneCap;
      source = LimitSource.sensitiveZone;
      activeZoneLabel = strictestZone!.displayLabel;
    }

    final isHighRisk =
        (strictestZone != null &&
            strictestZone.isHighRisk &&
            strictestZone.isActiveAt(currentTime)) ||
        (effectiveRoad?.isHighRiskGeometry ?? false);

    final confidence = _confidenceFor(
      source,
      isStale: isStale,
      retainedByHysteresis: retainedByHysteresis,
    );

    final reason = _buildReason(
      busType: busType,
      source: source,
      effectiveLimit: effectiveLimit,
      roadLimit: roadLimit,
      busClassCap: busClassCap,
      roadClass: roadClass,
      activeZoneLabel: activeZoneLabel,
      retainedByHysteresis: retainedByHysteresis,
    );

    return ResolvedSpeedLimit(
      effectiveLimitKmh: effectiveLimit,
      roadLimitKmh: roadLimit,
      busClassCapKmh: busClassCap,
      zoneCapKmh: zoneCap,
      source: source,
      roadName: effectiveRoad?.name ?? 'Unknown Road',
      roadClass: roadClass,
      activeZoneLabel: activeZoneLabel,
      reason: reason,
      busClassRule: '${_busLabel(busType)} • Cap ${busClassCap.toInt()} km/h',
      isHighRiskZone: isHighRisk,
      isStale: isStale,
      retainedByHysteresis: retainedByHysteresis,
      confidence: confidence,
    );
  }

  double _conservativeFallbackFor(BusType busType) =>
      policy == LimitPolicy.simpleTable
          ? simpleFallbackKmh
          : (busType == BusType.stage ? 50.0 : 60.0);

  bool _isUrbanContext(RoadData road, {required int nearbyBusStopCount}) {
    final zoneTraffic = road.zoneTraffic?.toLowerCase() ?? '';
    final sourceMaxspeed = road.sourceMaxspeed?.toLowerCase() ?? '';
    return zoneTraffic.contains('urban') ||
        sourceMaxspeed.contains('urban') ||
        road.inUrbanLanduse ||
        road.nearbyUrbanWaysCount >= 2 ||
        road.nearbyCrossingCount >= 2 ||
        (road.isLit && road.hasSidewalk) ||
        nearbyBusStopCount >= 3;
  }

  double _confidenceFor(
    LimitSource source, {
    required bool isStale,
    required bool retainedByHysteresis,
  }) {
    if (isStale && source != LimitSource.sensitiveZone) return 0.4;
    if (retainedByHysteresis && source != LimitSource.sensitiveZone) return 0.65;
    return switch (source) {
      LimitSource.manualOverride => 1.0,
      LimitSource.sensitiveZone => 0.95,
      LimitSource.explicitBusTag => 0.98,
      LimitSource.explicitMaxspeed => 0.9,
      LimitSource.urbanHeuristic => 0.75,
      LimitSource.highwayFallback => 0.75,
      LimitSource.defaultFallback => 0.4,
    };
  }

  String _busLabel(BusType busType) => switch (busType) {
        BusType.express => 'Express Bus',
        BusType.stage => 'Stage Bus',
        BusType.excursion => 'Excursion Bus',
        BusType.charter => 'Charter Bus',
      };

  String _buildReason({
    required BusType busType,
    required LimitSource source,
    required double effectiveLimit,
    required double roadLimit,
    required double busClassCap,
    required String? roadClass,
    required String? activeZoneLabel,
    required bool retainedByHysteresis,
  }) {
    final limitInt = effectiveLimit.toInt();
    final busLabel = _busLabel(busType);

    if (source == LimitSource.sensitiveZone) {
      return '${activeZoneLabel ?? "Sensitive Zone"} Override ($limitInt km/h)';
    }
    if (source == LimitSource.manualOverride) {
      return 'Manual Override ($limitInt km/h)';
    }
    if (busClassCap < roadLimit &&
        (source == LimitSource.explicitMaxspeed ||
            source == LimitSource.highwayFallback)) {
      final scope =
          (roadClass == 'motorway' || roadClass == 'trunk') ? 'Highway ' : '';
      return '$busLabel ${scope}Cap ($limitInt km/h)';
    }
    final base = switch (source) {
      LimitSource.explicitBusTag => 'OSM Bus Limit ($limitInt km/h)',
      LimitSource.explicitMaxspeed => 'OSM maxspeed ($limitInt km/h)',
      LimitSource.urbanHeuristic => 'Urban Heuristic Fallback ($limitInt km/h)',
      LimitSource.highwayFallback =>
        '$busLabel ${_formatRoadClass(roadClass)} Default ($limitInt km/h)',
      LimitSource.defaultFallback => 'Conservative Safe Fallback ($limitInt km/h)',
      LimitSource.manualOverride => 'Manual Override ($limitInt km/h)',
      LimitSource.sensitiveZone => 'Sensitive Zone Override ($limitInt km/h)',
    };
    return retainedByHysteresis ? '$base • Cached' : base;
  }

  String _formatRoadClass(String? roadClass) {
    if (roadClass == null || roadClass.isEmpty) return 'Road';
    final clean = roadClass.replaceAll('_', ' ');
    return clean[0].toUpperCase() + clean.substring(1);
  }
}
