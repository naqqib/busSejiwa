import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../theme/dashboard_theme.dart';

/// Same colours as the live map: warning / danger / critical.
Color severityColor(Severity s) {
  switch (s) {
    case Severity.warning:
      return DashColors.amber;
    case Severity.danger:
      return DashColors.orange;
    case Severity.critical:
      return DashColors.red;
  }
}

String severityLabel(Severity s) {
  switch (s) {
    case Severity.warning:
      return 'Warning';
    case Severity.danger:
      return 'Danger';
    case Severity.critical:
      return 'Critical';
  }
}

/// Soft pill with a dot, e.g. "• Danger".
class SeverityChip extends StatelessWidget {
  const SeverityChip(this.severity, {super.key});
  final Severity severity;

  @override
  Widget build(BuildContext context) {
    final c = severityColor(severity);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(radius: 3.5, backgroundColor: c),
          const SizedBox(width: 6),
          Text(
            severityLabel(severity),
            style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}