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
  // One shape language: rounded rectangles, never pills or ovals; popups
  // outlined so they stand off the page in the dark theme.
  const radius = BorderRadius.all(Radius.circular(8));
  const small = BorderRadius.all(Radius.circular(6));
  final edge = BorderSide(color: scheme.outlineVariant);
  // Menus and dialogs sit clearly above the page: a lighter surface and a
  // stronger outline (in the dark theme a shadow barely shows).
  final raised = dark ? const Color(0xFF2B2C34) : Colors.white;
  final raisedEdge = BorderSide(color: dark ? const Color(0xFF4A4B56) : const Color(0xFFC9C9C2));
  final popupShape = RoundedRectangleBorder(borderRadius: radius, side: raisedEdge);
  final buttonShape = WidgetStatePropertyAll<OutlinedBorder>(const RoundedRectangleBorder(borderRadius: radius));
  final base = ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: 'Inter',
    visualDensity: VisualDensity.compact,
    scaffoldBackgroundColor: scheme.surface,
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: small),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF24252C) : Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(12)), side: raisedEdge),
      titleTextStyle: TextStyle(fontFamily: 'Inter', fontSize: 17, fontWeight: FontWeight.w600, color: scheme.onSurface),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: raised,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: popupShape,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        visualDensity: VisualDensity.compact,
        backgroundColor: WidgetStatePropertyAll(raised),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(popupShape),
      ),
    ),
    // A field is a filled box with a quiet outline that takes the accent
    // when focused. As `border` (not `enabledBorder`), so a field that sets
    // its own border, or none, keeps it.
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: dark ? const Color(0xFF15161A) : Colors.white,
      hoverColor: Colors.transparent,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: 0.8)),
      border: WidgetStateInputBorder.resolveWith(
        (states) => OutlineInputBorder(
          borderRadius: radius,
          borderSide: states.contains(WidgetState.error)
              ? BorderSide(color: scheme.error, width: 1.4)
              : states.contains(WidgetState.focused)
              ? BorderSide(color: scheme.primary, width: 1.4)
              : BorderSide(color: dark ? const Color(0xFF3A3B44) : const Color(0xFFD6D6CF)),
        ),
      ),
    ),
    chipTheme: const ChipThemeData(shape: RoundedRectangleBorder(borderRadius: small)),
    filledButtonTheme: FilledButtonThemeData(style: ButtonStyle(shape: buttonShape)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: ButtonStyle(shape: buttonShape)),
    textButtonTheme: TextButtonThemeData(style: ButtonStyle(shape: buttonShape)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ButtonStyle(shape: buttonShape)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: ButtonStyle(shape: buttonShape)),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    cardTheme: CardThemeData(shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(10)), side: edge)),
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
