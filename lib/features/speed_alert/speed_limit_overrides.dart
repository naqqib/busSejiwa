/// manual speed limit fixes for roads where openstreetmap is wrong or
/// missing the limit. matched by road name (or road number), not case
/// sensitive. the override wins over the road table, never above 90.
///
/// TODO: check the signboards on the test route and fix these if different
class SpeedLimitOverrides {
  SpeedLimitOverrides._();

  /// part of the road name -> bus limit
  static const Map<String, double> byRoadName = {
    'jambatan pulau pinang': 80, // penang bridge
    'penang bridge': 80,
    'jambatan sultan abdul halim': 80, // penang 2nd bridge
    'lim chong eu': 80, // osm may tag it as motorway (90)
  };

  /// the override for this road, or null if none
  static double? limitFor(String? roadName) {
    if (roadName == null) return null;
    final name = roadName.toLowerCase();
    for (final e in byRoadName.entries) {
      if (name.contains(e.key)) return e.value;
    }
    return null;
  }
}