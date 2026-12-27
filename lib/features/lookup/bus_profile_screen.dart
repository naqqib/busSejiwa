import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import '../../core/utils/app_transitions.dart';
import '../../core/widgets/liquid_glass.dart';
import '../rating/score_explanation_screen.dart'; // Naqqib import for the score explanation screen
import '../rating/rating_engine.dart';
import '../rating/widgets/rating_trend_chart.dart'; // naqqib: score trend
import '../rating/speed_severity.dart'; // naqqib: violation labels
import '../rating/time_ago.dart'; // naqqib: "2 hours ago"
import '../speed_alert/active_bus_session_controller.dart';
import '../speed_alert/demo_simulation_session_controller.dart';
import '../speed_alert/open_live_speed_button.dart';

/// Displays the details, live safety rating, and recent violations of a bus.
class BusProfileScreen extends StatefulWidget {
  const BusProfileScreen({super.key, required this.bus});

  final Bus bus;

  @override
  State<BusProfileScreen> createState() => _BusProfileScreenState();
}

class _BusProfileScreenState extends State<BusProfileScreen> {
  final DemoSimulationSessionController _demoSession =
      DemoSimulationSessionController.instance;
  late final Future<List<Violation>> _firestoreViolationsFuture;

  @override
  void initState() {
    super.initState();
    _firestoreViolationsFuture = FirestoreService().getViolationsForBus(
      widget.bus.id,
      limit: 5,
    );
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
      backgroundColor: const Color(0xFFEAF7F2),
      body: LiquidGlassBackground(
        child: Column(
          children: [
            // 1. Light Liquid Glass Top Bar (matches HomeScreen & PlateLookupScreen)
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Row(
                  children: [
                    LiquidGlassContainer(
                      borderRadius: 14,
                      blurSigma: 14,
                      padding: EdgeInsets.zero,
                      child: IconButton(
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: EmeraldPalette.deep,
                        ),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Bus Profile',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: EmeraldPalette.deep,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    LiquidGlassContainer(
                      borderRadius: 14,
                      blurSigma: 14,
                      padding: EdgeInsets.zero,
                      child: IconButton(
                        tooltip: 'Show Bus QR',
                        icon: const Icon(
                          Icons.qr_code_2_rounded,
                          color: EmeraldPalette.deep,
                        ),
                        onPressed: () => _showBusQrModal(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 2. Scrollable Body: Plate Hero Card + Live Rating + Telemetry + Details + Violations
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
                children: [
                  StaggeredEntrance(
                    index: 0,
                    child: _buildPlateHeroCard(),
                  ),
                  const SizedBox(height: 16),
                  StaggeredEntrance(
                    index: 1,
                    child: _buildRatingSection(widget.bus.id),
                  ),
                  const SizedBox(height: 18),
                  ListenableBuilder(
                    listenable: _demoSession,
                    builder: (context, _) {
                      final demoSpeed =
                          _demoSession.lastRecordedSpeedFor(widget.bus.id);
                      final speed = demoSpeed ?? widget.bus.lastSpeedKmh;
                      if (speed == null) return const SizedBox.shrink();
                      final seenAt = demoSpeed != null
                          ? _demoSession.lastRecordedSpeedAtFor(widget.bus.id)
                          : widget.bus.lastSeenAt;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: StaggeredEntrance(
                          index: 2,
                          child: _LiveTelemetryBanner(
                            speedKmh: speed,
                            lastSeenAt: seenAt,
                          ),
                        ),
                      );
                    },
                  ),
                  StaggeredEntrance(index: 3, child: _buildDetailsCard()),
                  const SizedBox(height: 22),

                  // naqqib: only show violations when the bus is rated
                  StreamBuilder<Rating?>(
                    stream: FirestoreService().streamRating(widget.bus.id),
                    builder: (context, snap) {
                      final rating = snap.data ??
                          _demoSession.sessionRatingFor(widget.bus.id);
                      if (rating == null || rating.tripsCounted == 0) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: StaggeredEntrance(
                          index: 4,
                          child: _buildViolationsSection(widget.bus.id),
                        ),
                      );
                    },
                  ),

                  StaggeredEntrance(
                    index: 5,
                    child: OpenLiveSpeedButton(bus: widget.bus),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Mint-tinted Liquid Glass hero card matching HomeScreen's Hero Card
  Widget _buildPlateHeroCard() {
    return LiquidGlassContainer(
      borderRadius: 26,
      blurSigma: 22,
      tintColor: const Color(0xFFD9F9EC),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Stylized Dark Emerald Malaysian Plate Pill
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: EmeraldPalette.deep,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: EmeraldPalette.deep.withValues(alpha: 0.18),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Text(
                  widget.bus.plateNumber,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
                child: Text(
                  widget.bus.busType.name.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: EmeraldPalette.teal,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            widget.bus.operatorName,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: EmeraldPalette.deep,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Icon(
                Icons.route_rounded,
                size: 16,
                color: EmeraldPalette.teal,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.bus.route,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF3E6B60),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailsCard() {
    return LiquidGlassContainer(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Bus Information',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: EmeraldPalette.deep,
            ),
          ),
          const SizedBox(height: 14),
          _InfoRow(
            icon: Icons.business_rounded,
            label: 'Operator',
            value: widget.bus.operatorName,
          ),
          Divider(
            height: 20,
            color: EmeraldPalette.teal.withValues(alpha: 0.14),
          ),
          _InfoRow(
            icon: Icons.alt_route_rounded,
            label: 'Route',
            value: widget.bus.route,
          ),
          Divider(
            height: 20,
            color: EmeraldPalette.teal.withValues(alpha: 0.14),
          ),
          _InfoRow(
            icon: Icons.directions_bus_filled_rounded,
            label: 'Model',
            value: widget.bus.model,
          ),
          Divider(
            height: 20,
            color: EmeraldPalette.teal.withValues(alpha: 0.14),
          ),
          // permit + inspection (proposal 5.1), demo values until APAD data is linked
          _InfoRow(
            icon: Icons.verified_rounded,
            label: 'Permit',
            value: widget.bus.permitStatus ?? 'Not available',
          ),
          Divider(
            height: 20,
            color: EmeraldPalette.teal.withValues(alpha: 0.14),
          ),
          _InfoRow(
            icon: Icons.build_circle_rounded,
            label: 'Inspection',
            value: widget.bus.inspectionStatus ?? 'Not available',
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
                child: CircularProgressIndicator(color: EmeraldPalette.teal),
              ),
            ),
          );
        }

        if (snapshot.hasError) {
          return _statusCard(
            tintColor: Colors.red.shade100,
            child: Text(
              'Failed to load rating: ${snapshot.error}',
              style: TextStyle(color: Colors.red.shade800),
            ),
          );
        }

        final rating = snapshot.data;
        // no rides yet = not rated
        if (rating == null || rating.tripsCounted == 0) {
          return _statusCard(
            child: const Row(
              children: [
                Icon(Icons.info_outline_rounded, color: EmeraldPalette.teal),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Not rated yet. No passenger has recorded a trip on this bus with BusSejiwa.',
                    style: TextStyle(color: EmeraldPalette.deep),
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
                      color: EmeraldPalette.deep,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.35),
                      ),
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
                      color: Colors.grey.shade600,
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
                  backgroundColor: EmeraldPalette.teal.withValues(alpha: 0.12),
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
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.speed_rounded,
                    size: 16,
                    color: Colors.grey.shade700,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${rating.violationsLast30Days} speeding events in the last 30 days',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade800,
                      ),
                    ),
                  ),
                ],
              ),
              // naqqib: score trend over the last few updates
              const SizedBox(height: 14),
              const Text(
                'Score trend',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: EmeraldPalette.deep,
                ),
              ),
              const SizedBox(height: 8),
              RatingTrendChart(points: rating.trend, height: 110),
              // Naqqib: why this score button
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: EmeraldPalette.teal,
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
      future: _firestoreViolationsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(color: EmeraldPalette.teal),
            ),
          );
        }

        if (snapshot.hasError) {
          return _statusCard(
            tintColor: Colors.red.shade100,
            child: Text(
              'Failed to load violations: ${snapshot.error}',
              style: TextStyle(color: Colors.red.shade800),
            ),
          );
        }

        return ValueListenableBuilder<int>(
          valueListenable: _demoSession.violationsRevision,
          builder: (context, _, _) {
            // Merge ephemeral demo violations with persisted violations, newest first.
            final demoViolations = _demoSession.violationsForBus(busId);
            final seenIds = <String>{for (final v in demoViolations) v.id};
            final persisted = (snapshot.data ?? const <Violation>[])
                .where((v) => !seenIds.contains(v.id));
            // hide impossible speeds (gps mistakes like 198 km/h)
            const engine = RatingEngine();
            final violations = [...demoViolations, ...persisted]
                .where((v) => engine.isRealSpeed(v.speedKmh))
                .toList()
              ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Recent Violations',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: EmeraldPalette.deep,
                  ),
                ),
                const SizedBox(height: 10),
                if (violations.isEmpty)
                  _statusCard(
                    tintColor: EmeraldPalette.mint,
                    child: const Row(
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          color: EmeraldPalette.emerald,
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'No recent violations recorded for this bus.',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: EmeraldPalette.deep,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...violations.map(_violationTile),
              ],
            );
          },
        );
      },
    );
  }

  /// Liquid Glass violation card with Naqqib's SpeedSeverity badges & timeAgo
  Widget _violationTile(Violation v) {
    final severity = SpeedSeverity.of(v.speedKmh, limitKmh: v.limitKmh);
    final color = SpeedSeverity.color(severity);
    final limit = SpeedSeverity.limitShown(v.limitKmh);
    final road = (v.roadName ?? '').trim();
    final hasRoad = road.isNotEmpty && road.toLowerCase() != 'unknown road';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RepaintBoundary(
        child: LiquidGlassContainer(
          borderRadius: 18,
          blurSigma: 10,
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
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
                        color: EmeraldPalette.deep,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.14),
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
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.grey.shade700,
                              ),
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
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusCard({required Widget child, Color? tintColor}) {
    return LiquidGlassContainer(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      tintColor: tintColor,
      child: child,
    );
  }

  void _showBusQrModal(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: LiquidGlassContainer(
            borderRadius: 28,
            blurSigma: 20,
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: EmeraldPalette.teal.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Bus Boarding QR Code',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: EmeraldPalette.deep,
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
                  // Keep crisp solid white behind QR so scanners read it reliably
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: EmeraldPalette.teal.withValues(alpha: 0.25),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: EmeraldPalette.deep.withValues(alpha: 0.08),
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
                        color: EmeraldPalette.deep,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: EmeraldPalette.deep,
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
                      color: EmeraldPalette.emerald.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      'ID: ${widget.bus.id}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: EmeraldPalette.teal,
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
        Icon(icon, size: 20, color: EmeraldPalette.teal),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: EmeraldPalette.deep,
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
    if (dt == null) return 'From passenger phone GPS';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now • passenger GPS';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago • passenger GPS';
    if (diff.inHours < 24) return '${diff.inHours}h ago • passenger GPS';
    return '${diff.inDays}d ago • passenger GPS';
  }

  @override
  Widget build(BuildContext context) {
    final bool isFast = speedKmh > 80;
    final Color accent =
        isFast ? const Color(0xFFD97706) : EmeraldPalette.teal;

    return LiquidGlassContainer(
      borderRadius: 18,
      blurSigma: 12,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      tintColor: isFast ? const Color(0xFFFDE68A) : EmeraldPalette.mint,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.88),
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
                    color: EmeraldPalette.deep,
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
