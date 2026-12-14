import 'dart:math' as math;

import '../../core/models/violation.dart';
import '../rating/rating_config.dart';
import '../rating/speed_severity.dart';
import 'speed_zone.dart';

/// Graduated live compliance state.
enum ComplianceState { normal, approaching, overspeed }

/// A completed, sustained speeding episode ready to persist as a [Violation].
class CompletedViolationEpisode {
  final DateTime timestamp;
  final double lat;
  final double lng;
  final double peakSpeedKmh;
  final double limitKmh;
  final int durationSec;
  final Severity severity;
  final String roadName;
  final bool highRiskZone;

  /// road type, rating needs it for the grace time
  final String? roadClass;

  const CompletedViolationEpisode({
    required this.timestamp,
    required this.lat,
    required this.lng,
    required this.peakSpeedKmh,
    required this.limitKmh,
    required this.durationSec,
    required this.severity,
    required this.roadName,
    required this.highRiskZone,
    this.roadClass,
  });
}

/// Snapshot emitted after evaluating one GPS sample.
class ComplianceUpdate {
  final double smoothedSpeedKmh;
  final ComplianceState state;
  final Severity? currentSeverity;
  final Severity? alertToTrigger;
  final CompletedViolationEpisode? completedEpisode;
  final bool ignoredPoorAccuracy;
  final int activeOverspeedSec;
  final bool isDebouncedOverspeed;
  final int consecutiveOverspeedSamples;

  const ComplianceUpdate({
    required this.smoothedSpeedKmh,
    this.state = ComplianceState.normal,
    this.currentSeverity,
    this.alertToTrigger,
    this.completedEpisode,
    this.ignoredPoorAccuracy = false,
    this.activeOverspeedSec = 0,
    this.isDebouncedOverspeed = false,
    this.consecutiveOverspeedSamples = 0,
  });
}

/// Stateful live speed compliance tracker aligned with `TraceAnalyzer` and `RatingConfig`.
class SpeedComplianceTracker {
  final double toleranceKmh;
  final int minViolationSec;
  final int smoothingWindow;
  final double maxGpsAccuracyM;
  final double harshKmhPerSec;
  final int harshCooldownSec;

  final List<double> _speedWindow = [];
  DateTime? _prevTimestamp;
  double? _prevSpeedKmh;
  DateTime? _lastHarshAt;

  double _distanceKm = 0;
  double _maxSpeedKmh = 0;
  int _violationCount = 0;
  int _harshEventCount = 0;

  DateTime? _epStart;
  DateTime? _epLastSample;
  double _epPeakSpeed = 0;
  double _epLimitAtPeak = 0;
  double _epPeakLat = 0;
  double _epPeakLng = 0;
  String _epRoadName = 'Unknown Road';
  String? _epRoadClass;
  bool _epHighRisk = false;
  Severity? _epMaxAlertedSeverity;
  int _epSampleCount = 0;

  SpeedComplianceTracker({
    this.toleranceKmh = 3.0,
    this.minViolationSec = 3,
    this.smoothingWindow = 3,
    this.maxGpsAccuracyM = 30.0,
    this.harshKmhPerSec = 10.6,
    this.harshCooldownSec = 5,
  });

  double get distanceKm => _distanceKm;
  double get maxSpeedKmh => _maxSpeedKmh;
  int get violationCount => _violationCount;
  int get harshEventCount => _harshEventCount;

  /// over limit = warning, 20%+ = danger, 50%+ = critical
  /// Delegates strictly to [SpeedSeverity.of] and [RatingConfig].
  static Severity severityFor(
    double speedKmh,
    double limitKmh, {
    RatingConfig config = RatingConfig.standard,
  }) =>
      SpeedSeverity.of(speedKmh, limitKmh: limitKmh, config: config);

  /// Processes one GPS observation against [resolvedLimit].
  ComplianceUpdate processSample({
    required double lat,
    required double lng,
    required double speedKmh,
    required ResolvedSpeedLimit resolvedLimit,
    required DateTime timestamp,
    double accuracyM = 5.0,
    bool skipSmoothing = false,
  }) {
    if (accuracyM > maxGpsAccuracyM) {
      final prevSmoothed = _speedWindow.isEmpty
          ? speedKmh
          : _speedWindow.reduce((a, b) => a + b) / _speedWindow.length;
      return ComplianceUpdate(
        smoothedSpeedKmh: prevSmoothed,
        state: _epStart != null
            ? ComplianceState.overspeed
            : ComplianceState.normal,
        currentSeverity: _epMaxAlertedSeverity,
        ignoredPoorAccuracy: true,
        activeOverspeedSec: _epStart == null || _epLastSample == null
            ? 0
            : _epLastSample!.difference(_epStart!).inSeconds,
        isDebouncedOverspeed: _epMaxAlertedSeverity != null,
        consecutiveOverspeedSamples: _epSampleCount,
      );
    }

    if (skipSmoothing) {
      _speedWindow
        ..clear()
        ..add(speedKmh);
    } else {
      _speedWindow.add(speedKmh);
      if (_speedWindow.length > smoothingWindow) {
        _speedWindow.removeAt(0);
      }
    }

    final smoothed =
        _speedWindow.reduce((a, b) => a + b) / _speedWindow.length;
    _maxSpeedKmh = math.max(_maxSpeedKmh, smoothed);

    if (_prevTimestamp != null && _prevSpeedKmh != null) {
      final dt = timestamp.difference(_prevTimestamp!).inMilliseconds / 1000.0;
      if (dt > 0) {
        _distanceKm += speedKmh * dt / 3600.0;
        if (dt <= 3.0) {
          final rate = (speedKmh - _prevSpeedKmh!).abs() / dt;
          final cooled = _lastHarshAt == null ||
              timestamp.difference(_lastHarshAt!).inSeconds >= harshCooldownSec;
          if (rate >= harshKmhPerSec && cooled) {
            _harshEventCount++;
            _lastHarshAt = timestamp;
          }
        }
      }
    }
    _prevTimestamp = timestamp;
    _prevSpeedKmh = speedKmh;

    final effectiveLimit = resolvedLimit.effectiveLimitKmh;
    final isOver = smoothed > effectiveLimit + toleranceKmh;

    if (isOver) {
      _epStart ??= timestamp;
      _epLastSample = timestamp;
      _epSampleCount++;

      final currentExcess = smoothed - effectiveLimit;
      final bestExcess = _epPeakSpeed - _epLimitAtPeak;
      if (_epPeakSpeed == 0 || currentExcess > bestExcess) {
        _epPeakSpeed = smoothed;
        _epLimitAtPeak = effectiveLimit;
        _epPeakLat = lat;
        _epPeakLng = lng;
        _epRoadName = resolvedLimit.roadName;
        _epRoadClass = resolvedLimit.roadClass;
      }
      if (resolvedLimit.isHighRiskZone) {
        _epHighRisk = true;
      }

      final activeSec = timestamp.difference(_epStart!).inSeconds;
      final isDebounced = skipSmoothing || activeSec >= minViolationSec;
      final instantSeverity = severityFor(smoothed, effectiveLimit);
      Severity? alertToTrigger;

      if (isDebounced) {
        if (_epMaxAlertedSeverity == null ||
            instantSeverity.index > _epMaxAlertedSeverity!.index) {
          _epMaxAlertedSeverity = instantSeverity;
          alertToTrigger = instantSeverity;
        }
      }

      return ComplianceUpdate(
        smoothedSpeedKmh: smoothed,
        state: ComplianceState.overspeed,
        currentSeverity: instantSeverity,
        alertToTrigger: alertToTrigger,
        activeOverspeedSec: activeSec,
        isDebouncedOverspeed: isDebounced,
        consecutiveOverspeedSamples: _epSampleCount,
      );
    }

    final closed = _closeEpisode(timestamp);
    final approaching =
        effectiveLimit > 0 && smoothed >= effectiveLimit - 5.0;
    return ComplianceUpdate(
      smoothedSpeedKmh: smoothed,
      state: approaching ? ComplianceState.approaching : ComplianceState.normal,
      completedEpisode: closed,
    );
  }

  /// Returns a non-mutating snapshot of the currently open overspeeding episode,
  /// or `null` if no debounced speeding episode is active.
  CompletedViolationEpisode? activeEpisodeSnapshot(DateTime now) {
    final start = _epStart;
    if (start == null) return null;
    final rawDurationSec = math.max(0, now.difference(start).inSeconds);
    if (_epMaxAlertedSeverity == null && rawDurationSec < minViolationSec) {
      return null;
    }
    return CompletedViolationEpisode(
      timestamp: start,
      lat: _epPeakLat,
      lng: _epPeakLng,
      peakSpeedKmh: (_epPeakSpeed * 10).roundToDouble() / 10,
      limitKmh: _epLimitAtPeak,
      durationSec: math.max(rawDurationSec, minViolationSec),
      severity: severityFor(_epPeakSpeed, _epLimitAtPeak),
      roadName: _epRoadName,
      highRiskZone: _epHighRisk,
      roadClass: _epRoadClass,
    );
  }

  /// Closes any open overspeeding episode (e.g. when ending a trip).
  CompletedViolationEpisode? flush(DateTime now) => _closeEpisode(now);

  /// Resets episode and trip counters.
  void reset() {
    _speedWindow.clear();
    _prevTimestamp = null;
    _prevSpeedKmh = null;
    _lastHarshAt = null;
    _distanceKm = 0;
    _maxSpeedKmh = 0;
    _violationCount = 0;
    _harshEventCount = 0;
    _clearEpisode();
  }

  CompletedViolationEpisode? _closeEpisode(DateTime end) {
    if (_epStart == null) return null;
    final durationSec = math.max(0, end.difference(_epStart!).inSeconds);
    CompletedViolationEpisode? completed;

    if (durationSec >= minViolationSec || _epMaxAlertedSeverity != null) {
      _violationCount++;
      completed = CompletedViolationEpisode(
        timestamp: _epStart!,
        lat: _epPeakLat,
        lng: _epPeakLng,
        peakSpeedKmh: (_epPeakSpeed * 10).roundToDouble() / 10,
        limitKmh: _epLimitAtPeak,
        durationSec: math.max(durationSec, minViolationSec),
        severity: severityFor(_epPeakSpeed, _epLimitAtPeak),
        roadName: _epRoadName,
        highRiskZone: _epHighRisk,
        roadClass: _epRoadClass,
      );
    }

    _clearEpisode();
    return completed;
  }

  void _clearEpisode() {
    _epStart = null;
    _epLastSample = null;
    _epPeakSpeed = 0;
    _epLimitAtPeak = 0;
    _epPeakLat = 0;
    _epPeakLng = 0;
    _epRoadName = 'Unknown Road';
    _epRoadClass = null;
    _epHighRisk = false;
    _epMaxAlertedSeverity = null;
    _epSampleCount = 0;
  }
}
