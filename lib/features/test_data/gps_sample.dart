import 'dart:math' as math;

/// one fake gps reading. also has the real limit and real speed so we can
/// test without map matching. no flutter imports so the tool script can use it
class GpsSample {
  const GpsSample({
    required this.timestamp,
    required this.lat,
    required this.lng,
    required this.speedKmh,
    required this.accuracyM,
    required this.headingDeg,
    required this.trueSpeedKmh,
    required this.limitKmh,
    required this.highRisk,
    required this.roadName,
    required this.distanceKm,
  });

  final DateTime timestamp;
  final double lat;
  final double lng;

  /// speed the phone shows (has noise)
  final double speedKmh;

  /// gps accuracy in metres, lower is better
  final double accuracyM;
  final double headingDeg;

  // the real values (only in simulation)
  final double trueSpeedKmh;

  /// speed limit of the road
  final double limitKmh;

  /// curve or hill
  final bool highRisk;
  final String roadName;

  /// km driven so far
  final double distanceKm;

  static const csvHeader =
      'timestamp,lat,lng,speed_kmh,accuracy_m,heading_deg,true_speed_kmh,'
      'limit_kmh,high_risk,road_name,distance_km';

  String toCsvRow() => [
        timestamp.toUtc().toIso8601String(),
        lat.toStringAsFixed(6),
        lng.toStringAsFixed(6),
        speedKmh.toStringAsFixed(1),
        accuracyM.toStringAsFixed(1),
        headingDeg.toStringAsFixed(0),
        trueSpeedKmh.toStringAsFixed(1),
        limitKmh.toStringAsFixed(0),
        highRisk ? 1 : 0,
        _csvQuote(roadName),
        distanceKm.toStringAsFixed(3),
      ].join(',');

  Map<String, Object> toJson() => {
        'timestamp': timestamp.toUtc().toIso8601String(),
        'lat': lat,
        'lng': lng,
        'speedKmh': speedKmh,
        'accuracyM': accuracyM,
        'headingDeg': headingDeg,
        'trueSpeedKmh': trueSpeedKmh,
        'limitKmh': limitKmh,
        'highRisk': highRisk,
        'roadName': roadName,
        'distanceKm': distanceKm,
      };
}

String _csvQuote(String s) => '"' + s.replaceAll('"', "'") + '"';

/// distance between 2 points in km
double haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// direction from point 1 to point 2 in degrees
double bearingDeg(double lat1, double lng1, double lat2, double lng2) {
  double rad(double d) => d * math.pi / 180;
  final y = math.sin(rad(lng2 - lng1)) * math.cos(rad(lat2));
  final x = math.cos(rad(lat1)) * math.sin(rad(lat2)) -
      math.sin(rad(lat1)) * math.cos(rad(lat2)) * math.cos(rad(lng2 - lng1));
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}