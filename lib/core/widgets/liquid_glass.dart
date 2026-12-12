import 'dart:ui';
import 'package:material_ui/material_ui.dart';


class EmeraldPalette {
  static const Color deep = Color(0xFF0B2E26);
  static const Color teal = Color(0xFF1F6E5C);
  static const Color emerald = Color(0xFF10B981);
  static const Color mint = Color(0xFF6EE7B7);
  static const Color surface = Color(0xFFF4FBF8);
}

/// Ambient emerald/mint light-orb backdrop for Liquid Glass screens.
class LiquidGlassBackground extends StatelessWidget {
  final Widget child;

  const LiquidGlassBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFE8F7F1),
            EmeraldPalette.surface,
            Color(0xFFEDF9F5),
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: 110,
            right: -70,
            child: _AmbientOrb(
              size: 240,
              color: EmeraldPalette.emerald.withValues(alpha: 0.22),
            ),
          ),
          Positioned(
            top: 340,
            left: -80,
            child: _AmbientOrb(
              size: 260,
              color: EmeraldPalette.mint.withValues(alpha: 0.30),
            ),
          ),
          Positioned(
            bottom: -60,
            right: -40,
            child: _AmbientOrb(
              size: 220,
              color: EmeraldPalette.teal.withValues(alpha: 0.16),
            ),
          ),
          child,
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
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0.0)],
          ),
        ),
      ),
    );
  }
}

/// Reusable Liquid Glass surface with BackdropFilter and specular white border.
class LiquidGlassContainer extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final bool isDark;
  final Color? tintColor;

  const LiquidGlassContainer({
    super.key,
    required this.child,
    this.borderRadius = 24,
    this.padding = const EdgeInsets.all(20),
    this.blurSigma = 16,
    this.isDark = false,
    this.tintColor,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    final baseTint = tintColor ?? (isDark ? EmeraldPalette.deep : Colors.white);

    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      baseTint.withValues(alpha: 0.82),
                      EmeraldPalette.deep.withValues(alpha: 0.90),
                    ]
                  : [
                      baseTint.withValues(alpha: 0.72),
                      baseTint.withValues(alpha: 0.45),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.85),
              width: 1.25,
            ),
            boxShadow: [
              BoxShadow(
                color: EmeraldPalette.deep.withValues(alpha: isDark ? 0.20 : 0.07),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
