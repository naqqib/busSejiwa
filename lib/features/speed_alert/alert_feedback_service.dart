import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Handles haptics, voice alerts (TTS), and silent local notifications with cooldown.
class AlertFeedbackService {
  static const int _notificationId = 1001;

  final FlutterTts _tts = FlutterTts();
  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  final Duration minAlertInterval;
  final DateTime Function() _clock;

  bool _isMuted = false;
  bool get isMuted => _isMuted;

  bool _isTtsConfigured = false;
  DateTime? _lastAlertAt;

  AlertFeedbackService({
    this.minAlertInterval = const Duration(seconds: 12),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _initNotifications();
  }

  Future<void> _initNotifications() async {
    try {
      const initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const initializationSettings =
          InitializationSettings(android: initializationSettingsAndroid);
      await _notificationsPlugin.initialize(initializationSettings);
    } catch (_) {
      // Ignore plugin initialization issues on unsupported platforms/tests.
    }
  }

  /// Toggles mute state and immediately stops any active voice output.
  void toggleMute() {
    _isMuted = !_isMuted;
    if (_isMuted) {
      stop();
    }
  }

  /// Stops active TTS speech and resets pending playback overlap.
  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// Triggers an alert if unmuted and outside [minAlertInterval].
  ///
  /// Returns `true` when the alert fired, or `false` when muted or throttled.
  Future<bool> triggerAlert({
    required String title,
    required String message,
    required bool isSevere,
  }) async {
    if (_isMuted) return false;

    final now = _clock();
    if (_lastAlertAt != null &&
        now.difference(_lastAlertAt!) < minAlertInterval) {
      return false;
    }
    _lastAlertAt = now;

    try {
      if (isSevere) {
        await HapticFeedback.heavyImpact();
      } else {
        await HapticFeedback.mediumImpact();
      }
    } catch (_) {}

    try {
      if (!_isTtsConfigured) {
        await _tts.setLanguage('en-US');
        await _tts.setSpeechRate(0.5);
        await _tts.setVolume(1.0);
        _isTtsConfigured = true;
      }
      await _tts.stop();
      await _tts.speak(message);
    } catch (_) {}

    try {
      const androidDetails = AndroidNotificationDetails(
        'speed_alert_silent_channel',
        'Speed Alerts',
        channelDescription: 'Silent speed status notifications',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        playSound: false,
        enableVibration: false,
        silent: true,
        onlyAlertOnce: true,
      );
      const platformDetails = NotificationDetails(android: androidDetails);

      await _notificationsPlugin.show(
        _notificationId,
        title,
        message,
        platformDetails,
      );
    } catch (_) {}

    return true;
  }
}
