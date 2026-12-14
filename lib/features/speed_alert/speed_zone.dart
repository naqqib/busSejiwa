import 'dart:math' as math;

/// Categories of sensitive or restricted speed zones.
enum ZoneType { school, hospital, urbanOverride, highRiskCurve, roadworks }

/// Explains which rule determined the effective speed limit.
enum LimitSource {
  manualOverride,
  sensitiveZone,
  explicitBusTag,
  explicitMaxspeed,
  urbanHeuristic,
  highwayFallback,
  defaultFallback,
}

/// Recurring weekday + time-of-day window (minutes since midnight).
class TimeWindow {
  final int startMinute;
  final int endMinute;
  final Set<int> weekdays;

  const TimeWindow({
    required this.startMinute,
    required this.endMinute,
    this.weekdays = const {
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
      DateTime.friday,
    },
  });

  /// Returns whether [dt] falls inside this active window.
  bool isActiveAt(DateTime dt) {
    if (!weekdays.contains(dt.weekday)) return false;
    final minuteOfDay = dt.hour * 60 + dt.minute;
    return minuteOfDay >= startMinute && minuteOfDay <= endMinute;
  }
}

/// Standard Malaysian Group B school arrival/dismissal windows (Mon–Fri).
const List<TimeWindow> malaysianSchoolPeakWindows = [
  TimeWindow(startMinute: 6 * 60 + 30, endMinute: 8 * 60),
  TimeWindow(startMinute: 12 * 60 + 30, endMinute: 14 * 60 + 30),
  TimeWindow(startMinute: 17 * 60 + 30, endMinute: 19 * 60),
];

/// Malaysian Group A school windows (Sun–Thu: Kedah, Kelantan, Terengganu).
const List<TimeWindow> malaysianGroupASchoolPeakWindows = [
  TimeWindow(
    startMinute: 6 * 60 + 30,
    endMinute: 8 * 60,
    weekdays: {
      DateTime.sunday,
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
    },
  ),
  TimeWindow(
    startMinute: 12 * 60 + 30,
    endMinute: 14 * 60 + 30,
    weekdays: {
      DateTime.sunday,
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
    },
  ),
  TimeWindow(
    startMinute: 17 * 60 + 30,
    endMinute: 19 * 60,
    weekdays: {
      DateTime.sunday,
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
    },
  ),
];

/// Great-circle distance in metres between two WGS-84 coordinates.
double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  const earthRadiusM = 6371000.0;
  final dLat = _toRad(lat2 - lat1);
  final dLng = _toRad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_toRad(lat1)) *
          math.cos(_toRad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * earthRadiusM * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

double _toRad(double deg) => deg * math.pi / 180.0;

/// Circular geofenced speed zone (e.g. school, hospital, sharp curve).
class SpeedZone {
  final String id;
  final String name;
  final ZoneType type;
  final double lat;
  final double lng;
  final double radiusMeters;
  final double activeLimitKmh;
  final double? offPeakLimitKmh;
  final List<TimeWindow> activeWindows;
  final bool isHighRisk;

  const SpeedZone({
    required this.id,
    required this.name,
    required this.type,
    required this.lat,
    required this.lng,
    required this.radiusMeters,
    required this.activeLimitKmh,
    this.offPeakLimitKmh,
    this.activeWindows = const [],
    this.isHighRisk = true,
  });

  /// Checks whether ([lat], [lng]) lies within [radiusMeters] of the zone center.
  bool contains(double lat, double lng) =>
      haversineMeters(this.lat, this.lng, lat, lng) <= radiusMeters;

  /// Returns true when [now] matches any active window (or always if empty).
  bool isActiveAt(DateTime now) =>
      activeWindows.isEmpty || activeWindows.any((w) => w.isActiveAt(now));

  /// Speed limit enforced at [now], or [offPeakLimitKmh] outside active hours.
  double? effectiveLimitAt(DateTime now) =>
      isActiveAt(now) ? activeLimitKmh : offPeakLimitKmh;

  /// Human-readable label for UI display.
  String get displayLabel {
    final prefix = switch (type) {
      ZoneType.school => 'School Zone',
      ZoneType.hospital => 'Hospital Zone',
      ZoneType.urbanOverride => 'Urban Zone',
      ZoneType.highRiskCurve => 'High-Risk Curve',
      ZoneType.roadworks => 'Roadworks Zone',
    };
    return name.isEmpty ? prefix : '$prefix • $name';
  }
}

/// Sensitive Point of Interest extracted from OpenStreetMap.
class OsmPoi {
  final String id;
  final String name;
  final String amenity;
  final double lat;
  final double lng;

  const OsmPoi({
    required this.id,
    required this.name,
    required this.amenity,
    required this.lat,
    required this.lng,
  });

  /// Converts an OSM POI into an operational [SpeedZone] geofence.
  SpeedZone toSpeedZone({
    List<TimeWindow>? schoolWindows,
    bool alwaysOnSchoolCaution = false,
  }) {
    final normalized = amenity.toLowerCase().trim();
    if (normalized == 'hospital' || normalized == 'clinic') {
      return SpeedZone(
        id: 'osm_$id',
        name: name,
        type: ZoneType.hospital,
        lat: lat,
        lng: lng,
        radiusMeters: 150,
        activeLimitKmh: 40,
        offPeakLimitKmh: null,
        activeWindows: const [],
        isHighRisk: true,
      );
    }
    if (normalized == 'college' || normalized == 'university') {
      return SpeedZone(
        id: 'osm_$id',
        name: name,
        type: ZoneType.school,
        lat: lat,
        lng: lng,
        radiusMeters: 150,
        activeLimitKmh: 40,
        offPeakLimitKmh: 50,
        activeWindows: alwaysOnSchoolCaution
            ? const []
            : (schoolWindows ?? malaysianSchoolPeakWindows),
        isHighRisk: true,
      );
    }
    return SpeedZone(
      id: 'osm_$id',
      name: name,
      type: ZoneType.school,
      lat: lat,
      lng: lng,
      radiusMeters: 150,
      activeLimitKmh: alwaysOnSchoolCaution ? 35 : 30,
      offPeakLimitKmh: alwaysOnSchoolCaution ? 35 : 50,
      activeWindows: alwaysOnSchoolCaution
          ? const []
          : (schoolWindows ?? malaysianSchoolPeakWindows),
      isHighRisk: true,
    );
  }
}

/// Matched OSM road attributes and nearby spatial context.
class RoadData {
  final int? osmWayId;
  final String name;
  final String? highway;
  final double? maxspeedKmh;
  final double? busMaxspeedKmh;
  final String? zoneTraffic;
  final String? zoneMaxspeed;
  final String? sourceMaxspeed;
  final String? conditionalMaxspeed;
  final bool isOneway;
  final int? lanes;
  final bool isLit;
  final bool hasSidewalk;
  final bool hasTrafficCalming;
  final bool isUnpaved;
  final bool hasSteepIncline;
  final bool hasSharpCurve;
  final List<OsmPoi> nearbyPois;
  final int nearbyCrossingCount;
  final int nearbyUrbanWaysCount;
  final bool inUrbanLanduse;
  final DateTime fetchedAt;
  final double queryLat;
  final double queryLng;

  const RoadData({
    this.osmWayId,
    required this.name,
    this.highway,
    this.maxspeedKmh,
    this.busMaxspeedKmh,
    this.zoneTraffic,
    this.zoneMaxspeed,
    this.sourceMaxspeed,
    this.conditionalMaxspeed,
    this.isOneway = false,
    this.lanes,
    this.isLit = false,
    this.hasSidewalk = false,
    this.hasTrafficCalming = false,
    this.isUnpaved = false,
    this.hasSteepIncline = false,
    this.hasSharpCurve = false,
    this.nearbyPois = const [],
    this.nearbyCrossingCount = 0,
    this.nearbyUrbanWaysCount = 0,
    this.inUrbanLanduse = false,
    required this.fetchedAt,
    required this.queryLat,
    required this.queryLng,
  });

  /// True when the road geometry or traffic calming indicates elevated hazard.
  bool get isHighRiskGeometry =>
      hasSharpCurve || hasSteepIncline || hasTrafficCalming;
}

/// Output of combining road context, bus classification caps, and zone limits.
class ResolvedSpeedLimit {
  final double effectiveLimitKmh;
  final double? roadLimitKmh;
  final double busClassCapKmh;
  final double? zoneCapKmh;
  final LimitSource source;
  final String roadName;
  final String? roadClass;
  final String? activeZoneLabel;
  final String reason;
  final String busClassRule;
  final bool isHighRiskZone;
  final bool isStale;
  final bool retainedByHysteresis;
  final double confidence;

  const ResolvedSpeedLimit({
    required this.effectiveLimitKmh,
    this.roadLimitKmh,
    required this.busClassCapKmh,
    this.zoneCapKmh,
    required this.source,
    required this.roadName,
    this.roadClass,
    this.activeZoneLabel,
    required this.reason,
    required this.busClassRule,
    this.isHighRiskZone = false,
    this.isStale = false,
    this.retainedByHysteresis = false,
    required this.confidence,
  });

  /// Short human-readable badge describing why [effectiveLimitKmh] applies.
  String get sourceBadge => reason;
}
