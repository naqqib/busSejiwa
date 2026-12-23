import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Look of the operator dashboard: Malaysian expressway signage.
/// Deep sign green for structure, white for text on it, a centre-line yellow
/// used only to mark the current place, and the regulatory red of a
/// speed-limit sign. Only the dashboard uses this theme; the passenger app
/// keeps its own.
class DashColors {
  static const green = Color(0xFF0B4F3F); // expressway sign green
  static const greenDark = Color(0xFF083D31);
  static const greenTint = Color(0xFFD9EAE2);
  static const paper = Color(0xFFF4F6F3); // page background
  static const ink = Color(0xFF1F2A26); // text
  static const muted = Color(0xFF5B6A63);
  static const line = Color(0xFFD9DFDA);
  static const yellow = Color(0xFFF5B700); // centre line
  static const red = Color(0xFFD32F2F); // speed-limit ring
}

/// Overpass (a typeface derived from highway signage) for headings, plates
/// and big numbers.
TextStyle dashDisplay({
  double size = 20,
  FontWeight weight = FontWeight.w700,
  Color? color,
}) =>
    GoogleFonts.overpass(
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: -0.2,
    );

ThemeData buildDashboardTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: DashColors.green,
    brightness: Brightness.light,
  ).copyWith(
    primary: DashColors.green,
    onPrimary: Colors.white,
    secondary: DashColors.yellow,
    onSecondary: DashColors.ink,
    surface: Colors.white,
    onSurface: DashColors.ink,
    error: DashColors.red,
    outline: DashColors.line,
    outlineVariant: DashColors.line,
    primaryContainer: DashColors.greenTint,
    onPrimaryContainer: DashColors.ink,
  );

  final baseText = ThemeData(useMaterial3: true, colorScheme: scheme).textTheme;
  final body = GoogleFonts.ibmPlexSansTextTheme(baseText)
      .apply(bodyColor: DashColors.ink, displayColor: DashColors.ink);

  TextStyle? head(TextStyle? s, FontWeight w) => s == null
      ? null
      : GoogleFonts.overpass(textStyle: s, fontWeight: w, letterSpacing: -0.2);

  final text = body.copyWith(
    headlineLarge: head(body.headlineLarge, FontWeight.w800),
    headlineMedium: head(body.headlineMedium, FontWeight.w800),
    headlineSmall: head(body.headlineSmall, FontWeight.w700),
    titleLarge: head(body.titleLarge, FontWeight.w700),
    titleMedium: head(body.titleMedium, FontWeight.w600),
    titleSmall: head(body.titleSmall, FontWeight.w600),
  );

  final smallRadius = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(4),
  );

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
    // Flat panels with a thin outline instead of floating shadows.
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: DashColors.line),
      ),
    ),
    dataTableTheme: DataTableThemeData(
      headingRowColor: const WidgetStatePropertyAll(Color(0xFFE8EEEA)),
      headingTextStyle: GoogleFonts.overpass(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: DashColors.ink,
      ),
      dataTextStyle: GoogleFonts.ibmPlexSans(
        fontSize: 13,
        color: DashColors.ink,
      ),
      dataRowColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return DashColors.greenTint;
        if (states.contains(WidgetState.hovered)) {
          return const Color(0xFFEEF3EF);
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
      shape: smallRadius,
      labelStyle: GoogleFonts.ibmPlexSans(fontSize: 13, color: DashColors.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: DashColors.green,
        foregroundColor: Colors.white,
        shape: smallRadius,
        textStyle: GoogleFonts.overpass(
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: DashColors.green,
        side: const BorderSide(color: DashColors.green),
        shape: smallRadius,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: DashColors.green,
        shape: smallRadius,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: DashColors.green,
      indicatorColor: DashColors.greenDark,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final on = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
          color: on ? Colors.white : Colors.white70,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final on = states.contains(WidgetState.selected);
        return IconThemeData(color: on ? DashColors.yellow : Colors.white70);
      }),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: DashColors.ink,
      contentTextStyle: GoogleFonts.ibmPlexSans(
        fontSize: 14,
        color: Colors.white,
      ),
    ),
  );
}
