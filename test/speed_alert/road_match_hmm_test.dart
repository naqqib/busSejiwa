import 'dart:math' as math;

import 'package:bussejiwa/core/models/bus.dart';
import 'package:bussejiwa/features/speed_alert/local_zone_repository.dart';
import 'package:bussejiwa/features/speed_alert/overpass_service.dart';
import 'package:bussejiwa/features/speed_alert/road_match_hmm.dart';
import 'package:bussejiwa/features/speed_alert/speed_limit_overrides.dart';
import 'package:bussejiwa/features/speed_alert/speed_limit_resolver.dart';
import 'package:bussejiwa/features/speed_alert/speed_zone.dart';
import 'package:flutter_test/flutter_test.dart';

// small fake map in metres (x = east, y = north) so its easy to read:
// expressway on y = 0, a main road 15 m beside it (not connected),
// and a slip road at x = 1000 joining both (shares node 9 and node 8)
const baseLat = 5.35, baseLng = 100.30;
double latOf(double y) => baseLat + y / 111320;
double lngOf(double x) => baseLng + x / (111320 * math.cos(baseLat * math.pi / 180));

Map<String, dynamic> way(int id, String highway, String name, List<List<double>> xy, List<int> nodes) => {
      'type': 'way',
      'id': id,
      'nodes': nodes,
      'tags': {'highway': highway, 'name': name},
      'geometry': [
        for (final p in xy) {'lat': latOf(p[1]), 'lon': lngOf(p[0])},
      ],
    };

final fakeMap = <String, dynamic>{
  'elements': [
    way(1, 'motorway', 'Lebuhraya Test', [[0, 0], [2000, 0]], [1, 9, 2]),
    way(2, 'primary', 'Jalan Sebelah', [[0, -15], [2000, -15]], [3, 8, 4]),
    way(3, 'motorway_link', 'Susur Keluar', [[1000, 0], [1100, -15]], [9, 8]),
  ],
};

int? roadAt(List<double> p, {RoadMatchHmm? hmm}) => OverpassService.parseOverpassResponse(
      fakeMap,
      latOf(p[1]),
      lngOf(p[0]),
      hmm: hmm,
    )?.osmWayId;

void main() {
  group('HMM map matching', () {
    test('bad gps points beside the expressway dont move the bus off it', () {
      final hmm = RoadMatchHmm();
      final path = [
        for (var x = 0.0; x < 400; x += 40) [x, 0.0],
        [400.0, -12.0], [440.0, -11.0], // closer to the road beside it
        [480.0, 0.0],
      ];
      for (final p in path) {
        expect(roadAt(p, hmm: hmm), 1, reason: 'at x=${p[0]} y=${p[1]}');
      }
    });

    test('without hmm the closest road wins (why we need hmm)', () {
      expect(roadAt([400.0, -12.0]), 2);
    });

    test('a real exit through the slip road is followed', () {
      final hmm = RoadMatchHmm();
      final path = [
        for (var x = 800.0; x < 1000; x += 40) [x, 0.0],
        [1030.0, -5.0], [1060.0, -9.0], [1090.0, -14.0],
        [1130.0, -15.0], [1170.0, -15.0], [1210.0, -15.0],
      ];
      int? last;
      for (final p in path) {
        last = roadAt(p, hmm: hmm);
      }
      expect(last, 2);
    });

    test('reset forgets the old path', () {
      final hmm = RoadMatchHmm();
      roadAt([100.0, 0.0], hmm: hmm);
      expect(hmm.currentWayId, 1);
      hmm.reset();
      expect(hmm.currentWayId, isNull);
    });

    test('overpass query asks for node ids (needed to know connections)', () {
      expect(OverpassService.buildOverpassQuery(5.35, 100.3), contains('.roads out body geom;'));
    });
  });

  group('manual overrides', () {
    final resolver = SpeedLimitResolver(
      zoneRepository: LocalZoneRepository(initialZones: const []),
    );
    RoadData road(String name, String highway) => RoadData(
          name: name,
          highway: highway,
          fetchedAt: DateTime(2026, 12, 7, 10),
          queryLat: 5.35,
          queryLng: 100.3,
        );
    double limitOn(RoadData r) => resolver
        .resolve(
          busType: BusType.express,
          lat: 5.35,
          lng: 100.3,
          roadData: r,
          now: DateTime(2026, 12, 7, 10),
        )
        .effectiveLimitKmh;

    test('override wins over the road table', () {
      // lim chong eu tagged as motorway would be 90, override says 80
      expect(limitOn(road('Lebuhraya Tun Dr Lim Chong Eu', 'motorway')), 80);
      expect(limitOn(road('Jambatan Pulau Pinang', 'trunk')), 80);
    });

    test('roads not in the list use the normal table', () {
      expect(limitOn(road('Jalan Random', 'motorway')), 90);
      expect(SpeedLimitOverrides.limitFor('Jalan Random'), isNull);
    });
  });
}