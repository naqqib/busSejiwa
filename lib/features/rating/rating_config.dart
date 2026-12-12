/// all the numbers for the bus rating are here
/// want to tune the score? only change this file
///
/// score only looks at speed: how often, how long, how far over the limit
class RatingConfig {
  const RatingConfig({
    this.baseScore = 100,
    this.halfLifeDays = 15,
    this.windowDays = 45,
    this.minExposureKm = 100,
    this.maxGpsAccuracyM = 30,
    this.minTripDuration = const Duration(minutes: 5),
    this.minTripDistanceKm = 2,
    this.fixedLimitKmh,
    this.fallbackLimitKmh = 60,
    this.graceExpresswaySec = 180,
    this.graceMainRoadSec = 120,
    this.graceStateRoadSec = 60,
    this.graceNormalSec = 30,
    this.harshFlagWindow = const Duration(hours: 24),
    this.harshFlagCount = 5,
    this.frequencyWeight = 3,
    this.frequencyCap = 40,
    this.durationWeight = 0.5,
    this.durationCap = 30,
    this.fastPercent = 20,
    this.fastPoints = 3,
    this.dangerPercent = 50,
    this.dangerPoints = 10,
    this.magnitudeCap = 30,
  });

  /// every bus starts with this score
  final double baseScore;

  /// half life for time decay, after 15 days an event only counts half
  /// weight = 0.5 ^ (ageDays / halfLifeDays)
  final double halfLifeDays;

  /// anything older than this (45 days = 1.5 months) we just ignore
  final int windowDays;

  /// minimum km when dividing per 100 km, so 1 short trip with 1 violation
  /// doesnt give a crazy high rate
  final double minExposureKm;

  // trips with bad gps or too short are not counted
  final double maxGpsAccuracyM;
  final Duration minTripDuration;
  final double minTripDistanceKm;

  /// null = use each road's own limit (saved by speed alert)
  /// put a number like 80 if you want one limit for all roads
  final double? fixedLimitKmh;

  /// if a violation has no limit saved (old data / road not found), use 60
  final double fallbackLimitKmh;

  /// which limit to check against
  double limitFrom(double savedLimitKmh) =>
      fixedLimitKmh ?? (savedLimitKmh > 0 ? savedLimitKmh : fallbackLimitKmh);

  // short speeding (like overtaking) is ok, it only counts after:
  //   expressway          3 min
  //   trunk / primary     2 min
  //   secondary           1 min
  //   other roads         30 s
  // 50%+ over counts straight away
  final int graceExpresswaySec;
  final int graceMainRoadSec;
  final int graceStateRoadSec;
  final int graceNormalSec;

  // harsh braking and curves dont take points (phone gps not accurate enough)
  // we just flag the bus for admin if it has 5+ harsh events in 24 hours
  final Duration harshFlagWindow;
  final int harshFlagCount;

  // points lost, everything is per 100 km and each one has a max (cap)
  // all the caps add up to 100

  /// points per speeding event (per 100 km)
  final double frequencyWeight;
  final double frequencyCap;

  /// points per minute over the limit (per 100 km)
  final double durationWeight;
  final double durationCap;

  /// 20%+ over the limit = 3 extra points (96+ on an 80 road)
  final double fastPercent;
  final double fastPoints;

  /// 50%+ over the limit = 10 extra points (120+ on an 80 road)
  /// gerik crash was 114.7 km/h on a 60 road, around 90% over
  final double dangerPercent;
  final double dangerPoints;
  final double magnitudeCap;

  double get totalCap => frequencyCap + durationCap + magnitudeCap;

  static const RatingConfig standard = RatingConfig();
}

/// keys used in Rating.penalties, dont rename these, firestore uses them
class PenaltyKey {
  static const frequency = 'frequency';
  static const duration = 'duration';
  static const magnitude = 'magnitude';

  static const all = [frequency, duration, magnitude];
}