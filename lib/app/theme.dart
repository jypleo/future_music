import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract final class MusicColors {
  static const background = Color(0xFF06070C);
  static const surface = Color(0xFF111522);
  static const elevated = Color(0xFF1B2235);
  static const accent = Color(0xFF67E8F9);
  static const blue = Color(0xFF4FACFE);
  static const violet = Color(0xFFB8A0FF);
  static const rose = Color(0xFFF48DB7);
  static const text = Color(0xFFF3F5FF);
  static const muted = Color(0xFFA4AFC8);
  static const outline = Color(0xFF303B55);
  static const error = Color(0xFFFF9BA9);
  static const glow = Color(0xFF17243E);
  static const violetSurface = Color(0xFF211A37);
  static const scrim = Color(0xCC06070C);
  static const record = Color(0xFF090C13);
}

const _darkScheme = ColorScheme.dark(
  primary: MusicColors.accent,
  primaryFixedDim: MusicColors.blue,
  scrim: MusicColors.scrim,
  onPrimary: MusicColors.background,
  primaryContainer: MusicColors.glow,
  onPrimaryContainer: MusicColors.accent,
  secondary: MusicColors.violet,
  onSecondary: MusicColors.background,
  secondaryContainer: MusicColors.violetSurface,
  onSecondaryContainer: Color(0xFFE1D5FF),
  tertiary: MusicColors.rose,
  onTertiary: MusicColors.background,
  surface: MusicColors.surface,
  onSurface: MusicColors.text,
  onSurfaceVariant: MusicColors.muted,
  surfaceContainerLowest: MusicColors.background,
  surfaceContainerLow: MusicColors.surface,
  surfaceContainer: MusicColors.surface,
  surfaceContainerHigh: MusicColors.elevated,
  surfaceContainerHighest: Color(0xFF252E44),
  outline: MusicColors.outline,
  outlineVariant: Color(0xFF242D43),
  error: MusicColors.error,
  onError: MusicColors.background,
  errorContainer: Color(0xFF46232E),
  onErrorContainer: Color(0xFFFFD9DF),
);

const _lightScheme = ColorScheme.light(
  primary: Color(0xFF006D80),
  onPrimary: Colors.white,
  primaryFixedDim: Color(0xFF296CC3),
  primaryContainer: Color(0xFFE1F2F8),
  onPrimaryContainer: Color(0xFF005165),
  secondary: Color(0xFF7150A0),
  onSecondary: Colors.white,
  secondaryContainer: Color(0xFFF0E8FC),
  onSecondaryContainer: Color(0xFF492875),
  tertiary: Color(0xFFB43D73),
  onTertiary: Colors.white,
  surface: Color(0xFFF5F7FC),
  onSurface: Color(0xFF18243B),
  onSurfaceVariant: Color(0xFF56647D),
  surfaceContainerLowest: Color(0xFFF5F7FC),
  surfaceContainerLow: Colors.white,
  surfaceContainer: Color(0xFFF0F3FA),
  surfaceContainerHigh: Color(0xFFE9EEF8),
  surfaceContainerHighest: Color(0xFFE1E8F4),
  outline: Color(0xFFBDCAE0),
  outlineVariant: Color(0xFFDCE3F0),
  error: Color(0xFFB42344),
  onError: Colors.white,
  errorContainer: Color(0xFFFFDCE3),
  onErrorContainer: Color(0xFF70001F),
  scrim: Color(0x9918243B),
);

/// Semantic colors read from the inherited theme, including animated changes.
class MusicPalette {
  const MusicPalette(this.scheme);
  final ColorScheme scheme;
  bool get isLight => scheme.brightness == Brightness.light;
  Color get background => scheme.surfaceContainerLowest;
  Color get surface => scheme.surfaceContainerLow;
  Color get elevated => scheme.surfaceContainerHigh;
  Color get accent => scheme.primary;
  Color get onAccent => scheme.onPrimary;
  Color get blue => scheme.primaryFixedDim;
  Color get violet => scheme.secondary;
  Color get rose => scheme.tertiary;
  Color get text => scheme.onSurface;
  Color get muted => scheme.onSurfaceVariant;
  Color get outline => scheme.outline;
  Color get error => scheme.error;
  Color get glow => scheme.primaryContainer;
  Color get violetSurface => scheme.secondaryContainer;
  Color get scrim => scheme.scrim;
  Color get record => MusicColors.record;
}

extension MusicThemeContext on BuildContext {
  MusicPalette get musicColors => MusicPalette(Theme.of(this).colorScheme);
}

ThemeData musicTheme({
  Brightness brightness = Brightness.dark,
  bool tvMode = false,
}) {
  final colors = MusicPalette(
    brightness == Brightness.dark ? _darkScheme : _lightScheme,
  );
  // TV 模式下强化焦点边框与高亮反馈，便于遥控器远距离识别当前焦点。
  WidgetStateProperty<BorderSide?>? tvFocusBorder({BorderSide? normal}) {
    if (!tvMode) return normal == null ? null : WidgetStatePropertyAll(normal);
    return WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return BorderSide(color: colors.accent, width: 2.5);
      }
      return normal;
    });
  }

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    visualDensity: tvMode ? VisualDensity.comfortable : VisualDensity.standard,
    focusColor: tvMode ? colors.accent.withValues(alpha: 0.28) : null,
    scaffoldBackgroundColor: colors.background,
    colorScheme: colors.scheme,
    listTileTheme: tvMode
        ? ListTileThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            selectedTileColor: colors.glow.withValues(alpha: 0.7),
          )
        : null,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: colors.text,
      centerTitle: false,
      systemOverlayStyle: brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    textTheme: ThemeData(brightness: brightness).textTheme
        .apply(bodyColor: colors.text, displayColor: colors.text),
    dividerColor: colors.outline,
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.background,
      surfaceTintColor: Colors.transparent,
      indicatorColor: colors.glow,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? colors.accent
              : colors.muted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          color: states.contains(WidgetState.selected)
              ? colors.accent
              : colors.muted,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surface,
      hintStyle: TextStyle(color: colors.muted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: colors.accent),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.accent,
      selectionColor: Color(0x504FACFE),
      selectionHandleColor: colors.accent,
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        side: tvFocusBorder(),
        backgroundColor: tvMode
            ? WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? colors.accent.withValues(alpha: 0.22)
                    : null,
              )
            : null,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48))
          .copyWith(side: tvFocusBorder()),
    ),
    outlinedButtonTheme: tvMode
        ? OutlinedButtonThemeData(
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
              side: tvFocusBorder(normal: BorderSide(color: colors.outline)),
            ),
          )
        : null,
    textButtonTheme: tvMode
        ? TextButtonThemeData(
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
              side: tvFocusBorder(),
            ),
          )
        : null,
    chipTheme: ChipThemeData(
      backgroundColor: colors.surface,
      selectedColor: colors.glow,
      checkmarkColor: colors.accent,
      side: BorderSide(color: colors.outline),
      labelStyle: TextStyle(color: colors.text),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: colors.accent,
      inactiveTrackColor: colors.outline,
      thumbColor: colors.accent,
      overlayColor: Color(0x2067E8F9),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: colors.accent),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.elevated,
      contentTextStyle: TextStyle(color: colors.text),
      actionTextColor: colors.accent,
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: colors.muted,
      showDragHandle: true,
    ),
  );
}
