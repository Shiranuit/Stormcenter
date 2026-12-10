import 'package:material_ui/material_ui.dart';

const _seed = Color(0xFF4B57C9);

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: _seed,
    brightness: brightness,
  ).copyWith(
    surface: dark ? const Color(0xFF17181C) : const Color(0xFFFCFCFA),
    surfaceContainerLowest: dark ? const Color(0xFF121316) : const Color(0xFFFFFFFF),
    surfaceContainerLow: dark ? const Color(0xFF1C1D22) : const Color(0xFFF5F5F2),
    surfaceContainer: dark ? const Color(0xFF212228) : const Color(0xFFEFEFEB),
    surfaceContainerHigh: dark ? const Color(0xFF292A31) : const Color(0xFFE8E8E3),
    outlineVariant: dark ? const Color(0xFF34353D) : const Color(0xFFE2E2DC),
  );
  final base = ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: 'Inter',
    visualDensity: VisualDensity.compact,
    scaffoldBackgroundColor: scheme.surface,
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    menuTheme: const MenuThemeData(
      style: MenuStyle(visualDensity: VisualDensity.compact),
    ),
    inputDecorationTheme: const InputDecorationTheme(isDense: true),
  );
  final text = base.textTheme;
  return base.copyWith(
    textTheme: text.copyWith(
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, height: 1.55),
      bodySmall: text.bodySmall?.copyWith(fontSize: 12.5),
      titleMedium: text.titleMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
    ),
  );
}

const monoFont = 'JetBrains Mono';
