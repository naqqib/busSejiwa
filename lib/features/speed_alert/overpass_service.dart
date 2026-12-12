import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'road_match_hmm.dart';
import 'speed_limit_resolver.dart';
import 'speed_zone.dart';

/// Queries OpenStreetMap Overpass API for matched road geometry, speed tags,
/// nearby sensitive POIs (schools/hospitals), crossings, and urban landuse.
class OverpassService {
  static const bool _isWeb = identical(0, 0.0);
  static const List<String> _overpassEndpoints = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
  ];
  static const double _cacheRadiusMeters = 50.0;
  static const double _hysteresisRadiusMeters = 250.0;
  static const Duration _cacheTtl = Duration(seconds: 45);
  static const Duration _minRequestInterval = Duration(seconds: 3);
  static const Duration _errorBackoff = Duration(seconds: 15);

  final http.Client _client;
  final DateTime Function() _clock;
  final List<RoadData> _cache = [];
  Future<RoadData?>? _inFlight;
  DateTime? _lastRequestAt;
  DateTime? _backoffUntil;
  int _endpointIndex = 0;

  /// remembers the road path between lookups (hmm map matching)
  final RoadMatchHmm _hmm = RoadMatchHmm();

  OverpassService({
    http.Client? client,
    DateTime Function()? clock,
  })  : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  /// Clears cached Overpass responses (primarily for tests or manual refresh).
  void clearCache() {
    _cache.clear();
    _lastRequestAt = null;
    _backoffUntil = null;
    _hmm.reset();
  }

  /// call when a new trip starts so the old road path is forgotten
  void resetMatching() => _hmm.reset();

  /// Fetches road and nearby POI context around ([lat], [lon]).
  ///
  /// Uses [headingDeg] (`0..360` degrees from north) to disambiguate parallel
  /// lanes, overpasses, and directional `maxspeed:forward`/`backward` tags.
  Future<RoadData?> getRoadData(
    double lat,
    double lon, {
    double? headingDeg,
  }) async {
    final now = _clock();
    final cached = _findValidCache(lat, lon, now, _cacheRadiusMeters);
    if (cached != null) return cached;

    if (_backoffUntil != null && now.isBefore(_backoffUntil!)) {
      return _findValidCache(lat, lon, now, _hysteresisRadiusMeters);
    }

    if (_lastRequestAt != null &&
        now.difference(_lastRequestAt!) < _minRequestInterval) {
      return _findValidCache(lat, lon, now, _hysteresisRadiusMeters);
    }

    if (_inFlight != null) {
      return _inFlight;
    }

    _lastRequestAt = now;
    final future = _fetchRoadData(lat, lon, headingDeg: headingDeg);
    _inFlight = future;
    try {
      return await future;
    } finally {
      _inFlight = null;
    }
  }

  RoadData? _findValidCache(
    double lat,
    double lon,
    DateTime now,
    double maxMeters,
  ) {
    _cache.removeWhere((e) => now.difference(e.fetchedAt) > _cacheTtl);
    for (final entry in _cache.reversed) {
      if (haversineMeters(lat, lon, entry.queryLat, entry.queryLng) <=
          maxMeters) {
        return entry;
      }
    }
    return null;
  }

  Future<RoadData?> _fetchRoadData(
    double lat,
    double lon, {
    double? headingDeg,
  }) async {
    final primary = await _queryEndpoint(
      lat,
      lon,
      roadRadiusMeters: 35,
      headingDeg: headingDeg,
    );
    if (primary != null) return primary;

    // If the 35 m radius returned HTTP 200 with zero roads (common indoors or
    // on wide highways), widen once to 85 m unless backoff was triggered.
    final now = _clock();
    if (_backoffUntil != null && now.isBefore(_backoffUntil!)) {
      return null;
    }
    return _queryEndpoint(
      lat,
      lon,
      roadRadiusMeters: 85,
      headingDeg: headingDeg,
    );
  }

  Future<RoadData?> _queryEndpoint(
    double lat,
    double lon, {
    required int roadRadiusMeters,
    double? headingDeg,
  }) async {
    final query = buildOverpassQuery(
      lat,
      lon,
      roadRadiusMeters: roadRadiusMeters,
    );
    final url = _overpassEndpoints[_endpointIndex];
    try {
      final response = await _client
          .post(
            Uri.parse(url),
            headers: _isWeb
                ? null
                : const {
                    'User-Agent': 'BusSejiwa/1.0 (com.group20.bussejiwa)',
                    'Accept': 'application/json',
                  },
            body: {'data': query},
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = parseOverpassResponse(
            decoded,
            lat,
            lon,
            headingDeg: headingDeg,
            now: _clock(),
            hmm: _hmm,
          );
          if (parsed != null) {
            _cache.add(parsed);
            if (_cache.length > 25) {
              _cache.removeAt(0);
            }
          }
          return parsed;
        }
      } else if (response.statusCode == 429 || response.statusCode >= 500) {
        _endpointIndex = (_endpointIndex + 1) % _overpassEndpoints.length;
        _backoffUntil = _clock().add(_errorBackoff);
      }
    } catch (_) {
      _endpointIndex = (_endpointIndex + 1) % _overpassEndpoints.length;
      // Fall back gracefully when offline or timed out.
    }
    return null;
  }

  /// Builds a combined Overpass union query for drivable roads and local context.
  static String buildOverpassQuery(
    double lat,
    double lon, {
    int roadRadiusMeters = 35,
  }) =>
      '''
[out:json][timeout:8];
way(around:$roadRadiusMeters,$lat,$lon)["highway"~"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service)(_link)?\$"]->.roads;
(
  node(around:150,$lat,$lon)["amenity"~"^(school|kindergarten|college|university|hospital|clinic)\$"];
  way(around:150,$lat,$lon)["amenity"~"^(school|kindergarten|college|university|hospital|clinic)\$"];
  node(around:150,$lat,$lon)["highway"~"^(crossing|traffic_signals)\$"];
  way(around:150,$lat,$lon)["landuse"~"^(residential|commercial|retail)\$"];
  way(around:150,$lat,$lon)["highway"~"^(residential|service|living_street)\$"];
)->.context;
.roads out body geom;
.context out tags center;
''';

  /// Parses raw Overpass JSON into the best-matching [RoadData] and POIs.
  /// pass [hmm] to pick the road using the path so far (hmm map matching),
  /// without it the closest road is picked like before.
  static RoadData? parseOverpassResponse(
    Map<String, dynamic> data,
    double lat,
    double lon, {
    double? headingDeg,
    DateTime? now,
    RoadMatchHmm? hmm,
  }) {
    final rawElements = data['elements'];
    if (rawElements is! List || rawElements.isEmpty) return null;

    final roads = <Map<String, dynamic>>[];
    final urbanContextWayIds = <int>{};
    final pois = <OsmPoi>[];
    var crossingCount = 0;
    var inUrbanLanduse = false;

    for (final item in rawElements) {
      if (item is! Map<String, dynamic>) continue;
      final tags = item['tags'];
      if (tags is! Map<String, dynamic>) continue;

      final highway = _tagString(tags, 'highway');
      final amenity = _tagString(tags, 'amenity');
      final landuse = _tagString(tags, 'landuse');

      if (highway != null &&
          item['type'] == 'way' &&
          item['geometry'] is List) {
        if (highway == 'crossing' || highway == 'traffic_signals') {
          crossingCount++;
        } else {
          roads.add(item);
        }
      } else if (highway != null &&
          item['type'] == 'way' &&
          (highway == 'residential' ||
              highway == 'service' ||
              highway == 'living_street')) {
        final wayId = (item['id'] as num?)?.toInt();
        if (wayId != null) {
          urbanContextWayIds.add(wayId);
        } else {
          urbanContextWayIds.add(-urbanContextWayIds.length - 1);
        }
      } else if (highway == 'crossing' || highway == 'traffic_signals') {
        crossingCount++;
      } else if (amenity != null) {
        final center = _extractElementPoint(item);
        if (center != null) {
          pois.add(OsmPoi(
            id: '${item['type']}_${item['id']}',
            name: _tagString(tags, 'name') ?? amenity,
            amenity: amenity,
            lat: center.lat,
            lng: center.lng,
          ));
        }
      } else if (landuse == 'residential' ||
          landuse == 'commercial' ||
          landuse == 'retail') {
        inUrbanLanduse = true;
      }
    }

    if (roads.isEmpty) return null;

    Map<String, dynamic>? bestRoad;
    var bestScore = double.infinity;
    var bestIsForward = true;
    List<_Point> bestGeometry = const [];
    final candidates = <RoadCandidate>[];
    final matches = <({Map<String, dynamic> road, bool isForward, List<_Point> geometry})>[];

    for (final road in roads) {
      final tags = road['tags'] as Map<String, dynamic>;
      final highway = _tagString(tags, 'highway');
      final geometry = _extractGeometry(road);
      final isOneway =
          _tagString(tags, 'oneway') == 'yes' ||
              highway == 'motorway' ||
              highway == 'motorway_link';

      final match = _scoreRoadCandidate(
        lat,
        lon,
        geometry,
        headingDeg: headingDeg,
        isOneway: isOneway,
        isService: highway == 'service',
      );

      candidates.add(RoadCandidate(
        wayId: (road['id'] as num?)?.toInt() ?? -(candidates.length + 1),
        fitScore: match.score,
        nodes: {
          for (final n in (road['nodes'] as List?) ?? const []) (n as num).toInt(),
        },
      ));
      matches.add((road: road, isForward: match.isForward, geometry: geometry));

      if (match.score < bestScore) {
        bestScore = match.score;
        bestRoad = road;
        bestIsForward = match.isForward;
        bestGeometry = geometry;
      }
    }

    // hmm: use the road path so far instead of only the closest road
    if (hmm != null && candidates.isNotEmpty) {
      final i = hmm.pick(candidates);
      if (i >= 0) {
        bestRoad = matches[i].road;
        bestIsForward = matches[i].isForward;
        bestGeometry = matches[i].geometry;
      }
    }

    if (bestRoad == null) return null;

    final tags = bestRoad['tags'] as Map<String, dynamic>;
    final highway = _tagString(tags, 'highway');
    final roadName = _extractRoadName(tags);

    final maxspeed = _pickDirectionalSpeed(
      tags,
      baseKey: 'maxspeed',
      isForward: bestIsForward,
    );
    final busMaxspeed = _pickDirectionalSpeed(
          tags,
          baseKey: 'maxspeed:bus',
          isForward: bestIsForward,
        ) ??
        _pickDirectionalSpeed(
          tags,
          baseKey: 'maxspeed:psv',
          isForward: bestIsForward,
        ) ??
        _pickDirectionalSpeed(
          tags,
          baseKey: 'maxspeed:hgv',
          isForward: bestIsForward,
        );

    final isOneway =
        _tagString(tags, 'oneway') == 'yes' ||
            highway == 'motorway' ||
            highway == 'motorway_link';
    final lanes = int.tryParse((tags['lanes'] ?? '').toString());
    final isLit = _tagString(tags, 'lit') == 'yes';
    final sidewalk = _tagString(tags, 'sidewalk')?.toLowerCase();
    final hasSidewalk =
        sidewalk != null && sidewalk != 'no' && sidewalk != 'none';
    final hasTrafficCalming = tags.containsKey('traffic_calming');
    final surface = _tagString(tags, 'surface')?.toLowerCase();
    final isUnpaved = surface == 'unpaved' ||
        surface == 'gravel' ||
        surface == 'dirt' ||
        surface == 'sand' ||
        surface == 'earth';
    final incline = _tagString(tags, 'incline')?.toLowerCase();
    final hazard = _tagString(tags, 'hazard')?.toLowerCase() ?? '';
    final hasSteepIncline =
        _isSteepIncline(incline) || hazard.contains('steep');
    final hasSharpCurve =
        hazard.contains('curve') || _detectSharpCurve(bestGeometry, lat, lon);

    final bestWayId = (bestRoad['id'] as num?)?.toInt();
    if (bestWayId != null) {
      urbanContextWayIds.remove(bestWayId);
    }

    return RoadData(
      osmWayId: bestWayId,
      name: roadName,
      highway: highway,
      maxspeedKmh: maxspeed,
      busMaxspeedKmh: busMaxspeed,
      zoneTraffic: _tagString(tags, 'zone:traffic'),
      zoneMaxspeed: _tagString(tags, 'zone:maxspeed'),
      sourceMaxspeed: _tagString(tags, 'source:maxspeed'),
      conditionalMaxspeed: _tagString(tags, 'maxspeed:conditional'),
      isOneway: isOneway,
      lanes: lanes,
      isLit: isLit,
      hasSidewalk: hasSidewalk,
      hasTrafficCalming: hasTrafficCalming,
      isUnpaved: isUnpaved,
      hasSteepIncline: hasSteepIncline,
      hasSharpCurve: hasSharpCurve,
      nearbyPois: pois,
      nearbyCrossingCount: crossingCount,
      nearbyUrbanWaysCount: urbanContextWayIds.length,
      inUrbanLanduse: inUrbanLanduse,
      fetchedAt: now ?? DateTime.now(),
      queryLat: lat,
      queryLng: lon,
    );
  }

  static String? _tagString(Map<String, dynamic> tags, String key) {
    final raw = tags[key];
    if (raw == null) return null;
    final trimmed = raw.toString().trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _extractRoadName(Map<String, dynamic> tags) {
    const keys = [
      'name',
      'name:en',
      'name:ms',
      'official_name',
      'alt_name',
      'short_name',
      'ref',
    ];
    for (final key in keys) {
      final val = _tagString(tags, key);
      if (val != null) return val;
    }
    return 'Unknown Road';
  }

  static double? _pickDirectionalSpeed(
    Map<String, dynamic> tags, {
    required String baseKey,
    required bool isForward,
  }) {
    final dirKey = isForward ? '$baseKey:forward' : '$baseKey:backward';
    final dirVal = SpeedLimitResolver.parseOsmSpeed(tags[dirKey]?.toString());
    if (dirVal != null) return dirVal;
    return SpeedLimitResolver.parseOsmSpeed(tags[baseKey]?.toString());
  }

  static bool _isSteepIncline(String? incline) {
    if (incline == null || incline.isEmpty) return false;
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(incline);
    if (match == null) return false;
    final pct = double.tryParse(match.group(1)!) ?? 0;
    return pct >= 6.0;
  }

  static _Point? _extractElementPoint(Map<String, dynamic> element) {
    if (element['lat'] is num && element['lon'] is num) {
      return _Point(
        (element['lat'] as num).toDouble(),
        (element['lon'] as num).toDouble(),
      );
    }
    final center = element['center'];
    if (center is Map<String, dynamic> &&
        center['lat'] is num &&
        center['lon'] is num) {
      return _Point(
        (center['lat'] as num).toDouble(),
        (center['lon'] as num).toDouble(),
      );
    }
    return null;
  }

  static List<_Point> _extractGeometry(Map<String, dynamic> way) {
    final rawGeom = way['geometry'];
    if (rawGeom is! List) return const [];
    final points = <_Point>[];
    for (final pt in rawGeom) {
      if (pt is Map<String, dynamic> && pt['lat'] is num && pt['lon'] is num) {
        points.add(_Point(
          (pt['lat'] as num).toDouble(),
          (pt['lon'] as num).toDouble(),
        ));
      }
    }
    return points;
  }

  static ({double score, bool isForward}) _scoreRoadCandidate(
    double lat,
    double lon,
    List<_Point> geometry, {
    required double? headingDeg,
    required bool isOneway,
    required bool isService,
  }) {
    if (geometry.length < 2) {
      return (score: isService ? 35.0 : 25.0, isForward: true);
    }

    var minDist = double.infinity;
    var segBearing = 0.0;

    for (var i = 0; i < geometry.length - 1; i++) {
      final a = geometry[i];
      final b = geometry[i + 1];
      final dist = _pointToSegmentMeters(lat, lon, a, b);
      if (dist < minDist) {
        minDist = dist;
        segBearing = _bearingDeg(a, b);
      }
    }

    var score = minDist + (isService ? 12.0 : 0.0);
    var isForward = true;

    if (headingDeg != null && headingDeg >= 0) {
      final diffFwd = _angleDiffDeg(headingDeg, segBearing);
      final diffRev = _angleDiffDeg(headingDeg, (segBearing + 180.0) % 360.0);
      isForward = diffFwd <= diffRev;

      if (isOneway) {
        score += diffFwd > 90 ? 60.0 + (diffFwd - 90) * 0.5 : diffFwd * 0.25;
      } else {
        score += math.min(diffFwd, diffRev) * 0.25;
      }
    }

    return (score: score, isForward: isForward);
  }

  static bool _detectSharpCurve(List<_Point> geometry, double lat, double lon) {
    if (geometry.length < 3) return false;
    for (var i = 0; i < geometry.length - 2; i++) {
      final a = geometry[i];
      final b = geometry[i + 1];
      final c = geometry[i + 2];
      if (haversineMeters(lat, lon, b.lat, b.lng) > 150) continue;

      final len1 = haversineMeters(a.lat, a.lng, b.lat, b.lng);
      final len2 = haversineMeters(b.lat, b.lng, c.lat, c.lng);
      if (len1 < 8 || len2 < 8) continue;

      final delta = _angleDiffDeg(_bearingDeg(a, b), _bearingDeg(b, c));
      if (delta >= 35.0) return true;
    }
    return false;
  }

  static double _pointToSegmentMeters(
    double lat,
    double lon,
    _Point a,
    _Point b,
  ) {
    final cosLat = math.cos(lat * math.pi / 180.0);
    const metersPerDegLat = 111320.0;
    final metersPerDegLon = 111320.0 * cosLat;

    final ax = (a.lng - lon) * metersPerDegLon;
    final ay = (a.lat - lat) * metersPerDegLat;
    final bx = (b.lng - lon) * metersPerDegLon;
    final by = (b.lat - lat) * metersPerDegLat;

    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    if (lenSq == 0) {
      return math.sqrt(ax * ax + ay * ay);
    }
    final t = (-(ax * dx + ay * dy) / lenSq).clamp(0.0, 1.0);
    final projX = ax + t * dx;
    final projY = ay + t * dy;
    return math.sqrt(projX * projX + projY * projY);
  }

  static double _bearingDeg(_Point a, _Point b) {
    final lat1 = a.lat * math.pi / 180.0;
    final lat2 = b.lat * math.pi / 180.0;
    final dLng = (b.lng - a.lng) * math.pi / 180.0;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (math.atan2(y, x) * 180.0 / math.pi + 360.0) % 360.0;
  }

  static double _angleDiffDeg(double a, double b) {
    final diff = ((a - b) % 360.0 + 360.0) % 360.0;
    return diff > 180.0 ? 360.0 - diff : diff;
  }
}

class _Point {
  final double lat;
  final double lng;

  const _Point(this.lat, this.lng);
}
