import 'dart:convert';

import 'package:http/http.dart' as http;

/// A simple labeled destination pin displayed on the live monitoring map.
class DestinationPin {
  final String label;
  final double lat;
  final double lng;

  const DestinationPin({
    required this.label,
    required this.lat,
    required this.lng,
  });
}

/// Resolves a bus route string (e.g. `"KL Sentral → TBS Kuala Lumpur"` or
/// `"101: Weld Quay ↔ Teluk Bahang"`) into a single destination coordinate and
/// clean label without computing routes or turn-by-turn navigation.
class DestinationResolver {
  static const bool _isWeb = identical(0, 0.0);

  /// Built-in coordinates for major Malaysian bus hubs and demo terminals so
  /// standard routes resolve instantaneously without network latency.
  static const Map<String, ({double lat, double lng})> _offlineHubs = {
    'terminal bersepadu selatan': (lat: 3.0772, lng: 101.7114),
    'tbs kuala lumpur': (lat: 3.0772, lng: 101.7114),
    'tbs': (lat: 3.0772, lng: 101.7114),
    'kl sentral': (lat: 3.1342, lng: 101.6865),
    'komtar terminal': (lat: 5.4145, lng: 100.3297),
    'komtar': (lat: 5.4145, lng: 100.3297),
    'weld quay': (lat: 5.4126, lng: 100.3436),
    'sungai nibong': (lat: 5.3342, lng: 100.3016),
    'penang sentral': (lat: 5.3945, lng: 100.3652),
    'larkin sentral': (lat: 1.4951, lng: 103.7429),
    'jb sentral': (lat: 1.4631, lng: 103.7647),
    'melaka sentral': (lat: 2.2225, lng: 102.2504),
    'kuantan sentral': (lat: 3.8414, lng: 103.2974),
    'amanjaya': (lat: 4.6716, lng: 101.0732),
    'ipoh': (lat: 4.5975, lng: 101.0901),
    'gerik': (lat: 5.4258, lng: 101.1325),
    'jeli': (lat: 5.7007, lng: 101.8432),
    'tanjung malim': (lat: 3.6836, lng: 101.5205),
    'jertih': (lat: 5.7366, lng: 102.4926),
  };

  final http.Client _client;
  final Map<String, DestinationPin?> _cache = {};

  DestinationResolver({http.Client? client}) : _client = client ?? http.Client();

  static List<String> _splitRouteSegments(String routeLabel) {
    var text = routeLabel.trim();
    if (text.isEmpty) return const [];

    final colonIndex = text.indexOf(':');
    if (colonIndex >= 0 && colonIndex < text.length - 1) {
      text = text.substring(colonIndex + 1).trim();
    }

    return text
        .split(RegExp(r'\s*(?:→|↔|->|–|—)\s*|\s+-\s+|\s+to\s+', caseSensitive: false))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static String? _cleanSegment(String segment) {
    var candidate = segment
        .replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '')
        .trim()
        .replaceFirst(RegExp(r'\s+loop$', caseSensitive: false), '')
        .trim();

    if (candidate.isEmpty) return null;
    if (RegExp(r'^route\s+\S+$', caseSensitive: false).hasMatch(candidate)) {
      return null;
    }
    if (candidate.toLowerCase() == 'unknown') return null;
    return candidate;
  }

  /// Extracts a human-readable destination name from a bus [routeLabel].
  static String? extractDestinationName(String? routeLabel) {
    if (routeLabel == null) return null;
    final segments = _splitRouteSegments(routeLabel);
    if (segments.isEmpty) return null;
    return _cleanSegment(segments.last);
  }

  /// Extracts a human-readable origin name when [routeLabel] contains both
  /// origin and destination separated by an arrow/dash, or `null` otherwise.
  static String? extractOriginName(String? routeLabel) {
    if (routeLabel == null) return null;
    final segments = _splitRouteSegments(routeLabel);
    if (segments.length < 2) return null;
    return _cleanSegment(segments.first);
  }

  /// Parses an OpenStreetMap Nominatim JSON array response into a [DestinationPin].
  static DestinationPin? parseNominatimResponse(
    List<dynamic> data, {
    required String fallbackLabel,
  }) {
    if (data.isEmpty) return null;
    final first = data.first;
    if (first is! Map) return null;

    final lat = double.tryParse((first['lat'] ?? '').toString());
    final lon = double.tryParse((first['lon'] ?? '').toString());
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
      return null;
    }

    return DestinationPin(
      label: fallbackLabel,
      lat: lat,
      lng: lon,
    );
  }

  /// Resolves the destination of [routeLabel] to map coordinates using offline
  /// Malaysian bus hubs first, then Nominatim geocoding with caching.
  Future<DestinationPin?> resolveForRoute(
    String? routeLabel, {
    double? nearLat,
    double? nearLng,
  }) =>
      _resolveName(extractDestinationName(routeLabel));

  /// Resolves the origin terminal of [routeLabel] when present, for Demo Mode
  /// intercity fallback when the emulator's GPS is off-network (e.g. overseas).
  Future<DestinationPin?> resolveOriginForRoute(String? routeLabel) =>
      _resolveName(extractOriginName(routeLabel));

  Future<DestinationPin?> _resolveName(String? placeName) async {
    if (placeName == null) return null;

    final normalized = placeName.toLowerCase();
    for (final entry in _offlineHubs.entries) {
      if (normalized.contains(entry.key)) {
        return DestinationPin(
          label: placeName,
          lat: entry.value.lat,
          lng: entry.value.lng,
        );
      }
    }

    if (_cache.containsKey(normalized)) {
      return _cache[normalized];
    }

    final uri = Uri.https(
      'nominatim.openstreetmap.org',
      '/search',
      <String, String>{
        'format': 'jsonv2',
        'limit': '1',
        'countrycodes': 'my',
        'q': placeName,
      },
    );

    try {
      final response = await _client
          .get(
            uri,
            headers: _isWeb
                ? null
                : const {
                    'User-Agent': 'BusSejiwa/1.0 (com.group20.bussejiwa)',
                    'Accept': 'application/json',
                  },
          )
          .timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is List<dynamic>) {
          final pin = parseNominatimResponse(decoded, fallbackLabel: placeName);
          _cache[normalized] = pin;
          return pin;
        }
      }
    } catch (_) {
      // Gracefully ignore network errors / timeouts so live monitoring continues.
    }

    _cache[normalized] = null;
    return null;
  }

  /// Clears cached geocoding lookups.
  void clearCache() => _cache.clear();
}
