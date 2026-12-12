import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import 'rating_config.dart';

/// warning / danger / critical label
///   over limit  -> warning
///   20%+ over   -> danger   (e.g. 96+ on 80)
///   50%+ over   -> critical (e.g. 120+ on 80)
class SpeedSeverity {
  SpeedSeverity._();

  static Severity of(double speedKmh,
      {double? limitKmh, RatingConfig config = RatingConfig.standard}) {
    final limit = config.limitFrom(limitKmh ?? 0);
    final excess = limit <= 0 ? 0.0 : (speedKmh - limit) / limit * 100;
    if (excess >= config.dangerPercent) return Severity.critical;
    if (excess >= config.fastPercent) return Severity.danger;
    return Severity.warning;
  }

  static String label(Severity s) {
    switch (s) {
      case Severity.warning:
        return 'Warning';
      case Severity.danger:
        return 'Danger';
      case Severity.critical:
        return 'Critical';
    }
  }

  static Color color(Severity s) {
    switch (s) {
      case Severity.warning:
        return const Color(0xFFF59E0B); // amber
      case Severity.danger:
        return const Color(0xFFF97316); // orange
      case Severity.critical:
        return const Color(0xFFEF4444); // red
    }
  }

  /// limit to show next to the speed
  static double limitShown(double savedLimit,
          {RatingConfig config = RatingConfig.standard}) =>
      config.limitFrom(savedLimit);
}