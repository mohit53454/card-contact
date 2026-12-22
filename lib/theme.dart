import 'package:material_ui/material_ui.dart';

/// The app's look: deep navy with a gold accent. No bundled fonts, so it
/// costs almost nothing in size.
const _navy = Color(0xFF1B2547);
const _night = Color(0xFF0B1022);
const _gold = Color(0xFFE2BD72);

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: _navy, brightness: brightness)
      .copyWith(
        primary: dark ? _gold : _navy,
        onPrimary: dark ? _night : Colors.white,
        secondary: dark ? _gold : const Color(0xFFB08A3E),
        surface: dark ? _night : const Color(0xFFF6F5F2),
        surfaceContainerLow: dark ? const Color(0xFF151C35) : Colors.white,
        onSurface: dark ? const Color(0xFFF1F0EC) : const Color(0xFF141A30),
        onSurfaceVariant: dark
            ? const Color(0xFFA9AFC6)
            : const Color(0xFF636A82),
        outlineVariant: dark
            ? const Color(0xFF2A3354)
            : const Color(0xFFE4E1D9),
      );
  final base = ThemeData(colorScheme: scheme);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  const buttonSize = Size.fromHeight(54);
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: border(scheme.outlineVariant),
      enabledBorder: border(scheme.outlineVariant),
      focusedBorder: border(scheme.secondary, 1.6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        shape: buttonShape,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      shape: buttonShape,
    ),
  );
}

/// The app logo.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.26),
      child: Image.asset(
        'assets/logo.png',
        width: size,
        height: size,
        errorBuilder: (context, error, stackTrace) =>
            SizedBox(width: size, height: size),
      ),
    );
  }
}

/// Initials on a colour that stays the same for the same name.
class ContactAvatar extends StatelessWidget {
  const ContactAvatar({
    super.key,
    required this.initials,
    required this.name,
    this.radius = 25,
  });

  final String initials;
  final String name;
  final double radius;

  static const _colors = [
    Color(0xFF2E3D73),
    Color(0xFF1F6F6B),
    Color(0xFF7A4B6E),
    Color(0xFF8A5A2B),
    Color(0xFF3F5F8A),
    Color(0xFF5B5390),
  ];

  @override
  Widget build(BuildContext context) {
    final seed = name.codeUnits.fold<int>(0, (sum, unit) => sum + unit);
    return CircleAvatar(
      radius: radius,
      backgroundColor: _colors[seed % _colors.length],
      foregroundColor: Colors.white,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: radius * 0.66,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
