import '../test_data/gps_sample.dart';
import 'speed_zone.dart';

/// Reason a raw GPS sample was filtered out by [GpsSpeedFilter].
enum GpsRejectReason {
  poorAccuracy,
  tooFrequent,
  unrealisticSpeed,
  coordinateJump,
  unrealisticAcceleration,
}

/// Output of evaluating one raw GPS observation through [GpsSpeedFilter].
class FilteredGpsSample {
  final double lat;
  final double lng;
  final DateTime timestamp;
  final double accuracyM;
  final double rawSpeedKmh;
  final double smoothedSpeedKmh;
  final double? headingDeg;
  final bool accepted;
  final GpsRejectReason? rejectReason;
  final bool usedFallbackSpeed;

  const FilteredGpsSample({
    required this.lat,
    required this.lng,
    required this.timestamp,
    required this.accuracyM,
    required this.rawSpeedKmh,
    required this.smoothedSpeedKmh,
    required this.headingDeg,
    required this.accepted,
    this.rejectReason,
    this.usedFallbackSpeed = false,
  });
}

/// Multi-stage GPS speed & noise filter:
/// 1. Accuracy gate (`accuracyM <= 30 m`)
/// 2. Haversine `Δdistance / Δtime` speed fallback when `speed <= 0`
/// 3. Outlier & acceleration spike rejection (`> 160 km/h`, `> 15 km/h/s`)
/// 4. Rolling average smoothing + `< 3 km/h` stationary deadzone
class GpsSpeedFilter {
  final double maxAccuracyMeters;
  final double maxAccelKmhPerSec;
  final double maxSpeedKmh;
  final double deadzoneKmh;
  final int smoothingWindowSize;
  final double minDeltaSec;
  final int baselineRecoveryRejects;

  double? _lastLat;
  double? _lastLng;
  DateTime? _lastTimestamp;
  double _lastAcceptedSpeedKmh = 0.0;
  final List<double> _speedWindow = [];
  int _consecutiveAccelRejects = 0;
  int _consecutiveJumpRejects = 0;
  double? _pendingJumpLat;
  double? _pendingJumpLng;

  GpsSpeedFilter({
    this.maxAccuracyMeters = 30.0,
    this.maxAccelKmhPerSec = 15.0,
    this.maxSpeedKmh = 160.0,
    this.deadzoneKmh = 3.0,
    this.smoothingWindowSize = 4,
    this.minDeltaSec = 0.25,
    this.baselineRecoveryRejects = 3,
  });

  double get lastSmoothedSpeedKmh {
    if (_speedWindow.isEmpty) return 0.0;
    final avg = _speedWindow.reduce((a, b) => a + b) / _speedWindow.length;
    return avg < deadzoneKmh ? 0.0 : avg;
  }

  /// Evaluates a raw GPS observation and returns a [FilteredGpsSample].
  FilteredGpsSample process({
    required double lat,
    required double lng,
    required DateTime timestamp,
    required double accuracyM,
    double? reportedSpeedMs,
    double? reportedHeadingDeg,
  }) {
    final currentSmoothed = lastSmoothedSpeedKmh;

    // 1. Accuracy gate (accept 0.0 m from mock/emulator GPS, reject <0 or >30 m)
    if (!accuracyM.isFinite || accuracyM < 0 || accuracyM > maxAccuracyMeters) {
      return FilteredGpsSample(
        lat: lat,
        lng: lng,
        timestamp: timestamp,
        accuracyM: accuracyM,
        rawSpeedKmh: 0.0,
        smoothedSpeedKmh: currentSmoothed,
        headingDeg: reportedHeadingDeg,
        accepted: false,
        rejectReason: GpsRejectReason.poorAccuracy,
      );
    }

    // 2. Micro-interval guard
    double dtSec = 0.0;
    if (_lastTimestamp != null) {
      dtSec = timestamp.difference(_lastTimestamp!).inMilliseconds / 1000.0;
      if (dtSec < minDeltaSec) {
        return FilteredGpsSample(
          lat: lat,
          lng: lng,
          timestamp: timestamp,
          accuracyM: accuracyM,
          rawSpeedKmh: 0.0,
          smoothedSpeedKmh: currentSmoothed,
          headingDeg: reportedHeadingDeg,
          accepted: false,
          rejectReason: GpsRejectReason.tooFrequent,
        );
      }
    }

    // 3. Speed calculation with Haversine Δdistance / Δtime fallback
    var distMeters = 0.0;
    var haversineSpeedKmh = 0.0;
    if (_lastTimestamp != null && _lastLat != null && _lastLng != null) {
      distMeters = haversineMeters(_lastLat!, _lastLng!, lat, lng);
      haversineSpeedKmh = (distMeters / dtSec) * 3.6;
    }

    final hasReportedSpeed =
        reportedSpeedMs != null && reportedSpeedMs.isFinite && reportedSpeedMs > 0;
    final double candidateSpeedKmh;
    final bool usedFallbackSpeed;
    if (hasReportedSpeed) {
      candidateSpeedKmh = reportedSpeedMs * 3.6;
      usedFallbackSpeed = false;
    } else if (_lastTimestamp != null) {
      candidateSpeedKmh = haversineSpeedKmh;
      usedFallbackSpeed = true;
    } else {
      candidateSpeedKmh = 0.0;
      usedFallbackSpeed = false;
    }

    // 4. Outlier spike rejection
    if (candidateSpeedKmh > maxSpeedKmh ||
        (_lastTimestamp != null && haversineSpeedKmh > maxSpeedKmh)) {
      final isFallbackJump = usedFallbackSpeed ||
          (_lastTimestamp != null && haversineSpeedKmh > maxSpeedKmh);
      if (isFallbackJump &&
          (!hasReportedSpeed || reportedSpeedMs * 3.6 <= maxSpeedKmh)) {
        final nearPending = _pendingJumpLat != null &&
            _pendingJumpLng != null &&
            haversineMeters(_pendingJumpLat!, _pendingJumpLng!, lat, lng) <=
                150.0;
        _consecutiveJumpRejects = nearPending ? _consecutiveJumpRejects + 1 : 1;
        _pendingJumpLat = lat;
        _pendingJumpLng = lng;
        if (_consecutiveJumpRejects >= baselineRecoveryRejects) {
          _lastLat = lat;
          _lastLng = lng;
          _lastTimestamp = timestamp;
          _lastAcceptedSpeedKmh = 0.0;
          _speedWindow
            ..clear()
            ..add(0.0);
          _consecutiveJumpRejects = 0;
          _consecutiveAccelRejects = 0;
          _pendingJumpLat = null;
          _pendingJumpLng = null;
          return FilteredGpsSample(
            lat: lat,
            lng: lng,
            timestamp: timestamp,
            accuracyM: accuracyM,
            rawSpeedKmh: 0.0,
            smoothedSpeedKmh: 0.0,
            headingDeg: reportedHeadingDeg,
            accepted: true,
            usedFallbackSpeed: usedFallbackSpeed,
          );
        }
      }
      return FilteredGpsSample(
        lat: lat,
        lng: lng,
        timestamp: timestamp,
        accuracyM: accuracyM,
        rawSpeedKmh: candidateSpeedKmh,
        smoothedSpeedKmh: currentSmoothed,
        headingDeg: reportedHeadingDeg,
        accepted: false,
        rejectReason: candidateSpeedKmh > maxSpeedKmh
            ? GpsRejectReason.unrealisticSpeed
            : GpsRejectReason.coordinateJump,
        usedFallbackSpeed: usedFallbackSpeed,
      );
    }

    _consecutiveJumpRejects = 0;
    _pendingJumpLat = null;
    _pendingJumpLng = null;

    if (_lastTimestamp != null) {
      final accel = (candidateSpeedKmh - _lastAcceptedSpeedKmh).abs() / dtSec;
      if (accel > maxAccelKmhPerSec) {
        _consecutiveAccelRejects++;
        if (_consecutiveAccelRejects < baselineRecoveryRejects) {
          return FilteredGpsSample(
            lat: lat,
            lng: lng,
            timestamp: timestamp,
            accuracyM: accuracyM,
            rawSpeedKmh: candidateSpeedKmh,
            smoothedSpeedKmh: currentSmoothed,
            headingDeg: reportedHeadingDeg,
            accepted: false,
            rejectReason: GpsRejectReason.unrealisticAcceleration,
            usedFallbackSpeed: usedFallbackSpeed,
          );
        }
        // Sustained valid samples shifted to a new speed regime: recover baseline.
        _speedWindow.clear();
        _consecutiveAccelRejects = 0;
      } else {
        _consecutiveAccelRejects = 0;
      }
    }

    // 5. Heading fallback
    double? resolvedHeading;
    if (reportedHeadingDeg != null &&
        reportedHeadingDeg.isFinite &&
        reportedHeadingDeg >= 0) {
      resolvedHeading = reportedHeadingDeg % 360.0;
    } else if (_lastTimestamp != null &&
        _lastLat != null &&
        _lastLng != null &&
        distMeters >= 2.0) {
      resolvedHeading = bearingDeg(_lastLat!, _lastLng!, lat, lng);
    }

    // 6. Rolling average smoothing + stationary deadzone
    _speedWindow.add(candidateSpeedKmh);
    if (_speedWindow.length > smoothingWindowSize) {
      _speedWindow.removeAt(0);
    }
    final avg = _speedWindow.reduce((a, b) => a + b) / _speedWindow.length;
    final smoothed = avg < deadzoneKmh ? 0.0 : avg;

    _lastLat = lat;
    _lastLng = lng;
    _lastTimestamp = timestamp;
    _lastAcceptedSpeedKmh = candidateSpeedKmh;

    return FilteredGpsSample(
      lat: lat,
      lng: lng,
      timestamp: timestamp,
      accuracyM: accuracyM,
      rawSpeedKmh: candidateSpeedKmh,
      smoothedSpeedKmh: smoothed,
      headingDeg: resolvedHeading,
      accepted: true,
      usedFallbackSpeed: usedFallbackSpeed,
    );
  }

  /// Clears all filter history and rolling speed window.
  void reset() {
    _lastLat = null;
    _lastLng = null;
    _lastTimestamp = null;
    _lastAcceptedSpeedKmh = 0.0;
    _speedWindow.clear();
    _consecutiveAccelRejects = 0;
    _consecutiveJumpRejects = 0;
    _pendingJumpLat = null;
    _pendingJumpLng = null;
  }
}
