import 'package:cloud_firestore/cloud_firestore.dart';

/// Dev-only helper that populates 3 Malaysian demo buses, operators, ratings, and violations.
class SeedDataService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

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
        'operatorName': 'Konsortium Transnasional',
        'route': 'Penang Sentral → TBS Kuala Lumpur (PLUS Highway)',
        'model': 'Scania K410IB',
        'busType': 'express',
        'serviceType': 'express',
        'safetyScore': 88.5,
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
        'operatorName': 'USM Charter / Utara Liner',
        'route': 'Jertih → Tanjung Malim (East-West Highway)',
        'model': 'Volvo B11R',
        'busType': 'charter',
        'serviceType': 'charter',
        'safetyScore': 68.0,
        'ratingTrend': 'declining',
        'violationSummary':
            '4 speeding events logged in the last 30 days (high-risk curve zones)',
        'permitStatus': 'Active',
        'inspectionStatus': 'Passed',
        'isComplianceSimulated': true,
        'dataSource': 'seeded_demo',
        'lastSpeedKmh': 96.0,
        'alertSeverity': 'warning',
        'lastSeenAt': Timestamp.fromDate(now.subtract(const Duration(minutes: 9))),
      },
      'demo_bus_03': {
        'plateNumber': 'JDT 9012',
        'plateKey': 'JDT9012',
        'operatorId': 'op_causeway_link',
        'operatorName': 'Causeway Link Express',
        'route': 'TBS Kuala Lumpur → Larkin Sentral (PLUS Highway)',
        'model': 'Hino RM2P',
        'busType': 'express',
        'serviceType': 'express',
        'safetyScore': 45.5,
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
    final ratings = {
      'demo_bus_01': {
        'busId': 'demo_bus_01',
        'score': 88.5,
        'tripsCounted': 24,
        'isProvisional': false,
        'ratingTrend': 'improving',
        'violationSummary': '1 minor speeding event logged in the last 30 days',
        'violationsLast30Days': 1,
        'updatedAt': Timestamp.fromDate(now),
      },
      'demo_bus_02': {
        'busId': 'demo_bus_02',
        'score': 68.0,
        'tripsCounted': 12,
        'isProvisional': false,
        'ratingTrend': 'declining',
        'violationSummary':
            '4 speeding events logged in the last 30 days (high-risk curve zones)',
        'violationsLast30Days': 4,
        'updatedAt': Timestamp.fromDate(now),
      },
      'demo_bus_03': {
        'busId': 'demo_bus_03',
        'score': 45.5,
        'tripsCounted': 3, // Provisional (< minTripsForRating)
        'isProvisional': true,
        'ratingTrend': 'declining',
        'violationSummary': '9 speeding events logged in the last 30 days',
        'violationsLast30Days': 9,
        'updatedAt': Timestamp.fromDate(now),
      },
    };

    ratings.forEach((id, data) {
      batch.set(_db.collection('ratings').doc(id), data, SetOptions(merge: true));
    });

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
