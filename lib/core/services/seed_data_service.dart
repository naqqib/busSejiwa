import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../features/speed_alert/demo_bus_presets.dart';

/// Dev-only helper that populates 3 Malaysian demo buses, operators, ratings, and violations.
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

    for (final preset in FeaturedDemoBuses.all) {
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

  /// Seeds proposal-aligned demo data atomically using a WriteBatch (safe to re-run anytime).
  Future<void> seedDemoData() async {
    final batch = _db.batch();
    final now = DateTime.now();

    // 1. Demo Operators (matches sync_malaysia_buses.mjs operators schema)
    final operators = {
      'op_transnasional': {
        'name': 'Konsortium Transnasional',
        'region': 'Peninsular Malaysia',
        'serviceType': 'express',
        'source': 'seeded_demo',
        'updatedAt': Timestamp.fromDate(now),
      },
      'op_usm_charter': {
        'name': 'USM Charter / Utara Liner',
        'region': 'Northern & East Coast',
        'serviceType': 'charter',
        'source': 'seeded_demo',
        'updatedAt': Timestamp.fromDate(now),
      },
      'op_causeway_link': {
        'name': 'Causeway Link Express',
        'region': 'Johor & Klang Valley',
        'serviceType': 'express',
        'source': 'seeded_demo',
        'updatedAt': Timestamp.fromDate(now),
      },
    };

    operators.forEach((id, data) {
      batch.set(_db.collection('operators').doc(id), data, SetOptions(merge: true));
    });

    // 2. Three Malaysian demo buses (keeps demo_bus_01 for your QR code!)
    final buses = {
      'demo_bus_01': {
        'plateNumber': 'WXY 1234',
        'plateKey': 'WXY1234',
        'operatorId': 'op_transnasional',
        'operatorName': 'Konsortium Bas Ekspres',
        'route': 'Penang Sentral → TBS Kuala Lumpur (PLUS Highway)',
        'model': 'Scania K410IB',
        'busType': 'express',
        'serviceType': 'express',
        'safetyScore': 89.0,
        'ratingTrend': 'improving',
        'violationSummary': '1 minor speeding event logged in the last 30 days',
        'permitStatus': 'Active',
        'inspectionStatus': 'Passed',
        'isComplianceSimulated': true,
        'dataSource': 'seeded_demo',
        'lastSpeedKmh': 84.0,
        'alertSeverity': 'normal',
        'lastSeenAt': Timestamp.fromDate(now.subtract(const Duration(minutes: 4))),
      },
      'demo_bus_02': {
        'plateNumber': 'PNQ 5678',
        'plateKey': 'PNQ5678',
        'operatorId': 'op_usm_charter',
        'operatorName': 'Utara Liner Express',
        'route': 'Jertih → Tanjung Malim (East-West Highway)',
        'model': 'Volvo B11R',
        'busType': 'charter',
        'serviceType': 'charter',
        'safetyScore': 94.0,
        'ratingTrend': 'improving',
        'violationSummary':
            '1 speeding event logged in the last 30 days',
        'permitStatus': 'Active',
        'inspectionStatus': 'Passed',
        'isComplianceSimulated': true,
        'dataSource': 'seeded_demo',
        'lastSpeedKmh': 82.0,
        'alertSeverity': 'normal',
        'lastSeenAt': Timestamp.fromDate(now.subtract(const Duration(minutes: 9))),
      },
      'demo_bus_03': {
        'plateNumber': 'JDT 9012',
        'plateKey': 'JDT9012',
        'operatorId': 'op_causeway_link',
        'operatorName': 'Selatan Trans',
        'route': 'TBS Kuala Lumpur → Larkin Sentral (PLUS Highway)',
        'model': 'Hino RM2P',
        'busType': 'express',
        'serviceType': 'express',
        'safetyScore': 46.0,
        'ratingTrend': 'declining',
        'violationSummary': '9 speeding events logged in the last 30 days',
        'permitStatus': 'Active',
        'inspectionStatus': 'Passed',
        'isComplianceSimulated': true,
        'dataSource': 'seeded_demo',
        'lastSpeedKmh': 112.0,
        'alertSeverity': 'critical',
        'lastSeenAt': Timestamp.fromDate(now.subtract(const Duration(minutes: 2))),
      },
    };

    buses.forEach((id, data) {
      batch.set(_db.collection('buses').doc(id), data, SetOptions(merge: true));
    });

    // 3. Three Live Safety Ratings (Emerald >=80, Amber 60-79, Red <60)
    for (final preset in FeaturedDemoBuses.all) {
      batch.set(
        _db.collection('ratings').doc(preset.busId),
        preset.toBaselineRating(now).toMap(),
      );
    }

    // 4. Realistic Malaysian highway speeding violations
    final violations = {
      'demo_v_01': {
        'busId': 'demo_bus_01',
        'speedKmh': 102.0,
        'limitKmh': 90.0,
        'roadName': 'PLUS North–South Expy (KM 142)',
        'severity': 'minor',
        'timestamp': Timestamp.fromDate(now.subtract(const Duration(days: 3))),
      },
      'demo_v_02': {
        'busId': 'demo_bus_02',
        'speedKmh': 114.0,
        'limitKmh': 80.0,
        'roadName': 'East-West Highway (Gerik–Jeli Curve Zone)',
        'severity': 'moderate',
        'timestamp': Timestamp.fromDate(now.subtract(const Duration(days: 1))),
      },
      'demo_v_03': {
        'busId': 'demo_bus_03',
        'speedKmh': 126.0,
        'limitKmh': 90.0,
        'roadName': 'PLUS Highway near Seremban',
        'severity': 'severe',
        'timestamp': Timestamp.fromDate(now.subtract(const Duration(hours: 6))),
      },
      'demo_v_04': {
        'busId': 'demo_bus_03',
        'speedKmh': 118.0,
        'limitKmh': 90.0,
        'roadName': 'PLUS Highway near Ayer Keroh',
        'severity': 'moderate',
        'timestamp': Timestamp.fromDate(now.subtract(const Duration(days: 2))),
      },
    };

    violations.forEach((id, data) {
      batch.set(_db.collection('violations').doc(id), data, SetOptions(merge: true));
    });

    await batch.commit();
  }
}
