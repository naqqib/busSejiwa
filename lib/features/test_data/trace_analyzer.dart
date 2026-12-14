import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../rating/rating_config.dart';
import 'gps_sample.dart';

/// trip + violations from one trace
class AnalyzedTrip {
  const AnalyzedTrip(this.trip, this.violations);

  final Trip trip;
  final List<Violation> violations;
}

/// turns a fake trace into Trip and Violation, same as what speed alert saves.
/// uses the real limit instead of map matching.
/// severity numbers here are just for testing, hafiz decides the real ones
class TraceAnalyzer {
  const TraceAnalyzer({
    this.toleranceKmh = 3,
    this.minViolationSec = 3,
    this.smoothingWindow = 3,
    this.harshKmhPerSec = 10.6, // about 0.3 g
    this.harshCooldownSec = 5,
    this.ratingConfig = RatingConfig.standard,
  });

  /// how much over the limit before we count it
  final double toleranceKmh;
  final int minViolationSec;

  /// average over the last few readings to remove noise
  final int smoothingWindow;
  final double harshKmhPerSec;
  final int harshCooldownSec;
  final RatingConfig ratingConfig;

  /// 20%+ over = danger, 50%+ over = critical
  static Severity severityFor(double excessPercent) {
    final c = RatingConfig.standard;
    if (excessPercent >= c.dangerPercent) return Severity.critical;
    if (excessPercent >= c.fastPercent) return Severity.danger;
    return Severity.warning;
  }

  AnalyzedTrip analyze(
    List<GpsSample> trace, {
    required String tripId,
    required String busId,
    required String userId,
  }) {
    if (trace.isEmpty) {
      throw ArgumentError('Trace is empty');
    }

    final violations = <Violation>[];
    final window = <double>[];
    var distanceKm = 0.0, maxSpeed = 0.0, accuracySum = 0.0;
    var harshCount = 0;
    DateTime? lastHarsh;
    GpsSample? prevGood;

    // current violation
    GpsSample? epStart, epPeak;
    var epPeakSpeed = 0.0, epHighRisk = false;

    void closeEpisode(GpsSample end) {
      if (epStart == null) return;
      final sec = end.timestamp.difference(epStart!.timestamp).inSeconds;
      if (sec >= minViolationSec) {
        final peak = epPeak!;
        final limit = peak.limitKmh;
        final excessPct = (epPeakSpeed - limit) / limit * 100;
        violations.add(Violation(
          id: '${tripId}_v${violations.length.toString().padLeft(3, '0')}',
          tripId: tripId,
          busId: busId,
          userId: userId,
          timestamp: epStart!.timestamp,
          location: GeoPoint(peak.lat, peak.lng),
          speedKmh: _round1(epPeakSpeed),
          limitKmh: limit,
          durationSec: sec,
          severity: severityFor(excessPct),
          roadName: peak.roadName,
          highRiskZone: epHighRisk,
        ));
      }
      epStart = null;
      epPeak = null;
      epPeakSpeed = 0;
      epHighRisk = false;
    }

    for (var i = 0; i < trace.length; i++) {
      final s = trace[i];
      accuracySum += s.accuracyM;
      if (i > 0) {
        final dt = s.timestamp.difference(trace[i - 1].timestamp).inMilliseconds / 1000.0;
        distanceKm += s.speedKmh * dt / 3600;
      }

      // skip bad gps readings
      if (s.accuracyM > ratingConfig.maxGpsAccuracyM) continue;

      window.add(s.speedKmh);
      if (window.length > smoothingWindow) window.removeAt(0);
      final smooth = window.reduce((a, b) => a + b) / window.length;
      maxSpeed = math.max(maxSpeed, smooth);

      // check harsh brake / acceleration
      if (prevGood != null) {
        final dt = s.timestamp.difference(prevGood.timestamp).inMilliseconds / 1000.0;
        if (dt > 0 && dt <= 3) {
          final rate = (s.speedKmh - prevGood.speedKmh).abs() / dt;
          final cooled = lastHarsh == null ||
              s.timestamp.difference(lastHarsh).inSeconds >= harshCooldownSec;
          if (rate >= harshKmhPerSec && cooled) {
            harshCount++;
            lastHarsh = s.timestamp;
          }
        }
      }
      prevGood = s;

      // check speeding
      final over = smooth > s.limitKmh + toleranceKmh;
      if (over) {
        epStart ??= s;
        final excess = smooth - s.limitKmh;
        if (epPeak == null || excess > epPeakSpeed - epPeak!.limitKmh) {
          epPeak = s;
          epPeakSpeed = smooth;
        }
        if (s.highRisk) epHighRisk = true;
      } else {
        closeEpisode(s);
      }
    }
    closeEpisode(trace.last);

    final first = trace.first, last = trace.last;
    final hours = last.timestamp.difference(first.timestamp).inSeconds / 3600.0;
    final avgAccuracy = accuracySum / trace.length;

    var trip = Trip(
      id: tripId,
      busId: busId,
      userId: userId,
      startTime: first.timestamp,
      endTime: last.timestamp,
      status: TripStatus.completed,
      distanceKm: _round1(distanceKm),
      maxSpeedKmh: _round1(maxSpeed),
      avgSpeedKmh: hours == 0 ? 0 : _round1(distanceKm / hours),
      avgGpsAccuracyM: _round1(avgAccuracy),
      violationCount: violations.length,
      harshEventCount: harshCount,
      lastLocation: GeoPoint(last.lat, last.lng),
      lastSpeedKmh: last.speedKmh,
    );

    // same rules as the rating engine
    final tooShort = last.timestamp.difference(first.timestamp) <
            ratingConfig.minTripDuration ||
        distanceKm < ratingConfig.minTripDistanceKm;
    if (avgAccuracy > ratingConfig.maxGpsAccuracyM || tooShort) {
      trip = trip.copyWith(status: TripStatus.discarded);
    }
    return AnalyzedTrip(trip, violations);
  }
}

double _round1(double x) => (x * 10).roundToDouble() / 10;