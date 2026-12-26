import 'package:cloud_firestore/cloud_firestore.dart';
import '../../core/models/models.dart';

class SpeedAlertRepository {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  Future<String> startTrip(String busId, String userId) async {
    final docRef = _firestore.collection('trips').doc();
    final trip = Trip(
      id: docRef.id,
      busId: busId,
      userId: userId,
      startTime: DateTime.now(),
      status: TripStatus.active,
    );
    await docRef.set(trip.toMap());
    return docRef.id;
  }

  Future<void> updateTrip(String tripId, Trip trip) async {
    await _firestore.collection('trips').doc(tripId).update(trip.toMap());
  }

  Future<void> updateTripProgress(
    String tripId, {
    required GeoPoint location,
    required double speedKmh,
  }) async {
    await _firestore.collection('trips').doc(tripId).update({
      'lastLocation': location,
      'lastSpeedKmh': speedKmh,
      'lastUpdateAt': Timestamp.now(),
    });
  }

  Future<void> completeTrip(
    String tripId, {
    required double distanceKm,
    required double maxSpeedKmh,
    required int violationCount,
    required int harshEventCount,
  }) async {
    await _firestore.collection('trips').doc(tripId).update({
      'endTime': Timestamp.fromDate(DateTime.now()),
      'status': TripStatus.completed.name,
      'distanceKm': (distanceKm * 10).roundToDouble() / 10,
      'maxSpeedKmh': (maxSpeedKmh * 10).roundToDouble() / 10,
      'violationCount': violationCount,
      'harshEventCount': harshEventCount,
    });
  }

  Future<void> logViolation(Violation violation) async {
    final docRef = _firestore.collection('violations').doc(
          violation.id.isEmpty
              ? _firestore.collection('violations').doc().id
              : violation.id,
        );
    await docRef.set(violation.toMap());
  }
}
