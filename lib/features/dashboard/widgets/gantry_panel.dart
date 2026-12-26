import 'package:material_ui/material_ui.dart';

import '../theme/dashboard_theme.dart';

/// One figure on the green header, drawn like a panel on an expressway
/// gantry sign: white border, big number, short label. [alert] switches the
/// panel to the centre-line yellow when something needs checking.
class GantryPanel extends StatelessWidget {
  const GantryPanel({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.alert = false,
    this.hint,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool alert;

  /// small grey line under the label that says what the number means
  final String? hint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = alert ? DashColors.yellow : Colors.white;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minWidth: 168),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: alert ? DashColors.yellow : Colors.white.withValues(alpha: 0.55),
              width: 1.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: accent, size: 26),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: dashDisplay(
                      size: 26,
                      weight: FontWeight.w800,
                      color: accent,
                    ).copyWith(height: 1.0),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.95),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (hint != null)
                    Text(
                      hint!,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}