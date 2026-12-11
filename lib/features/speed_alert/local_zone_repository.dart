import 'speed_zone.dart';

/// Curated Malaysian hospital, school, and high-risk corridor geofences
/// used as an offline fallback when OpenStreetMap POIs are unmapped.
const List<SpeedZone> defaultMalaysianZones = [
  SpeedZone(
    id: 'my_hkl',
    name: 'Hospital Kuala Lumpur',
    type: ZoneType.hospital,
    lat: 3.1715,
    lng: 101.7010,
    radiusMeters: 180,
    activeLimitKmh: 40,
    isHighRisk: true,
  ),
  SpeedZone(
    id: 'my_hpp',
    name: 'Hospital Pulau Pinang',
    type: ZoneType.hospital,
    lat: 5.4173,
    lng: 100.3112,
    radiusMeters: 180,
    activeLimitKmh: 40,
    isHighRisk: true,
  ),
  SpeedZone(
    id: 'my_usm_sg_dua',
    name: 'USM / Jalan Sungai Dua',
    type: ZoneType.school,
    lat: 5.3559,
    lng: 100.3025,
    radiusMeters: 250,
    activeLimitKmh: 30,
    offPeakLimitKmh: 50,
    activeWindows: malaysianSchoolPeakWindows,
    isHighRisk: true,
  ),
  SpeedZone(
    id: 'my_penang_free',
    name: 'SMK Penang Free',
    type: ZoneType.school,
    lat: 5.4024,
    lng: 100.3046,
    radiusMeters: 250,
    activeLimitKmh: 30,
    offPeakLimitKmh: 50,
    activeWindows: malaysianSchoolPeakWindows,
    isHighRisk: true,
  ),
  SpeedZone(
    id: 'my_gerik_titiwangsa',
    name: 'Gerik–Jeli Titiwangsa Curve',
    type: ZoneType.highRiskCurve,
    lat: 5.6167,
    lng: 101.5833,
    radiusMeters: 600,
    activeLimitKmh: 50,
    isHighRisk: true,
  ),
];

/// Stores static and dynamically synced geofences to mitigate OSM data gaps.
class LocalZoneRepository {
  final List<SpeedZone> _staticZones;
  final List<SpeedZone> _dynamicZones = [];

  /// Optional festive/temporary speed cap on federal/state highways (e.g. Ops Selamat 80 km/h).
  double? globalFederalCapKmh;

  LocalZoneRepository({
    List<SpeedZone>? initialZones,
    this.globalFederalCapKmh,
  }) : _staticZones = List<SpeedZone>.unmodifiable(
          initialZones ?? defaultMalaysianZones,
        );

  /// Appends a single dynamically loaded zone (e.g. from Firestore or GTFS).
  void addZone(SpeedZone zone) {
    _dynamicZones.add(zone);
  }

  /// Replaces all dynamically synced zones atomically.
  void replaceDynamicZones(List<SpeedZone> zones) {
    _dynamicZones
      ..clear()
      ..addAll(zones);
  }

  /// Returns all static and dynamic zones whose radius encloses ([lat], [lng]).
  List<SpeedZone> matchingZones(double lat, double lng) {
    final matches = <SpeedZone>[];
    for (final zone in _staticZones) {
      if (zone.contains(lat, lng)) matches.add(zone);
    }
    for (final zone in _dynamicZones) {
      if (zone.contains(lat, lng)) matches.add(zone);
    }
    return matches;
  }

  /// Returns the zone imposing the lowest active limit at ([lat], [lng]) and [now].
  SpeedZone? strictestZoneAt(
    double lat,
    double lng,
    DateTime now, {
    Iterable<SpeedZone> extraZones = const [],
  }) {
    SpeedZone? strictest;
    double? lowestLimit;

    void consider(SpeedZone zone) {
      if (!zone.contains(lat, lng)) return;
      final limit = zone.effectiveLimitAt(now);
      if (limit == null) return;
      if (lowestLimit == null || limit < lowestLimit!) {
        lowestLimit = limit;
        strictest = zone;
      }
    }

    for (final zone in _staticZones) {
      consider(zone);
    }
    for (final zone in _dynamicZones) {
      consider(zone);
    }
    for (final zone in extraZones) {
      consider(zone);
    }
    return strictest;
  }

  /// Infers an unmapped urban corridor when GTFS bus stops cluster densely.
  static bool isUrbanByStopDensity(
    double lat,
    double lng,
    List<({double lat, double lng})> stops, {
    double radiusMeters = 500,
    int minStops = 3,
  }) {
    var count = 0;
    for (final stop in stops) {
      if (haversineMeters(lat, lng, stop.lat, stop.lng) <= radiusMeters) {
        count++;
        if (count >= minStops) return true;
      }
    }
    return false;
  }
}
