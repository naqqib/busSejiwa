import 'dart:convert';

import 'package:bussejiwa/core/models/violation.dart';
import 'package:bussejiwa/features/rating/rating_engine.dart';
import 'package:bussejiwa/features/speed_alert/demo_road_route_simulator.dart';
import 'package:bussejiwa/features/speed_alert/destination_resolver.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

void main() {
  Map<String, dynamic> buildSampleOsrmPayload({
    List<List<double>>? coords,
    String step1Name = 'Jalan Travers',
    String step1Ref = '',
    double step1Dist = 550.0,
    String step2Name = '',
    String step2Ref = 'E37',
    double step2Dist = 550.0,
  }) {
    final routeCoords = coords ??
        const [
          [101.6865, 3.1342],
          [101.6865, 3.1392], // ~555 m north
          [101.6915, 3.1392], // ~555 m east
          [101.6915, 3.1442], // ~555 m north
        ];
    return {
      'routes': [
        {
          'duration': 180.0,
          'geometry': {
            'coordinates': routeCoords,
          },
          'legs': [
            {
              'steps': [
                {
                  'name': step1Name,
                  'ref': step1Ref,
                  'distance': step1Dist,
                },
                {
                  'name': step2Name,
                  'ref': step2Ref,
                  'distance': step2Dist,
                },
              ],
            },
          ],
        },
      ],
    };
  }

  group('DemoRoadRouteGenerator.parseRouteResponse & SimulatedRoadRoute', () {
    test('decodes GeoJSON [lon, lat], builds cumulativeMeters, steps with ref fallback, and destinationLabel', () {
      final parsed = DemoRoadRouteGenerator.parseRouteResponse(
        buildSampleOsrmPayload(),
      );

      expect(parsed, isNotNull);
      expect(parsed!.points.length, 4);
      expect(parsed.points.first.latitude, closeTo(3.1342, 1e-6));
      expect(parsed.points.first.longitude, closeTo(101.6865, 1e-6));
      expect(parsed.cumulativeMeters.length, 4);
      expect(parsed.cumulativeMeters.first, 0.0);
      expect(parsed.totalDistanceMeters, greaterThan(1500.0));
      expect(parsed.roadSteps.length, 2);
      expect(parsed.roadSteps[0].roadName, 'Jalan Travers');
      expect(parsed.roadSteps[1].roadName, 'E37');
      expect(parsed.destinationLabel, 'E37');
    });

    test('sampleAtDistance interpolates positions, headings, split polylines, and switches roadName across steps', () {
      final parsed = DemoRoadRouteGenerator.parseRouteResponse(
        buildSampleOsrmPayload(
          step1Name: 'Jalan Travers',
          step1Dist: 555.0,
          step2Name: 'Jalan Syed Putra',
          step2Dist: 1110.0,
        ),
      )!;

      // Early along first step (northbound ~0 deg)
      final s0 = parsed.sampleAtDistance(250.0);
      expect(s0.position.latitude, inInclusiveRange(3.1342, 3.1392));
      expect(s0.headingDeg, anyOf(lessThan(5.0), greaterThan(355.0)));
      expect(s0.roadName, 'Jalan Travers');
      expect(s0.traveledPoints.first, parsed.points.first);
      expect(s0.traveledPoints.last, s0.position);
      expect(s0.remainingPoints.first, s0.position);
      expect(s0.remainingPoints.last, parsed.points.last);
      expect(s0.progress, greaterThan(0.0));
      expect(s0.progress, lessThan(0.5));

      // Midway along second step (eastbound ~90 deg)
      final s1 = parsed.sampleAtDistance(830.0);
      expect(s1.position.longitude, inInclusiveRange(101.6865, 101.6915));
      expect(s1.headingDeg, closeTo(90.0, 2.0));
      expect(s1.roadName, 'Jalan Syed Putra');
      expect(s1.traveledPoints.length, 3);
      expect(s1.remainingPoints.length, 3);
    });
  });

  group('DemoRoadRouteGenerator.generateRouteFrom', () {
    const origin = LatLng(5.4145, 100.3297);

    test('anchors OSRM request on given origin and retries another bearing when candidate is < 800 m', () async {
      final requestedUrls = <Uri>[];
      var callCount = 0;

      final generator = DemoRoadRouteGenerator(
        client: MockClient((request) async {
          requestedUrls.add(request.url);
          callCount++;

          // Verify origin lon,lat appears at start of OSRM route path
          expect(
            request.url.path,
            contains('/route/v1/driving/${origin.longitude},${origin.latitude};'),
          );
          expect(request.url.queryParameters['steps'], 'true');
          expect(request.url.queryParameters['geometries'], 'geojson');

          if (callCount == 1) {
            // Too short (< 800 m) -> should retry next bearing
            return http.Response(
              json.encode(
                buildSampleOsrmPayload(
                  coords: const [
                    [100.3297, 5.4145],
                    [100.3300, 5.4147],
                    [100.3303, 5.4149],
                    [100.3305, 5.4150],
                  ],
                ),
              ),
              200,
            );
          }

          // Second bearing returns a valid >= 800 m road-snapped route
          return http.Response(
            json.encode(
              buildSampleOsrmPayload(
                coords: const [
                  [100.3297, 5.4145],
                  [100.3350, 5.4145],
                  [100.3350, 5.4200],
                  [100.3400, 5.4250],
                ],
                step1Name: 'Jalan Penang',
                step2Name: 'Jalan Burma',
              ),
            ),
            200,
          );
        }),
      );

      final result = await generator.generateRouteFrom(origin);
      expect(callCount, 2);
      expect(result.isSuccess, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.route!.points.first.latitude, closeTo(origin.latitude, 1e-6));
      expect(result.route!.points.first.longitude, closeTo(origin.longitude, 1e-6));
      expect(result.route!.destinationLabel, 'Jalan Burma');
    });

    test('returns explicit error message without straight-line fallback when all OSRM calls fail', () async {
      var calls = 0;
      final generator = DemoRoadRouteGenerator(
        client: MockClient((_) async {
          calls++;
          return http.Response('Service Unavailable', 503);
        }),
      );

      final result = await generator.generateRouteFrom(origin);
      expect(calls, 4);
      expect(result.isSuccess, isFalse);
      expect(result.route, isNull);
      expect(result.errorMessage, isNotNull);
      expect(result.errorMessage, contains('Unable to build road route'));
    });

    test('routes directly from origin to assigned destination even for >12 km intercity bus routes', () async {
      final calls = <Uri>[];
      const busDest = DestinationPin(
        label: 'TBS Kuala Lumpur',
        lat: 3.0772,
        lng: 101.7114,
      );
      const klOrigin = LatLng(3.2500, 101.6500);

      final generator = DemoRoadRouteGenerator(
        client: MockClient((request) async {
          calls.add(request.url);
          return http.Response(
            json.encode(
              buildSampleOsrmPayload(
                coords: const [
                  [101.6500, 3.2500],
                  [101.6700, 3.1900],
                  [101.6900, 3.1300],
                  [101.7114, 3.0772], // > 20 km total route
                ],
                step1Name: 'PLUS Highway',
                step2Name: 'MRR2',
              ),
            ),
            200,
          );
        }),
      );

      final result = await generator.generateRouteFrom(
        klOrigin,
        destination: busDest,
      );
      expect(calls.length, 1);
      expect(
        calls.first.path,
        contains(
          '/route/v1/driving/${klOrigin.longitude},${klOrigin.latitude};'
          '${busDest.lng},${busDest.lat}',
        ),
      );
      expect(result.isSuccess, isTrue);
      expect(result.route!.totalDistanceMeters, greaterThan(12000.0));
      expect(result.route!.destinationLabel, 'TBS Kuala Lumpur');
      expect(result.route!.points.last.latitude, closeTo(busDest.lat, 1e-6));
    });

    test('falls back to fallbackOrigin -> destination when origin -> destination returns no road route', () async {
      final calls = <Uri>[];
      const overseasEmulatorGps = LatLng(37.4220, -122.0840);
      const klSentralFallback = LatLng(3.1342, 101.6865);
      const tbsDest = DestinationPin(
        label: 'TBS Kuala Lumpur',
        lat: 3.0772,
        lng: 101.7114,
      );

      final generator = DemoRoadRouteGenerator(
        client: MockClient((request) async {
          calls.add(request.url);
          if (calls.length == 1) {
            return http.Response('{"code":"NoRoute","routes":[]}', 400);
          }
          return http.Response(
            json.encode(
              buildSampleOsrmPayload(
                coords: const [
                  [101.6865, 3.1342],
                  [101.6950, 3.1150],
                  [101.7114, 3.0772],
                ],
                step1Name: 'Jalan Syed Putra',
                step2Name: 'Salak Expressway',
              ),
            ),
            200,
          );
        }),
      );

      final result = await generator.generateRouteFrom(
        overseasEmulatorGps,
        destination: tbsDest,
        fallbackOrigin: klSentralFallback,
      );

      expect(calls.length, 2);
      expect(
        calls[1].path,
        contains(
          '/route/v1/driving/${klSentralFallback.longitude},${klSentralFallback.latitude};'
          '${tbsDest.lng},${tbsDest.lat}',
        ),
      );
      expect(result.isSuccess, isTrue);
      expect(result.route!.destinationLabel, 'TBS Kuala Lumpur');
      expect(result.route!.points.first.latitude, closeTo(klSentralFallback.latitude, 1e-6));
    });
  });

  group('DemoRoadRouteGenerator.targetSpeedKmh', () {
    test('produces safe, moderate (cruising + periodic burst), and overspeed profiles', () {
      final safe = DemoRoadRouteGenerator.targetSpeedKmh(
        profile: SimulationSpeedProfile.safe,
        effectiveLimitKmh: 60.0,
        progress: 0.4,
        elapsedSec: 10.0,
      );
      expect(safe, lessThan(60.0));
      expect(safe, greaterThanOrEqualTo(45.0));

      final modCruise = DemoRoadRouteGenerator.targetSpeedKmh(
        profile: SimulationSpeedProfile.moderate,
        effectiveLimitKmh: 60.0,
        progress: 0.4,
        elapsedSec: 10.0,
      );
      final modBurst = DemoRoadRouteGenerator.targetSpeedKmh(
        profile: SimulationSpeedProfile.moderate,
        effectiveLimitKmh: 60.0,
        progress: 0.5,
        elapsedSec: 16.0,
      );
      expect(modCruise, lessThan(60.0));
      expect(modBurst, greaterThan(65.0));

      final overspeed = DemoRoadRouteGenerator.targetSpeedKmh(
        profile: SimulationSpeedProfile.overspeed,
        effectiveLimitKmh: 60.0,
        progress: 0.4,
        elapsedSec: 10.0,
      );
      expect(overspeed, closeTo(78.0, 0.01));
    });
  });

  group('DemoRoadRouteGenerator.demoSpeedKmh', () {
    test('progresses smoothly through cruise, ramp up, critical overspeed (>= 50%), ramp down, and recovery', () {
      const engine = RatingEngine();
      for (final limit in [50.0, 60.0, 80.0, 90.0]) {
        final cruise = DemoRoadRouteGenerator.demoSpeedKmh(
          effectiveLimitKmh: limit,
          progress: 0.2,
          elapsedSec: 5.0,
        );
        expect(cruise, lessThan(limit));

        final rampUp = DemoRoadRouteGenerator.demoSpeedKmh(
          effectiveLimitKmh: limit,
          progress: 0.3,
          elapsedSec: 9.0,
        );
        expect(rampUp, greaterThan(cruise));

        final burst = DemoRoadRouteGenerator.demoSpeedKmh(
          effectiveLimitKmh: limit,
          progress: 0.4,
          elapsedSec: 13.0,
        );
        expect(burst, greaterThanOrEqualTo(limit * 1.5));

        final v = Violation(
          id: 'v',
          tripId: 't',
          busId: 'b',
          userId: 'u',
          timestamp: DateTime(2026, 12, 13, 12, 0),
          location: const GeoPoint(3.1, 101.7),
          speedKmh: burst,
          limitKmh: limit,
          durationSec: 10,
          severity: Severity.critical,
          roadClass: 'motorway',
        );
        expect(engine.countsAsSpeeding(v), isTrue);

        final rampDown = DemoRoadRouteGenerator.demoSpeedKmh(
          effectiveLimitKmh: limit,
          progress: 0.6,
          elapsedSec: 20.0,
        );
        expect(rampDown, lessThan(burst));
        expect(rampDown, greaterThan(cruise));

        final recovery = DemoRoadRouteGenerator.demoSpeedKmh(
          effectiveLimitKmh: limit,
          progress: 0.7,
          elapsedSec: 25.0,
        );
        expect(recovery, lessThan(limit));
      }
    });
  });
}
