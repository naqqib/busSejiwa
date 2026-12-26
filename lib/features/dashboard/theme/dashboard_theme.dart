import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Dashboard look: same emerald colours as the passenger app, but a clean
/// light admin layout (white cards, soft borders, rounded corners).
class DashColors {
  static const green = Color(0xFF1F6E5C); // app teal, main colour
  static const greenDark = Color(0xFF0B2E26); // app deep green, text on light
  static const emerald = Color(0xFF10B981); // bright accent
  static const mint = Color(0xFF6EE7B7);
  static const greenTint = Color(0xFFE6F7F1); // selected / soft fill
  static const paper = Color(0xFFEFF4F2); // page background
  static const sidebar = Color(0xFFF6FAF8);
  static const ink = Color(0xFF0B2E26);
  static const muted = Color(0xFF6B7D77);
  static const line = Color(0xFFE3EBE8);
  static const yellow = Color(0xFFF5B700);
  static const amber = Color(0xFFF59E0B);
  static const orange = Color(0xFFEA580C);
  static const red = Color(0xFFDC2626);
}

/// Headings and big numbers.
TextStyle dashDisplay({
  double size = 20,
  FontWeight weight = FontWeight.w700,
  Color? color,
}) =>
    GoogleFonts.inter(
      fontSize: size,
      fontWeight: weight,
      color: color ?? DashColors.ink,
      letterSpacing: -0.3,
    );

ThemeData buildDashboardTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: DashColors.green,
    brightness: Brightness.light,
  ).copyWith(
    primary: DashColors.green,
    onPrimary: Colors.white,
    secondary: DashColors.emerald,
    onSecondary: Colors.white,
    surface: Colors.white,
    onSurface: DashColors.ink,
    error: DashColors.red,
    outline: DashColors.line,
    outlineVariant: DashColors.line,
    primaryContainer: DashColors.greenTint,
    onPrimaryContainer: DashColors.ink,
  );

  final baseText = ThemeData(useMaterial3: true, colorScheme: scheme).textTheme;
  final text = GoogleFonts.interTextTheme(baseText)
      .apply(bodyColor: DashColors.ink, displayColor: DashColors.ink);

  final radius = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: DashColors.paper,
    textTheme: text,
    dividerTheme: const DividerThemeData(
      color: DashColors.line,
      thickness: 1,
      space: 1,
    ),
    // white cards with a soft border, like the reference
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: DashColors.line),
      ),
    ),
    dataTableTheme: DataTableThemeData(
      headingRowColor: const WidgetStatePropertyAll(Colors.white),
      headingTextStyle: GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: DashColors.muted,
      ),
      dataTextStyle: GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: DashColors.ink,
      ),
      dataRowColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return DashColors.greenTint;
        if (states.contains(WidgetState.hovered)) {
          return const Color(0xFFF3F8F6);
        }
        return null;
      }),
      dataRowMinHeight: 46,
      dataRowMaxHeight: 52,
      horizontalMargin: 16,
      columnSpacing: 28,
      dividerThickness: 1,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: DashColors.greenTint,
      checkmarkColor: DashColors.green,
      side: const BorderSide(color: DashColors.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
      labelStyle: GoogleFonts.inter(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: DashColors.ink,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: DashColors.green,
        foregroundColor: Colors.white,
        shape: radius,
        textStyle: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: DashColors.ink,
        side: const BorderSide(color: DashColors.line),
        shape: radius,
        textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: DashColors.green,
        shape: radius,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: DashColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: DashColors.line),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: DashColors.ink,
      unselectedLabelColor: DashColors.muted,
      indicatorColor: DashColors.green,
      labelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
      unselectedLabelStyle:
          GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: DashColors.greenTint,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final on = states.contains(WidgetState.selected);
        return GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
          color: on ? DashColors.ink : DashColors.muted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final on = states.contains(WidgetState.selected);
        return IconThemeData(color: on ? DashColors.green : DashColors.muted);
      }),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: DashColors.ink,
      contentTextStyle: GoogleFonts.inter(fontSize: 14, color: Colors.white),
    ),
  );
}