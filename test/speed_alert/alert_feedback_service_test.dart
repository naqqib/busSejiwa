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
  });
}
