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
    this.notRated = false,
    this.stats = const [],
    this.rules = const [],
  });

  final double score;
  final ScoreBand band;
  final String summary;

  /// bullet points
  final List<String> highlights;

  /// biggest penalty first
  final List<ExplanationItem> items;
  final bool isProvisional;

  /// no passenger has recorded a trip on this bus yet
  final bool notRated;

  /// big numbers for the "at a glance" tiles
  final List<GlanceStat> stats;

  /// short rule chips, e.g. "Limit 80 km/h"
  final List<String> rules;

  static const _titles = {
    PenaltyKey.frequency: 'How often',
    PenaltyKey.duration: 'How long',
    PenaltyKey.magnitude: 'How fast',
  };

  static const _descriptions = {
    PenaltyKey.frequency: 'How often the bus went above the road speed limit.',
    PenaltyKey.duration: 'How long the bus stayed above the limit each time.',
    PenaltyKey.magnitude: 'Extra points lost when the bus went far above the limit.',
  };

  static String titleFor(String key) => _titles[key] ?? key;

  /// from a fresh calculation (has more details)
  factory ScoreExplanation.fromResult(RatingResult r,
      [RatingConfig config = RatingConfig.standard]) {
    String detailFor(PenaltyDetail d) {
      final rate = d.ratePer100Km;
      switch (d.key) {
        case PenaltyKey.frequency:
          return '${_fmt(rate)} per 100 km';
        case PenaltyKey.duration:
          return '${_fmt(rate)} min per 100 km';
        case PenaltyKey.magnitude:
          return '${_fmt(rate)} pts per 100 km';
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
              detail: (d.isCapped ? 'Max reached · ' : '') + detailFor(d),
            ))
        .toList();

    final highlights = <String>[
      '${r.violationsLast30Days} speeding '
          '${r.violationsLast30Days == 1 ? 'event' : 'events'} counted in the last 30 days',
      if (config.fixedLimitKmh != null)
        'Speeding means going over ${config.fixedLimitKmh!.toStringAsFixed(0)} km/h, '
            'and only counts after ${config.graceNormalSec} seconds'
      else
        'Each road has its own limit (90 expressway, 80 main road, 60 town). '
            'Short speeding is forgiven: ${config.graceExpresswaySec ~/ 60} min on '
            'expressways, ${config.graceMainRoadSec ~/ 60} min on main roads, '
            '${config.graceStateRoadSec ~/ 60} min on state roads, '
            '${config.graceNormalSec} s in town',
      'Based on ${r.tripsCounted} ${r.tripsCounted == 1 ? 'trip' : 'trips'} '
          '(${r.distanceKm.toStringAsFixed(0)} km) in the last ${config.windowDays} days',
      if (r.tripsExcluded > 0)
        '${r.tripsExcluded} ${r.tripsExcluded == 1 ? 'trip was' : 'trips were'} '
            'left out (poor GPS signal or too short)',
      'Recent trips count more: an event loses half its weight every '
          '${config.halfLifeDays.toStringAsFixed(0)} days',
    ];

    final stats = [
      GlanceStat('${r.violationsLast30Days}', 'speeding', '30 days'),
      GlanceStat('${r.tripsCounted}', r.tripsCounted == 1 ? 'ride' : 'rides', '${config.windowDays} days'),
      GlanceStat('${r.distanceKm.toStringAsFixed(0)} km', 'checked', '${config.windowDays} days'),
    ];
    final rules = _rules(config,
        excluded: r.tripsExcluded > 0 ? '${r.tripsExcluded} bad-GPS trips skipped' : null);

    if (r.notRated) {
      return ScoreExplanation(
        score: r.score,
        band: ScoreBand.good,
        summary: 'No rides recorded on this bus yet.',
        highlights: const [
          'Turn on Live Speed when you ride it to help rate it',
        ],
        items: const [],
        isProvisional: true,
        notRated: true,
      );
    }
    return ScoreExplanation._build(
      score: r.score,
      items: items,
      highlights: highlights,
      isProvisional: r.isProvisional,
      tripsCounted: r.tripsCounted,
      stats: stats,
      rules: rules,
    );
  }

  /// the rules as short chips
  static List<String> _rules(RatingConfig config, {String? excluded}) => [
        if (config.fixedLimitKmh != null)
          'Limit ${config.fixedLimitKmh!.toStringAsFixed(0)} km/h'
        else
          'Limit by road type',
        if (config.fixedLimitKmh != null)
          'Counts after ${config.graceNormalSec} s'
        else
          'Counts after ${config.graceNormalSec} s – ${config.graceExpresswaySec ~/ 60} min',
        'Last ${config.windowDays} days',
        'Half weight every ${config.halfLifeDays.toStringAsFixed(0)} days',
        if (excluded != null) excluded,
      ];

  /// from the saved rating only
  factory ScoreExplanation.fromRating(Rating rating,
      [RatingConfig config = RatingConfig.standard]) {
    final caps = {
      PenaltyKey.frequency: config.frequencyCap,
      PenaltyKey.duration: config.durationCap,
      PenaltyKey.magnitude: config.magnitudeCap,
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
      stats: [
        GlanceStat('${rating.violationsLast30Days}', 'speeding', '30 days'),
        GlanceStat('${rating.tripsCounted}',
            rating.tripsCounted == 1 ? 'ride' : 'rides', '${config.windowDays} days'),
      ],
      rules: _rules(config),
    );
  }

  factory ScoreExplanation._build({
    required double score,
    required List<ExplanationItem> items,
    required List<String> highlights,
    required bool isProvisional,
    required int tripsCounted,
    List<GlanceStat> stats = const [],
    List<String> rules = const [],
  }) {
    items.sort((a, b) => b.points.compareTo(a.points));
    final band = ScoreBand.of(score);
    final top = items.where((i) => i.points >= 0.5).toList();

    const reason = {
      PenaltyKey.frequency: 'speeding often',
      PenaltyKey.duration: 'speeding for long',
      PenaltyKey.magnitude: 'going very fast',
    };
    String summary;
    if (top.isEmpty) {
      summary = 'No speeding problems recorded.';
    } else if (top.length == 1) {
      summary = 'Main reason: ${reason[top.first.key] ?? top.first.title}.';
    } else {
      summary = 'Main reasons: ${reason[top[0].key] ?? top[0].title} and '
          '${reason[top[1].key] ?? top[1].title}.';
    }
    if (isProvisional) {
      summary = 'Provisional (only $tripsCounted of '
          '${Rating.minTripsForRating} rides). $summary';
    }

    return ScoreExplanation(
      score: score,
      band: band,
      summary: summary,
      highlights: highlights,
      items: items,
      isProvisional: isProvisional,
      stats: stats,
      rules: rules,
    );
  }
}

/// one big number tile, e.g. "10" / "rides" / "45 days"
class GlanceStat {
  const GlanceStat(this.value, this.label, this.period);

  final String value;
  final String label;
  final String period;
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