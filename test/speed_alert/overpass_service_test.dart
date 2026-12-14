import 'dart:convert';

import 'package:bussejiwa/features/speed_alert/overpass_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('OverpassService.parseOverpassResponse', () {
    test('selects road matching GPS heading over parallel service road and picks forward speed', () {
      final payload = {
        'elements': [
          {
            'type': 'way',
            'id': 101,
            'tags': {
              'name': 'Service Access Road',
              'highway': 'service',
              'maxspeed': '30',
            },
            'geometry': [
              {'lat': 3.10000, 'lon': 101.60000},
              {'lat': 3.10000, 'lon': 101.60100}, // Eastbound (90 deg)
            ],
          },
          {
            'type': 'way',
            'id': 202,
            'tags': {
              'name': 'Lebuhraya Damansara-Puchong',
              'highway': 'trunk',
              'oneway': 'yes',
              'maxspeed:forward': '90',
              'maxspeed:backward': '70',
              'lit': 'yes',
            },
            'geometry': [
              {'lat': 3.09990, 'lon': 101.60050},
              {'lat': 3.10090, 'lon': 101.60050}, // Northbound (0 deg)
            ],
          },
          {
            'type': 'node',
            'id': 303,
            'lat': 3.10020,
            'lon': 101.60060,
            'tags': {'name': 'SK Damansara', 'amenity': 'school'},
          },
          {
            'type': 'node',
            'id': 304,
            'lat': 3.10010,
            'lon': 101.60050,
            'tags': {'highway': 'crossing'},
          },
          {
            'type': 'way',
            'id': 405,
            'center': {'lat': 3.10030, 'lon': 101.60070},
            'tags': {'landuse': 'residential'},
          },
        ],
      };

      // Bus heading North (0 deg) near intersection of both ways
      final road = OverpassService.parseOverpassResponse(
        payload,
        3.10005,
        101.60052,
        headingDeg: 5.0,
      );

      expect(road, isNotNull);
      expect(road!.osmWayId, 202);
      expect(road.name, 'Lebuhraya Damansara-Puchong');
      expect(road.highway, 'trunk');
      expect(road.maxspeedKmh, 90);
      expect(road.isLit, isTrue);
      expect(road.inUrbanLanduse, isTrue);
      expect(road.nearbyCrossingCount, 1);
      expect(road.nearbyPois.length, 1);
      expect(road.nearbyPois.first.amenity, 'school');
    });

    test('picks maxspeed:backward when traveling opposite to way geometry', () {
      final payload = {
        'elements': [
          {
            'type': 'way',
            'id': 501,
            'tags': {
              'name': 'Jalan Persekutuan',
              'highway': 'primary',
              'maxspeed:forward': '80',
              'maxspeed:backward': '60',
            },
            'geometry': [
              {'lat': 3.1000, 'lon': 101.6000},
              {'lat': 3.1020, 'lon': 101.6000}, // Northbound
            ],
          },
        ],
      };

      final road = OverpassService.parseOverpassResponse(
        payload,
        3.1010,
        101.6000,
        headingDeg: 180.0, // Southbound
      );

      expect(road, isNotNull);
      expect(road!.maxspeedKmh, 60);
    });

    test('detects sharp curve from way geometry (>35 deg turn)', () {
      final payload = {
        'elements': [
          {
            'type': 'way',
            'id': 601,
            'tags': {
              'name': 'East-West Highway',
              'highway': 'primary',
            },
            'geometry': [
              {'lat': 5.6000, 'lon': 101.5000},
              {'lat': 5.6005, 'lon': 101.5000}, // North
              {'lat': 5.6005, 'lon': 101.5006}, // Sharp 90 deg East turn
            ],
          },
        ],
      };

      final road = OverpassService.parseOverpassResponse(
        payload,
        5.6004,
        101.5001,
      );

      expect(road, isNotNull);
      expect(road!.hasSharpCurve, isTrue);
    });

    test('extracts source:maxspeed and counts nearby urban context ways separately', () {
      final q = OverpassService.buildOverpassQuery(3.14, 101.69);
      expect(q, contains('way(around:35,'));
      expect(q, contains('around:150,'));

      final payload = {
        'elements': [
          {
            'type': 'way',
            'id': 10,
            'tags': {
              'name': 'Jalan Tun Perak',
              'highway': 'primary',
              'source:maxspeed': 'MY:urban',
            },
            'geometry': [
              {'lat': 3.1400, 'lon': 101.6900},
              {'lat': 3.1410, 'lon': 101.6900},
            ],
          },
          {
            'type': 'way',
            'id': 11,
            'center': {'lat': 3.1405, 'lon': 101.6902},
            'tags': {'highway': 'residential'},
          },
          {
            'type': 'way',
            'id': 12,
            'center': {'lat': 3.1407, 'lon': 101.6903},
            'tags': {'highway': 'service'},
          },
        ],
      };

      final road = OverpassService.parseOverpassResponse(
        payload,
        3.1405,
        101.6900,
      );
      expect(road, isNotNull);
      expect(road!.sourceMaxspeed, 'MY:urban');
      expect(road.nearbyUrbanWaysCount, 2);
    });
  });

  group('OverpassService caching, throttling & backoff', () {
    test('reuses cache within 50 m, throttles within 3s, and invalidates beyond 50 m after 3s', () async {
      var callCount = 0;
      final client = MockClient((request) async {
        callCount++;
        return http.Response(
          json.encode({
            'elements': [
              {
                'type': 'way',
                'id': 1,
                'tags': {'name': 'Jalan Raja', 'highway': 'secondary', 'maxspeed': '60'},
                'geometry': [
                  {'lat': 3.1400, 'lon': 101.6900},
                  {'lat': 3.1420, 'lon': 101.6900},
                ],
              },
            ],
          }),
          200,
        );
      });

      var now = DateTime(2026, 12, 8, 10, 0, 0);
      final service = OverpassService(client: client, clock: () => now);

      final first = await service.getRoadData(3.1402, 101.6900);
      expect(first?.name, 'Jalan Raja');
      expect(callCount, 1);

      // 33m away, 5s later -> served from 50m cache
      now = now.add(const Duration(seconds: 5));
      final second = await service.getRoadData(3.1405, 101.6900);
      expect(second?.name, 'Jalan Raja');
      expect(callCount, 1);

      // 110m away, only 1s after first call -> wait: 5s elapsed since first, so advance 1s and move >50m
      // First reset by making a call >50m away after 6s (triggers callCount = 2)
      now = now.add(const Duration(seconds: 1));
      final third = await service.getRoadData(3.1412, 101.6900);
      expect(third?.name, 'Jalan Raja');
      expect(callCount, 2);

      // 100m further only 1s later -> throttled (<3s), returns hysteresis cache without HTTP call
      now = now.add(const Duration(seconds: 1));
      final throttled = await service.getRoadData(3.1421, 101.6900);
      expect(throttled?.name, 'Jalan Raja');
      expect(callCount, 2);
    });

    test('backs off after HTTP 429 rate-limit response', () async {
      var callCount = 0;
      final client = MockClient((request) async {
        callCount++;
        return http.Response('Too Many Requests', 429);
      });

      var now = DateTime(2026, 12, 8, 10, 0, 0);
      final service = OverpassService(client: client, clock: () => now);

      final first = await service.getRoadData(3.14, 101.69);
      expect(first, isNull);
      expect(callCount, 1);

      // Immediate retry suppressed during 15s backoff
      now = now.add(const Duration(seconds: 5));
      final second = await service.getRoadData(3.14, 101.69);
      expect(second, isNull);
      expect(callCount, 1);

      // After backoff expires, requests resume
      now = now.add(const Duration(seconds: 20));
      await service.getRoadData(3.14, 101.69);
      expect(callCount, 2);
    });

    test('widens radius to 85m when 35m query finds no road and falls back to name:en / ref', () async {
      var callCount = 0;
      final requestedBodies = <String>[];
      final client = MockClient((request) async {
        callCount++;
        requestedBodies.add(request.bodyFields['data'] ?? request.body);
        if (callCount == 1) {
          return http.Response(json.encode({'elements': []}), 200);
        }
        return http.Response(
          json.encode({
            'elements': [
              {
                'type': 'way',
                'id': 88,
                'tags': {'name:en': 'Penang Road', 'highway': 'primary', 'maxspeed': '60'},
                'geometry': [
                  {'lat': 5.4140, 'lon': 100.3290},
                  {'lat': 5.4150, 'lon': 100.3300},
                ],
              },
            ],
          }),
          200,
        );
      });

      final service = OverpassService(
        client: client,
        clock: () => DateTime(2026, 12, 11, 4, 0, 0),
      );

      final road = await service.getRoadData(5.4145, 100.3297);
      expect(callCount, 2);
      expect(requestedBodies[0], contains('around:35,'));
      expect(requestedBodies[1], contains('around:85,'));
      expect(road, isNotNull);
      expect(road!.name, 'Penang Road');
      expect(road.maxspeedKmh, 60);
    });

    test('handles numeric or null OSM tag values safely without TypeError', () {
      final payload = {
        'elements': [
          {
            'type': 'way',
            'id': 99,
            'tags': {
              'name': null,
              'ref': 4,
              'highway': 'primary',
              'oneway': true,
            },
            'geometry': [
              {'lat': 5.4140, 'lon': 100.3290},
              {'lat': 5.4150, 'lon': 100.3300},
            ],
          },
        ],
      };

      final road = OverpassService.parseOverpassResponse(
        payload,
        5.4145,
        100.3295,
      );
      expect(road, isNotNull);
      expect(road!.name, '4');
    });
  });
}
