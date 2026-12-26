import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/core/services/seed_data_service.dart';
import 'package:bussejiwa/core/utils/live_trips.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DemoFleet', () {
    test('has 5 buses: 3 Rapid Penang and 2 express', () {
      final buses = DemoFleet.buses.values.toList();
      expect(buses.length, 5);
      final stage = buses.where((b) => b['busType'] == 'stage').toList();
      expect(stage.length, 3);
      expect(stage.every((b) => b['operatorName'] == 'Rapid Penang'), isTrue);
      expect(buses.where((b) => b['busType'] == 'express').length, 2);
    });

    test('plates are unique and every operator exists', () {
      final plates =
          DemoFleet.buses.values.map((b) => Bus.normalizePlate(b['plateNumber']!));
      expect(plates.toSet().length, 5);
      for (final b in DemoFleet.buses.values) {
        expect(DemoFleet.operators.containsKey(b['operatorId']), isTrue);
      }
    });

    test('starting scores belong to demo buses and penalties add up', () {
      for (final e in DemoFleet.startScores.entries) {
        expect(DemoFleet.buses.containsKey(e.key), isTrue);
        final (score, penalties, trips, _) = e.value;
        final total = penalties.values.fold<double>(0, (a, b) => a + b);
        expect(score, closeTo(100 - total, 0.001));
        expect(trips, greaterThan(0)); // > 0 so it shows in the app list
      }
    });

    test('no fake live speed on the demo buses', () {
      for (final b in DemoFleet.buses.values) {
        expect(b.containsKey('lastSpeedKmh'), isFalse);
        expect(b.containsKey('lastSeenAt'), isFalse);
      }
    });
  });

  group('LiveTrips', () {
    final now = DateTime(2026, 12, 25, 22, 0);
    const penang = GeoPoint(5.3561, 100.3017); // USM
    const california = GeoPoint(37.4220, -122.0841); // emulator default

    Trip trip(
      String id,
      String busId, {
      Duration seenAgo = const Duration(seconds: 20),
      GeoPoint? at = penang,
      TripStatus status = TripStatus.active,
    }) =>
        Trip(
          id: id,
          busId: busId,
          userId: 'u1',
          startTime: now.subtract(const Duration(minutes: 30)),
          status: status,
          lastLocation: at,
          lastUpdateAt: now.subtract(seenAgo),
        );

    test('live = active, recent GPS, inside Malaysia', () {
      expect(LiveTrips.isLive(trip('t1', 'demo_bus_06'), now: now), isTrue);
    });

    test('phone stopped sending for over 2 min = not live', () {
      final t = trip('t1', 'demo_bus_06', seenAgo: const Duration(minutes: 5));
      expect(LiveTrips.isLive(t, now: now), isFalse);
    });

    test('emulator location in the US = not live', () {
      final t = trip('t1', 'demo_bus_02', at: california);
      expect(LiveTrips.isLive(t, now: now), isFalse);
    });

    test('no GPS yet or trip ended = not live', () {
      expect(LiveTrips.isLive(trip('t1', 'x', at: null), now: now), isFalse);
      expect(
        LiveTrips.isLive(
            trip('t2', 'x', status: TripStatus.completed), now: now),
        isFalse,
      );
    });

    test('two passengers on one bus = one live bus', () {
      final live = LiveTrips.byBus([
        trip('t1', 'demo_bus_06', seenAgo: const Duration(seconds: 50)),
        trip('t2', 'demo_bus_06', seenAgo: const Duration(seconds: 5)),
        trip('t3', 'demo_bus_02', at: california),
      ], now: now);
      expect(live.length, 1);
      expect(live['demo_bus_06']!.id, 't2');
    });
  });
}