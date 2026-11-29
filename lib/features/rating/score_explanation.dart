import '../../core/models/models.dart';
import 'rating_config.dart';
import 'rating_engine.dart';

/// one row in the breakdown
class ExplanationItem {
  const ExplanationItem({
    required this.key,
    required this.title,
    required this.description,
    required this.points,
    required this.cap,
    this.detail,
  });

  final String key;
  final String title;

  /// short explanation for passengers
  final String description;
  final double points;
  final double cap;

  /// extra numbers, only when we calculate fresh
  final String? detail;

  /// 0 to 1, for the progress bar
  double get share => cap == 0 ? 0 : (points / cap).clamp(0.0, 1.0).toDouble();
}

/// changes the rating into simple sentences for passengers
/// e.g. "12 speeding events logged in the last 30 days"
class ScoreExplanation {
  const ScoreExplanation({
    required this.score,
    required this.band,
    required this.summary,
    required this.highlights,
    required this.items,
    required this.isProvisional,
  });

  final double score;
  final ScoreBand band;
  final String summary;

  /// bullet points
  final List<String> highlights;

  /// biggest penalty first
  final List<ExplanationItem> items;
  final bool isProvisional;

  static const _titles = {
    PenaltyKey.frequency: 'Speeding frequency',
    PenaltyKey.duration: 'Time spent speeding',
    PenaltyKey.magnitude: 'How far over the limit',
    PenaltyKey.harshEvents: 'Harsh braking / acceleration',
    PenaltyKey.highRiskZone: 'Speeding in high-risk zones',
  };

  static const _descriptions = {
    PenaltyKey.frequency: 'How often the bus went above the road speed limit.',
    PenaltyKey.duration: 'How long the bus stayed above the limit each time.',
    PenaltyKey.magnitude: 'How many percent above the limit the bus was driven.',
    PenaltyKey.harshEvents: 'Sudden braking or acceleration detected on trips.',
    PenaltyKey.highRiskZone:
        'Speeding on sharp curves, hilly stretches and other dangerous sections.',
  };

  static String titleFor(String key) => _titles[key] ?? key;

  /// from a fresh calculation (has more details)
  factory ScoreExplanation.fromResult(RatingResult r,
      [RatingConfig config = RatingConfig.standard]) {
    String detailFor(PenaltyDetail d) {
      final rate = d.ratePer100Km;
      switch (d.key) {
        case PenaltyKey.frequency:
          return '${_fmt(rate)} speeding events per 100 km';
        case PenaltyKey.duration:
          return '${_fmt(rate)} minutes above the limit per 100 km';
        case PenaltyKey.magnitude:
          return 'Excess-speed index ${_fmt(rate)} per 100 km '
              '(one event at 30% over = 9, at 10% over = 1)';
        case PenaltyKey.harshEvents:
          return '${_fmt(rate)} harsh events per 100 km';
        case PenaltyKey.highRiskZone:
          return '${_fmt(rate)} high-risk-zone events per 100 km';
      }
      return _fmt(rate);
    }

    final items = r.details.values
        .map((d) => ExplanationItem(
              key: d.key,
              title: titleFor(d.key),
              description: _descriptions[d.key] ?? '',
              points: d.points,
              cap: d.cap,
              detail: (d.isCapped ? 'Maximum penalty reached. ' : '') + detailFor(d),
            ))
        .toList();

    final highlights = <String>[
      '${r.violationsLast30Days} speeding '
          '${r.violationsLast30Days == 1 ? 'event' : 'events'} logged in the last 30 days',
      'Based on ${r.tripsCounted} ${r.tripsCounted == 1 ? 'trip' : 'trips'} '
          '(${r.distanceKm.toStringAsFixed(0)} km) in the last ${config.windowDays} days',
      if (r.tripsExcluded > 0)
        '${r.tripsExcluded} ${r.tripsExcluded == 1 ? 'trip was' : 'trips were'} '
            'left out (poor GPS signal or too short)',
      'Recent trips count more: an event loses half its weight every '
          '${config.halfLifeDays.toStringAsFixed(0)} days',
    ];

    return ScoreExplanation._build(
      score: r.score,
      items: items,
      highlights: highlights,
      isProvisional: r.isProvisional,
      tripsCounted: r.tripsCounted,
    );
  }

  /// from the saved rating only
  factory ScoreExplanation.fromRating(Rating rating,
      [RatingConfig config = RatingConfig.standard]) {
    final caps = {
      PenaltyKey.frequency: config.frequencyCap,
      PenaltyKey.duration: config.durationCap,
      PenaltyKey.magnitude: config.magnitudeCap,
      PenaltyKey.harshEvents: config.harshCap,
      PenaltyKey.highRiskZone: config.highRiskCap,
    };
    final items = PenaltyKey.all
        .map((k) => ExplanationItem(
              key: k,
              title: titleFor(k),
              description: _descriptions[k] ?? '',
              points: rating.penalties[k] ?? 0,
              cap: caps[k]!,
            ))
        .toList();
    return ScoreExplanation._build(
      score: rating.score,
      items: items,
      highlights: [
        '${rating.violationsLast30Days} speeding '
            '${rating.violationsLast30Days == 1 ? 'event' : 'events'} logged in the last 30 days',
        'Based on ${rating.tripsCounted} '
            '${rating.tripsCounted == 1 ? 'trip' : 'trips'}',
      ],
      isProvisional: rating.isProvisional,
      tripsCounted: rating.tripsCounted,
    );
  }

  factory ScoreExplanation._build({
    required double score,
    required List<ExplanationItem> items,
    required List<String> highlights,
    required bool isProvisional,
    required int tripsCounted,
  }) {
    items.sort((a, b) => b.points.compareTo(a.points));
    final band = ScoreBand.of(score);
    final top = items.where((i) => i.points >= 0.5).toList();

    String summary;
    if (top.isEmpty) {
      summary = 'No meaningful speeding has been recorded for this bus.';
    } else if (top.length == 1) {
      summary = 'Most of the lost points come from '
          '${top.first.title.toLowerCase()}.';
    } else {
      summary = 'Most of the lost points come from '
          '${top[0].title.toLowerCase()} and ${top[1].title.toLowerCase()}.';
    }
    if (isProvisional) {
      summary = 'Provisional: only $tripsCounted of '
          '${Rating.minTripsForRating} trips needed so far. $summary';
    }

    return ScoreExplanation(
      score: score,
      band: band,
      summary: summary,
      highlights: highlights,
      items: items,
      isProvisional: isProvisional,
    );
  }
}

/// same colours as bus profile: green / amber / red
enum ScoreBand {
  good('Good Safety Record'),
  moderate('Moderate Risk'),
  caution('Needs Caution');

  const ScoreBand(this.label);
  final String label;

  static ScoreBand of(double score) {
    if (score >= 80) return ScoreBand.good;
    if (score >= 60) return ScoreBand.moderate;
    return ScoreBand.caution;
  }
}

String _fmt(double x) => x >= 10 ? x.toStringAsFixed(0) : x.toStringAsFixed(1);