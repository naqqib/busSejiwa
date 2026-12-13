import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/rating/speed_severity.dart';
import 'package:bussejiwa/features/speed_alert/speed_compliance_tracker.dart';
import 'package:bussejiwa/features/speed_alert/speed_zone.dart';
import 'package:bussejiwa/features/speed_alert/widgets/live_speed_hud_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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

  ResolvedSpeedLimit makeResolved({
    double limit = 60,
    String road = 'Jalan Travers',
    String? activeZoneLabel,
  }) {
    return ResolvedSpeedLimit(
      effectiveLimitKmh: limit,
      roadLimitKmh: limit,
      busClassCapKmh: 80,
      activeZoneLabel: activeZoneLabel,
      source: activeZoneLabel != null
          ? LimitSource.sensitiveZone
          : LimitSource.explicitMaxspeed,
      roadName: road,
      reason: 'OSM maxspeed (${limit.toInt()} km/h)',
      busClassRule: 'Express Bus • Cap 80 km/h',
      confidence: 0.9,
    );
  }

  testWidgets('LiveMonitorHeader renders road, subtitle, bus info, and all GPS statuses',
      (tester) async {
    for (final status in GpsTrackingStatus.values) {
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiveMonitorHeader(
              bus: sampleBus,
              roadName: 'Jalan Travers',
              limitRuleSubtitle: 'OSM maxspeed (60 km/h)',
              gpsStatus: status,
              onBack: () {},
              onSwitchBus: () {},
              onStatusTap: () => tapped++,
            ),
          ),
        ),
      );

      expect(find.text('Jalan Travers'), findsOneWidget);
      expect(find.text('OSM maxspeed (60 km/h)'), findsOneWidget);
      expect(find.text('WXY 1234'), findsOneWidget);
      expect(find.text(status.label), findsOneWidget);
      await tester.tap(find.text(status.label));
      expect(tapped, 1);
    }
  });

  testWidgets('FloatingSpeedHud displays speed, limit, and overspeed border transition',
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

  testWidgets('MapActionButtons omits route fit button and triggers recenter, mute, controls',
      (tester) async {
    var recenterCalls = 0;
    var muteCalls = 0;
    var controlsCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MapActionButtons(
            isFollowingBus: true,
            isMuted: false,
            isDemoMode: false,
            onRecenter: () => recenterCalls++,
            onToggleMute: () => muteCalls++,
            onOpenControls: () => controlsCalls++,
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.route_rounded), findsNothing);
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.tap(find.byIcon(Icons.volume_up_rounded));
    await tester.tap(find.byIcon(Icons.tune_rounded));

    expect(recenterCalls, 1);
    expect(muteCalls, 1);
    expect(controlsCalls, 1);
  });

  testWidgets('LiveSpeedStatusSheet renders trip metrics, collapsible telemetry, and alert states',
      (tester) async {
    // 1. Safe driving state + collapsible telemetry
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveSpeedStatusSheet(
            currentSpeedKmh: 52,
            speedLimitKmh: 60,
            complianceState: ComplianceState.normal,
            resolvedLimit: makeResolved(limit: 60),
            distanceTraveledKm: 4.8,
            maxSpeedKmh: 64,
            tripDuration: const Duration(minutes: 11, seconds: 5),
            violationsCount: 0,
            gpsStatus: GpsTrackingStatus.active,
            latitude: 3.13421,
            longitude: 101.68652,
            accuracyMeters: 8.4,
            gpsDetailNote: 'Fused/Native GPS • Doppler speed',
          ),
        ),
      ),
    );

    expect(find.text('4.8 km'), findsOneWidget);
    expect(find.text('64 km/h'), findsOneWidget);
    expect(find.text('11:05'), findsOneWidget);
    expect(find.text('Live GPS Active • ±8 m'), findsOneWidget);
    expect(find.text('Within speed limit • Safe driving'), findsOneWidget);
    expect(find.textContaining('3.13421'), findsNothing);

    await tester.tap(find.text('Live GPS Active • ±8 m'));
    await tester.pump();
    expect(
      find.text('3.13421, 101.68652 • ±8 m • Fused/Native GPS • Doppler speed'),
      findsOneWidget,
    );

    // 2. Active sensitive zone state
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveSpeedStatusSheet(
            currentSpeedKmh: 35,
            speedLimitKmh: 40,
            complianceState: ComplianceState.normal,
            resolvedLimit: makeResolved(
              limit: 40,
              activeZoneLabel: 'Hospital Kuala Lumpur',
            ),
            distanceTraveledKm: 5.0,
            maxSpeedKmh: 64,
            tripDuration: const Duration(minutes: 12),
            violationsCount: 0,
            gpsStatus: GpsTrackingStatus.active,
          ),
        ),
      ),
    );

    expect(find.text('In Hospital Kuala Lumpur (40 km/h)'), findsOneWidget);

    // 3. Overspeed state
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveSpeedStatusSheet(
            currentSpeedKmh: 76,
            speedLimitKmh: 60,
            complianceState: ComplianceState.overspeed,
            severity: Severity.danger,
            resolvedLimit: makeResolved(limit: 60),
            distanceTraveledKm: 5.2,
            maxSpeedKmh: 76,
            tripDuration: const Duration(minutes: 13),
            violationsCount: 1,
            gpsStatus: GpsTrackingStatus.active,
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
          body: LiveSpeedStatusSheet(
            currentSpeedKmh: 74,
            speedLimitKmh: 60,
            complianceState: ComplianceState.approaching,
            isOverspeedAlert: false,
            resolvedLimit: makeResolved(limit: 60),
            distanceTraveledKm: 5.2,
            maxSpeedKmh: 76,
            tripDuration: const Duration(minutes: 13),
            violationsCount: 0,
            gpsStatus: GpsTrackingStatus.active,
          ),
        ),
      ),
    );

    expect(find.text('Speed Alert: Exceeding 60 km/h limit'), findsNothing);
    expect(find.text('Approaching 60 km/h limit • Drive carefully'), findsOneWidget);
  });

  testWidgets('LiveBusChevronMarker renders directional puck cleanly',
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

    expect(find.byType(Container), findsNothing);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('DestinationPinMarker renders inside bounded 156x58 marker box',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 156,
            height: 58,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: DestinationPinMarker(label: 'TBS Kuala Lumpur'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('TBS Kuala Lumpur'), findsOneWidget);
    expect(find.byIcon(Icons.location_on_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FloatingSpeedHud ring color uses SpeedSeverity.color strictly',
      (tester) async {
    for (final sev in Severity.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FloatingSpeedHud(
              currentSpeedKmh: 90,
              speedLimitKmh: 60,
              complianceState: ComplianceState.overspeed,
              severity: sev,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final ring = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer).first,
      );
      final decoration = ring.decoration! as BoxDecoration;
      expect(decoration.border!.top.color, SpeedSeverity.color(sev));
    }
  });

  testWidgets('LiveSpeedStatusSheet renders live safetyScore and deduction delta badge when provided',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveSpeedStatusSheet(
            currentSpeedKmh: 96,
            speedLimitKmh: 60,
            complianceState: ComplianceState.overspeed,
            severity: Severity.critical,
            resolvedLimit: makeResolved(limit: 60),
            distanceTraveledKm: 1.2,
            maxSpeedKmh: 96,
            tripDuration: const Duration(minutes: 2),
            violationsCount: 1,
            safetyScore: 80.5,
            baselineSafetyScore: 94.0,
            gpsStatus: GpsTrackingStatus.demoMode,
          ),
        ),
      ),
    );

    expect(find.text('Score 80.5 (-13.5)'), findsOneWidget);
  });
}
