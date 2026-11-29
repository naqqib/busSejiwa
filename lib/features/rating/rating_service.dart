import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import 'rating_engine.dart';

/// gets trips + violations from firestore and saves the rating.
///
/// hafiz: call this after endTrip so the score updates
///   await db.endTrip(finishedTrip);
///   await RatingService().onTripEnded(finishedTrip);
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

  /// calculate and save to ratings/{busId}
  Future<RatingResult> refreshRating(String busId, {DateTime? now}) async {
    final result = await calculate(busId, now: now);
    final previous = await _db.getRating(busId);
    await _db.saveRating(result.toRating(previousTrend: previous?.trend ?? const []));
    return result;
  }

  /// for speed alert, discarded trips are ignored
  Future<RatingResult?> onTripEnded(Trip trip) async {
    if (trip.status != TripStatus.completed) return null;
    return refreshRating(trip.busId);
  }

  /// refresh many buses at once (for dashboard)
  Future<List<RatingResult>> refreshAll(Iterable<String> busIds) async {
    final out = <RatingResult>[];
    for (final id in busIds) {
      out.add(await refreshRating(id));
    }
    return out;
  }
}