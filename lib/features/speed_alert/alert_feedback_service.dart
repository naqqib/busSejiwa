import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../core/models/violation.dart';
import '../rating/speed_severity.dart';

/// Signature for testable custom ringtone alert playback.
typedef RingtoneCallback = Future<void> Function({
  required String title,
  required String message,
  required bool isSevere,
});

/// Handles haptics, ringtone chimes, and high-priority Android notifications
/// with cooldown (no TTS voice output).
class AlertFeedbackService {
  static const int _initialNotificationId = 1001;
  static const String _androidNotificationIcon =
      '@drawable/ic_launcher_foreground';
  static const String violationChannelId = 'speed_alert_high_v2';
  static const String violationChannelName = 'Speed Violation Alerts';
  static const String violationChannelDescription =
      'High-priority heads-up alerts when a bus exceeds the road speed limit';
  static const String silentViolationChannelId = 'speed_alert_high_silent_v2';
  static const String silentViolationChannelName =
      'Speed Violation Alerts (Silent)';
  static const String silentViolationChannelDescription =
      'Silent heads-up speed violation alerts when audio is muted';

  static final AlertFeedbackService instance = AlertFeedbackService();

  static final FlutterLocalNotificationsPlugin _sharedNotificationsPlugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static Future<void>? _inFlightInit;
  static bool _permissionRequested = false;

  final Duration minAlertInterval;
  final DateTime Function() _clock;
  final RingtoneCallback? onPlayRingtone;
  @visibleForTesting
  final RingtoneCallback? onShowNotification;

  bool _isMuted = false;
  bool get isMuted => _isMuted;

  DateTime? _lastAlertAt;
  DateTime? _lastNotificationAt;
  int _nextNotificationId = _initialNotificationId;
  int? _lastShownNotificationId;

  AlertFeedbackService({
    this.minAlertInterval = const Duration(seconds: 12),
    DateTime Function()? clock,
    this.onPlayRingtone,
    this.onShowNotification,
  }) : _clock = clock ?? DateTime.now {
    unawaited(initializeNotifications());
  }

  /// Initializes the local notifications plugin and creates high-importance
  /// Android violation channels. Retries automatically if a previous init failed.
  static Future<void> initializeNotifications({
    bool requestPermission = false,
  }) async {
    if (!_initialized) {
      _inFlightInit ??= _performInitialize();
      await _inFlightInit;
    }

    if (requestPermission &&
        !_permissionRequested &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      _permissionRequested = true;
      try {
        final androidPlugin =
            _sharedNotificationsPlugin.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        if (androidPlugin != null) {
          final alreadyEnabled =
              await androidPlugin.areNotificationsEnabled() ?? false;
          if (!alreadyEnabled) {
            final granted = await androidPlugin.requestNotificationsPermission();
            debugPrint(
              '[AlertFeedback] Android POST_NOTIFICATIONS granted=$granted',
            );
          } else {
            debugPrint('[AlertFeedback] Android notifications already enabled.');
          }
        }
      } catch (e) {
        debugPrint('[AlertFeedback] Permission request failed: $e');
      }
    }
  }

  static Future<void> _performInitialize() async {
    try {
      const initializationSettingsAndroid =
          AndroidInitializationSettings(_androidNotificationIcon);
      const initializationSettingsDarwin = DarwinInitializationSettings();
      const initializationSettings = InitializationSettings(
        android: initializationSettingsAndroid,
        iOS: initializationSettingsDarwin,
      );
      final initResult =
          await _sharedNotificationsPlugin.initialize(initializationSettings);

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final androidPlugin =
            _sharedNotificationsPlugin.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        if (androidPlugin != null) {
          const audibleChannel = AndroidNotificationChannel(
            violationChannelId,
            violationChannelName,
            description: violationChannelDescription,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          );
          const silentChannel = AndroidNotificationChannel(
            silentViolationChannelId,
            silentViolationChannelName,
            description: silentViolationChannelDescription,
            importance: Importance.high,
            playSound: false,
            enableVibration: true,
          );
          await androidPlugin.createNotificationChannel(audibleChannel);
          await androidPlugin.createNotificationChannel(silentChannel);
        }
      }

      _initialized = true;
      debugPrint(
        '[AlertFeedback] Notifications initialized=$initResult (channels: $violationChannelId, $silentViolationChannelId)',
      );
    } catch (e) {
      _inFlightInit = null;
      debugPrint('[AlertFeedback] Notification init failed: $e');
    }
  }

  /// Requests Android 13+ runtime `POST_NOTIFICATIONS` permission safely.
  Future<void> requestPermission() =>
      initializeNotifications(requestPermission: true);

  /// Formats the system notification title with [severity] and [busPlate].
  static String formatViolationTitle({
    required Severity severity,
    required String busPlate,
  }) {
    final severityLabel = SpeedSeverity.label(severity);
    final trimmedPlate = busPlate.trim();
    if (trimmedPlate.isEmpty) {
      return '⚠️ Speed Alert [$severityLabel]';
    }
    return '⚠️ Speed Alert [$severityLabel] — $trimmedPlate';
  }

  /// Formats the system notification body showing recorded speed vs limit and
  /// road/zone context when meaningful.
  static String formatViolationBody({
    required double speedKmh,
    required double limitKmh,
    String? roadName,
    String? zoneLabel,
  }) {
    final speedInt = speedKmh.round();
    final limitInt = limitKmh.round();
    final article = _indefiniteArticleForLimit(limitInt);
    final base = 'Speeding at $speedInt km/h in $article $limitInt km/h zone';

    final cleanZone = zoneLabel?.trim();
    if (cleanZone != null && cleanZone.isNotEmpty) {
      return '$base • $cleanZone';
    }
    final cleanRoad = roadName?.trim();
    if (cleanRoad != null &&
        cleanRoad.isNotEmpty &&
        cleanRoad != 'Unknown Road' &&
        cleanRoad != 'Local Road') {
      return '$base • $cleanRoad';
    }
    return base;
  }

  static String _indefiniteArticleForLimit(int limit) {
    if (limit == 8 || limit == 11 || limit == 18 || (limit >= 80 && limit < 90)) {
      return 'an';
    }
    return 'a';
  }

  /// Toggles mute state and immediately stops any active alert notification.
  void toggleMute() {
    _isMuted = !_isMuted;
    if (_isMuted) {
      stop();
    }
  }

  /// Stops active alert notifications and clears pending chime output.
  Future<void> stop() async {
    try {
      await _sharedNotificationsPlugin.cancel(
        _lastShownNotificationId ?? _initialNotificationId,
      );
    } catch (e) {
      debugPrint('[AlertFeedback] Failed to cancel notification: $e');
    }
  }

  /// Formats and triggers a speed violation alert respecting mute & cooldown.
  Future<bool> triggerViolationAlert({
    required Severity severity,
    required String busPlate,
    required double speedKmh,
    required double limitKmh,
    String? roadName,
    String? zoneLabel,
  }) {
    return triggerAlert(
      title: formatViolationTitle(severity: severity, busPlate: busPlate),
      message: formatViolationBody(
        speedKmh: speedKmh,
        limitKmh: limitKmh,
        roadName: roadName,
        zoneLabel: zoneLabel,
      ),
      isSevere: severity == Severity.critical,
    );
  }

  /// Triggers a ringtone chime, haptic feedback, and high-priority system
  /// notification if unmuted and outside [minAlertInterval].
  ///
  /// When muted, audio and haptics are suppressed (`false` is returned), while
  /// a silent visual notification still dispatches subject to [minAlertInterval].
  Future<bool> triggerAlert({
    required String title,
    required String message,
    required bool isSevere,
  }) async {
    final now = _clock();
    final canNotify = _lastNotificationAt == null ||
        now.difference(_lastNotificationAt!) >= minAlertInterval;

    if (canNotify) {
      _lastNotificationAt = now;
      if (onShowNotification != null) {
        await onShowNotification!(
          title: title,
          message: message,
          isSevere: isSevere,
        );
      } else if (onPlayRingtone == null) {
        await _dispatchSystemNotification(
          title: title,
          message: message,
          audible: !_isMuted,
        );
      }
    }

    if (_isMuted) {
      if (canNotify) {
        debugPrint(
          '[AlertFeedback] Audio muted; visual notification dispatched silently.',
        );
      }
      return false;
    }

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

    if (onPlayRingtone != null) {
      await onPlayRingtone!(
        title: title,
        message: message,
        isSevere: isSevere,
      );
      return true;
    }

    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (_) {}

    return true;
  }

  Future<void> _dispatchSystemNotification({
    required String title,
    required String message,
    required bool audible,
  }) async {
    try {
      await initializeNotifications();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final androidPlugin =
            _sharedNotificationsPlugin.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        final enabled = await androidPlugin?.areNotificationsEnabled();
        if (enabled == false) {
          debugPrint(
            '[AlertFeedback] Notifications disabled on Android; requesting runtime permission...',
          );
          final granted =
              await androidPlugin?.requestNotificationsPermission();
          debugPrint(
            '[AlertFeedback] Runtime notification permission granted=$granted',
          );
        }
      }

      final notificationId = _nextNotificationId++;
      _lastShownNotificationId = notificationId;

      final androidDetails = AndroidNotificationDetails(
        audible ? violationChannelId : silentViolationChannelId,
        audible ? violationChannelName : silentViolationChannelName,
        channelDescription: audible
            ? violationChannelDescription
            : silentViolationChannelDescription,
        icon: _androidNotificationIcon,
        importance: audible ? Importance.max : Importance.high,
        priority: audible ? Priority.max : Priority.high,
        playSound: audible,
        enableVibration: true,
        onlyAlertOnce: false,
        autoCancel: true,
        channelShowBadge: true,
        visibility: NotificationVisibility.public,
        ticker: title,
        styleInformation: BigTextStyleInformation(message),
        audioAttributesUsage: AudioAttributesUsage.notification,
      );
      final platformDetails = NotificationDetails(android: androidDetails);

      await _sharedNotificationsPlugin.show(
        notificationId,
        title,
        message,
        platformDetails,
      );
      debugPrint(
        '[AlertFeedback] System notification dispatched id=$notificationId channel=${audible ? violationChannelId : silentViolationChannelId} title="$title"',
      );
    } catch (e) {
      debugPrint('[AlertFeedback] Failed to show notification: $e');
    }
  }
}
