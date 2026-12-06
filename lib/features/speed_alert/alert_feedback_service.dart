import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class AlertFeedbackService {
  final FlutterTts _tts = FlutterTts();
  final FlutterLocalNotificationsPlugin _notificationsPlugin = FlutterLocalNotificationsPlugin();

  bool _isMuted = false;
  bool get isMuted => _isMuted;

  bool _isTtsConfigured = false;

  AlertFeedbackService() {
    _initNotifications();
  }

  Future<void> _initNotifications() async {
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initializationSettings =
        InitializationSettings(android: initializationSettingsAndroid);
    await _notificationsPlugin.initialize(initializationSettings);
  }

  void toggleMute() {
    _isMuted = !_isMuted;
    if (_isMuted) {
      _tts.stop();
    }
  }

  Future<void> triggerAlert({
    required String title,
    required String message,
    required bool isSevere,
  }) async {
    if (_isMuted) return;

    // Haptics
    if (isSevere) {
      HapticFeedback.heavyImpact();
    } else {
      HapticFeedback.mediumImpact();
    }

    // TTS
    if (!_isTtsConfigured) {
      await _tts.setLanguage("en-US");
      await _tts.setSpeechRate(0.5);
      await _tts.setVolume(1.0);
      _isTtsConfigured = true;
    }
    _tts.speak(message);

    // Notification
    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      'speed_alert_channel',
      'Speed Alerts',
      channelDescription: 'Alerts for bus speeding',
      importance: Importance.high,
      priority: Priority.high,
    );
    const NotificationDetails platformDetails = NotificationDetails(android: androidDetails);

    await _notificationsPlugin.show(
      DateTime.now().millisecond,
      title,
      message,
      platformDetails,
    );
  }
}
