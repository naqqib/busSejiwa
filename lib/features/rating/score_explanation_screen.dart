import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import '../../core/utils/app_transitions.dart';
import 'rating_service.dart';
import 'score_explanation.dart';

/// "why this score?" page, opened from bus profile.
/// recalculates when opened. if it fails we just show the saved rating
class ScoreExplanationScreen extends StatefulWidget {
  const ScoreExplanationScreen({super.key, required this.bus});

  final Bus bus;

  @override
  State<ScoreExplanationScreen> createState() => _ScoreExplanationScreenState();
}

class _ScoreExplanationScreenState extends State<ScoreExplanationScreen> {
  static const _dark = Color(0xFF0B2E26);
  static const _primary = Color(0xFF1F6E5C);

  late Future<_LoadResult> _future = _load();

  Future<_LoadResult> _load() async {
    final db = FirestoreService();
    try {
      final result = await RatingService(db: db).refreshRating(widget.bus.id);
      final stored = await db.getRating(widget.bus.id);
      return _LoadResult(ScoreExplanation.fromResult(result), stored?.trend ?? const []);
    } catch (e) {
      final stored = await db.getRating(widget.bus.id);
      if (stored == null) rethrow;
      return _LoadResult(ScoreExplanation.fromRating(stored), stored.trend,
          stale: true);
    }
  }

  Color _bandColor(ScoreBand b) {
    switch (b) {
      case ScoreBand.good:
        return const Color(0xFF10B981);
      case ScoreBand.moderate:
        return const Color(0xFFF59E0B);
      case ScoreBand.caution:
        return const Color(0xFFEF4444);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4FBF8),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF4FBF8),
        foregroundColor: _dark,
        elevation: 0,
        title: Text(
          'Safety score · ${widget.bus.plateNumber}',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
      ),
      body: FutureBuilder<_LoadResult>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(color: _primary));
          }
          if (snap.hasError || snap.data == null) {
            return _message(
              icon: Icons.info_outline_rounded,
              text: 'No safety rating is available for this bus yet.',
            );
          }
          final data = snap.data!;
          final ex = data.explanation;

          // no trips recorded yet, so show a message instead of a score
          if (ex.notRated) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                StaggeredEntrance(index: 0, child: _notRatedCard(ex)),
              ],
            );
          }

          final accent = _bandColor(ex.band);

          return RefreshIndicator(
            color: _primary,
            onRefresh: () async {
              setState(() {
                _future = _load();
              });
              await _future;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                StaggeredEntrance(index: 0, child: _scoreCard(ex, accent, data.stale)),
                const SizedBox(height: 16),
                StaggeredEntrance(index: 1, child: _highlightsCard(ex)),
                const SizedBox(height: 16),
                StaggeredEntrance(index: 2, child: _breakdownCard(ex)),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _scoreCard(ScoreExplanation ex, Color accent, bool stale) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                ex.score.toStringAsFixed(1),
                style: TextStyle(
                    fontSize: 42, fontWeight: FontWeight.w900, color: accent),
              ),
              const SizedBox(width: 4),
              Text('/ 100',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade500)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(ex.band.label,
                    style: TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700, color: accent)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(ex.summary,
              style: const TextStyle(fontSize: 13.5, height: 1.4, color: _dark)),
          if (stale) ...[
            const SizedBox(height: 8),
            Text('Showing the last saved score (could not recalculate now).',
                style: TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    color: Colors.grey.shade600)),
          ],
        ],
      ),
    );
  }

  Widget _notRatedCard(ScoreExplanation ex) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.hourglass_empty_rounded,
                    color: Color(0xFF475569)),
              ),
              const SizedBox(width: 12),
              const Text(
                'Not rated yet',
                style: TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w900, color: _dark),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(ex.summary,
              style: const TextStyle(fontSize: 13.5, height: 1.4, color: _dark)),
          const SizedBox(height: 10),
          for (final h in ex.highlights)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.info_outline_rounded,
                        size: 16, color: _primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(h,
                        style: const TextStyle(
                            fontSize: 13, height: 1.35, color: _dark)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _highlightsCard(ScoreExplanation ex) {
    return _card(
      title: 'At a glance',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // big number tiles
          Row(
            children: [
              for (var i = 0; i < ex.stats.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: _statTile(ex.stats[i])),
              ],
            ],
          ),
          const SizedBox(height: 12),
          // short rule chips
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final r in ex.rules) _ruleChip(r)],
          ),
        ],
      ),
    );
  }

  Widget _statTile(GlanceStat s) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF4FBF8),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              s.value,
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w900, color: _dark),
            ),
          ),
          const SizedBox(height: 2),
          Text(s.label,
              style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w700, color: _primary)),
          Text(s.period,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
        ],
      ),
    );
  }

  Widget _ruleChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: _primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(text,
          style: const TextStyle(
              fontSize: 11.5, fontWeight: FontWeight.w600, color: _primary)),
    );
  }

  Widget _breakdownCard(ScoreExplanation ex) {
    return _card(
      title: 'Where points were lost',
      child: Column(
        children: [
          for (final item in ex.items) ...[
            _PenaltyRow(item: item),
            if (item != ex.items.last) const Divider(height: 22),
          ],
        ],
      ),
    );
  }

  Widget _message({required IconData icon, required String text}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: _primary),
              const SizedBox(height: 12),
              Text(text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _dark, fontSize: 14)),
            ],
          ),
        ),
      );

  Widget _card({String? title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: _dark.withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(title,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w800, color: _dark)),
            const SizedBox(height: 12),
          ],
          child,
        ],
      ),
    );
  }
}

class _PenaltyRow extends StatelessWidget {
  const _PenaltyRow({required this.item});

  final ExplanationItem item;

  @override
  Widget build(BuildContext context) {
    final color = item.share >= 0.6
        ? const Color(0xFFEF4444)
        : item.share >= 0.25
            ? const Color(0xFFF59E0B)
            : const Color(0xFF10B981);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(item.title,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0B2E26))),
            ),
            Text(
              item.points < 0.05 ? '0' : '−${item.points.toStringAsFixed(1)}',
              style: TextStyle(fontWeight: FontWeight.w800, color: color),
            ),
            Text(' / ${item.cap.toStringAsFixed(0)}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: item.share,
            minHeight: 6,
            backgroundColor: Colors.grey.shade200,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _LoadResult {
  _LoadResult(this.explanation, this.trend, {this.stale = false});

  final ScoreExplanation explanation;
  final List<RatingPoint> trend;
  final bool stale;
}