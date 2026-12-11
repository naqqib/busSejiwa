import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'speed_zone.dart';

/// Road-aligned route geometry returned by the OSRM Routing API.
class OsrmRouteResult {
  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;

  const OsrmRouteResult({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
  });
}

/// Nearest drivable road snap point returned by the OSRM Nearest API.
class OsrmNearestResult {
  final LatLng snappedPoint;
  final double distanceMeters;
  final String? roadName;

  const OsrmNearestResult({
    required this.snappedPoint,
    required this.distanceMeters,
    this.roadName,
  });
}

/// Pure-Dart client for OpenStreetMap OSRM Routing and Nearest APIs.
class OsrmRoutingService {
  static const bool _isWeb = identical(0, 0.0);
  static const String _baseUrl = 'https://router.project-osrm.org';
  static const Duration _nearestCacheTtl = Duration(seconds: 15);
  static const Duration _nearestMinInterval = Duration(seconds: 2);
  static const double _nearestCacheRadiusMeters = 15.0;

  final http.Client _client;
  final DateTime Function() _clock;
  final Map<String, OsrmRouteResult> _routeCache = {};
  _CachedNearest? _lastNearest;
  DateTime? _lastNearestRequestAt;

  OsrmRoutingService({
    http.Client? client,
    DateTime Function()? clock,
  })  : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  /// Builds the OSRM route URI (`lon,lat` pairs separated by `;`).
  static Uri buildRouteUri(List<LatLng> waypoints) {
    final coordString = waypoints
        .map((p) => '${p.longitude},${p.latitude}')
        .join(';');
    return Uri.parse(
      '$_baseUrl/route/v1/driving/$coordString?overview=full&geometries=geojson',
    );
  }

  /// Builds the OSRM nearest-road URI (`lon,lat`).
  static Uri buildNearestUri(LatLng point) {
    return Uri.parse(
      '$_baseUrl/nearest/v1/driving/${point.longitude},${point.latitude}',
    );
  }

  /// Decodes an OSRM `/route/v1/driving` GeoJSON payload into [LatLng] points.
  static OsrmRouteResult? parseRouteResponse(Map<String, dynamic> data) {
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

    final distanceMeters = (first['distance'] as num?)?.toDouble() ?? 0.0;
    final durationSeconds = (first['duration'] as num?)?.toDouble() ?? 0.0;

    return OsrmRouteResult(
      points: points,
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
    );
  }

  /// Decodes an OSRM `/nearest/v1/driving` payload into [OsrmNearestResult].
  static OsrmNearestResult? parseNearestResponse(Map<String, dynamic> data) {
    final waypoints = data['waypoints'];
    if (waypoints is! List || waypoints.isEmpty) return null;
    final first = waypoints.first;
    if (first is! Map<String, dynamic>) return null;

    final location = first['location'];
    if (location is! List || location.length < 2) return null;
    final lon = (location[0] as num?)?.toDouble();
    final lat = (location[1] as num?)?.toDouble();
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
      return null;
    }

    final distanceMeters = (first['distance'] as num?)?.toDouble() ?? 0.0;
    final rawName = first['name']?.toString().trim();
    final roadName = (rawName != null && rawName.isNotEmpty) ? rawName : null;

    return OsrmNearestResult(
      snappedPoint: LatLng(lat, lon),
      distanceMeters: distanceMeters,
      roadName: roadName,
    );
  }

  /// Fetches drivable road geometry connecting [waypoints] in order.
  Future<OsrmRouteResult?> fetchRoute(List<LatLng> waypoints) async {
    if (waypoints.length < 2) return null;

    final cacheKey = waypoints
        .map(
          (p) =>
              '${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}',
        )
        .join(';');
    final cached = _routeCache[cacheKey];
    if (cached != null) return cached;

    try {
      final response = await _client
          .get(
            buildRouteUri(waypoints),
            headers: _isWeb
                ? null
                : const {
                    'User-Agent': 'BusSejiwa/1.0 (com.group20.bussejiwa)',
                    'Accept': 'application/json',
                  },
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = parseRouteResponse(decoded);
          if (parsed != null) {
            if (_routeCache.length >= 20) {
              _routeCache.remove(_routeCache.keys.first);
            }
            _routeCache[cacheKey] = parsed;
          }
          return parsed;
        }
      }
    } catch (_) {
      // Gracefully fall back to waypoint coordinates when offline or timed out.
    }
    return null;
  }

  /// Snaps an off-route GPS coordinate onto the nearest OSM road segment.
  Future<OsrmNearestResult?> snapToNearestRoad(LatLng point) async {
    final now = _clock();
    final cached = _lastNearest;
    if (cached != null &&
        now.difference(cached.fetchedAt) <= _nearestCacheTtl &&
        haversineMeters(
              point.latitude,
              point.longitude,
              cached.queryPoint.latitude,
              cached.queryPoint.longitude,
            ) <=
            _nearestCacheRadiusMeters) {
      return cached.result;
    }

    if (_lastNearestRequestAt != null &&
        now.difference(_lastNearestRequestAt!) < _nearestMinInterval) {
      return cached?.result;
    }

    _lastNearestRequestAt = now;
    try {
      final response = await _client
          .get(
            buildNearestUri(point),
            headers: _isWeb
                ? null
                : const {
                    'User-Agent': 'BusSejiwa/1.0 (com.group20.bussejiwa)',
                    'Accept': 'application/json',
                  },
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = parseNearestResponse(decoded);
          if (parsed != null) {
            _lastNearest = _CachedNearest(
              queryPoint: point,
              result: parsed,
              fetchedAt: _clock(),
            );
          }
          return parsed;
        }
      }
    } catch (_) {
      // Gracefully return null when offline or timed out.
    }
    return null;
  }

  /// Clears cached routes and nearest-road snaps.
  void clearCache() {
    _routeCache.clear();
    _lastNearest = null;
    _lastNearestRequestAt = null;
  }
}

class _CachedNearest {
  final LatLng queryPoint;
  final OsrmNearestResult result;
  final DateTime fetchedAt;

  const _CachedNearest({
    required this.queryPoint,
    required this.result,
    required this.fetchedAt,
  });
}
