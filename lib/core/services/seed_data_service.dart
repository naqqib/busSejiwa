import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../features/speed_alert/demo_bus_presets.dart';

/// Dev-only helper that adds the 10 demo buses, their operators and baseline ratings.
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

  /// Seeds the 10 demo buses (5 Rapid city buses + 5 express) and their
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

    // only the 3 featured buses start with a score, the rest start Not rated
    for (final preset in FeaturedDemoBuses.all) {
      batch.set(
        _db.collection('ratings').doc(preset.busId),
        preset.toBaselineRating(now).toMap(),
      );
    }

    await batch.commit();
  }
}

/// The 10 demo buses. Plates are made up.
class DemoFleet {
  DemoFleet._();

  static const Map<String, Map<String, String>> operators = {
    'op_transnasional': {
      'name': 'Konsortium Bas Ekspres',
      'region': 'Peninsular Malaysia',
      'serviceType': 'express',
    },
    'op_usm_charter': {
      'name': 'Utara Liner Express',
      'region': 'Northern & East Coast',
      'serviceType': 'express',
    },
    'op_causeway_link': {
      'name': 'Selatan Trans',
      'region': 'Johor & Klang Valley',
      'serviceType': 'express',
    },
    'op_rapid_penang': {
      'name': 'Rapid Penang',
      'region': 'Penang',
      'serviceType': 'stage',
    },
    'op_rapid_kl': {
      'name': 'Rapid KL',
      'region': 'Kuala Lumpur & Selangor',
      'serviceType': 'stage',
    },
  };

  static const Map<String, Map<String, String>> buses = {
    // express (01-03 are the featured demo buses, keep the ids for the QR codes)
    'demo_bus_01': {
      'plateNumber': 'WXY 1234',
      'operatorId': 'op_transnasional',
      'operatorName': 'Konsortium Bas Ekspres',
      'route': 'Penang Sentral → TBS Kuala Lumpur (PLUS Highway)',
      'model': 'Scania K410IB',
      'busType': 'express',
      'serviceType': 'express',
    },
    'demo_bus_02': {
      'plateNumber': 'PNQ 5678',
      'operatorId': 'op_usm_charter',
      'operatorName': 'Utara Liner Express',
      'route': 'Jertih → Tanjung Malim (East-West Highway)',
      'model': 'Volvo B11R',
      'busType': 'express',
      'serviceType': 'express',
    },
    'demo_bus_03': {
      'plateNumber': 'JDT 9012',
      'operatorId': 'op_causeway_link',
      'operatorName': 'Selatan Trans',
      'route': 'TBS Kuala Lumpur → Larkin Sentral (PLUS Highway)',
      'model': 'Hino RM2P',
      'busType': 'express',
      'serviceType': 'express',
    },
    'demo_bus_04': {
      'plateNumber': 'PKA 4521',
      'operatorId': 'op_usm_charter',
      'operatorName': 'Utara Liner Express',
      'route': 'Butterworth → Kota Bharu (East-West Highway)',
      'model': 'Scania K410IB',
      'busType': 'express',
      'serviceType': 'express',
    },
    'demo_bus_05': {
      'plateNumber': 'WTA 7788',
      'operatorId': 'op_transnasional',
      'operatorName': 'Konsortium Bas Ekspres',
      'route': 'TBS Kuala Lumpur → Kuantan Sentral (LPT Expressway)',
      'model': 'Volvo B11R',
      'busType': 'express',
      'serviceType': 'express',
    },
    // rapid city buses
    'demo_bus_06': {
      'plateNumber': 'PKV 2101',
      'operatorId': 'op_rapid_penang',
      'operatorName': 'Rapid Penang',
      'route': 'Komtar → USM (Gelugor)',
      'model': 'Scania K250UB',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    'demo_bus_07': {
      'plateNumber': 'PKV 2102',
      'operatorId': 'op_rapid_penang',
      'operatorName': 'Rapid Penang',
      'route': 'Weld Quay → Teluk Bahang',
      'model': 'Scania K250UB',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    'demo_bus_08': {
      'plateNumber': 'PKV 2103',
      'operatorId': 'op_rapid_penang',
      'operatorName': 'Rapid Penang',
      'route': 'Penang Sentral → Komtar (Penang Bridge)',
      'model': 'Volvo B8RLE',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    'demo_bus_09': {
      'plateNumber': 'WUP 3201',
      'operatorId': 'op_rapid_kl',
      'operatorName': 'Rapid KL',
      'route': 'Pasar Seni → Mid Valley',
      'model': 'Scania K250UB',
      'busType': 'stage',
      'serviceType': 'stage',
    },
    'demo_bus_10': {
      'plateNumber': 'WUP 3202',
      'operatorId': 'op_rapid_kl',
      'operatorName': 'Rapid KL',
      'route': 'KL Sentral → Bangsar South',
      'model': 'MAN NL323F',
      'busType': 'stage',
      'serviceType': 'stage',
    },
  };
}