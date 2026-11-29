import 'gps_sample.dart';

/// one point on the route. limit/highRisk is for the road from here to the next point
class RouteWaypoint {
  const RouteWaypoint(
    this.name,
    this.lat,
    this.lng, {
    required this.limitKmh,
    this.highRisk = false,
    required this.roadName,
  });

  final String name;
  final double lat;
  final double lng;
  final double limitKmh;
  final bool highRisk;
  final String roadName;
}

/// route for the simulator
class SimRoute {
  SimRoute(this.name, this.waypoints)
      : assert(waypoints.length >= 2, 'A route needs at least two waypoints') {
    var total = 0.0;
    _cumKm.add(0);
    for (var i = 0; i < waypoints.length - 1; i++) {
      final a = waypoints[i], b = waypoints[i + 1];
      total += haversineKm(a.lat, a.lng, b.lat, b.lng);
      _cumKm.add(total);
    }
  }

  final String name;
  final List<RouteWaypoint> waypoints;
  final List<double> _cumKm = [];

  double get lengthKm => _cumKm.last;

  /// same road but the other direction
  SimRoute reversed(String newName) {
    final w = waypoints;
    final out = <RouteWaypoint>[];
    for (var i = w.length - 1; i >= 0; i--) {
      // the limits have to move with the road, not the point
      final leg = i > 0 ? w[i - 1] : w[0];
      out.add(RouteWaypoint(w[i].name, w[i].lat, w[i].lng,
          limitKmh: leg.limitKmh, highRisk: leg.highRisk, roadName: leg.roadName));
    }
    return SimRoute(newName, out);
  }

  int _legAt(double km) {
    if (km <= 0) return 0;
    for (var i = 0; i < _cumKm.length - 1; i++) {
      if (km < _cumKm[i + 1]) return i;
    }
    return _cumKm.length - 2;
  }

  /// limit / high risk / road name at this km
  RouteWaypoint legAt(double km) => waypoints[_legAt(km)];

  /// lat lng at this km
  ({double lat, double lng, double heading}) positionAt(double km) {
    final i = _legAt(km);
    final a = waypoints[i], b = waypoints[i + 1];
    final legLen = _cumKm[i + 1] - _cumKm[i];
    final t = legLen == 0 ? 0.0 : ((km - _cumKm[i]) / legLen).clamp(0.0, 1.0);
    return (
      lat: a.lat + (b.lat - a.lat) * t,
      lng: a.lng + (b.lng - a.lng) * t,
      heading: bearingDeg(a.lat, a.lng, b.lat, b.lng),
    );
  }
}

/// east-west highway (FT4) gerik to jeli, where the gerik bus crash happened.
///
/// NOTE: the points are rough and joined with straight lines (~85 km, real road
/// is ~115 km). the speed limits are our own guess, not official.
/// ok for testing the rating, but for map matching use the real road from osm
final SimRoute eastWestHighwayGerikToJeli = SimRoute(
  'East-West Highway (FT4) Gerik → Jeli',
  const [
    RouteWaypoint('Gerik town', 5.4283, 101.1289,
        limitKmh: 60, roadName: 'FT4 Gerik town'),
    RouteWaypoint('Gerik east', 5.4395, 101.1520,
        limitKmh: 80, roadName: 'FT4 East-West Highway'),
    RouteWaypoint('Kampung Lawin', 5.4650, 101.2000,
        limitKmh: 80, roadName: 'FT4 East-West Highway'),
    RouteWaypoint('Banding approach', 5.5050, 101.2700,
        limitKmh: 60, highRisk: true, roadName: 'FT4 sharp curves near Tasik Banding'),
    RouteWaypoint('Tasik Banding curves', 5.5300, 101.3150,
        limitKmh: 60, highRisk: true, roadName: 'FT4 downhill curve to Pulau Banding'),
    RouteWaypoint('Pulau Banding', 5.5480, 101.3440,
        limitKmh: 80, roadName: 'FT4 Banding bridge'),
    RouteWaypoint('Temengor lake', 5.5650, 101.3900,
        limitKmh: 70, roadName: 'FT4 Temengor'),
    RouteWaypoint('Belum hills', 5.5950, 101.4600,
        limitKmh: 50, highRisk: true, roadName: 'FT4 hilly stretch, Belum'),
    RouteWaypoint('Titiwangsa range', 5.6350, 101.5500,
        limitKmh: 60, highRisk: true, roadName: 'FT4 winding descent, Titiwangsa'),
    RouteWaypoint('Kampung Kalai', 5.6600, 101.6400,
        limitKmh: 80, roadName: 'FT4 East-West Highway'),
    RouteWaypoint('Jeli approach', 5.6850, 101.7500,
        limitKmh: 60, roadName: 'FT4 Jeli town'),
    RouteWaypoint('Jeli town', 5.7010, 101.8430,
        limitKmh: 60, roadName: 'FT4 Jeli town'),
  ],
);

final SimRoute eastWestHighwayJeliToGerik =
    eastWestHighwayGerikToJeli.reversed('East-West Highway (FT4) Jeli → Gerik');