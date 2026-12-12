import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/utils/app_transitions.dart';

import '../../core/services/firestore_service.dart';

import 'package:qr_flutter/qr_flutter.dart';

import '../rating/score_explanation_screen.dart'; // Naqqib import for the score explanation screen
import '../rating/speed_severity.dart'; // naqqib: violation labels
import '../rating/time_ago.dart'; // naqqib: "2 hours ago"
import '../speed_alert/active_bus_session_controller.dart';
import '../speed_alert/open_live_speed_button.dart';

/// Displays the details, live safety rating, and recent violations of a bus.
class BusProfileScreen extends StatefulWidget {
  const BusProfileScreen({super.key, required this.bus});

  final Bus bus;

  @override
  State<BusProfileScreen> createState() => _BusProfileScreenState();
}

class _BusProfileScreenState extends State<BusProfileScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ActiveBusSessionController.instance.setActiveBus(widget.bus);
    });
  }

  /// Picks a safety status color based on the 0–100 score.
  Color _scoreColor(double score) {
    if (score >= 80) return const Color(0xFF10B981); // Safe Emerald
    if (score >= 60) return const Color(0xFFF59E0B); // Caution Amber
    return const Color(0xFFEF4444); // High-Risk Red
  }

  String _scoreLabel(double score) {
    if (score >= 80) return 'Good Safety Record';
    if (score >= 60) return 'Moderate Risk';
    return 'Needs Caution';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4FBF8),
      body: Column(
        children: [
          // 1. Dark Emerald Safety Header
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF1F6E5C), Color(0xFF0B2E26)],
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(
                            Icons.arrow_back,
                            color: Colors.white,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Show Bus QR',
                          icon: const Icon(
                            Icons.qr_code_2_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () => _showBusQrModal(context),
                        ),
                      ],
                    ),

                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Stylized Malaysian Plate Badge
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              widget.bus.plateNumber,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                                color: Color(0xFF0B2E26),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            widget.bus.operatorName,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Icon(
                                Icons.route_rounded,
                                size: 15,
                                color: Color(0xFF6EE7B7),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  widget.bus.route,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 2. Scrollable Body: Live Rating + Bus Details + Recent Violations
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                StaggeredEntrance(index: 0, child: _buildRatingSection(widget.bus.id)),
                const SizedBox(height: 18),
                if (widget.bus.lastSpeedKmh != null) ...[
                  StaggeredEntrance(
                    index: 1,
                    child: _LiveTelemetryBanner(
                      speedKmh: widget.bus.lastSpeedKmh!,
                      lastSeenAt: widget.bus.lastSeenAt,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                StaggeredEntrance(index: 2, child: _buildDetailsCard()),
                const SizedBox(height: 22),
                // naqqib: only show violations when the bus is rated
                StreamBuilder<Rating?>(
                  stream: FirestoreService().streamRating(widget.bus.id),
                  builder: (context, snap) {
                    final rating = snap.data;
                    if (rating == null || rating.tripsCounted == 0) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: StaggeredEntrance(
                        index: 3,
                        child: _buildViolationsSection(widget.bus.id),
                      ),
                    );
                  },
                ),
                StaggeredEntrance(
                  index: 4,
                  child: OpenLiveSpeedButton(bus: widget.bus),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailsCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Bus Information',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0B2E26),
            ),
          ),
          const SizedBox(height: 14),
          _InfoRow(
            icon: Icons.business_rounded,
            label: 'Operator',
            value: widget.bus.operatorName,
          ),
          const Divider(height: 20),
          _InfoRow(
            icon: Icons.alt_route_rounded,
            label: 'Route',
            value: widget.bus.route,
          ),
          const Divider(height: 20),
          _InfoRow(
            icon: Icons.directions_bus_filled_rounded,
            label: 'Model',
            value: widget.bus.model,
          ),
        ],
      ),
    );
  }

  Widget _buildRatingSection(String busId) {
    return StreamBuilder<Rating?>(
      stream: FirestoreService().streamRating(busId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _statusCard(
            child: const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(color: Color(0xFF1F6E5C)),
              ),
            ),
          );
        }

        if (snapshot.hasError) {
          return _statusCard(
            child: Text(
              'Failed to load rating: ${snapshot.error}',
              style: TextStyle(color: Colors.red.shade700),
            ),
          );
        }

        final rating = snapshot.data;
        // no rides yet = not rated
        if (rating == null || rating.tripsCounted == 0) {
          return _statusCard(
            child: const Row(
              children: [
                Icon(Icons.info_outline_rounded, color: Color(0xFF1F6E5C)),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Not rated yet. No passenger has recorded a trip on this bus with BusSejiwa.',
                    style: TextStyle(color: Color(0xFF0B2E26)),
                  ),
                ),
              ],
            ),
          );
        }

        final accent = _scoreColor(rating.score);
        final progress = (rating.score / 100.0).clamp(0.0, 1.0);

        return _statusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Live Safety Rating',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0B2E26),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      _scoreLabel(rating.score),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    rating.score.toStringAsFixed(1),
                    style: TextStyle(
                      fontSize: 38,
                      fontWeight: FontWeight.w900,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '/ 100',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade500,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: Colors.grey.shade200,
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
              ),
              if (rating.isProvisional) ...[
                const SizedBox(height: 10),
                Text(
                  'Provisional (based on ${rating.tripsCounted} of ${Rating.minTripsForRating} trips)',
                  style: TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.speed_rounded,
                    size: 16,
                    color: Colors.grey.shade600,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${rating.violationsLast30Days} speeding events in the last 30 days',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ),
                ],
              ),
              // naqqib: why this score button
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF1F6E5C),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ScoreExplanationScreen(bus: widget.bus),
                    ),
                  ),
                  icon: const Icon(Icons.insights_rounded, size: 18),
                  label: const Text(
                    'Why this score?',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildViolationsSection(String busId) {
    return FutureBuilder<List<Violation>>(
      future: FirestoreService().getViolationsForBus(busId, limit: 5),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(color: Color(0xFF1F6E5C)),
            ),
          );
        }

        if (snapshot.hasError) {
          return _statusCard(
            child: Text(
              'Failed to load violations: ${snapshot.error}',
              style: TextStyle(color: Colors.red.shade700),
            ),
          );
        }

        // newest on top
        final violations = [...(snapshot.data ?? <Violation>[])]
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Recent Violations',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0B2E26),
              ),
            ),
            const SizedBox(height: 10),
            if (violations.isEmpty)
              _statusCard(
                child: const Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: Color(0xFF10B981)),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'No recent violations recorded for this bus.',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0B2E26),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              ...violations.map((v) => _violationTile(v)),
          ],
        );
      },
    );
  }

  /// one violation card: speed, label, road, time ago
  Widget _violationTile(Violation v) {
    final severity = SpeedSeverity.of(v.speedKmh, limitKmh: v.limitKmh);
    final color = SpeedSeverity.color(severity);
    final limit = SpeedSeverity.limitShown(v.limitKmh);
    final road = (v.roadName ?? '').trim();
    final hasRoad = road.isNotEmpty && road.toLowerCase() != 'unknown road';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.speed_rounded, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${v.speedKmh.toStringAsFixed(0)} km/h (limit ${limit.toStringAsFixed(0)} km/h)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF0B2E26),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        SpeedSeverity.label(severity),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                    ),
                    if (hasRoad) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          road,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            timeAgo(v.timestamp),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }

  void _showBusQrModal(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD6E4DF),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Bus Boarding QR Code',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0B2E26),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${widget.bus.plateNumber} • ${widget.bus.operatorName}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF5F7A72),
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: const Color(0xFF1F6E5C).withValues(alpha: 0.25),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0B2E26).withValues(alpha: 0.06),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: widget.bus.id,
                    version: QrVersions.auto,
                    size: 200,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Color(0xFF0B2E26),
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF0B2E26),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE6F7F1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    'ID: ${widget.bus.id}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1F6E5C),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Scan this code with BusSejiwa to open this bus profile instantly.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Color(0xFF5F7A72)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: const Color(0xFF1F6E5C)),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0B2E26),
            ),
          ),
        ),
      ],
    );
  }
}

class _LiveTelemetryBanner extends StatelessWidget {
  final double speedKmh;
  final DateTime? lastSeenAt;

  const _LiveTelemetryBanner({
    required this.speedKmh,
    this.lastSeenAt,
  });

  String _formatAgo(DateTime? dt) {
    if (dt == null) return 'Synced via data.gov.my';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now • data.gov.my';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago • data.gov.my';
    if (diff.inHours < 24) return '${diff.inHours}h ago • data.gov.my';
    return '${diff.inDays}d ago • data.gov.my';
  }

  @override
  Widget build(BuildContext context) {
    final bool isFast = speedKmh > 80;
    final Color accent =
        isFast ? const Color(0xFFD97706) : const Color(0xFF1F6E5C);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: isFast ? const Color(0xFFFEF3C7) : const Color(0xFFE6F7F1),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.speed_rounded, color: accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Last Recorded Speed: ${speedKmh.toStringAsFixed(1)} km/h',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0B2E26),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatAgo(lastSeenAt),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF5F7A72),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
