import 'package:bussejiwa/features/speed_alert/local_zone_repository.dart';
import 'package:bussejiwa/features/speed_alert/route_navigation_state.dart';
import 'package:bussejiwa/features/test_data/demo_route.dart';
import 'package:bussejiwa/features/test_data/gps_trace_simulator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('demoRoutes & GpsTraceSimulator compatibility', () {
    test('defaultDemoRouteForRouteName selects appropriate route', () {
      expect(
        defaultDemoRouteForRouteName('Penang Sentral → TBS Kuala Lumpur').name,
        penangSentralToSgNibongRoute.name,
      );
      expect(
        defaultDemoRouteForRouteName('Gerik → Jeli').name,
        eastWestHighwayGerikToJeli.name,
      );
      expect(
        defaultDemoRouteForRouteName('Jeli → Gerik').name,
        eastWestHighwayJeliToGerik.name,
      );
      expect(
        defaultDemoRouteForRouteName('KL Sentral → TBS').name,
        klSentralToTbsRoute.name,
      );
    });

    test('GpsTraceSimulator drives klSentralToTbsRoute from start to endpoint', () {
      final trace = GpsTraceSimulator(
        route: klSentralToTbsRoute,
        profile: DriverProfile.moderate,
        start: DateTime(2026, 12, 11, 9, 0),
        seed: 42,
        poorSignalPer100Km: 0,
      ).generate();

      expect(trace, isNotEmpty);
      expect(trace.first.distanceKm, lessThan(0.1));
      expect(trace.last.distanceKm, closeTo(klSentralToTbsRoute.lengthKm, 0.05));
    });
  });

  group('RouteNavigationCalculator', () {
    test('fromDistanceKm splits completed and remaining polylines accurately', () {
      final halfKm = klSentralToTbsRoute.lengthKm * 0.5;
      final pos = klSentralToTbsRoute.positionAt(halfKm);
      final now = DateTime(2026, 12, 11, 9, 40);

      final snapshot = RouteNavigationCalculator.fromDistanceKm(
        klSentralToTbsRoute,
        distanceKm: halfKm,
        currentLocation: LatLng(pos.lat, pos.lng),
        currentSpeedKmh: 60.0,
        now: now,
      );

      expect(snapshot.progress, closeTo(0.5, 0.02));
      expect(snapshot.completedPoints.length, greaterThanOrEqualTo(2));
      expect(snapshot.remainingPoints.length, greaterThanOrEqualTo(2));
      expect(
        snapshot.completedPoints.first,
        LatLng(
          klSentralToTbsRoute.waypoints.first.lat,
          klSentralToTbsRoute.waypoints.first.lng,
        ),
      );
      expect(
        snapshot.remainingPoints.last,
        LatLng(
          klSentralToTbsRoute.waypoints.last.lat,
          klSentralToTbsRoute.waypoints.last.lng,
        ),
      );
      expect(snapshot.startLabel, 'KL Sentral');
      expect(snapshot.endLabel, 'TBS Kuala Lumpur');
      expect(snapshot.remainingDuration.inSeconds, greaterThan(0));
      expect(snapshot.eta.isAfter(now), isTrue);
    });

    test('detects upcoming high-risk speed zone on route', () {
      final cum = RouteNavigationCalculator.cumulativeKm(klSentralToTbsRoute);
      // Mid Valley School Zone is index 3; test 400m before it.
      final queryKm = cum[3] - 0.4;
      final pos = klSentralToTbsRoute.positionAt(queryKm);

      final snapshot = RouteNavigationCalculator.fromDistanceKm(
        klSentralToTbsRoute,
        distanceKm: queryKm,
        currentLocation: LatLng(pos.lat, pos.lng),
        currentSpeedKmh: 50.0,
        now: DateTime(2026, 12, 11, 7, 30),
        localZones: defaultMalaysianZones,
      );

      expect(snapshot.upcomingSpeedZone, isNotNull);
      expect(snapshot.upcomingSpeedZone!.name, 'Mid Valley School Zone');
      expect(snapshot.upcomingSpeedZone!.limitKmh, 40);
      expect(snapshot.upcomingSpeedZone!.distanceMeters, closeTo(400, 30));
    });

    test('fromGpsPosition projects coordinates onto route legs', () {
      final startWp = klSentralToTbsRoute.waypoints.first;
      final endWp = klSentralToTbsRoute.waypoints.last;

      final atStart = RouteNavigationCalculator.fromGpsPosition(
        klSentralToTbsRoute,
        currentLocation: LatLng(startWp.lat, startWp.lng),
        currentSpeedKmh: 45,
      );
      expect(atStart.progress, closeTo(0.0, 0.02));

      final atEnd = RouteNavigationCalculator.fromGpsPosition(
        klSentralToTbsRoute,
        currentLocation: LatLng(endWp.lat, endWp.lng),
        currentSpeedKmh: 30,
      );
      expect(atEnd.progress, closeTo(1.0, 0.02));
      expect(atEnd.nextTurnDirection, TurnDirection.arrive);
    });

    test('snapToPolyline projects off-road GPS onto closest road segment', () {
      const road = [
        LatLng(3.1000, 101.6000),
        LatLng(3.1000, 101.6020),
        LatLng(3.1020, 101.6020),
      ];

      // ~22 m north of the first horizontal Eastbound leg
      final snap = RouteNavigationCalculator.snapToPolyline(
        const LatLng(3.1002, 101.6010),
        road,
      );

      expect(snap.segmentIndex, 0);
      expect(snap.snappedPoint.latitude, closeTo(3.1000, 1e-5));
      expect(snap.snappedPoint.longitude, closeTo(101.6010, 1e-5));
      expect(snap.distanceMeters, inInclusiveRange(18.0, 26.0));
      expect(snap.segmentBearingDeg, closeTo(90.0, 2.0));
    });

    test('fromGpsPosition with dense roadGeometry splits completed/remaining along road vertices', () {
      final start = klSentralToTbsRoute.waypoints.first;
      final mid = klSentralToTbsRoute.waypoints[4];
      final end = klSentralToTbsRoute.waypoints.last;
      final roadGeom = [
        LatLng(start.lat, start.lng),
        const LatLng(3.1280, 101.6820),
        LatLng(mid.lat, mid.lng),
        const LatLng(3.0910, 101.6990),
        LatLng(end.lat, end.lng),
      ];

      final snapshot = RouteNavigationCalculator.fromGpsPosition(
        klSentralToTbsRoute,
        currentLocation: const LatLng(3.1281, 101.6820),
        currentSpeedKmh: 50,
        roadGeometry: roadGeom,
      );

      expect(snapshot.fullPoints, roadGeom);
      expect(snapshot.snappedLocation, isNotNull);
      expect(snapshot.deviationFromRouteMeters, lessThan(20.0));
      expect(snapshot.completedPoints.first, roadGeom.first);
      expect(snapshot.remainingPoints.last, roadGeom.last);
    });

    test('buildRoadSnappedSimRoute preserves limits and works with GpsTraceSimulator', () {
      final start = klSentralToTbsRoute.waypoints.first;
      final end = klSentralToTbsRoute.waypoints.last;
      final roadGeom = [
        LatLng(start.lat, start.lng),
        const LatLng(3.1290, 101.6815),
        const LatLng(3.1200, 101.6780),
        const LatLng(3.1100, 101.6800),
        const LatLng(3.0950, 101.6960),
        LatLng(end.lat, end.lng),
      ];

      final snappedRoute = RouteNavigationCalculator.buildRoadSnappedSimRoute(
        klSentralToTbsRoute,
        roadGeom,
        minStepMeters: 5.0,
      );
      expect(snappedRoute.waypoints.length, roadGeom.length);
      expect(snappedRoute.waypoints.first.name, 'KL Sentral');
      expect(snappedRoute.waypoints.last.name, 'TBS Kuala Lumpur');

      final trace = GpsTraceSimulator(
        route: snappedRoute,
        profile: DriverProfile.safe,
        start: DateTime(2026, 12, 11, 9, 0),
        seed: 7,
        poorSignalPer100Km: 0,
      ).generate();
      expect(trace, isNotEmpty);
      expect(trace.last.distanceKm, closeTo(snappedRoute.lengthKm, 0.05));
    });

    test('2-point live GPS route with OSRM road geometry trims completed path and updates ETA', () {
      final liveRoute = SimRoute(
        'Current Location → TBS Kuala Lumpur',
        const [
          RouteWaypoint(
            'Current Location',
            3.1200,
            101.6780,
            limitKmh: 60,
            roadName: 'Jalan Syed Putra',
          ),
          RouteWaypoint(
            'TBS Kuala Lumpur',
            3.0772,
            101.7114,
            limitKmh: 40,
            roadName: 'Terminal Bersepadu Selatan',
          ),
        ],
      );
      const osrmRoad = [
        LatLng(3.1200, 101.6780),
        LatLng(3.1100, 101.6820),
        LatLng(3.0972, 101.6935),
        LatLng(3.0895, 101.7052),
        LatLng(3.0772, 101.7114),
      ];

      final midSnapshot = RouteNavigationCalculator.fromGpsPosition(
        liveRoute,
        currentLocation: const LatLng(3.0972, 101.6935),
        currentSpeedKmh: 60,
        roadGeometry: osrmRoad,
      );

      expect(midSnapshot.startLabel, 'Current Location');
      expect(midSnapshot.endLabel, 'TBS Kuala Lumpur');
      expect(midSnapshot.progress, inInclusiveRange(0.4, 0.65));
      expect(midSnapshot.completedPoints.first, osrmRoad.first);
      expect(midSnapshot.completedPoints.last, const LatLng(3.0972, 101.6935));
      expect(midSnapshot.completedPoints.length, 3);
      expect(midSnapshot.remainingPoints.length, 4);
      expect(midSnapshot.remainingPoints.first, const LatLng(3.0972, 101.6935));
      expect(midSnapshot.remainingPoints.last, const LatLng(3.0772, 101.7114));
      expect(midSnapshot.remainingDuration.inSeconds, greaterThan(0));
    });
  });

  group('Formatting helpers', () {
    test('formatDistanceMeters formats meters and kilometers', () {
      expect(formatDistanceMeters(84), '84 m');
      expect(formatDistanceMeters(402), '400 m');
      expect(formatDistanceMeters(4820), '4.8 km');
      expect(formatDistanceMeters(15300), '15 km');
    });

    test('formatEtaDuration formats minutes and hours', () {
      expect(formatEtaDuration(const Duration(seconds: 25)), '< 1 min');
      expect(formatEtaDuration(const Duration(minutes: 11)), '11 min');
      expect(formatEtaDuration(const Duration(minutes: 72)), '1 hr 12 min');
    });

    test('formatClockTime formats 12-hour AM/PM strings', () {
      expect(formatClockTime(DateTime(2026, 12, 11, 9, 53)), '9:53 AM');
      expect(formatClockTime(DateTime(2026, 12, 11, 12, 5)), '12:05 PM');
      expect(formatClockTime(DateTime(2026, 12, 11, 0, 8)), '12:08 AM');
    });
  });
}
