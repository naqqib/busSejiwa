import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/models.dart';

/// One rule for "is this bus live right now", used by the map, the header
/// numbers and the fleet list so they always agree.
///
/// A trip is live when:
///  - it is still active (passenger hasn't stopped Live Speed)
///  - the phone sent a GPS point in the last 2 minutes (it sends every ~10 s)
///  - the point is inside Malaysia (emulators default to California)
class LiveTrips {
  LiveTrips._();

  static const timeout = Duration(minutes: 2);

  static bool inMalaysia(GeoPoint p) =>
      p.latitude >= 0.8 &&
      p.latitude <= 7.6 &&
      p.longitude >= 99.5 &&
      p.longitude <= 119.5;

  static bool isLive(Trip t, {DateTime? now}) {
    if (t.status != TripStatus.active) return false;
    final loc = t.lastLocation;
    if (loc == null || !inMalaysia(loc)) return false;
    final seen = t.lastUpdateAt ?? t.startTime;
    return (now ?? DateTime.now()).difference(seen) <= timeout;
  }

  /// Live trips keyed by bus. Two passengers on one bus = one live bus,
  /// keep the one updated most recently.
  static Map<String, Trip> byBus(Iterable<Trip> trips, {DateTime? now}) {
    final map = <String, Trip>{};
    for (final t in trips) {
      if (!isLive(t, now: now)) continue;
      final old = map[t.busId];
      final seen = t.lastUpdateAt ?? t.startTime;
      final oldSeen = old == null ? null : (old.lastUpdateAt ?? old.startTime);
      if (oldSeen == null || seen.isAfter(oldSeen)) map[t.busId] = t;
    }
    return map;
  }
}