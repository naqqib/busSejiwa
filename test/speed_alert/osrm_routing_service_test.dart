import 'dart:convert';

import 'package:bussejiwa/features/speed_alert/osrm_routing_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('OsrmRoutingService URIs and parsers', () {
    test('buildRouteUri formats lon,lat pairs with full GeoJSON geometry', () {
      final uri = OsrmRoutingService.buildRouteUri(const [
        LatLng(3.1342, 101.6865),
        LatLng(3.1168, 101.6774),
        LatLng(3.0772, 101.7114),
      ]);

      expect(uri.host, 'router.project-osrm.org');
      expect(
        uri.path,
        '/route/v1/driving/101.6865,3.1342;101.6774,3.1168;101.7114,3.0772',
      );
      expect(uri.queryParameters['overview'], 'full');
      expect(uri.queryParameters['geometries'], 'geojson');
    });

    test('parseRouteResponse converts [lon, lat] coordinates to LatLng(lat, lon)', () {
      final result = OsrmRoutingService.parseRouteResponse({
        'routes': [
          {
            'distance': 4250.5,
            'duration': 360.0,
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                [101.6865, 3.1342],
                [101.6840, 3.1310],
                [101.6808, 3.1304],
              ],
            },
          },
        ],
      });

      expect(result, isNotNull);
      expect(result!.points.length, 3);
      expect(result.points[0], const LatLng(3.1342, 101.6865));
      expect(result.points[1], const LatLng(3.1310, 101.6840));
      expect(result.points[2], const LatLng(3.1304, 101.6808));
      expect(result.distanceMeters, 4250.5);
      expect(result.durationSeconds, 360.0);
    });

    test('buildNearestUri and parseNearestResponse decode snapped point and road name', () {
      final uri = OsrmRoutingService.buildNearestUri(
        const LatLng(3.1342, 101.6865),
      );
      expect(uri.path, '/nearest/v1/driving/101.6865,3.1342');

      final nearest = OsrmRoutingService.parseNearestResponse({
        'waypoints': [
          {
            'location': [101.6866, 3.1343],
            'distance': 14.2,
            'name': 'Jalan Stesen Sentral',
          },
        ],
      });

      expect(nearest, isNotNull);
      expect(nearest!.snappedPoint, const LatLng(3.1343, 101.6866));
      expect(nearest.distanceMeters, 14.2);
      expect(nearest.roadName, 'Jalan Stesen Sentral');
    });
  });

  group('OsrmRoutingService network caching and fallbacks', () {
    test('fetchRoute caches responses and returns null gracefully on HTTP failure', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (request.url.path.contains('100.3297')) {
          return http.Response('Service Unavailable', 503);
        }
        return http.Response(
          json.encode({
            'routes': [
              {
                'distance': 980.0,
                'duration': 95.0,
                'geometry': {
                  'coordinates': [
                    [101.6865, 3.1342],
                    [101.6850, 3.1325],
                    [101.6808, 3.1304],
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final service = OsrmRoutingService(client: client);
      const pts = [LatLng(3.1342, 101.6865), LatLng(3.1304, 101.6808)];

      final first = await service.fetchRoute(pts);
      expect(first, isNotNull);
      expect(first!.points.length, 3);
      expect(calls, 1);

      final second = await service.fetchRoute(pts);
      expect(second!.points.length, 3);
      expect(calls, 1); // served from cache

      final failed = await service.fetchRoute(const [
        LatLng(5.4145, 100.3297),
        LatLng(5.3342, 100.3016),
      ]);
      expect(failed, isNull);
    });

    test('snapToNearestRoad caches within 15m and returns null on HTTP error', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 2) {
          return http.Response('Error', 500);
        }
        return http.Response(
          json.encode({
            'waypoints': [
              {
                'location': [101.6866, 3.1343],
                'distance': 12.0,
                'name': 'Jalan Travers',
              },
            ],
          }),
          200,
        );
      });

      var now = DateTime(2026, 12, 11, 4, 30, 0);
      final service = OsrmRoutingService(client: client, clock: () => now);

      final snap1 = await service.snapToNearestRoad(
        const LatLng(3.1342, 101.6865),
      );
      expect(snap1?.roadName, 'Jalan Travers');
      expect(calls, 1);

      // 5m away -> served from 15m cache
      now = now.add(const Duration(seconds: 3));
      final snap2 = await service.snapToNearestRoad(
        const LatLng(3.13422, 101.68652),
      );
      expect(snap2?.roadName, 'Jalan Travers');
      expect(calls, 1);

      // Farther away -> triggers HTTP error -> returns null gracefully
      now = now.add(const Duration(seconds: 5));
      final snap3 = await service.snapToNearestRoad(
        const LatLng(3.1400, 101.6900),
      );
      expect(snap3, isNull);
      expect(calls, 2);
    });
  });
}
