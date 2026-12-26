import 'dart:math' as math;
import 'dart:ui';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kDebugMode, ValueNotifier;
import 'package:material_ui/material_ui.dart';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/models/models.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/firestore_service.dart';
import '../../core/services/seed_data_service.dart';
import '../../core/utils/app_transitions.dart';
import '../lookup/bus_profile_screen.dart';
import '../lookup/bus_search_overlay.dart';
import '../lookup/plate_lookup_screen.dart';
import '../lookup/qr_scan_screen.dart';
import '../speed_alert/live_speed_screen.dart';
import '../test_data/rating_test_data_seeder.dart'; // Naqqib import for the rating test data seeder
import 'quick_check_section.dart';

import 'package:shared_preferences/shared_preferences.dart';

class EmeraldPalette {
  EmeraldPalette._();

  static const Color deep = Color(0xFF0B3D32);
  static const Color teal = Color(0xFF1E7E74);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _auth = AuthService();
  final _firestore = FirestoreService();
  final _homeSearchController = TextEditingController();
  final ValueNotifier<String> _browseCategory = ValueNotifier<String>('All');

  late final Stream<FleetSafetySummary> _fleetSummaryStream;

  @override
  void initState() {
    super.initState();
    _fleetSummaryStream = _firestore.streamFleetSafetySummary();
    _maybeAutoShowWalkthrough();
  }

  static const _historyKey = 'recent_bus_plates';
  static const _walkthroughSeenKey = 'has_seen_home_walkthrough';

  /// Auto-shows the Home spotlight tour once for first-time users.
  Future<void> _maybeAutoShowWalkthrough() async {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? 'guest';
    final prefs = await SharedPreferences.getInstance();
    final alreadySeen = prefs.getBool('${_walkthroughSeenKey}_$uid') ?? false;

    if (alreadySeen || !mounted) return;

    // Wait for the first frame & staggered animations so GlobalKeys have sizes
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(const Duration(milliseconds: 400));
      if (mounted && _selectedTab == 0) {
        _startHomeWalkthrough();
      }
    });
  }

  /// Closes the tour and saves the flag so it won't auto-show again.
  Future<void> _completeWalkthrough() async {
    setState(() => _showWalkthrough = false);
    final uid = FirebaseAuth.instance.currentUser?.uid ?? 'guest';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('${_walkthroughSeenKey}_$uid', true);
  }

  Future<void> _recordRecentPlate(String plate) async {
    final formatted = plate.trim().toUpperCase();
    if (formatted.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final updated = List<String>.from(prefs.getStringList(_historyKey) ?? [])
      ..remove(formatted)
      ..insert(0, formatted);
    if (updated.length > 5) updated.removeLast();

    await prefs.setStringList(_historyKey, updated);
  }

  void _openAnnouncementsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.72,
          child: _LiquidGlassContainer(
            borderRadius: 28,
            blur: 22,
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Announcements',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: EmeraldPalette.deep,
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(
                            Icons.close_rounded,
                            color: EmeraldPalette.deep,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('announcements')
                        .orderBy('createdAt', descending: true)
                        .limit(20)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(
                          child: CircularProgressIndicator(
                            color: EmeraldPalette.teal,
                          ),
                        );
                      }
                      final docs = snapshot.data?.docs ?? [];
                      if (docs.isEmpty) {
                        return const Center(
                          child: Text(
                            'No announcements from admin yet.',
                            style: TextStyle(color: Color(0xFF5F7A72)),
                          ),
                        );
                      }
                      return ListView.separated(
                        itemCount: docs.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final data = docs[index].data();
                          final title = (data['title'] as String?) ?? 'Notice';
                          final message = (data['message'] as String?) ?? '';
                          final priority =
                              (data['priority'] as String?) ?? 'info';
                          final color = priority == 'urgent'
                              ? Colors.redAccent
                              : priority == 'warning'
                              ? Colors.orange
                              : EmeraldPalette.teal;

                          return Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.88),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: color.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.campaign_rounded,
                                      size: 18,
                                      color: color,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: EmeraldPalette.deep,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      priority.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: color,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  message,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF3E564F),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }



  @override
  void dispose() {
    _homeSearchController.dispose();
    _browseCategory.dispose();
    super.dispose();
  }

  int _selectedTab = 0;
  bool _searching = false;
  // Interactive Home Screen Walkthrough state
  bool _showWalkthrough = false;
  int _walkthroughStep = 0;

  final _searchKey = GlobalKey();
  final _heroKey = GlobalKey();
  final _safetyIndexKey = GlobalKey();
  final _servicesKey = GlobalKey();
  final _navBarKey = GlobalKey();

  void _startHomeWalkthrough() {
    setState(() {
      _selectedTab = 0; // Jump directly to Home Screen
      _walkthroughStep = 0;
      _showWalkthrough = true;
    });
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Welcome Back';
  }

  String get _displayName {
    final user = FirebaseAuth.instance.currentUser;
    if (user?.displayName != null && user!.displayName!.trim().isNotEmpty) {
      return user.displayName!;
    }
    return user?.email?.split('@').first ?? 'Passenger';
  }

  /// Opens QrScanScreen, fetches the scanned bus, and navigates to BusProfileScreen.
  Future<void> _openQrScanner() async {
    final busId = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (busId == null || !mounted) return;

    setState(() => _searching = true);
    try {
      final busFuture = _firestore.getBusById(busId);
      await Future.delayed(const Duration(milliseconds: 900));
      final bus = await busFuture;
      if (!mounted) return;

      if (bus == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No bus found for QR "$busId".')),
        );
        return;
      }

      await _recordRecentPlate(bus.plateNumber);

      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BusProfileScreen(bus: bus)),
      );
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// Searches a bus plate directly from the Home Screen and opens BusProfileScreen.
  Future<void> _searchFromHome() async {
    final raw = _homeSearchController.text.trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a bus plate number (e.g. WXY 1234).'),
        ),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _searching = true);

    try {
      final busFuture = _firestore.getBusByPlate(raw);
      await Future.delayed(const Duration(milliseconds: 900));
      final bus = await busFuture;
      if (!mounted) return;

      if (bus == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No bus found with plate "$raw".')),
        );
        return;
      }

      await _recordRecentPlate(bus.plateNumber);

      _homeSearchController.clear();
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BusProfileScreen(bus: bus)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Search failed: $e')));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _openPlateLookup([String category = 'All']) {
    _browseCategory.value = category;
    setState(() => _selectedTab = 1);
  }

  void _openLiveSpeed() {
    setState(() => _selectedTab = 2);
  }

  void _showComingSoon(String feature) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$feature module coming soon!')));
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scaffold(
          extendBody: true, // Lets content scroll visibly behind the Liquid Glass nav bar
          resizeToAvoidBottomInset: false,
          backgroundColor: const Color(0xFFEAF7F2),
          body: Stack(
            children: [
              IndexedStack(
                index: _selectedTab,
                children: [
                  _buildHomeTab(), // 0: Home
                  PlateLookupScreen(
                    showBackButton: false,
                    categoryNotifier: _browseCategory,
                  ), // 1: Buses (Plate Lookup)
                  LiveSpeedScreen(isActive: _selectedTab == 2), // 2: Live Speed
                  _buildAccountTab(), // 3: Account
                ],
              ),
              if (_searching)
                const BusSearchOverlay(message: 'Searching your bus...'),
            ],
          ),
          bottomNavigationBar: _buildLiquidGlassNavBar(),
        ),

        // Interactive Liquid Glass Spotlight Walkthrough Overlay
        if (_showWalkthrough)
          _HomeWalkthroughOverlay(
            step: _walkthroughStep,
            targets: [
              (
                key: _searchKey,
                title: 'Quick Plate Search',
                desc: 'Type any Malaysian bus plate (e.g. WXY 1234) to jump straight to its safety profile.',
              ),
              (
                key: _heroKey,
                title: 'Instant QR Check',
                desc: 'Scan the QR code on board to verify live speed, compliance, and safety score.',
              ),
              (
                key: _safetyIndexKey,
                title: 'Live Fleet Safety Index',
                desc: 'Tracks real-time average safety scores and active buses across Malaysia.',
              ),
              (
                key: _servicesKey,
                title: 'Express, City Bus & Speed',
                desc: 'Jump directly to Express buses, City buses, or start a Live Speed trip monitor.',
              ),
              (
                key: _navBarKey,
                title: 'Quick Navigation',
                desc: 'Switch anytime between Home, Buses, Live Speed, and your Account.',
              ),
            ],
            onNext: () {
              if (_walkthroughStep < 4) {
                setState(() => _walkthroughStep++);
              } else {
                _completeWalkthrough();
              }
            },
            onSkip: _completeWalkthrough,
          ),
      ],
    );
  }

  Widget _buildHomeTab() {
    return Stack(
      children: [
        // Luminous ambient mesh background so Liquid Glass cards refract real depth
        const _LiquidGlassBackground(),
        SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: const Color(0xFF059669),
            backgroundColor: Colors.white,
            onRefresh: () async {
              await _firestore.pingServerRefresh();
              if (mounted) setState(() {});
            },
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 112),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 1. Header Row (Liquid Glass Logo Avatar + Greeting + Glass Bell)
                        Row(
                          children: [
                            _LiquidGlassContainer(
                              borderRadius: 99,
                              blur: 18,
                              opacity: 0.72,
                              padding: const EdgeInsets.all(6),
                              child: SizedBox(
                                width: 38,
                                height: 38,
                                child: ClipOval(
                                  child: Image.asset(
                                    'assets/images/logo.png',
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _greeting,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF3E6B60),
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    _displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 18.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0B2E26),
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Liquid Glass Notification Bell
                            TactileTap(
                              onTap: () => _openAnnouncementsSheet(context),

                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  _LiquidGlassContainer(
                                    borderRadius: 16,
                                    blur: 18,
                                    opacity: 0.65,
                                    padding: const EdgeInsets.all(11),
                                    child: const Icon(
                                      Icons.notifications_none_rounded,
                                      color: Color(0xFF0B2E26),
                                      size: 22,
                                    ),
                                  ),
                                  Positioned(
                                    top: -2,
                                    right: -2,
                                    child: Container(
                                      width: 11,
                                      height: 11,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEF4444),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 1.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // 2. Live Liquid Glass Search Bar (direct to BusProfileScreen)
                        KeyedSubtree(
                          key: _searchKey,
                          child: _LiquidGlassContainer(
                            borderRadius: 99,
                            blur: 20,
                            opacity: 0.65,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 2,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.search_rounded,
                                  color: Color(0xFF1F6E5C),
                                  size: 21,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _homeSearchController,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    textInputAction: TextInputAction.search,
                                    onSubmitted: (_) => _searchFromHome(),
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0B2E26),
                                    ),
                                    decoration: InputDecoration(
                                      hintText:
                                          'Search bus plate (e.g. WXY 1234)...',
                                      hintStyle: TextStyle(
                                        fontSize: 14.5,
                                        color: const Color(0xFF0B2E26)
                                            .withValues(alpha: 0.55),
                                        fontWeight: FontWeight.w600,
                                      ),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            vertical: 12,
                                          ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Search Bus',
                                  icon: const Icon(
                                    Icons.arrow_forward_rounded,
                                    color: Color(0xFF1F6E5C),
                                    size: 20,
                                  ),
                                  onPressed: _searching
                                      ? null
                                      : _searchFromHome,
                                ),
                              ],
                            ),
                          ),
                        ),

                        const SizedBox(height: 18),

                        // 3. Liquid Glass Illustrated Hero Card
                        KeyedSubtree(
                          key: _heroKey,
                          child: _LiquidGlassContainer(
                            borderRadius: 28,
                            blur: 24,
                            opacity: 0.58,
                            tintColor: const Color(0xFFD9F9EC),
                            padding: const EdgeInsets.fromLTRB(18, 18, 12, 18),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 6,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(
                                            alpha: 0.78,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            99,
                                          ),
                                          border: Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.9,
                                            ),
                                          ),
                                        ),
                                        child: const Text(
                                          'Live Safety Check',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F766E),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      const Text(
                                        'Safer bus rides,\nmade simple',
                                        style: TextStyle(
                                          fontSize: 19,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0B2E26),
                                          height: 1.2,
                                          letterSpacing: -0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Scan a bus QR code to verify live speed & safety score.',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: const Color(0xFF0B2E26)
                                              .withValues(alpha: 0.68),
                                          height: 1.35,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      TactileTap(
                                        onTap: _openQrScanner,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 10,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: const LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                Color(0xFF10B981),
                                                Color(0xFF059669),
                                              ],
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              99,
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: 0.35,
                                              ),
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: const Color(0xFF10B981)
                                                    .withValues(alpha: 0.35),
                                                blurRadius: 12,
                                                offset: const Offset(0, 5),
                                              ),
                                            ],
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                'Scan QR',
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                              SizedBox(width: 6),
                                              Icon(
                                                Icons.arrow_forward_rounded,
                                                size: 16,
                                                color: Colors.white,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Expanded(
                                  flex: 5,
                                  child: SizedBox(
                                    height: 130,
                                    child: _ExpressBusHeroIllustration(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),

                        // 4. Live Liquid Glass Fleet Safety Overview Card
                        KeyedSubtree(
                          key: _safetyIndexKey,
                          child: StreamBuilder<FleetSafetySummary>(
                            stream: _fleetSummaryStream,
                            builder: (context, snapshot) {
                              final isLoading =
                                  snapshot.connectionState ==
                                  ConnectionState.waiting;
                              final summary =
                                  snapshot.data ?? FleetSafetySummary.empty;
                              final hasData = summary.totalBuses > 0;
                              final avg = summary.averageScore;

                              final Color badgeColor = !hasData
                                  ? const Color(0xFF047857)
                                  : avg >= 80
                                  ? const Color(0xFF047857) // Safe Emerald
                                  : avg >= 60
                                  ? const Color(0xFFD97706) // Caution Amber
                                  : const Color(0xFFDC2626); // High-Risk Red

                              return _LiquidGlassContainer(
                                borderRadius: 28,
                                blur: 24,
                                opacity: 0.56,
                                padding: const EdgeInsets.all(18),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Fleet Safety Index',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: const Color(0xFF0B2E26)
                                                .withValues(alpha: 0.65),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(
                                              alpha: 0.14,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              99,
                                            ),
                                            border: Border.all(
                                              color: badgeColor.withValues(
                                                alpha: 0.28,
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                isLoading
                                                    ? Icons.sync_rounded
                                                    : Icons.trending_up_rounded,
                                                size: 13,
                                                color: badgeColor,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                isLoading
                                                    ? 'Syncing...'
                                                    : 'Live • MY',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: badgeColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),

                                    // Live Big Metric Display
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text(
                                          hasData
                                              ? avg.toStringAsFixed(1)
                                              : (isLoading ? '...' : '--.-'),
                                          style: const TextStyle(
                                            fontSize: 34,
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFF0B2E26),
                                            letterSpacing: -1.0,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '/ 100 AVG',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: const Color(0xFF0B2E26)
                                                .withValues(alpha: 0.45),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),

                                    // 3 Liquid Glass Action Pills
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _OverviewActionPill(
                                            icon: Icons.speed_rounded,
                                            label: 'Live Trip',
                                            onTap: _openLiveSpeed,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: _OverviewActionPill(
                                            icon: Icons.directions_bus_rounded,
                                            label: 'Fleet',
                                            onTap: () =>
                                                _openPlateLookup('All'),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),

                                    // Bottom 2-Column Live Mini Stats
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _MiniMetricTile(
                                            icon: Icons.verified_user_rounded,
                                            iconColor: const Color(0xFF059669),
                                            iconBg: const Color(0xFFD1FAE5),
                                            label: hasData
                                                ? '${summary.safeBuses} Safe • ${summary.flaggedBuses} Risk'
                                                : 'Live Feeds',
                                            value: hasData
                                                ? '${summary.totalBuses} Buses'
                                                : 'Loading...',
                                          ),
                                        ),
                                        Container(
                                          width: 1,
                                          height: 34,
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          color: Colors.white.withValues(
                                            alpha: 0.7,
                                          ),
                                        ),
                                        const Expanded(
                                          child: _MiniMetricTile(
                                            icon: Icons.sensors_rounded,
                                            iconColor: Color(0xFFD97706),
                                            iconBg: Color(0xFFFEF3C7),
                                            label: 'Telemetry',
                                            value: 'Passenger GPS',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),

                        const SizedBox(height: 24),

                        // 5. Liquid Glass Services Row with Custom Bus Illustrations
                        const Text(
                          'Services',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0B2E26),
                          ),
                        ),
                        const SizedBox(height: 14),

                        KeyedSubtree(
                          key: _servicesKey,
                          child: Row(
                            mainAxisAlignment:
                                MainAxisAlignment.spaceEvenly, // <-- CHANGED
                            children: [
                              _IllustratedServiceTile(
                                label: 'Express',
                                illustration: const _ServiceIllustration(
                                  type: _BusServiceArt.expressBus,
                                ),
                                onTap: () => _openPlateLookup('Express'),
                              ),
                              _IllustratedServiceTile(
                                label: 'City Bus',
                                illustration: const _ServiceIllustration(
                                  type: _BusServiceArt.stageBus,
                                ),
                                onTap: () => _openPlateLookup('City Bus'),
                              ),
                              _IllustratedServiceTile(
                                label: 'Speed',
                                illustration: const _ServiceIllustration(
                                  type: _BusServiceArt.speedRadar,
                                ),
                                onTap: _openLiveSpeed,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 26),

                  // 6. Live Edge-to-Edge Quick Check Carousel
                  const QuickCheckSection(),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAccountTab() {
    final user = FirebaseAuth.instance.currentUser;
    return FutureBuilder<AppUser?>(
      future: user != null ? _firestore.getUser(user.uid) : null,
      builder: (context, snapshot) {
        final appUser = snapshot.data;
        final roleName = appUser?.role.name ?? 'passenger';
        final roleLabel =
            '${roleName[0].toUpperCase()}${roleName.substring(1)}';
        final isAdmin = roleName == 'admin';

        return Stack(
          children: [
            const _LiquidGlassBackground(),
            SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 112),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Light Liquid Glass Profile Header (matches Home & Bus Profile)
                  SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Account',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0B2E26),
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 14),
                          _LiquidGlassContainer(
                            borderRadius: 28,
                            blur: 24,
                            opacity: 0.60,
                            tintColor: const Color(0xFFD9F9EC),
                            padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                            child: Column(
                              children: [
                                // App Logo Avatar with Emerald Ring
                                Container(
                                  width: 74,
                                  height: 74,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFF10B981)
                                          .withValues(alpha: 0.45),
                                      width: 2.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFF0B2E26)
                                            .withValues(alpha: 0.08),
                                        blurRadius: 14,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: Image.asset(
                                    'assets/images/logo.png',
                                    fit: BoxFit.contain,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _displayName,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0B2E26),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'BusSejiwa $roleLabel',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF3E6B60),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 18),

                                // Frosted White 3-Column Stats Bar
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.9,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      _AccountStat(
                                        value: roleLabel,
                                        label: 'Role',
                                      ),
                                      Container(
                                        width: 1,
                                        height: 26,
                                        color: const Color(0xFF1F6E5C)
                                            .withValues(alpha: 0.16),
                                      ),
                                      const _AccountStat(
                                        value: 'Active',
                                        label: 'Status',
                                      ),
                                      Container(
                                        width: 1,
                                        height: 26,
                                        color: const Color(0xFF1F6E5C)
                                            .withValues(alpha: 0.16),
                                      ),
                                      const _AccountStat(
                                        value: 'MY',
                                        label: 'Region',
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 2. Personal Info Section
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Personal Info',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0B2E26),
                          ),
                        ),
                        const SizedBox(height: 12),
                        StaggeredEntrance(
                          index: 0,
                          child: _ProfileInfoTile(
                            icon: Icons.person_outline_rounded,
                            label: 'Full Name',
                            value: _displayName,
                          ),
                        ),
                        const SizedBox(height: 10),
                        StaggeredEntrance(
                          index: 1,
                          child: _ProfileInfoTile(
                            icon: Icons.mail_outline_rounded,
                            label: 'Email',
                            value: user?.email ?? 'Not provided',
                          ),
                        ),
                        const SizedBox(height: 10),
                        StaggeredEntrance(
                          index: 2,
                          child: _ProfileInfoTile(
                            icon: Icons.verified_user_outlined,
                            label: 'Account Role',
                            value: roleLabel,
                          ),
                        ),
                        const SizedBox(height: 22),

                        // 3. App Actions Section
                        const Text(
                          'Preferences',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0B2E26),
                          ),
                        ),
                        const SizedBox(height: 12),
                        StaggeredEntrance(
                          index: 3,
                          child: TactileTap(
                            onTap: _startHomeWalkthrough,
                            child: const _ProfileInfoTile(
                              icon: Icons.play_circle_outline_rounded,
                              label: 'App Walkthrough',
                              value: 'Replay App Tutorial',
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: Color(0xFF1F6E5C),
                              ),
                            ),
                          ),
                        ),

                        // Admin-only Dev Seeder
                        if (kDebugMode && isAdmin) ...[
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF1F6E5C),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () async {
                              try {
                                await SeedDataService().seedDemoData();
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Seeded 3 demo buses (2 Rapid Penang + 1 express)!',
                                    ),
                                  ),
                                );
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Seed failed: $e')),
                                );
                              }
                            },
                            icon: const Icon(Icons.dataset_rounded),
                            label: const Text(
                              'Seed Demo Buses (Dev)',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),

                          // Naqqib: fake trips + rating (dev only)
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF1F6E5C),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Simulating East-West Highway trips...',
                                  ),
                                ),
                              );
                              try {
                                final results = await RatingTestDataSeeder()
                                    .seed();
                                if (!mounted) return;
                                final summary = results
                                    .map(
                                      (r) =>
                                          '${r.busId}: ${r.score.toStringAsFixed(1)}',
                                    )
                                    .join(' · ');
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text('Ratings updated: $summary'),
                                  ),
                                );
                              } catch (e) {
                                if (!mounted) return;
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text('Simulation failed: $e'),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.route_rounded),
                            label: const Text(
                              'Simulate Trips + Rate (Dev)',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),

                        // Sign Out Button
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: const BorderSide(color: Colors.redAccent),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () async {
                            await _auth.logout();
                          },
                          icon: const Icon(Icons.logout_rounded),
                          label: const Text(
                            'Sign Out',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Floating Liquid Glass Bottom Nav Bar with gliding bubble indicator
  Widget _buildLiquidGlassNavBar() {
    const items = [
      (icon: Icons.home_rounded, label: 'Home'),
      (icon: Icons.directions_bus_rounded, label: 'Buses'),
      (icon: Icons.speed_rounded, label: 'Live Speed'),
      (icon: Icons.person_outline_rounded, label: 'Account'),
    ];

    // Maps tab index 0..3 to Alignment.x (-1.0, -0.333, +0.333, +1.0)
    final double alignX = -1.0 + (_selectedTab * (2.0 / (items.length - 1)));

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
        child: KeyedSubtree(
          key: _navBarKey,
          child: _LiquidGlassContainer(
            borderRadius: 30,
            blur: 28,
            opacity: 0.65,
            tintColor: Colors.white,
            padding: const EdgeInsets.all(6),
            child: SizedBox(
              height: 54,
              child: Stack(
                children: [
                  // Smooth gliding frosted emerald bubble
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 380),
                    curve: Curves.easeOutBack,
                    alignment: Alignment(alignX, 0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / items.length,
                      heightFactor: 1.0,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              const Color(0xFF10B981).withValues(alpha: 0.26),
                              const Color(0xFF34D399).withValues(alpha: 0.14),
                            ],
                          ),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.85),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF10B981)
                                  .withValues(alpha: 0.16),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // 4 Interactive Tab Buttons
                  Row(
                    children: List.generate(items.length, (i) {
                      final active = _selectedTab == i;
                      final color = active
                          ? const Color(0xFF047857)
                          : const Color(0xFF0B2E26).withValues(alpha: 0.52);

                      return Expanded(
                        child: TactileTap(
                          onTap: () => setState(() => _selectedTab = i),
                          child: Center(
                            child: AnimatedScale(
                              scale: active ? 1.06 : 0.96,
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutBack,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(items[i].icon, color: color, size: 22),
                                  const SizedBox(height: 2),
                                  Text(
                                    items[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: active
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: color,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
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

// ============================================================================
// Liquid Glass Core Primitives
// ============================================================================

/// Soft luminous emerald/mint/teal ambient orbs so frosted glass cards refract light
class _LiquidGlassBackground extends StatelessWidget {
  const _LiquidGlassBackground();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFC8F4E4),
            Color(0xFFEAF9F3),
            Color(0xFFF6FCFA),
            Color(0xFFDDF5EC),
          ],
          stops: [0.0, 0.35, 0.7, 1.0],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -70,
            right: -50,
            child: _AmbientOrb(
              size: 240,
              color: const Color(0xFF34D399).withValues(alpha: 0.35),
            ),
          ),
          Positioned(
            top: 210,
            left: -80,
            child: _AmbientOrb(
              size: 230,
              color: const Color(0xFF2DD4BF).withValues(alpha: 0.24),
            ),
          ),
          Positioned(
            bottom: 110,
            right: -60,
            child: _AmbientOrb(
              size: 250,
              color: const Color(0xFF10B981).withValues(alpha: 0.20),
            ),
          ),
        ],
      ),
    );
  }
}

class _AmbientOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _AmbientOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0.0)]),
      ),
    );
  }
}

/// Reusable Apple-style Liquid Glass surface with backdrop blur, specular rim & gloss sheen
class _LiquidGlassContainer extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final double blur;
  final double opacity;
  final Color tintColor;
  final EdgeInsetsGeometry padding;

  const _LiquidGlassContainer({
    required this.child,
    this.borderRadius = 24,
    this.blur = 22,
    this.opacity = 0.58,
    this.tintColor = Colors.white,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2E26).withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.45),
            blurRadius: 1,
            spreadRadius: 0.2,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tintColor.withValues(
                    alpha: (opacity + 0.22).clamp(0.0, 0.92),
                  ),
                  tintColor.withValues(alpha: opacity),
                  tintColor.withValues(
                    alpha: (opacity - 0.14).clamp(0.15, 0.9),
                  ),
                ],
                stops: const [0.0, 0.48, 1.0],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.75),
                width: 1.3,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// Dashboard Reusable Widgets
// ============================================================================

class _OverviewActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _OverviewActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.85),
              Colors.white.withValues(alpha: 0.55),
            ],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.85),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0B2E26).withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: const Color(0xFF0B2E26)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0B2E26),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMetricTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String label;
  final String value;

  const _MiniMetricTile({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: iconBg.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: Colors.white.withValues(alpha: 0.8)),
          ),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: const Color(0xFF0B2E26).withValues(alpha: 0.55),
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0B2E26),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _IllustratedServiceTile extends StatelessWidget {
  final String label;
  final Widget illustration;
  final VoidCallback onTap;

  const _IllustratedServiceTile({
    required this.label,
    required this.illustration,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      child: Column(
        children: [
          _LiquidGlassContainer(
            borderRadius: 22,
            blur: 18,
            opacity: 0.60,
            padding: const EdgeInsets.all(8),
            child: SizedBox(width: 58, height: 58, child: illustration),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0B2E26),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// Rich Custom Vector Illustrations (No Flat Icons Required)
// ============================================================================

/// Detailed 3D-style Malaysian Express Bus + Safety Badge hero illustration
class _ExpressBusHeroIllustration extends StatelessWidget {
  const _ExpressBusHeroIllustration();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _ExpressBusHeroPainter(),
      size: const Size(145, 130),
    );
  }
}

class _ExpressBusHeroPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Soft ground shadow
    final shadowPaint = Paint()
      ..color = const Color(0xFF0B2E26).withValues(alpha: 0.14)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.52, h * 0.87),
        width: w * 0.86,
        height: h * 0.14,
      ),
      shadowPaint,
    );

    // 2. Speed motion lines behind bus
    final motionPaint = Paint()
      ..color = const Color(0xFF10B981).withValues(alpha: 0.35)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.02, h * 0.42),
      Offset(w * 0.14, h * 0.42),
      motionPaint,
    );
    canvas.drawLine(
      Offset(w * 0.06, h * 0.54),
      Offset(w * 0.15, h * 0.54),
      motionPaint,
    );

    // 3. Main Express Bus Chassis (3D glossy gradient)
    final bodyRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * 0.12, h * 0.25, w * 0.82, h * 0.54),
      topLeft: const Radius.circular(14),
      topRight: const Radius.circular(22),
      bottomLeft: const Radius.circular(10),
      bottomRight: const Radius.circular(12),
    );
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFFFFF), Color(0xFFE6F4EF)],
      ).createShader(bodyRect.outerRect);
    canvas.drawRRect(bodyRect, bodyPaint);

    // Emerald accent roof & lower livery stripe
    final roofRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * 0.12, h * 0.25, w * 0.82, h * 0.10),
      topLeft: const Radius.circular(14),
      topRight: const Radius.circular(22),
    );
    canvas.drawRRect(
      roofRect,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF1F6E5C), Color(0xFF0B2E26)],
        ).createShader(roofRect.outerRect),
    );

    // Lower emerald aerodynamic stripe
    final stripePath = Path()
      ..moveTo(w * 0.12, h * 0.65)
      ..lineTo(w * 0.94, h * 0.61)
      ..lineTo(w * 0.94, h * 0.72)
      ..lineTo(w * 0.12, h * 0.72)
      ..close();
    canvas.drawPath(
      stripePath,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF10B981), Color(0xFF047857)],
        ).createShader(Rect.fromLTWH(0, h * 0.6, w, h * 0.15)),
    );

    // 4. Tinted Panoramic Windows + Front Windshield
    final glassPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF1E3A3A), Color(0xFF0B2E26)],
      ).createShader(Rect.fromLTWH(w * 0.15, h * 0.38, w * 0.75, h * 0.22));
    for (int i = 0; i < 3; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * (0.17 + i * 0.18), h * 0.39, w * 0.15, h * 0.19),
          const Radius.circular(4),
        ),
        glassPaint,
      );
    }

    // Front panoramic windshield
    final windshield = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * 0.73, h * 0.37, w * 0.19, h * 0.23),
      topLeft: const Radius.circular(4),
      topRight: const Radius.circular(14),
      bottomLeft: const Radius.circular(4),
      bottomRight: const Radius.circular(4),
    );
    canvas.drawRRect(windshield, glassPaint);

    // Glossy window reflection highlight
    final shinePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.77, h * 0.41),
      Offset(w * 0.87, h * 0.54),
      shinePaint,
    );

    // Headlight glow
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.88, h * 0.66, w * 0.06, h * 0.06),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFFFDE047),
    );

    // 5. Realistic Wheels with Alloy Rims
    void drawWheel(double cx) {
      final cy = h * 0.79;
      canvas.drawCircle(
        Offset(cx, cy),
        h * 0.095,
        Paint()..color = const Color(0xFF1F2937),
      );
      canvas.drawCircle(
        Offset(cx, cy),
        h * 0.052,
        Paint()..color = const Color(0xFFD1D5DB),
      );
      canvas.drawCircle(
        Offset(cx, cy),
        h * 0.02,
        Paint()..color = const Color(0xFF4B5563),
      );
    }

    drawWheel(w * 0.29);
    drawWheel(w * 0.77);

    // 6. Floating Emerald Safety Shield Badge (top-right)
    final shieldCenter = Offset(w * 0.82, h * 0.20);
    final shieldPath = Path()
      ..moveTo(shieldCenter.dx, shieldCenter.dy - 17)
      ..lineTo(shieldCenter.dx + 14, shieldCenter.dy - 11)
      ..lineTo(shieldCenter.dx + 14, shieldCenter.dy + 1)
      ..quadraticBezierTo(
        shieldCenter.dx + 14,
        shieldCenter.dy + 13,
        shieldCenter.dx,
        shieldCenter.dy + 18,
      )
      ..quadraticBezierTo(
        shieldCenter.dx - 14,
        shieldCenter.dy + 13,
        shieldCenter.dx - 14,
        shieldCenter.dy + 1,
      )
      ..lineTo(shieldCenter.dx - 14, shieldCenter.dy - 11)
      ..close();
    canvas.drawShadow(shieldPath, const Color(0xFF059669), 6, true);
    canvas.drawPath(
      shieldPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF34D399), Color(0xFF059669)],
        ).createShader(Rect.fromCircle(center: shieldCenter, radius: 18)),
    );
    canvas.drawPath(
      shieldPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Checkmark inside shield
    final checkPath = Path()
      ..moveTo(shieldCenter.dx - 5.5, shieldCenter.dy + 0.5)
      ..lineTo(shieldCenter.dx - 1.5, shieldCenter.dy + 4.5)
      ..lineTo(shieldCenter.dx + 6, shieldCenter.dy - 4);
    canvas.drawPath(
      checkPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

enum _BusServiceArt { expressBus, stageBus, speedRadar, safetyShield }

/// Glossy multi-layered custom illustrations for the Services row
class _ServiceIllustration extends StatelessWidget {
  final _BusServiceArt type;

  const _ServiceIllustration({required this.type});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _ServiceArtPainter(type),
      size: const Size(58, 58),
    );
  }
}

class _ServiceArtPainter extends CustomPainter {
  final _BusServiceArt type;

  _ServiceArtPainter(this.type);

  @override
  void paint(Canvas canvas, Size size) {
    switch (type) {
      case _BusServiceArt.expressBus:
        _paintBus(
          canvas,
          size,
          primary: const Color(0xFF0F766E),
          accent: const Color(0xFF34D399),
          isDoubleDeck: true,
        );
        break;
      case _BusServiceArt.stageBus:
        _paintBus(
          canvas,
          size,
          primary: const Color(0xFFDC2626),
          accent: const Color(0xFF2563EB),
          isDoubleDeck: false,
        );
        break;
      case _BusServiceArt.speedRadar:
        _paintSpeedGauge(canvas, size);
        break;
      case _BusServiceArt.safetyShield:
        _paintSafetyShield(canvas, size);
        break;
    }
  }

  void _paintBus(
    Canvas canvas,
    Size s, {
    required Color primary,
    required Color accent,
    required bool isDoubleDeck,
  }) {
    final w = s.width;
    final h = s.height;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.86),
        width: w * 0.82,
        height: h * 0.12,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.12),
    );
    final topY = isDoubleDeck ? h * 0.14 : h * 0.28;
    final body = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * 0.08, topY, w * 0.84, h * 0.76 - topY),
      topLeft: const Radius.circular(9),
      topRight: const Radius.circular(13),
      bottomLeft: const Radius.circular(6),
      bottomRight: const Radius.circular(7),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, primary.withValues(alpha: 0.14)],
        ).createShader(body.outerRect),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..color = primary.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(w * 0.08, h * 0.60, w * 0.84, h * 0.16),
        bottomLeft: const Radius.circular(6),
        bottomRight: const Radius.circular(7),
      ),
      Paint()
        ..shader = LinearGradient(colors: [primary, accent])
            .createShader(Rect.fromLTWH(0, h * 0.60, w, h * 0.16)),
    );
    final winPaint = Paint()..color = const Color(0xFF0F2928);
    if (isDoubleDeck) {
      for (int i = 0; i < 3; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * (0.14 + i * 0.24), h * 0.22, w * 0.20, h * 0.14),
            const Radius.circular(3),
          ),
          winPaint,
        );
      }
    }
    for (int i = 0; i < 3; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * (0.14 + i * 0.24), h * 0.41, w * 0.20, h * 0.16),
          const Radius.circular(3),
        ),
        winPaint,
      );
    }
    for (final cx in [w * 0.26, w * 0.74]) {
      canvas.drawCircle(
        Offset(cx, h * 0.78),
        h * 0.095,
        Paint()..color = const Color(0xFF1F2937),
      );
      canvas.drawCircle(
        Offset(cx, h * 0.78),
        h * 0.045,
        Paint()..color = Colors.white,
      );
    }
  }

  void _paintSpeedGauge(Canvas canvas, Size s) {
    final c = Offset(s.width / 2, s.height * 0.56);
    final r = s.width * 0.40;
    canvas.drawCircle(
      c,
      r + 3,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1F6E5C), Color(0xFF0B2E26)],
        ).createShader(Rect.fromCircle(center: c, radius: r + 3)),
    );
    canvas.drawCircle(c, r - 2, Paint()..color = Colors.white);
    final arcRect = Rect.fromCircle(center: c, radius: r - 7);
    canvas.drawArc(
      arcRect,
      math.pi * 0.85,
      math.pi * 0.65,
      false,
      Paint()
        ..color = const Color(0xFF10B981)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawArc(
      arcRect,
      math.pi * 1.55,
      math.pi * 0.32,
      false,
      Paint()
        ..color = const Color(0xFFF59E0B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawArc(
      arcRect,
      math.pi * 1.92,
      math.pi * 0.23,
      false,
      Paint()
        ..color = const Color(0xFFEF4444)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      c,
      Offset(c.dx + r * 0.55, c.dy - r * 0.42),
      Paint()
        ..color = const Color(0xFFEF4444)
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(c, 4.5, Paint()..color = const Color(0xFF0B2E26));
  }

  void _paintSafetyShield(Canvas canvas, Size s) {
    final c = Offset(s.width / 2, s.height / 2);
    final path = Path()
      ..moveTo(c.dx, s.height * 0.10)
      ..lineTo(s.width * 0.84, s.height * 0.23)
      ..lineTo(s.width * 0.84, s.height * 0.52)
      ..quadraticBezierTo(
        s.width * 0.84,
        s.height * 0.78,
        c.dx,
        s.height * 0.90,
      )
      ..quadraticBezierTo(
        s.width * 0.16,
        s.height * 0.78,
        s.width * 0.16,
        s.height * 0.52,
      )
      ..lineTo(s.width * 0.16, s.height * 0.23)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFBBF24), Color(0xFFD97706)],
        ).createShader(Rect.fromLTWH(0, 0, s.width, s.height)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      Offset(c.dx, s.height * 0.34),
      Offset(c.dx, s.height * 0.57),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 4.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      Offset(c.dx, s.height * 0.70),
      2.6,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Liquid Glass Nav Item with active frosted emerald capsule glow
class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active
        ? const Color(0xFF047857)
        : const Color(0xFF0B2E26).withValues(alpha: 0.52);

    return TactileTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: active
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    const Color(0xFF10B981).withValues(alpha: 0.22),
                    const Color(0xFF34D399).withValues(alpha: 0.12),
                  ],
                )
              : null,
          border: active
              ? Border.all(
                  color: Colors.white.withValues(alpha: 0.8),
                  width: 1.1,
                )
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 23),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountStat extends StatelessWidget {
  final String value;
  final String label;

  const _AccountStat({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF0B2E26),
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF3E6B60),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ProfileInfoTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;

  const _ProfileInfoTile({
    required this.icon,
    required this.label,
    required this.value,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return _LiquidGlassContainer(
      borderRadius: 18,
      blur: 18,
      opacity: 0.65,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFD1FAE5).withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.85)),
            ),
            child: Icon(icon, color: const Color(0xFF1F6E5C), size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: const Color(0xFF0B2E26).withValues(alpha: 0.52),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0B2E26),
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _HomeWalkthroughOverlay extends StatelessWidget {
  final int step;
  final List<({GlobalKey key, String title, String desc})> targets;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const _HomeWalkthroughOverlay({
    required this.step,
    required this.targets,
    required this.onNext,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final current = targets[step];
    final renderBox =
        current.key.currentContext?.findRenderObject() as RenderBox?;
    final Rect? targetRect = renderBox != null && renderBox.hasSize
        ? renderBox.localToGlobal(Offset.zero) & renderBox.size
        : null;

    final screenHeight = MediaQuery.of(context).size.height;
    final bool cardBelow =
        targetRect == null || targetRect.center.dy < screenHeight * 0.55;

    return Positioned.fill(
      child: Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            // Dimmed backdrop with glowing emerald highlight around target
            GestureDetector(
              onTap: onNext,
              child: CustomPaint(
                size: Size.infinite,
                painter: _SpotlightPainter(targetRect: targetRect),
              ),
            ),

            // Liquid Glass Tooltip Card
            Positioned(
              left: 20,
              right: 20,
              top: cardBelow && targetRect != null
                  ? (targetRect.bottom + 14).clamp(80.0, screenHeight - 230)
                  : null,
              bottom: !cardBelow && targetRect != null
                  ? (screenHeight - targetRect.top + 14).clamp(
                      110.0,
                      screenHeight - 230,
                    )
                  : (targetRect == null ? 130 : null),
              child: _LiquidGlassContainer(
                borderRadius: 24,
                blur: 24,
                opacity: 0.88,
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Step ${step + 1} of ${targets.length}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF059669),
                          ),
                        ),
                        GestureDetector(
                          onTap: onSkip,
                          child: const Text(
                            'Skip',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF5F7A72),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      current.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0B2E26),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      current.desc,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: Color(0xFF3E6B60),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                        ),
                        onPressed: onNext,
                        child: Text(
                          step == targets.length - 1 ? 'Done' : 'Next',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  final Rect? targetRect;
  const _SpotlightPainter({this.targetRect});

  @override
  void paint(Canvas canvas, Size size) {
    final fullPath = Path()..addRect(Offset.zero & size);
    if (targetRect != null) {
      final padded = targetRect!.inflate(6);
      final cutout = Path()
        ..addRRect(RRect.fromRectAndRadius(padded, const Radius.circular(24)));
      final overlay = Path.combine(PathOperation.difference, fullPath, cutout);
      canvas.drawPath(
        overlay,
        Paint()..color = const Color(0xFF0B2E26).withValues(alpha: 0.62),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(padded, const Radius.circular(24)),
        Paint()
          ..color = const Color(0xFF34D399)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    } else {
      canvas.drawPath(
        fullPath,
        Paint()..color = const Color(0xFF0B2E26).withValues(alpha: 0.62),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) =>
      oldDelegate.targetRect != targetRect;
}
