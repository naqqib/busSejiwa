import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import 'rating_engine.dart';

/// gets trips + violations from firestore and saves the rating
/// live speed calls refreshRating() when a trip ends
class RatingService {
  RatingService({FirestoreService? db, RatingEngine? engine})
      : _db = db ?? FirestoreService(),
        _engine = engine ?? const RatingEngine();

  final FirestoreService _db;
  final RatingEngine _engine;

  /// calculate only, doesnt save
  Future<RatingResult> calculate(String busId, {DateTime? now}) async {
    final at = now ?? DateTime.now();
    final since = at.subtract(Duration(days: _engine.config.windowDays));
    final results = await Future.wait([
      _db.getCompletedTripsForBus(busId, since: since),
      _db.getViolationsForBus(busId, since: since),
    ]);
    return _engine.calculate(
      busId: busId,
      trips: results[0] as List<Trip>,
      violations: results[1] as List<Violation>,
      now: at,
    );
  }

  /// calculate and save. no trips = delete rating (no fake 100)
  Future<RatingResult> refreshRating(String busId, {DateTime? now}) async {
    final result = await calculate(busId, now: now);
    if (result.notRated) {
      await FirebaseFirestore.instance.collection('ratings').doc(busId).delete();
      return result;
    }
    final previous = await _db.getRating(busId);
    await _db.saveRating(result.toRating(previousTrend: previous?.trend ?? const []));
    return result;
  }

  /// live score while the passenger is still on the bus.
  /// the ride so far counts like it ended now (same 3 min / 1 km rule),
  /// so the score drops right after a speeding, not only at the end
  Future<RatingResult> refreshRatingLive({
    required String busId,
    required String tripId,
    required String userId,
    required DateTime startedAt,
    required double distanceKm,
  }) async {
    final at = DateTime.now();
    final since = at.subtract(Duration(days: _engine.config.windowDays));
    final results = await Future.wait([
      _db.getCompletedTripsForBus(busId, since: since),
      _db.getViolationsForBus(busId, since: since),
    ]);
    final trips = (results[0] as List<Trip>)
        .where((t) => t.id != tripId)
        .toList()
      ..add(Trip(
        id: tripId,
        busId: busId,
        userId: userId,
        startTime: startedAt,
        endTime: at,
        status: TripStatus.completed,
        distanceKm: distanceKm,
      ));
    final result = _engine.calculate(
      busId: busId,
      trips: trips,
      violations: results[1] as List<Violation>,
      now: at,
    );
    if (result.notRated) return result; // nothing to show yet
    final previous = await _db.getRating(busId);
    await _db.saveRating(result.toRating(previousTrend: previous?.trend ?? const []));
    return result;
  }

  /// for speed alert, discarded trips are ignored
  Future<RatingResult?> onTripEnded(Trip trip) async {
    if (trip.status != TripStatus.completed) return null;
    return refreshRating(trip.busId);
  }

  /// buses that passengers already rode (have a real score), live.
  /// the phone app lists only these, any other bus is found by search / QR.
  Stream<List<Bus>> streamRatedBuses() {
    final fs = FirebaseFirestore.instance;
    return fs
        .collection('ratings')
        .where('tripsCounted', isGreaterThan: 0)
        .snapshots()
        .asyncMap((snap) async {
      final ids = snap.docs.map((d) => d.id).toList();
      final buses = <Bus>[];
      // whereIn takes max 30 ids at a time
      for (var i = 0; i < ids.length; i += 30) {
        final chunk = ids.sublist(i, i + 30 > ids.length ? ids.length : i + 30);
        final q = await fs
            .collection('buses')
            .where(FieldPath.documentId, whereIn: chunk)
            .get();
        buses.addAll(q.docs.map(Bus.fromDoc));
      }
      buses.sort((a, b) => a.plateNumber.compareTo(b.plateNumber));
      return buses;
    });
  }

  /// all saved ratings, live (for the bus safety page)
  Stream<List<Rating>> streamAllRatings() => FirebaseFirestore.instance
      .collection('ratings')
      .snapshots()
      .map((snap) => snap.docs.map(Rating.fromDoc).toList());

  /// speeds a bus cant really do (gps mistakes), for admin to check.
  /// these never count in the score
  Stream<List<Violation>> streamImpossibleSpeeds() => FirebaseFirestore.instance
      .collection('violations')
      .where('speedKmh', isGreaterThan: _engine.config.maxRealSpeedKmh)
      .snapshots()
      .map((snap) => snap.docs.map(Violation.fromDoc).toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp)));

  /// refresh many buses at once (for dashboard)
  Future<List<RatingResult>> refreshAll(Iterable<String> busIds) async {
    final out = <RatingResult>[];
    for (final id in busIds) {
      out.add(await refreshRating(id));
    }
    return out;
  }
}