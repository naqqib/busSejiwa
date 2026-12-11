import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/speed_alert/route_navigation_state.dart';
import 'package:bussejiwa/features/speed_alert/speed_compliance_tracker.dart';
import 'package:bussejiwa/features/speed_alert/widgets/live_speed_hud_widgets.dart';
import 'package:bussejiwa/features/test_data/demo_route.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final sampleBus = Bus(
    id: 'demo_bus_01',
    plateNumber: 'WXY 1234',
    operatorId: 'op_1',
    operatorName: 'Konsortium Bas Ekspres',
    model: 'Scania K410IB',
    route: 'KL Sentral → TBS Kuala Lumpur',
    busType: BusType.express,
    createdAt: DateTime(2026, 1, 1),
  );

  RouteProgressSnapshot makeProgress({UpcomingSpeedZone? zone}) {
    return RouteProgressSnapshot(
      completedPoints: const [LatLng(3.1342, 101.6865), LatLng(3.1235, 101.6788)],
      remainingPoints: const [LatLng(3.1235, 101.6788), LatLng(3.0772, 101.7114)],
      fullPoints: const [LatLng(3.1342, 101.6865), LatLng(3.0772, 101.7114)],
      progress: 0.45,
      distanceTraveledKm: 4.2,
      remainingDistanceKm: 4.8,
      totalDistanceKm: 9.0,
      remainingDuration: const Duration(minutes: 11),
      eta: DateTime(2026, 12, 11, 9, 53),
      currentLeg: klSentralToTbsRoute.waypoints[2],
      nextWaypoint: klSentralToTbsRoute.waypoints[3],
      distanceToNextWaypointMeters: 400,
      nextTurnDirection: TurnDirection.slightRight,
      upcomingSpeedZone: zone,
      startLabel: 'KL Sentral',
      endLabel: 'TBS Kuala Lumpur',
    );
  }

  testWidgets('TopNavigationBanner renders distance, road name, and bus plate',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TopNavigationBanner(
            bus: sampleBus,
            turnDirection: TurnDirection.slightRight,
            distanceToNextMeters: 400,
            roadName: 'Jalan Syed Putra',
            nextWaypointName: 'Mid Valley',
            isDemoMode: true,
            isSimulating: true,
            onBack: () {},
            onSwitchBus: () {},
          ),
        ),
      ),
    );

    expect(find.text('400 m'), findsOneWidget);
    expect(find.text('Jalan Syed Putra • Next: Mid Valley'), findsOneWidget);
    expect(find.text('WXY 1234'), findsOneWidget);
    expect(find.text('SIM'), findsOneWidget);
  });

  testWidgets('FloatingSpeedHud displays speed, limit, and toggles pulse cleanly',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FloatingSpeedHud(
            currentSpeedKmh: 52,
            speedLimitKmh: 60,
            complianceState: ComplianceState.normal,
          ),
        ),
      ),
    );

    expect(find.text('52'), findsOneWidget);
    expect(find.text('km/h'), findsOneWidget);
    expect(find.text('60'), findsOneWidget);

    // Switch into overspeed state and pump animation frames.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FloatingSpeedHud(
            currentSpeedKmh: 82,
            speedLimitKmh: 60,
            complianceState: ComplianceState.overspeed,
            severity: Severity.critical,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('82'), findsOneWidget);
  });

  testWidgets('MapActionButtons triggers fit, recenter, mute, and controls callbacks',
      (tester) async {
    var fitCalls = 0;
    var recenterCalls = 0;
    var muteCalls = 0;
    var controlsCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MapActionButtons(
            isFollowingBus: true,
            isMuted: false,
            isSimulating: false,
            onFitRoute: () => fitCalls++,
            onRecenter: () => recenterCalls++,
            onToggleMute: () => muteCalls++,
            onOpenControls: () => controlsCalls++,
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.route_rounded));
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.tap(find.byIcon(Icons.volume_up_rounded));
    await tester.tap(find.byIcon(Icons.tune_rounded));

    expect(fitCalls, 1);
    expect(recenterCalls, 1);
    expect(muteCalls, 1);
    expect(controlsCalls, 1);
  });

  testWidgets('TripProgressAlertSheet switches between safe, zone-ahead, and overspeed banners',
      (tester) async {
    // 1. Safe driving state
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripProgressAlertSheet(
            progress: makeProgress(),
            currentSpeedKmh: 52,
            speedLimitKmh: 60,
            complianceState: ComplianceState.normal,
            violationsCount: 0,
          ),
        ),
      ),
    );

    expect(find.text('11 min'), findsOneWidget);
    expect(find.text('9:53 AM'), findsOneWidget);
    expect(find.text('4.8 km'), findsOneWidget);
    expect(find.text('Within speed limit • Safe driving'), findsOneWidget);

    // 2. Speed check zone ahead state
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripProgressAlertSheet(
            progress: makeProgress(
              zone: const UpcomingSpeedZone(
                name: 'Mid Valley School Zone',
                limitKmh: 40,
                distanceMeters: 400,
                lat: 3.1168,
                lng: 101.6774,
                radiusMeters: 250,
                isInside: false,
              ),
            ),
            currentSpeedKmh: 52,
            speedLimitKmh: 60,
            complianceState: ComplianceState.normal,
            violationsCount: 0,
          ),
        ),
      ),
    );

    expect(find.text('Speed check zone ahead in 400 m'), findsOneWidget);

    // 3. Overspeed state
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripProgressAlertSheet(
            progress: makeProgress(),
            currentSpeedKmh: 76,
            speedLimitKmh: 60,
            complianceState: ComplianceState.overspeed,
            severity: Severity.danger,
            violationsCount: 1,
          ),
        ),
      ),
    );

    expect(find.text('Speed Alert: Exceeding 60 km/h limit'), findsOneWidget);
    expect(find.text('1 alert'), findsOneWidget);

    // 4. Suppressed overspeed alert before 3-second debounce completes
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripProgressAlertSheet(
            progress: makeProgress(),
            currentSpeedKmh: 74,
            speedLimitKmh: 60,
            complianceState: ComplianceState.approaching,
            isOverspeedAlert: false,
            violationsCount: 0,
          ),
        ),
      ),
    );

    expect(find.text('Speed Alert: Exceeding 60 km/h limit'), findsNothing);
    expect(find.text('Approaching 60 km/h limit • Drive carefully'), findsOneWidget);
  });

  testWidgets('TopNavigationBanner displays LIVE GPS pill and invokes mode toggle',
      (tester) async {
    var toggled = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TopNavigationBanner(
            bus: sampleBus,
            turnDirection: TurnDirection.straight,
            distanceToNextMeters: 250,
            roadName: 'Jalan Travers',
            isDemoMode: false,
            isSimulating: false,
            onBack: () {},
            onToggleSimulationMode: () => toggled++,
          ),
        ),
      ),
    );

    expect(find.text('LIVE GPS'), findsOneWidget);
    await tester.tap(find.text('LIVE GPS'));
    expect(toggled, 1);
  });

  testWidgets('LiveBusChevronMarker renders directional puck without halo ring Container',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LiveBusChevronMarker(
            headingDeg: 45,
            isOverspeed: false,
          ),
        ),
      ),
    );

    // No circular halo Container around the chevron puck.
    expect(find.byType(Container), findsNothing);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('StartRouteMarker and EndpointRouteMarker render inside bounded marker boxes',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 140,
                height: 50,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: StartRouteMarker(label: 'Current Location'),
                ),
              ),
              SizedBox(
                width: 148,
                height: 58,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: EndpointRouteMarker(label: 'TBS Kuala Lumpur'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Current Location'), findsOneWidget);
    expect(find.text('TBS Kuala Lumpur'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
