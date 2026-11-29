import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';

/// simple line chart for the rating trend, drawn manually so no extra package
class RatingTrendChart extends StatelessWidget {
  const RatingTrendChart({super.key, required this.points, this.height = 140});

  final List<RatingPoint> points;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) {
      return SizedBox(
        height: 60,
        child: Center(
          child: Text(
            'The trend appears after the score has been updated on two different days.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
        ),
      );
    }
    final sorted = [...points]..sort((a, b) => a.date.compareTo(b.date));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: CustomPaint(painter: _TrendPainter(sorted)),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_date(sorted.first.date), style: _axisStyle),
            Text(_date(sorted.last.date), style: _axisStyle),
          ],
        ),
      ],
    );
  }

  static const _axisStyle = TextStyle(fontSize: 11, color: Color(0xFF6B7280));
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static String _date(DateTime d) => '${d.day} ${_months[d.month - 1]}';
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.points);

  final List<RatingPoint> points;

  static const _line = Color(0xFF1F6E5C);
  static const _grid = Color(0xFFE5E7EB);
  static const _label = Color(0xFF9CA3AF);

  @override
  void paint(Canvas canvas, Size size) {
    const left = 26.0;
    final w = size.width - left - 6;
    final h = size.height - 8;

    double y(double score) => 4 + h * (1 - score.clamp(0, 100) / 100);

    // lines at 80 and 60 to show the colour bands
    final gridPaint = Paint()
      ..color = _grid
      ..strokeWidth = 1;
    for (final v in [100.0, 80.0, 60.0, 40.0]) {
      canvas.drawLine(Offset(left, y(v)), Offset(size.width, y(v)), gridPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: v.toStringAsFixed(0),
          style: const TextStyle(fontSize: 10, color: _label),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(0, y(v) - tp.height / 2));
    }

    final t0 = points.first.date.millisecondsSinceEpoch.toDouble();
    final span = (points.last.date.millisecondsSinceEpoch - t0).toDouble();
    double x(DateTime d) =>
        left + (span == 0 ? 0 : w * (d.millisecondsSinceEpoch - t0) / span);

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final p = Offset(x(points[i].date), y(points[i].score));
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = _line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    final dot = Paint()..color = _line;
    for (final pt in points) {
      canvas.drawCircle(Offset(x(pt.date), y(pt.score)), 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => old.points != points;
}