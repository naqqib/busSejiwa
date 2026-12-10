import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';

/// Same colours as the live map: warning / danger / critical.
Color severityColor(Severity s) {
  switch (s) {
    case Severity.warning:
      return Colors.amber.shade700;
    case Severity.danger:
      return Colors.orange.shade800;
    case Severity.critical:
      return Colors.red;
  }
}

class SeverityChip extends StatelessWidget {
  const SeverityChip(this.severity, {super.key});
  final Severity severity;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: severityColor(severity),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        severity.name.toUpperCase(),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
