import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../route_navigation_state.dart';
import '../speed_compliance_tracker.dart';
import '../speed_zone.dart';

/// Top dark navigation banner displaying the directional cue, distance to next
/// waypoint, current/upcoming road name, and compact active bus metadata.
class TopNavigationBanner extends StatelessWidget {
  final Bus bus;
  final TurnDirection turnDirection;
  final double distanceToNextMeters;
  final String roadName;
  final String? nextWaypointName;
  final bool isDemoMode;
  final bool isSimulating;
  final VoidCallback onBack;
  final VoidCallback? onSwitchBus;
  final VoidCallback? onToggleSimulationMode;

  const TopNavigationBanner({
    super.key,
    required this.bus,
    required this.turnDirection,
    required this.distanceToNextMeters,
    required this.roadName,
    this.nextWaypointName,
    required this.isDemoMode,
    required this.isSimulating,
    required this.onBack,
    this.onSwitchBus,
    this.onToggleSimulationMode,
  });

  IconData _turnIcon() {
    return switch (turnDirection) {
      TurnDirection.straight => Icons.straight_rounded,
      TurnDirection.slightLeft => Icons.turn_slight_left_rounded,
      TurnDirection.left => Icons.turn_left_rounded,
      TurnDirection.slightRight => Icons.turn_slight_right_rounded,
      TurnDirection.right => Icons.turn_right_rounded,
      TurnDirection.arrive => Icons.flag_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = nextWaypointName != null &&
            nextWaypointName!.isNotEmpty &&
            nextWaypointName != roadName
        ? '$roadName • Next: $nextWaypointName'
        : roadName;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF111318),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    onPressed: onBack,
                    tooltip: 'Back',
                  ),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E2430),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _turnIcon(),
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formatDistanceMeters(distanceToNextMeters),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            height: 1.1,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E2430),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.directions_bus_rounded,
                            size: 13,
                            color: Color(0xFF38BDF8),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            bus.plateNumber,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF4F46E5).withValues(alpha: 0.26),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        bus.busType.name.toUpperCase(),
                        style: const TextStyle(
                          color: Color(0xFFC7D2FE),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (isSimulating || isDemoMode || onToggleSimulationMode != null) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: onToggleSimulationMode,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: (isSimulating || isDemoMode)
                                ? const Color(0xFFF59E0B).withValues(alpha: 0.22)
                                : const Color(0xFF10B981).withValues(alpha: 0.20),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: (isSimulating || isDemoMode)
                                  ? const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.45)
                                  : const Color(0xFF10B981)
                                      .withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: (isSimulating || isDemoMode)
                                      ? const Color(0xFFFBBF24)
                                      : const Color(0xFF34D399),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                isSimulating
                                    ? 'SIM'
                                    : (isDemoMode ? 'DEMO' : 'LIVE GPS'),
                                style: TextStyle(
                                  color: (isSimulating || isDemoMode)
                                      ? const Color(0xFFFCD34D)
                                      : const Color(0xFF6EE7B7),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (onSwitchBus != null)
                      GestureDetector(
                        onTap: onSwitchBus,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: const Text(
                            'Switch',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom-left circular dark speedometer paired with an overlapping EU/MY
/// red-bordered speed limit sign and steady color-coded status border.
class FloatingSpeedHud extends StatelessWidget {
  final double currentSpeedKmh;
  final double speedLimitKmh;
  final ComplianceState complianceState;
  final Severity? severity;
  final bool? isOverspeedAlert;
  final VoidCallback? onSpeedLimitTap;

  const FloatingSpeedHud({
    super.key,
    required this.currentSpeedKmh,
    required this.speedLimitKmh,
    required this.complianceState,
    this.severity,
    this.isOverspeedAlert,
    this.onSpeedLimitTap,
  });

  bool get _isOverspeed =>
      isOverspeedAlert ?? (complianceState == ComplianceState.overspeed);

  Color _ringColor() {
    if (_isOverspeed) {
      final excess = currentSpeedKmh - speedLimitKmh;
      if (severity == Severity.critical ||
          severity == Severity.danger ||
          excess > 10) {
        return const Color(0xFFEF4444);
      }
      return const Color(0xFFF59E0B);
    }
    if (complianceState == ComplianceState.approaching) {
      return const Color(0xFFF59E0B);
    }
    return const Color(0xFF334155);
  }

  @override
  Widget build(BuildContext context) {
    final ringColor = _ringColor();
    final isOverspeed = _isOverspeed;

    return SizedBox(
      width: 122,
      height: 86,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 4,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF1E2229),
                border: Border.all(
                  color: ringColor,
                  width: isOverspeed ? 4.0 : 3.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    currentSpeedKmh.round().toString(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 27,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'km/h',
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 66,
            top: 0,
            child: GestureDetector(
              onTap: onSpeedLimitTap,
              child: Tooltip(
                message: 'Speed limit ${speedLimitKmh.round()} km/h',
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(
                      color: const Color(0xFFDC2626),
                      width: 5.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.24),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      speedLimitKmh.round().toString(),
                      style: const TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Right-side vertical stack of circular floating action buttons for route
/// framing, follow-bus recentering, alert mute toggle, and demo/sim controls.
class MapActionButtons extends StatelessWidget {
  final bool isFollowingBus;
  final bool isMuted;
  final bool isSimulating;
  final VoidCallback onFitRoute;
  final VoidCallback onRecenter;
  final VoidCallback onToggleMute;
  final VoidCallback onOpenControls;

  const MapActionButtons({
    super.key,
    required this.isFollowingBus,
    required this.isMuted,
    required this.isSimulating,
    required this.onFitRoute,
    required this.onRecenter,
    required this.onToggleMute,
    required this.onOpenControls,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ActionCircleButton(
          icon: Icons.route_rounded,
          tooltip: 'Fit full route',
          backgroundColor: Colors.white,
          iconColor: const Color(0xFF1E2229),
          onPressed: onFitRoute,
        ),
        const SizedBox(height: 10),
        _ActionCircleButton(
          icon: Icons.my_location_rounded,
          tooltip: 'Re-center on bus',
          backgroundColor:
              isFollowingBus ? const Color(0xFF4F46E5) : Colors.white,
          iconColor: isFollowingBus ? Colors.white : const Color(0xFF1E2229),
          onPressed: onRecenter,
        ),
        const SizedBox(height: 10),
        _ActionCircleButton(
          icon: isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          tooltip: isMuted ? 'Unmute audio alerts' : 'Mute audio alerts',
          backgroundColor:
              isMuted ? const Color(0xFF1E2229) : Colors.white,
          iconColor:
              isMuted ? const Color(0xFFF87171) : const Color(0xFF1E2229),
          onPressed: onToggleMute,
        ),
        const SizedBox(height: 10),
        Stack(
          clipBehavior: Clip.none,
          children: [
            _ActionCircleButton(
              icon: isSimulating
                  ? Icons.play_circle_filled_rounded
                  : Icons.tune_rounded,
              tooltip: 'Simulation & demo controls',
              backgroundColor:
                  isSimulating ? const Color(0xFF1E2229) : Colors.white,
              iconColor: isSimulating
                  ? const Color(0xFF38BDF8)
                  : const Color(0xFF1E2229),
              onPressed: onOpenControls,
            ),
            if (isSimulating)
              Positioned(
                right: 2,
                top: 2,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ActionCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color backgroundColor;
  final Color iconColor;
  final VoidCallback onPressed;

  const _ActionCircleButton({
    required this.icon,
    required this.tooltip,
    required this.backgroundColor,
    required this.iconColor,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: backgroundColor,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.25),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.black.withValues(alpha: 0.06),
              ),
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
        ),
      ),
    );
  }
}

/// Anchored white bottom card displaying Start -> Endpoint labels, remaining time
/// / ETA / distance, route progress bar, and dynamic speed alert banner.
class TripProgressAlertSheet extends StatelessWidget {
  final RouteProgressSnapshot progress;
  final double currentSpeedKmh;
  final double speedLimitKmh;
  final ComplianceState complianceState;
  final Severity? severity;
  final bool? isOverspeedAlert;
  final ResolvedSpeedLimit? resolvedLimit;
  final int violationsCount;

  const TripProgressAlertSheet({
    super.key,
    required this.progress,
    required this.currentSpeedKmh,
    required this.speedLimitKmh,
    required this.complianceState,
    this.severity,
    this.isOverspeedAlert,
    this.resolvedLimit,
    required this.violationsCount,
  });

  bool get _isOverspeed =>
      isOverspeedAlert ?? (complianceState == ComplianceState.overspeed);

  @override
  Widget build(BuildContext context) {
    final durationText = formatEtaDuration(progress.remainingDuration);
    final etaText = formatClockTime(progress.eta);
    final remainingDistText =
        formatDistanceMeters(progress.remainingDistanceKm * 1000.0);

    final progressBarColor = _isOverspeed
        ? const Color(0xFFEF4444)
        : (progress.upcomingSpeedZone != null ||
                complianceState == ComplianceState.approaching)
            ? const Color(0xFFF59E0B)
            : const Color(0xFF4F46E5);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Color(0xFF10B981),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      progress.startLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  const Icon(
                    Icons.location_on_rounded,
                    size: 14,
                    color: Color(0xFFEF4444),
                  ),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      progress.endLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: violationsCount > 0
                          ? const Color(0xFFFEE2E2)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$violationsCount ${violationsCount == 1 ? 'alert' : 'alerts'}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: violationsCount > 0
                            ? const Color(0xFFB91C1C)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    durationText,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const Text(
                    '  •  ',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  Text(
                    etaText,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const Text(
                    '  •  ',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  Text(
                    remainingDistText,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 5,
                  child: LinearProgressIndicator(
                    value: progress.progress.clamp(0.0, 1.0),
                    backgroundColor: const Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(progressBarColor),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _buildAlertStrip(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAlertStrip() {
    final limitInt = speedLimitKmh.round();
    final upcoming = progress.upcomingSpeedZone;

    if (_isOverspeed) {
      final excess = (currentSpeedKmh - speedLimitKmh).round().clamp(1, 999);
      final isSevere = severity == Severity.critical ||
          severity == Severity.danger ||
          excess > 10;
      final bgColor =
          isSevere ? const Color(0xFFDC2626) : const Color(0xFFD97706);
      final zoneLabel = resolvedLimit?.activeZoneLabel ??
          (resolvedLimit?.roadName ?? progress.currentLeg.roadName);

      return AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: Colors.white,
              size: 24,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Speed Alert: Exceeding $limitInt km/h limit',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    '+$excess km/h over • $zoneLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (upcoming != null) {
      final zoneDist = formatDistanceMeters(upcoming.distanceMeters);
      final titleText = upcoming.isInside
          ? 'In ${upcoming.name} (${upcoming.limitKmh.round()} km/h)'
          : 'Speed check zone ahead in $zoneDist';
      final subtitleText = upcoming.isInside
          ? 'Maintain ≤ ${upcoming.limitKmh.round()} km/h through zone'
          : '${upcoming.name} • Limit ${upcoming.limitKmh.round()} km/h';

      return AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF3C7),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.radar_rounded,
                color: Color(0xFFB45309),
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    titleText,
                    style: const TextStyle(
                      color: Color(0xFF78350F),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF92400E),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (complianceState == ComplianceState.approaching) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFCD34D)),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.speed_rounded,
              color: Color(0xFFD97706),
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Approaching $limitInt km/h limit • Drive carefully',
                style: const TextStyle(
                  color: Color(0xFF92400E),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final reasonText = resolvedLimit?.reason ?? 'Road limit $limitInt km/h';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.verified_user_rounded,
            color: Color(0xFF059669),
            size: 21,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Within speed limit • Safe driving',
                  style: TextStyle(
                    color: Color(0xFF065F46),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  reasonText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF047857),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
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

/// Map origin badge at the route start coordinate.
class StartRouteMarker extends StatelessWidget {
  final String label;

  const StartRouteMarker({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF111318),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF10B981),
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Red location pin marker at the route destination endpoint.
class EndpointRouteMarker extends StatelessWidget {
  final String label;

  const EndpointRouteMarker({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF111318),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.92),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.location_on_rounded,
              color: Color(0xFFEF4444),
              size: 28,
            ),
          ],
        ),
      ],
    );
  }
}

/// Floating dark-purple pill badge for street / checkpoint names on the map.
class MapRoadPillBadge extends StatelessWidget {
  final String text;
  final bool isUpcoming;

  const MapRoadPillBadge({
    super.key,
    required this.text,
    this.isUpcoming = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isUpcoming ? const Color(0xFF312E81) : const Color(0xFF4338CA),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.28),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.26),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Clean directional chevron puck centered on the live bus GPS coordinate.
class LiveBusChevronMarker extends StatelessWidget {
  final double headingDeg;
  final bool isOverspeed;

  const LiveBusChevronMarker({
    super.key,
    required this.headingDeg,
    this.isOverspeed = false,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Transform.rotate(
        angle: headingDeg * math.pi / 180.0,
        child: CustomPaint(
          size: const Size(32, 32),
          painter: _ChevronPuckPainter(
            fillColor:
                isOverspeed ? const Color(0xFFEF4444) : const Color(0xFF06B6D4),
          ),
        ),
      ),
    );
  }
}

class _ChevronPuckPainter extends CustomPainter {
  final Color fillColor;

  const _ChevronPuckPainter({required this.fillColor});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.50, h * 0.08)
      ..lineTo(w * 0.88, h * 0.86)
      ..lineTo(w * 0.50, h * 0.68)
      ..lineTo(w * 0.12, h * 0.86)
      ..close();

    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.45), 4.0, false);

    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _ChevronPuckPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor;
}

/// Compact map pin for speed-monitored zones (school, hospital, high-risk curve).
class SpeedZonePinMarker extends StatelessWidget {
  final double limitKmh;
  final ZoneType? zoneType;
  final bool isHighlighted;

  const SpeedZonePinMarker({
    super.key,
    required this.limitKmh,
    this.zoneType,
    this.isHighlighted = false,
  });

  IconData _icon() {
    return switch (zoneType) {
      ZoneType.school => Icons.school_rounded,
      ZoneType.hospital => Icons.local_hospital_rounded,
      ZoneType.roadworks => Icons.construction_rounded,
      ZoneType.highRiskCurve => Icons.roundabout_right_rounded,
      _ => Icons.speed_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final accent = isHighlighted
        ? const Color(0xFFF59E0B)
        : const Color(0xFF38BDF8);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent, width: isHighlighted ? 2.2 : 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_icon(), color: accent, size: 14),
          const SizedBox(width: 4),
          Text(
            limitKmh.round().toString(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}
