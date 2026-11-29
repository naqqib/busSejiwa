/// all the numbers for the bus rating are kept here
/// so if we want to tune the score we only change this file
/// (also explained in docs/rating_algorithm.md)
class RatingConfig {
  const RatingConfig({
    this.baseScore = 100,
    this.halfLifeDays = 30,
    this.windowDays = 90,
    this.minExposureKm = 100,
    this.maxGpsAccuracyM = 30,
    this.minTripDuration = const Duration(minutes: 5),
    this.minTripDistanceKm = 2,
    this.frequencyWeight = 3,
    this.frequencyCap = 25,
    this.durationWeight = 1,
    this.durationCap = 25,
    this.magnitudeWeight = 0.5,
    this.magnitudeCap = 20,
    this.harshWeight = 2,
    this.harshCap = 10,
    this.highRiskWeight = 3,
    this.highRiskCap = 20,
  });

  /// every bus starts with this score
  final double baseScore;

  /// half life for time decay, after 30 days an event only counts half
  /// weight = 0.5 ^ (ageDays / halfLifeDays)
  final double halfLifeDays;

  /// anything older than this we just ignore
  final int windowDays;

  /// minimum km when dividing per 100 km, so 1 short trip with 1 violation
  /// doesnt give a crazy high rate
  final double minExposureKm;

  // trips with bad gps or too short are not counted
  final double maxGpsAccuracyM;
  final Duration minTripDuration;
  final double minTripDistanceKm;

  // penalty weights, everything is per 100 km and each one has a max (cap)
  // all the caps add up to 100

  /// points per speeding event (per 100 km)
  final double frequencyWeight;
  final double frequencyCap;

  /// points per minute over the limit (per 100 km)
  final double durationWeight;
  final double durationCap;

  /// we square the excess so 1 really bad event (like gerik, 114.7 km/h on
  /// a 60 curve) counts way more than a few small ones at 10% over
  final double magnitudeWeight;
  final double magnitudeCap;

  /// points per harsh brake / acceleration (per 100 km)
  final double harshWeight;
  final double harshCap;

  /// points per speeding event on curves or hills (per 100 km)
  final double highRiskWeight;
  final double highRiskCap;

  double get totalCap =>
      frequencyCap + durationCap + magnitudeCap + harshCap + highRiskCap;

  static const RatingConfig standard = RatingConfig();
}

/// keys used in Rating.penalties, dont rename these, firestore uses them
class PenaltyKey {
  static const frequency = 'frequency';
  static const duration = 'duration';
  static const magnitude = 'magnitude';
  static const harshEvents = 'harshEvents';
  static const highRiskZone = 'highRiskZone';

  static const all = [frequency, duration, magnitude, harshEvents, highRiskZone];
}