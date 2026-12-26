import 'package:material_ui/material_ui.dart';

import '../theme/dashboard_theme.dart';

/// Same text style as the search field (a TextField uses bodyLarge), so the
/// filters and the search box read as one row.
TextStyle filterTextStyle(BuildContext context) =>
    (Theme.of(context).textTheme.bodyLarge ?? const TextStyle(fontSize: 16))
        .copyWith(color: DashColors.ink);

/// Outlined box around a filter dropdown, the same height as the search
/// field, so the filters read as controls. [active] (a non-default choice)
/// tints it green.
class FilterBox extends StatelessWidget {
  const FilterBox({
    super.key,
    required this.icon,
    required this.child,
    this.active = false,
  });

  final IconData icon;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 12, right: 8),
      decoration: BoxDecoration(
        color: active ? DashColors.greenTint : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active
              ? DashColors.green
              : DashColors.muted.withValues(alpha: 0.45),
          width: active ? 1.5 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: DashColors.green),
          const SizedBox(width: 8),
          child,
        ],
      ),
    );
  }
}
