import 'package:bussejiwa/core/models/violation.dart';
import 'package:bussejiwa/features/speed_alert/alert_feedback_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AlertFeedbackService', () {
    test('enforces 12s cooldown for both normal and severe alerts', () async {
      var now = DateTime(2026, 12, 11, 5, 0, 0);
      final service = AlertFeedbackService(clock: () => now);

      expect(service.minAlertInterval, const Duration(seconds: 12));

      final first = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Slow down',
        isSevere: false,
      );
      expect(first, isTrue);

      // Even severe alert within 12s cooldown must be throttled to prevent alert spam.
      now = now.add(const Duration(seconds: 5));
      final throttled = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Slow down now',
        isSevere: true,
      );
      expect(throttled, isFalse);

      // After 12s cooldown elapses, alert fires again.
      now = now.add(const Duration(seconds: 8));
      final afterCooldown = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Slow down now',
        isSevere: true,
      );
      expect(afterCooldown, isTrue);
    });

    test('toggleMute suppresses alerts until unmuted', () async {
      var now = DateTime(2026, 12, 11, 5, 0, 0);
      final service = AlertFeedbackService(clock: () => now);

      service.toggleMute();
      expect(service.isMuted, isTrue);

      final whileMuted = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Slow down',
        isSevere: true,
      );
      expect(whileMuted, isFalse);

      service.toggleMute();
      expect(service.isMuted, isFalse);

      final unmuted = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Slow down',
        isSevere: false,
      );
      expect(unmuted, isTrue);
    });

    test('invokes ringtone callback on unmuted alert outside cooldown and stop completes cleanly', () async {
      var now = DateTime(2026, 12, 14, 2, 0, 0);
      var ringtoneCount = 0;
      var lastSevere = false;
      final service = AlertFeedbackService(
        clock: () => now,
        onPlayRingtone: ({
          required title,
          required message,
          required isSevere,
        }) async {
          ringtoneCount++;
          lastSevere = isSevere;
        },
      );

      final fired = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Speed limit 60 km/h',
        isSevere: true,
      );
      expect(fired, isTrue);
      expect(ringtoneCount, 1);
      expect(lastSevere, isTrue);

      now = now.add(const Duration(seconds: 4));
      final blocked = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Still speeding',
        isSevere: true,
      );
      expect(blocked, isFalse);
      expect(ringtoneCount, 1);

      await service.stop();
      service.toggleMute();
      now = now.add(const Duration(seconds: 20));
      final mutedBlocked = await service.triggerAlert(
        title: 'Speed Warning',
        message: 'Muted now',
        isSevere: false,
      );
      expect(mutedBlocked, isFalse);
      expect(ringtoneCount, 1);
    });

    test('formats violation title and body with severity, plate, speed, limit, and road context', () {
      expect(
        AlertFeedbackService.formatViolationTitle(
          severity: Severity.danger,
          busPlate: 'WXY 1234',
        ),
        '⚠️ Speed Alert [Danger] — WXY 1234',
      );
      expect(
        AlertFeedbackService.formatViolationTitle(
          severity: Severity.critical,
          busPlate: '',
        ),
        '⚠️ Speed Alert [Critical]',
      );

      expect(
        AlertFeedbackService.formatViolationBody(
          speedKmh: 108.4,
          limitKmh: 80.0,
        ),
        'Speeding at 108 km/h in an 80 km/h zone',
      );
      expect(
        AlertFeedbackService.formatViolationBody(
          speedKmh: 75.0,
          limitKmh: 60.0,
          roadName: 'Jalan Travers',
        ),
        'Speeding at 75 km/h in a 60 km/h zone • Jalan Travers',
      );
      expect(
        AlertFeedbackService.formatViolationBody(
          speedKmh: 95.0,
          limitKmh: 60.0,
          roadName: 'Local Road',
        ),
        'Speeding at 95 km/h in a 60 km/h zone',
      );
    });

    test('triggerViolationAlert sends formatted title/body, marks critical severe, and obeys cooldown', () async {
      var now = DateTime(2026, 12, 14, 3, 0, 0);
      String? capturedTitle;
      String? capturedMessage;
      bool? capturedSevere;
      var callCount = 0;

      final service = AlertFeedbackService(
        clock: () => now,
        onPlayRingtone: ({
          required title,
          required message,
          required isSevere,
        }) async {
          callCount++;
          capturedTitle = title;
          capturedMessage = message;
          capturedSevere = isSevere;
        },
      );

      final firedDanger = await service.triggerViolationAlert(
        severity: Severity.danger,
        busPlate: 'WXY 1234',
        speedKmh: 108,
        limitKmh: 80,
        roadName: 'PLUS North-South Expy',
      );
      expect(firedDanger, isTrue);
      expect(callCount, 1);
      expect(capturedTitle, '⚠️ Speed Alert [Danger] — WXY 1234');
      expect(
        capturedMessage,
        'Speeding at 108 km/h in an 80 km/h zone • PLUS North-South Expy',
      );
      expect(capturedSevere, isFalse);

      // Cooldown blocks repeat notification 5s later
      now = now.add(const Duration(seconds: 5));
      final blocked = await service.triggerViolationAlert(
        severity: Severity.critical,
        busPlate: 'WXY 1234',
        speedKmh: 125,
        limitKmh: 80,
      );
      expect(blocked, isFalse);
      expect(callCount, 1);

      // After 12s cooldown, critical violation fires with isSevere = true
      now = now.add(const Duration(seconds: 8));
      final firedCritical = await service.triggerViolationAlert(
        severity: Severity.critical,
        busPlate: 'WXY 1234',
        speedKmh: 125,
        limitKmh: 80,
      );
      expect(firedCritical, isTrue);
      expect(callCount, 2);
      expect(capturedTitle, '⚠️ Speed Alert [Critical] — WXY 1234');
      expect(capturedSevere, isTrue);
    });

    test('uses fresh v2 heads-up channels and dispatches silent visual notification when audio is muted', () async {
      expect(AlertFeedbackService.violationChannelId, 'speed_alert_high_v2');
      expect(
        AlertFeedbackService.silentViolationChannelId,
        'speed_alert_high_silent_v2',
      );

      var now = DateTime(2026, 12, 14, 3, 10, 0);
      var audioCount = 0;
      var notifyCount = 0;
      String? notifyTitle;
      String? notifyBody;

      final service = AlertFeedbackService(
        clock: () => now,
        onPlayRingtone: ({
          required title,
          required message,
          required isSevere,
        }) async {
          audioCount++;
        },
        onShowNotification: ({
          required title,
          required message,
          required isSevere,
        }) async {
          notifyCount++;
          notifyTitle = title;
          notifyBody = message;
        },
      );

      service.toggleMute();
      final fired = await service.triggerViolationAlert(
        severity: Severity.warning,
        busPlate: 'WXY 1234',
        speedKmh: 67,
        limitKmh: 60,
        roadName: 'Lebuhraya Lingkaran Luar Butterworth',
      );

      expect(fired, isFalse);
      expect(audioCount, 0);
      expect(notifyCount, 1);
      expect(notifyTitle, '⚠️ Speed Alert [Warning] — WXY 1234');
      expect(
        notifyBody,
        'Speeding at 67 km/h in a 60 km/h zone • Lebuhraya Lingkaran Luar Butterworth',
      );

      // Cooldown prevents spamming visual notifications too
      now = now.add(const Duration(seconds: 5));
      await service.triggerViolationAlert(
        severity: Severity.danger,
        busPlate: 'WXY 1234',
        speedKmh: 85,
        limitKmh: 60,
      );
      expect(notifyCount, 1);
    });
  });
}
