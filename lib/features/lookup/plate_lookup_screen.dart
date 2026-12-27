import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/firestore_service.dart';
import '../../core/utils/app_transitions.dart';
import '../../core/widgets/liquid_glass.dart';
import 'browse_buses_section.dart';
import 'bus_profile_screen.dart';
import 'bus_search_overlay.dart';
import 'qr_scan_screen.dart';

class PlateLookupScreen extends StatefulWidget {
  final bool showBackButton;
  final ValueNotifier<String>? categoryNotifier;

  const PlateLookupScreen({
    super.key,
    this.showBackButton = true,
    this.categoryNotifier,
  });

  @override
  State<PlateLookupScreen> createState() => _PlateLookupScreenState();
}

class _PlateLookupScreenState extends State<PlateLookupScreen> {
  final _plateController = TextEditingController();
  final _firestore = FirestoreService();

  bool _loading = false;
  String? _error;

  static const _historyKey = 'recent_bus_plates';
  List<String> _recentPlates = [];

  @override
  void initState() {
    super.initState();
    _loadRecentPlates();
  }

  Future<void> _loadRecentPlates() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_historyKey) ?? [];
    if (mounted) {
      setState(() => _recentPlates = saved);
    }
  }

  Future<void> _recordRecentPlate(String plate) async {
    final formatted = plate.trim().toUpperCase();
    if (formatted.isEmpty) return;

    final updated = List<String>.from(_recentPlates)
      ..remove(formatted)
      ..insert(0, formatted);
    if (updated.length > 5) updated.removeLast();

    if (mounted) setState(() => _recentPlates = updated);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_historyKey, updated);
  }

  Future<void> _clearRecentPlates() async {
    setState(() => _recentPlates = []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
  }

  /// Pull-to-refresh: syncs Recent Searches, pings Firestore server for fresh
  /// bus telemetry, and rebuilds so relative timestamps & active badges update.
  Future<void> _handleRefresh() async {
    await _loadRecentPlates();
    try {
      await FirebaseFirestore.instance
          .collection('buses')
          .limit(1)
          .get(const GetOptions(source: Source.server));
    } catch (_) {
      // Offline fallback — still recalculate local timestamps
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _plateController.dispose();
    super.dispose();
  }

  Future<void> _searchPlate() async {
    final raw = _plateController.text.trim();
    if (raw.isEmpty) {
      setState(
        () => _error = 'Please enter a bus plate number (e.g. WXY 1234).',
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final busFuture = _firestore.getBusByPlate(raw);
      await Future.delayed(const Duration(milliseconds: 900));
      final bus = await busFuture;
      if (!mounted) return;

      if (bus == null) {
        setState(() => _error = 'No bus found with plate "$raw".');
        return;
      }
      await _recordRecentPlate(bus.plateNumber);
      if (!mounted) return;

      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BusProfileScreen(bus: bus)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Lookup failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scanQr() async {
    final busId = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (busId == null || !mounted) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final busFuture = _firestore.getBusById(busId);
      await Future.delayed(const Duration(milliseconds: 900));
      final bus = await busFuture;
      if (!mounted) return;

      if (bus == null) {
        setState(() => _error = 'No bus found for QR "$busId".');
        return;
      }

      await _recordRecentPlate(bus.plateNumber);
      if (!mounted) return;

      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BusProfileScreen(bus: bus)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'QR lookup failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFEAF7F2),
      body: LiquidGlassBackground(
        child: Stack(
          children: [
            Column(
              children: [
                // 1. Light Liquid Glass Header (Matches HomeScreen)
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                    child: Row(
                      children: [
                        if (widget.showBackButton) ...[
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
                        ],
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Plate Lookup',
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: EmeraldPalette.deep,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Enter a Malaysian bus plate or scan its QR code',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF3E6B60),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 2. Scrollable Body with Pull-to-Refresh (bottom: 112 clears Nav Bar)
                Expanded(
                  child: RefreshIndicator(
                    color: const Color(0xFF059669),
                    backgroundColor: Colors.white,
                    onRefresh: _handleRefresh,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 112),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Liquid Glass Search Card
                          LiquidGlassContainer(
                            borderRadius: 24,
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Bus Plate Number',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: EmeraldPalette.deep,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _plateController,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) => _searchPlate(),
                                  decoration: InputDecoration(
                                    hintText: 'e.g. WXY 1234',
                                    prefixIcon: const Icon(
                                      Icons.directions_bus_rounded,
                                      color: EmeraldPalette.teal,
                                    ),
                                    filled: true,
                                    fillColor:
                                        Colors.white.withValues(alpha: 0.72),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: BorderSide(
                                        color: EmeraldPalette.teal
                                            .withValues(alpha: 0.18),
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: const BorderSide(
                                        color: EmeraldPalette.emerald,
                                        width: 1.5,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),

                                // Primary Search Pill Button
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: EmeraldPalette.deep,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 15,
                                    ),
                                    shape: const StadiumBorder(),
                                  ),
                                  onPressed: _loading ? null : _searchPlate,
                                  icon: _loading
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.search_rounded),
                                  label: Text(
                                    _loading ? 'Searching...' : 'Search Bus',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),

                                // Secondary QR Scan Button
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: EmeraldPalette.teal,
                                    backgroundColor:
                                        Colors.white.withValues(alpha: 0.45),
                                    side: const BorderSide(
                                      color: EmeraldPalette.teal,
                                      width: 1.4,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    shape: const StadiumBorder(),
                                  ),
                                  onPressed: _loading ? null : _scanQr,
                                  icon: const Icon(
                                    Icons.qr_code_scanner_rounded,
                                  ),
                                  label: const Text(
                                    'Scan Bus QR Code',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Inline Error Banner
                          if (_error != null) ...[
                            const SizedBox(height: 16),
                            LiquidGlassContainer(
                              borderRadius: 16,
                              padding: const EdgeInsets.all(14),
                              tintColor: Colors.red.shade100,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.error_outline,
                                    color: Colors.red.shade700,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _error!,
                                      style: TextStyle(
                                        color: Colors.red.shade900,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // Recent Search History Chips
                          if (_recentPlates.isNotEmpty) ...[
                            const SizedBox(height: 22),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Recent Searches',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: EmeraldPalette.deep,
                                  ),
                                ),
                                TextButton(
                                  onPressed: _clearRecentPlates,
                                  style: TextButton.styleFrom(
                                    foregroundColor: EmeraldPalette.teal,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text(
                                    'Clear',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: _recentPlates.map((plate) {
                                return TactileTap(
                                  onTap: () {
                                    _plateController.text = plate;
                                    _searchPlate();
                                  },
                                  child: LiquidGlassContainer(
                                    borderRadius: 99,
                                    blurSigma: 10,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.history_rounded,
                                          size: 15,
                                          color: EmeraldPalette.teal,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          plate,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.8,
                                            color: EmeraldPalette.deep,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],

                          const SizedBox(height: 24),
                          BrowseBusesSection(
                            categoryNotifier: widget.categoryNotifier,
                            onSelectBus: (bus) async {
                              await _recordRecentPlate(bus.plateNumber);
                              if (!context.mounted) return; // builder context, so check this one
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => BusProfileScreen(bus: bus),
                                ),
                              );
                            },
                          ),

                          const SizedBox(height: 20),

                          // Liquid Glass Tip Card
                          LiquidGlassContainer(
                            borderRadius: 18,
                            padding: const EdgeInsets.all(16),
                            tintColor: EmeraldPalette.mint,
                            child: const Row(
                              children: [
                                Icon(
                                  Icons.lightbulb_outline_rounded,
                                  color: EmeraldPalette.teal,
                                ),
                                SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Tip: Spaces and lowercase letters are handled automatically — e.g. "wxy1234" works too.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: EmeraldPalette.deep,
                                      height: 1.4,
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
                ),
              ],
            ),

            // Frosted-Glass Map Searching Overlay
            if (_loading)
              const BusSearchOverlay(message: 'Searching your bus...'),
          ],
        ),
      ),
    );
  }
}
