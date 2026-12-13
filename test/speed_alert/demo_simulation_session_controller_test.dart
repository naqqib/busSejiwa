import 'dart:convert';

import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/speed_alert/alert_feedback_service.dart';
import 'package:bussejiwa/features/speed_alert/demo_bus_presets.dart';
import 'package:bussejiwa/features/speed_alert/demo_road_route_simulator.dart';
import 'package:bussejiwa/features/speed_alert/demo_simulation_session_controller.dart';
import 'package:bussejiwa/features/speed_alert/overpass_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> buildOsrmPayload() => {
        'routes': [
          {
            'duration': 360.0,
            'geometry': {
              'coordinates': const [
                [100.3652, 5.3945],
                [100.3752, 5.3945],
                [100.3852, 5.3945],
                [100.3952, 5.3945],
              ],
            },
            'legs': [
              {
                'steps': [
                  {
                    'name': 'Jalan Baru',
                    'ref': '',
                    'distance': 1100.0,
                  },
                  {
                    'name': 'PLUS North-South Expy',
                    'ref': 'E1',
                    'distance': 2200.0,
                  },
                ],
              },
            ],
          },
        ],
      };

  DemoSimulationSessionController createController({
    required DateTime Function() clock,
    AlertFeedbackService? feedbackService,
    List<Rating>? savedRatings,
    void Function()? onResetBaselines,
  }) {
    final mockRouteClient = MockClient(
      (_) async => http.Response(json.encode(buildOsrmPayload()), 200),
    );
    final mockOverpassClient = MockClient(
      (_) async => http.Response('{"elements":[]}', 200),
    );

    return DemoSimulationSessionController.testable(
      routeGenerator: DemoRoadRouteGenerator(client: mockRouteClient),
      overpassService: OverpassService(client: mockOverpassClient),
      feedbackService: feedbackService ?? AlertFeedbackService(clock: clock),
      fetchRating: (_) async => null,
      saveRating: (rating) async {
        savedRatings?.add(rating);
      },
      resetBaselines: () async {
        onResetBaselines?.call();
      },
      clock: clock,
    );
  }

  group('DemoSimulationSessionController', () {
    test('persists route progress across detach/reattach and pause/resume until explicit restart or stop', () async {
      var now = DateTime(2026, 12, 14, 2, 0, 0);
      final controller = createController(clock: () => now);
      addTearDown(controller.resetAllForTest);

      final bus = FeaturedDemoBuses.wxy1234.toFallbackBus();
      final feedback = AlertFeedbackService(clock: () => now);

      controller.attachAlertFeedback(feedback);
      await controller.startSimulation(bus: bus);

      expect(controller.isDemoActiveForBus(bus.id), isTrue);
      expect(controller.isRunning, isTrue);
      expect(controller.isPaused, isFalse);

      // Advance simulation while LiveSpeedScreen is open
      for (var i = 0; i < 10; i++) {
        now = now.add(const Duration(milliseconds: 200));
        controller.advancePlaybackStep(dtSimSec: 0.2);
      }
      final progressOnExit = controller.distanceMeters;
      expect(progressOnExit, greaterThan(0.0));

      // Simulate navigating back to BusProfileScreen (detach feedback, timer keeps state)
      controller.detachAlertFeedback(feedback);
      for (var i = 0; i < 10; i++) {
        now = now.add(const Duration(milliseconds: 200));
        controller.advancePlaybackStep(dtSimSec: 0.2);
      }
      expect(controller.distanceMeters, greaterThan(progressOnExit));

      // Re-open LiveSpeedScreen -> reattach feedback at accumulated progress
      controller.attachAlertFeedback(feedback);
      expect(controller.isDemoActiveForBus(bus.id), isTrue);
      final beforePause = controller.distanceMeters;

      // Pause freezes progress; resume continues from same coordinate/distance
      controller.pauseOrResume(bus: bus);
      expect(controller.isPaused, isTrue);
      controller.advancePlaybackStep(dtSimSec: 0.2);
      expect(controller.distanceMeters, beforePause);

      controller.pauseOrResume(bus: bus);
      expect(controller.isPaused, isFalse);
      now = now.add(const Duration(milliseconds: 200));
      controller.advancePlaybackStep(dtSimSec: 0.2);
      expect(controller.distanceMeters, greaterThan(beforePause));

      // Explicit restart resets back to origin
      await controller.restartSimulation(bus: bus);
      expect(controller.distanceMeters, 0.0);
      expect(controller.isRunning, isTrue);

      // Stop simulation cancels active playback without erasing recorded speed
      controller.stopSimulation();
      expect(controller.isDemoActive, isFalse);
      expect(controller.isRunning, isFalse);
    });

    test('exposes demo violations newest-first with speed, limit, severity, timestamp and exposes lastRecordedSpeed for BusProfile', () async {
      var now = DateTime(2026, 12, 14, 2, 15, 0);
      final savedRatings = <Rating>[];
      var resetBaselinesCalled = false;
      final controller = createController(
        clock: () => now,
        savedRatings: savedRatings,
        onResetBaselines: () => resetBaselinesCalled = true,
      );
      addTearDown(controller.resetAllForTest);

      final bus = FeaturedDemoBuses.pnq5678.toFallbackBus();
      var revisionBumps = 0;
      controller.violationsRevision.addListener(() => revisionBumps++);

      await controller.startSimulation(bus: bus);
      controller.setManualLimitOverride(60.0);

      // Drive normally first
      now = now.add(const Duration(seconds: 1));
      controller.setManualSpeedOverride(
        52.0,
        suppressAudio: true,
        forceRatingSync: true,
      );
      expect(controller.lastRecordedSpeedFor(bus.id), 52.0);
      expect(controller.violationsForBus(bus.id), isEmpty);

      // Trigger critical overspeed (110 km/h over 60 km/h limit)
      now = now.add(const Duration(seconds: 2));
      controller.setManualSpeedOverride(
        110.0,
        suppressAudio: true,
        forceRatingSync: true,
      );
      expect(controller.lastRecordedSpeedFor(bus.id), 110.0);
      expect(revisionBumps, greaterThan(0));

      // Even while overspeeding (or navigating straight back), live violation is exposed
      final duringOverspeed = controller.violationsForBus(bus.id);
      expect(duringOverspeed, hasLength(1));
      expect(duringOverspeed.first.speedKmh, 110.0);
      expect(duringOverspeed.first.limitKmh, 60.0);
      expect(duringOverspeed.first.severity, Severity.critical);
      expect(duringOverspeed.first.timestamp, now);
      expect(controller.liveScore!, lessThan(94.0));

      // Return to safe speed -> closes episode cleanly & remains in newest-first list
      now = now.add(const Duration(seconds: 5));
      controller.setManualSpeedOverride(
        50.0,
        suppressAudio: true,
        forceRatingSync: true,
      );
      now = now.add(const Duration(seconds: 20));
      controller.setManualSpeedOverride(
        95.0,
        suppressAudio: true,
        forceRatingSync: true,
      );
      now = now.add(const Duration(seconds: 4));
      controller.setManualSpeedOverride(
        48.0,
        suppressAudio: true,
        forceRatingSync: true,
      );

      final completed = controller.violationsForBus(bus.id);
      expect(completed.length, 2);
      // Sorted newest first
      expect(completed[0].timestamp.isAfter(completed[1].timestamp), isTrue);
      expect(completed[0].speedKmh, 95.0);
      expect(completed[1].speedKmh, 110.0);

      // Stopping Demo Mode keeps ephemeral violations & score intact for BusProfileScreen
      controller.stopSimulation();
      expect(controller.violationsForBus(bus.id).length, 2);
      expect(controller.sessionRatingFor(bus.id)!.score, lessThan(94.0));
      expect(controller.lastRecordedSpeedFor(bus.id), 48.0);
      expect(savedRatings.isNotEmpty, isTrue);

      // Explicit reset restores baseline score and clears demo violations/speed
      await controller.resetBusDemoData(bus);
      expect(resetBaselinesCalled, isTrue);
      expect(controller.violationsForBus(bus.id), isEmpty);
      expect(controller.lastRecordedSpeedFor(bus.id), isNull);
      expect(controller.sessionRatingFor(bus.id), isNull);
      expect(controller.liveScore, 94.0);
    });

    test('fires formatted violation system notification in foreground and background while respecting cooldown', () async {
      var now = DateTime(2026, 12, 14, 3, 5, 0);
      final alerts = <({String title, String message, bool isSevere})>[];
      final feedback = AlertFeedbackService(
        clock: () => now,
        onPlayRingtone: ({
          required title,
          required message,
          required isSevere,
        }) async {
          alerts.add((title: title, message: message, isSevere: isSevere));
        },
      );
      final controller = createController(
        clock: () => now,
        feedbackService: feedback,
      );
      addTearDown(controller.resetAllForTest);

      final bus = FeaturedDemoBuses.pnq5678.toFallbackBus();
      controller.attachAlertFeedback(feedback);
      await controller.startSimulation(bus: bus);
      controller.setManualLimitOverride(80.0);

      // Foreground overspeed (+28 over 80 = Danger)
      now = now.add(const Duration(seconds: 1));
      controller.setManualSpeedOverride(108.0, forceRatingSync: true);
      await pumpEventQueue();
      expect(alerts, hasLength(1));
      expect(alerts.first.title, '⚠️ Speed Alert [Danger] — PNQ 5678');
      expect(
        alerts.first.message,
        startsWith('Speeding at 108 km/h in an 80 km/h zone'),
      );
      expect(alerts.first.isSevere, isFalse);

      // Detach LiveSpeedScreen (e.g. navigated back to BusProfileScreen)
      controller.detachAlertFeedback(feedback);

      // Within 12s cooldown -> throttled even on critical spike
      now = now.add(const Duration(seconds: 5));
      controller.setManualSpeedOverride(130.0, forceRatingSync: true);
      await pumpEventQueue();
      expect(alerts, hasLength(1));

      // Reset episode & advance past cooldown, then breach again while detached
      now = now.add(const Duration(seconds: 15));
      controller.setManualSpeedOverride(60.0);
      now = now.add(const Duration(seconds: 2));
      controller.setManualSpeedOverride(132.0, forceRatingSync: true);
      await pumpEventQueue();
      expect(alerts, hasLength(2));
      expect(alerts.last.title, '⚠️ Speed Alert [Critical] — PNQ 5678');
      expect(alerts.last.isSevere, isTrue);
    });

    test('dispatches visual notification in Demo Mode even when audio mute is enabled', () async {
      var now = DateTime(2026, 12, 14, 3, 12, 0);
      final shownNotifications = <({String title, String message})>[];
      var ringtoneCount = 0;

      final feedback = AlertFeedbackService(
        clock: () => now,
        onPlayRingtone: ({
          required title,
          required message,
          required isSevere,
        }) async {
          ringtoneCount++;
        },
        onShowNotification: ({
          required title,
          required message,
          required isSevere,
        }) async {
          shownNotifications.add((title: title, message: message));
        },
      )..toggleMute();

      final controller = createController(
        clock: () => now,
        feedbackService: feedback,
      );
      addTearDown(controller.resetAllForTest);

      final bus = FeaturedDemoBuses.wxy1234.toFallbackBus();
      controller.attachAlertFeedback(feedback);
      await controller.startSimulation(bus: bus);
      controller.setManualLimitOverride(60.0);

      now = now.add(const Duration(seconds: 1));
      controller.setManualSpeedOverride(67.0, forceRatingSync: true);
      await pumpEventQueue();

      expect(ringtoneCount, 0);
      expect(shownNotifications, hasLength(1));
      expect(
        shownNotifications.first.title,
        '⚠️ Speed Alert [Warning] — WXY 1234',
      );
      expect(
        shownNotifications.first.message,
        startsWith('Speeding at 67 km/h in a 60 km/h zone'),
      );
    });
  });
}
