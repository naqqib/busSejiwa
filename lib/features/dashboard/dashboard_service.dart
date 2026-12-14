import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';

/// A bus position coming from the open-data (GTFS-RT) sync, stored on the
/// bus document itself (lastLat / lastLng / lastSpeedKmh / lastSeenAt).
/// The shared Bus model does not have lastLat/lastLng, so we read them here.
class OpenDataBus {
  const OpenDataBus({
    required this.id,
    required this.plate,
    required this.operatorId,
    required this.operatorName,
    required this.route,
    required this.lat,
    required this.lng,
    this.speedKmh,
    this.lastSeenAt,
  });

  final String id;
  final String plate;
  final String operatorId;
  final String operatorName;
  final String route;
  final double lat;
  final double lng;
  final double? speedKmh;
  final DateTime? lastSeenAt;

  /// Returns null when the document has no usable position.
  static OpenDataBus? fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data();
    if (m == null) return null;
    final lat = (m['lastLat'] as num?)?.toDouble();
    final lng = (m['lastLng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    return OpenDataBus(
      id: doc.id,
      plate: m['plateNumber'] as String? ?? doc.id,
      operatorId: m['operatorId'] as String? ?? '',
      operatorName: m['operatorName'] as String? ?? '',
      route: m['route'] as String? ?? '',
      lat: lat,
      lng: lng,
      speedKmh: (m['lastSpeedKmh'] as num?)?.toDouble(),
      lastSeenAt: (m['lastSeenAt'] as Timestamp?)?.toDate(),
    );
  }
}

/// Dashboard-only queries. Shared reads stay in core/FirestoreService.
class DashboardService {
  DashboardService({FirestoreService? db, FirebaseFirestore? firestore})
      : db = db ?? FirestoreService(),
        _fs = firestore ?? FirebaseFirestore.instance;

  final FirestoreService db;
  final FirebaseFirestore _fs;

  /// Violations since the start of today (local time).
  Stream<int> violationsTodayCount() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    return _fs
        .collection('violations')
        .where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .snapshots()
        .map((s) => s.size);
  }

  /// Average score of all rated buses (null when there are none).
  Future<double?> averageFleetScore() async {
    final ratings = await db.getAllRatings();
    if (ratings.isEmpty) return null;
    final sum = ratings.fold<double>(0, (a, r) => a + r.score);
    return sum / ratings.length;
  }

  /// buses with 5+ harsh braking in 24 h, admin checks them (naqqib)
  Stream<List<Rating>> streamHarshFlaggedRatings() {
    return _fs
        .collection('ratings')
        .where('harshFlagged', isEqualTo: true)
        .snapshots()
        .map((snap) => snap.docs.map(Rating.fromDoc).toList()
          ..sort((a, b) => b.harshEventsRecent.compareTo(a.harshEventsRecent)));
  }

  /// Most recently seen buses from the open-data sync (limit keeps Firestore
  /// reads low on the free plan).
  Stream<List<OpenDataBus>> streamOpenDataBuses({int limit = 100}) {
    return _fs
        .collection('buses')
        .orderBy('lastSeenAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) =>
            snap.docs.map(OpenDataBus.fromDoc).whereType<OpenDataBus>().toList());
  }

  /// Violations (newest first) in an optional date range. Only the single
  /// field `timestamp` is used, so no composite index is needed. Other
  /// filters (severity, bus, operator) are applied in the app.
  Future<List<Violation>> fetchViolations({
    DateTime? from,
    DateTime? to,
    int limit = 500,
  }) async {
    Query<Map<String, dynamic>> q = _fs.collection('violations');
    if (from != null) {
      q = q.where('timestamp',
          isGreaterThanOrEqualTo: Timestamp.fromDate(from));
    }
    if (to != null) {
      q = q.where('timestamp', isLessThan: Timestamp.fromDate(to));
    }
    q = q.orderBy('timestamp', descending: true).limit(limit);
    final snap = await q.get();
    return snap.docs.map(Violation.fromDoc).toList();
  }
}
