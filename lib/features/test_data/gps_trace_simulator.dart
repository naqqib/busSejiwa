import 'dart:math' as math;

import 'east_west_highway.dart';
import 'gps_sample.dart';

/// how the fake driver drives. safe/moderate/reckless should give green/amber/red
class DriverProfile {
  const DriverProfile({
    required this.name,
    required this.cruiseFactor,
    required this.speedingPer100Km,
    required this.excessMin,
    required this.excessMax,
    required this.episodeMinSec,
    required this.episodeMaxSec,
    required this.curveDiscipline,
    required this.harshPer100Km,
  });

  final String name;

  /// normal speed compared to the limit (0.95 = 5% below)
  final double cruiseFactor;

  /// how many times they speed per 100 km
  final double speedingPer100Km;

  /// how much over the limit when speeding
  final double excessMin;
  final double excessMax;
  final int episodeMinSec;
  final int episodeMaxSec;

  /// 1.0 = slows down for curves, 0.0 = doesnt slow down at all
  final double curveDiscipline;

  /// harsh brake / acceleration per 100 km
  final double harshPer100Km;

  static const safe = DriverProfile(
    name: 'safe',
    cruiseFactor: 0.92,
    speedingPer100Km: 0.3,
    excessMin: 0.05,
    excessMax: 0.12,
    episodeMinSec: 8,
    episodeMaxSec: 20,
    curveDiscipline: 1.0,
    harshPer100Km: 0.3,
  );

  static const moderate = DriverProfile(
    name: 'moderate',
    cruiseFactor: 0.97,
    // speeds sometimes, score around 70 (yellow)
    speedingPer100Km: 7.0,
    excessMin: 0.10,
    excessMax: 0.25,
    episodeMinSec: 60,
    episodeMaxSec: 180,
    curveDiscipline: 0.95,
    harshPer100Km: 1.5,
  );

  static const reckless = DriverProfile(
    name: 'reckless',
    cruiseFactor: 1.0,
    // speeds a lot, score around 40 (red)
    speedingPer100Km: 15.0,
    excessMin: 0.20,
    excessMax: 0.45,
    episodeMinSec: 60,
    episodeMaxSec: 180,
    curveDiscipline: 0.7,
    harshPer100Km: 3.0,
  );

  static const all = [safe, moderate, reckless];
}

/// makes a fake gps trace (1 reading per second) for a bus on the route.
/// also adds noise and some bad signal parts like a real phone.
/// same seed = same trace every time
class GpsTraceSimulator {
  GpsTraceSimulator({
    required this.route,
    required this.profile,
    required this.start,
    this.seed = 1,
    this.sampleInterval = const Duration(seconds: 1),
    this.poorSignalPer100Km = 2,
    this.forcePoorGps = false,
  });

  final SimRoute route;
  final DriverProfile profile;
  final DateTime start;
  final int seed;
  final Duration sampleInterval;

  /// how many bad signal parts per 100 km
  final double poorSignalPer100Km;

  /// make the whole trip bad gps, to test it gets skipped
  final bool forcePoorGps;

  static const _lookAheadKm = 0.4;
  static const _accelKmhPerSec = 3.6; // ~1.0 m/s^2
  static const _brakeKmhPerSec = 5.4; // ~1.5 m/s^2
  static const _harshKmhPerSec = 13.0; // strong enough to count as harsh
  static const _maxTicks = 6 * 60 * 60; // stop after 6 hours just in case

  List<GpsSample> generate() {
    final rnd = math.Random(seed);
    double uniform(double a, double b) => a + rnd.nextDouble() * (b - a);
    double gaussian() {
      final u1 = math.max(rnd.nextDouble(), 1e-12);
      final u2 = rnd.nextDouble();
      return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
    }

    final dt = sampleInterval.inMilliseconds / 1000.0;
    final total = route.lengthKm;
    final samples = <GpsSample>[];

    var km = 0.0;
    var v = 0.0; // true speed km/h
    var t = start;
    var episodeLeft = 0.0, episodeExcess = 0.0;
    var harshLeft = 0.0, harshSign = -1.0;
    var poorLeft = forcePoorGps ? double.infinity : 0.0;

    double targetFor(RouteWaypoint leg, {required bool inEpisode}) {
      if (inEpisode) return leg.limitKmh * (1 + episodeExcess);
      var target = leg.limitKmh * profile.cruiseFactor;
      if (leg.highRisk) {
        // bad drivers dont slow down enough for curves
        target += (1 - profile.curveDiscipline) * (80 - leg.limitKmh) * 1.2;
      }
      return target;
    }

    for (var tick = 0; tick < _maxTicks; tick++) {
      final leg = route.legAt(km);
      final kmStep = v * dt / 3600;

      // random speeding / harsh / bad signal
      if (episodeLeft <= 0 && rnd.nextDouble() < profile.speedingPer100Km * kmStep / 100) {
        episodeLeft = uniform(profile.episodeMinSec.toDouble(), profile.episodeMaxSec.toDouble());
        episodeExcess = uniform(profile.excessMin, profile.excessMax);
      }
      if (harshLeft <= 0 && v > 30 && rnd.nextDouble() < profile.harshPer100Km * kmStep / 100) {
        harshLeft = 2;
        harshSign = rnd.nextBool() ? -1.0 : 1.0;
      }
      if (poorLeft <= 0 && rnd.nextDouble() < poorSignalPer100Km * kmStep / 100) {
        poorLeft = uniform(5, 20);
      }

      // look a bit ahead so we slow down before curves and at the end
      final inEpisode = episodeLeft > 0;
      var target = targetFor(leg, inEpisode: inEpisode);
      final ahead = route.legAt(math.min(total, km + _lookAheadKm));
      if (!identical(ahead, leg)) {
        final aheadTarget = targetFor(ahead, inEpisode: inEpisode);
        if (aheadTarget < target && profile.curveDiscipline > 0.5) target = aheadTarget;
      }
      final remainingKm = total - km;
      if (remainingKm <= 0) {
        target = 0;
      } else if (remainingKm < 0.5) {
        // slow down near the end but keep moving
        target = math.min(target, math.max(8.0, remainingKm / 0.5 * 40));
      }

      // speed up or slow down
      if (harshLeft > 0) {
        v += harshSign * _harshKmhPerSec * dt;
        harshLeft -= dt;
      } else if (v < target) {
        v = math.min(target, v + _accelKmhPerSec * dt);
      } else {
        v = math.max(target, v - _brakeKmhPerSec * dt);
      }
      v = v.clamp(0.0, 120.0).toDouble(); // a real bus wont go faster than this
      if (episodeLeft > 0) episodeLeft -= dt;

      km = math.min(total, km + v * dt / 3600);

      // what the phone gives
      final poor = poorLeft > 0;
      if (poor) poorLeft -= dt;
      final accuracy = poor ? uniform(40, 80) : uniform(4, 10);
      final pos = route.positionAt(km);
      const mPerDegLat = 111320.0;
      final mPerDegLng = mPerDegLat * math.cos(pos.lat * math.pi / 180);
      final jitter = accuracy / 2;
      final reported = math.max(0.0, v + gaussian() * (poor ? 4.0 : 1.0));

      t = t.add(sampleInterval);
      samples.add(GpsSample(
        timestamp: t,
        lat: pos.lat + gaussian() * jitter / mPerDegLat,
        lng: pos.lng + gaussian() * jitter / mPerDegLng,
        speedKmh: reported,
        accuracyM: accuracy,
        headingDeg: pos.heading,
        trueSpeedKmh: v,
        limitKmh: leg.limitKmh,
        highRisk: leg.highRisk,
        roadName: leg.roadName,
        distanceKm: km,
      ));

      if (km >= total && v <= 0.5) break;
    }
    return samples;
  }
}