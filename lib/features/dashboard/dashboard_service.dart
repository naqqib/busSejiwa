import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';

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

  /// Every bus (the demo fleet is small, so no limit needed).
  Stream<List<Bus>> streamAllBuses() => _fs
      .collection('buses')
      .snapshots()
      .map((s) => s.docs.map(Bus.fromDoc).toList()
        ..sort((a, b) => a.plateNumber.compareTo(b.plateNumber)));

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