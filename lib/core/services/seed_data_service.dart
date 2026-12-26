import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../features/speed_alert/demo_bus_presets.dart';
import '../models/models.dart';

/// Dev-only helper that adds the 5 demo buses, their operators and baseline ratings.
class SeedDataService {
  static bool _startupResetScheduled = false;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  SeedDataService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  /// Restores the three featured demo buses (`WXY 1234`, `PNQ 5678`, `JDT 9012`)
  /// back to their baseline ratings (`89`, `94`, `46`) on fresh app startup or
  /// manual reset. Writes only to `ratings/{id}` when a user is signed in.
  Future<void> resetDemoBusBaselines() async {
    if (_auth.currentUser == null) return;
    final batch = _db.batch();
    final now = DateTime.now();

    // only buses still in the demo fleet get a starting score
    for (final preset in FeaturedDemoBuses.all) {
      if (!DemoFleet.buses.containsKey(preset.busId)) continue;
      final baseline = preset.toBaselineRating(now);
      batch.set(_db.collection('ratings').doc(preset.busId), baseline.toMap());
    }

    await batch.commit();
  }

  /// Schedules a one-time non-blocking baseline reset for the featured demo buses
  /// when the app starts (or right after authentication completes).
  static void scheduleDemoBaselineResetOnStartup() {
    if (_startupResetScheduled) return;
    _startupResetScheduled = true;

    final auth = FirebaseAuth.instance;
    if (auth.currentUser != null) {
      unawaited(SeedDataService(auth: auth).resetDemoBusBaselines().catchError((_) {}));
      return;
    }

    late final StreamSubscription<User?> sub;
    sub = auth.authStateChanges().listen((user) {
      if (user != null) {
        sub.cancel();
        unawaited(SeedDataService(auth: auth).resetDemoBusBaselines().catchError((_) {}));
      }
    });
  }

  /// Seeds the 5 demo buses (3 Rapid Penang + 2 express) and their
  /// operators. Safe to re-run. Buses have no live speed or position on
  /// purpose: a bus only shows as live when a passenger on it has Live Speed on.
  Future<void> seedDemoData() async {
    final batch = _db.batch();
    final now = DateTime.now();

    DemoFleet.operators.forEach((id, data) {
      batch.set(_db.collection('operators').doc(id), {
        ...data,
        'source': 'seeded_demo',
        'updatedAt': Timestamp.fromDate(now),
      });
    });

    // no merge, so old live fields (lastSeenAt, lastSpeedKmh...) get cleared
    DemoFleet.buses.forEach((id, data) {
      batch.set(_db.collection('buses').doc(id), {
        ...data,
        'plateKey': (data['plateNumber'] as String)
            .toUpperCase()
            .replaceAll(RegExp(r'[^A-Z0-9]'), ''),
        'permitStatus': 'Active',
        'inspectionStatus': 'Passed',
        'isComplianceSimulated': true,
        'dataSource': 'seeded_demo',
        'createdAt': Timestamp.fromDate(now),
      });
    });

    // starting scores, like passengers already rode these buses
    for (final preset in FeaturedDemoBuses.all) {
      if (!DemoFleet.buses.containsKey(preset.busId)) continue;
      batch.set(
        _db.collection('ratings').doc(preset.busId),
        preset.toBaselineRating(now).toMap(),
      );
    }
    DemoFleet.startScores.forEach((id, score) {
      batch.set(
        _db.collection('ratings').doc(id),
        Rating(
          busId: id,
          score: score.$1,
          penalties: score.$2,
          tripsCounted: score.$3,
          violationsLast30Days: score.$4,
          trend: [RatingPoint(date: now, score: score.$1)],
          updatedAt: now,
        ).toMap(),
      );
    });

    await batch.commit();
  }
}

/// The 5 demo buses. Plates are made up.
/// They move only when a phone (or emulator GPS) runs Live Speed on them.
class DemoFleet {
  DemoFleet._();

  static const Map<String, Map<String, String>> operators = {
    'op_transnasional': {
      'name': 'Konsortium Bas Ekspres',
      'region': 'Peninsular Malaysia',
      'serviceType': 'express',
    },
    'op_rapid_penang': {
      'name': 'Rapid Penang',
      'region': 'Penang',
      'serviceType': 'stage',
    },
  };

  /// starting score for the other 4 demo buses
  /// (score, penalties, trips counted, violations last 30 days).
  /// WXY 1234 gets its score from demo_bus_presets.dart.
  static const Map<String, (double, Map<String, double>, int, int)>
      startScores = {
    'demo_bus_04': (
      76.0,
      {'frequency': 12.0, 'duration': 6.0, 'magnitude': 6.0},
      9,
      4,
    ),
    'demo_bus_05': (
      94.0,
      {'frequency': 3.0, 'duration': 1.5, 'magnitude': 1.5},
      15,
      1,
    ),
    'demo_bus_06': (
      82.0,
      {'frequency': 9.0, 'duration': 4.5, 'magnitude': 4.5},
      11,
      2,
    ),
    'demo_bus_07': (
      68.0,
      {'frequency': 16.0, 'duration': 8.0, 'magnitude': 8.0},
      14,
      5,
    ),
  };

  static const Map<String, Map<String, String>> buses = {
    // express (featured demo bus, keep the id for the QR code)
    'demo_bus_01': {
      'plateNumber': 'WXY 1234',
      'operatorId': 'op_transnasional',
      'operatorName': 'Konsortium Bas Ekspres',
      'route': 'Penang Sentral → TBS Kuala Lumpur (PLUS Highway)',
      'model': 'Scania K410IB',
      'busType': 'express',
      'serviceType': 'express',
    },
    // rapid penang city buses
    'demo_bus_04': {
      'plateNumber': 'PKV 2101',
      'operatorId': 'op_rapid_penang',
      'operatorName': 'Rapid Penang',
      'route': 'Komtar → USM (Gelugor)',
      'model': 'Scania K250UB',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    'demo_bus_05': {
      'plateNumber': 'PKV 2102',
      'operatorId': 'op_rapid_penang',
      'operatorName': 'Rapid Penang',
      'route': 'Weld Quay → Teluk Bahang',
      'model': 'Scania K250UB',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    'demo_bus_06': {
      'plateNumber': 'PKV 2103',
      'operatorId': 'op_rapid_penang',
      'operatorName': 'Rapid Penang',
      'route': 'Komtar → Penang Airport (Bayan Lepas)',
      'model': 'Scania K250UB',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    // second express bus
    'demo_bus_07': {
      'plateNumber': 'WPE 7788',
      'operatorId': 'op_transnasional',
      'operatorName': 'Konsortium Bas Ekspres',
      'route': 'Butterworth → Ipoh Amanjaya (PLUS Highway)',
      'model': 'Volvo B11R',
      'busType': 'express',
      'serviceType': 'express',
    },
  };
}