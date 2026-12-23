import 'package:material_ui/material_ui.dart';

import '../theme/dashboard_theme.dart';

/// The red-ring speed-limit sign drivers see on the road. Used wherever the
/// dashboard shows the posted limit of a violation.
class SpeedLimitSign extends StatelessWidget {
  const SpeedLimitSign({super.key, required this.limit, this.size = 36});

  final int limit;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Speed limit $limit kilometres per hour',
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: DashColors.red, width: size * 0.13),
        ),
        child: Text(
          '$limit',
          style: dashDisplay(
            size: size * (limit >= 100 ? 0.30 : 0.38),
            weight: FontWeight.w800,
            color: DashColors.ink,
          ),
        ),
      ),
    );
  }
}
