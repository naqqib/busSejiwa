import 'dart:async';

import 'gps_sample.dart';

/// plays a trace like it's live, for demo without driving
///   TraceReplayer(trace, speedFactor: 20).stream().listen(onSample);
class TraceReplayer {
  TraceReplayer(this.trace, {this.speedFactor = 10})
      : assert(speedFactor > 0, 'speedFactor must be positive');

  final List<GpsSample> trace;

  /// 10 = 10x faster
  final double speedFactor;

  Stream<GpsSample> stream() async* {
    if (trace.isEmpty) return;
    final origin = trace.first.timestamp;
    final liveStart = DateTime.now();
    for (var i = 0; i < trace.length; i++) {
      if (i > 0) {
        final gap = trace[i].timestamp.difference(trace[i - 1].timestamp);
        await Future<void>.delayed(gap * (1 / speedFactor));
      }
      final s = trace[i];
      final elapsed = s.timestamp.difference(origin);
      yield GpsSample(
        timestamp: liveStart.add(elapsed * (1 / speedFactor)),
        lat: s.lat,
        lng: s.lng,
        speedKmh: s.speedKmh,
        accuracyM: s.accuracyM,
        headingDeg: s.headingDeg,
        trueSpeedKmh: s.trueSpeedKmh,
        limitKmh: s.limitKmh,
        highRisk: s.highRisk,
        roadName: s.roadName,
        distanceKm: s.distanceKm,
      );
    }
  }
}