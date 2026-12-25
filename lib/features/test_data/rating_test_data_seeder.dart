import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../core/services/firestore_service.dart';
import '../../core/services/seed_data_service.dart';
import '../rating/rating_engine.dart';
import '../rating/rating_service.dart';
import 'demo_route.dart';
import 'east_west_highway.dart';
import 'gps_trace_simulator.dart';
import 'trace_analyzer.dart';

/// which bus gets which driver type
class SimulatedBusPlan {
  const SimulatedBusPlan(this.busId, this.profile, this.trips,
      {this.poorGpsTrips = 0, this.penang = false});

  final String busId;
  final DriverProfile profile;
  final int trips;

  /// rapid penang bus = drive Komtar <-> Sg Nibong instead of the highway
  final bool penang;

  /// extra trips with bad gps (should be ignored)
  final int poorGpsTrips;
}

/// dev only. makes fake trips for the 3 demo buses, saves them to firestore,
/// then calculates the ratings.
/// WXY 1234 = safe (highway), PKV 2101 = moderate, PKV 2102 = safe (Penang).
/// if the bus already has fake trips we skip it so no duplicates
class RatingTestDataSeeder {
  RatingTestDataSeeder({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  static const defaultPlan = [
    SimulatedBusPlan('demo_bus_01', DriverProfile.safe, 10, poorGpsTrips: 1),
    // the 2 Rapid Penang demo buses
    SimulatedBusPlan('demo_bus_04', DriverProfile.moderate, 8, penang: true),
    SimulatedBusPlan('demo_bus_05', DriverProfile.safe, 10, penang: true),
  ];

  /// spread the trips over 60 days so time decay shows
  static const spreadDays = 60;

  /// returns the new ratings
  Future<List<RatingResult>> seed({
    List<SimulatedBusPlan> plan = defaultPlan,
    DateTime? now,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in before seeding test data.');
    final at = now ?? DateTime.now();
    final service = FirestoreService(firestore: _db);

    // need the buses first (from irham's seeder)
    if (await service.getBusById(plan.first.busId) == null) {
      await SeedDataService().seedDemoData();
    }

    const analyzer = TraceAnalyzer();
    for (var b = 0; b < plan.length; b++) {
      final p = plan[b];
      final firstId = _tripId(p.busId, 0);
      if ((await _db.collection('trips').doc(firstId).get()).exists) continue;

      final writes = <void Function(WriteBatch)>[];
      final count = p.trips + p.poorGpsTrips;
      for (var n = 0; n < count; n++) {
        // oldest first, leave at 8am or 8pm
        final daysAgo = spreadDays - (spreadDays * n / count).round();
        final day = at.subtract(Duration(days: daysAgo));
        final start = DateTime(day.year, day.month, day.day, n.isEven ? 8 : 20);

        final trace = GpsTraceSimulator(
          route: p.penang
              ? (n.isEven ? penangSentralToSgNibongRoute : _penangBack)
              : (n.isEven ? eastWestHighwayGerikToJeli : eastWestHighwayJeliToGerik),
          profile: p.profile,
          start: start,
          seed: 1000 * (b + 1) + n,
          forcePoorGps: n >= p.trips,
        ).generate();

        final tripId = _tripId(p.busId, n);
        final result = analyzer.analyze(trace,
            tripId: tripId, busId: p.busId, userId: uid);

        writes.add((batch) => batch.set(_db.collection('trips').doc(tripId),
            {...result.trip.toMap(), 'simulated': true}));
        for (final v in result.violations) {
          writes.add((batch) => batch.set(_db.collection('violations').doc(v.id),
              {...v.toMap(), 'simulated': true}));
        }
      }
      await _commitInChunks(writes);
    }

    return RatingService(db: service).refreshAll(plan.map((p) => p.busId));
  }

  static final _penangBack =
      penangSentralToSgNibongRoute.reversed('Sungai Nibong → Komtar');

  static String _tripId(String busId, int n) =>
      'sim_${busId}_${n.toString().padLeft(2, '0')}';

  /// firestore max is 500 writes per batch
  Future<void> _commitInChunks(List<void Function(WriteBatch)> writes) async {
    const size = 400;
    for (var i = 0; i < writes.length; i += size) {
      final batch = _db.batch();
      for (final w in writes.skip(i).take(size)) {
        w(batch);
      }
      await batch.commit();
    }
  }
}