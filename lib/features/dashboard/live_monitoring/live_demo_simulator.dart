import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/models/models.dart';
import '../../test_data/east_west_highway.dart';
import '../../test_data/gps_sample.dart';
import '../../test_data/gps_trace_simulator.dart';
import '../../test_data/trace_analyzer.dart';
import '../../test_data/trace_replayer.dart';
import 'demo_route.dart';

/// DEV ONLY. Plays Naqqib's simulated East-West Highway trace as a LIVE trip
/// so the dashboard has something to show before Speed Alert (Hafizuddin) is
/// finished. It writes the same documents Speed Alert will write:
///   - one active trip (lastLocation / lastSpeedKmh updated every second)
///   - a violation document when the bus goes over the limit
/// Everything is tagged simulated: true. When stopped, the trip is marked
/// "discarded" so it is ignored by the rating.
class LiveDemoSimulator {
  LiveDemoSimulator({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  StreamSubscription<GpsSample>? _sub;
  DocumentReference<Map<String, dynamic>>? _tripRef;

  bool get running => _sub != null;

  Future<void> start({
    required String busId,
    SimRoute? route, // default = East-West Highway
    DriverProfile profile = DriverProfile.reckless,
    double speedFactor = 15,
  }) async {
    if (running) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in first.');

    final now = DateTime.now();
    final trace = GpsTraceSimulator(
      route: route ?? demoRoadRoute,
      profile: profile,
      start: now,
      seed: now.millisecondsSinceEpoch % 100000,
    ).generate();
    if (trace.isEmpty) return;

    final tripRef = _db.collection('trips').doc();
    _tripRef = tripRef;
    final first = trace.first;
    await tripRef.set({
      ...Trip(
        busId: busId,
        userId: uid,
        startTime: now,
        lastLocation: GeoPoint(first.lat, first.lng),
        lastUpdateAt: now,
      ).toMap(),
      'simulated': true,
    });

    var lastTripWrite = DateTime.fromMillisecondsSinceEpoch(0);
    var lastViolationWrite = DateTime.fromMillisecondsSinceEpoch(0);

    _sub = TraceReplayer(trace, speedFactor: speedFactor).stream().listen(
      (s) async {
        final t = DateTime.now();

        // Position + speed for the live map (at most once per second).
        if (t.difference(lastTripWrite) >= const Duration(seconds: 1)) {
          lastTripWrite = t;
          await tripRef.update({
            'lastLocation': GeoPoint(s.lat, s.lng),
            'lastSpeedKmh': s.speedKmh,
            'lastUpdateAt': Timestamp.fromDate(t),
          });
        }

        // Violation while over the limit (at most one per 10 seconds).
        final excess = s.speedKmh - s.limitKmh;
        if (excess > 3 &&
            t.difference(lastViolationWrite) >= const Duration(seconds: 10)) {
          lastViolationWrite = t;
          final v = Violation(
            tripId: tripRef.id,
            busId: busId,
            userId: uid,
            timestamp: t,
            location: GeoPoint(s.lat, s.lng),
            speedKmh: s.speedKmh,
            limitKmh: s.limitKmh,
            durationSec: 5,
            severity: TraceAnalyzer.severityFor(excess / s.limitKmh * 100),
            roadName: s.roadName,
            highRiskZone: s.highRisk,
          );
          await _db
              .collection('violations')
              .add({...v.toMap(), 'simulated': true});
        }
      },
      onDone: stop,
    );
  }

  Future<void> stop() async {
    final sub = _sub;
    final ref = _tripRef;
    _sub = null;
    _tripRef = null;
    await sub?.cancel();
    if (ref != null) {
      await ref.update({
        'status': TripStatus.discarded.name,
        'endTime': Timestamp.fromDate(DateTime.now()),
      });
    }
  }
}