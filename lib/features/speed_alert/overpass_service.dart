import 'dart:convert';
import 'package:http/http.dart' as http;

class OverpassService {
  static const String _overpassUrl = 'https://overpass-api.de/api/interpreter';

  // Cache to prevent excessive API calls
  static final Map<String, _RoadData> _cache = {};

  Future<_RoadData?> getRoadData(double lat, double lon) async {
    // Basic geohashing for caching (approx 50m precision)
    final cacheKey = '${lat.toStringAsFixed(3)}_${lon.toStringAsFixed(3)}';

    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey];
    }

    // Query for nearest road with maxspeed tag within 50 meters
    final query = '''
      [out:json];
      way(around:50,$lat,$lon)["highway"];
      out tags 1;
    ''';

    try {
      final response = await http.post(
        Uri.parse(_overpassUrl),
        body: {'data': query},
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['elements'] != null && data['elements'].isNotEmpty) {
          final tags = data['elements'][0]['tags'];
          final roadName = tags['name'] ?? tags['ref'] ?? 'Unknown Road';
          final speedStr = tags['maxspeed'];

          double? maxspeed;
          if (speedStr != null) {
            final match = RegExp(r'\d+').firstMatch(speedStr);
            if (match != null) {
              maxspeed = double.tryParse(match.group(0)!);
            }
          }

          final roadData = _RoadData(name: roadName, maxspeed: maxspeed);
          _cache[cacheKey] = roadData;
          return roadData;
        }
      }
    } catch (e) {
      // Ignore network errors and fallback smoothly
    }

    return null;
  }
}

class _RoadData {
  final String name;
  final double? maxspeed;

  _RoadData({required this.name, this.maxspeed});
}
