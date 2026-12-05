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
}
