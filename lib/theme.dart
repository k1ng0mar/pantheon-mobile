import 'package:flutter/material.dart';

import 'services/app_preferences.dart';

/// Pantheon design tokens, from the approved 92-screen design.
///
/// Light first: true neutral #FAFAFA ground, white surface, #111111 ink,
/// #E5E5E5 hairlines. Flat brand purple #7223FF is the one primary; black
/// stays for text, the handled card, and the active tab. Dark is the same
/// system on near-black, with the purple lifted slightly for contrast.
///
/// The palette is brightness-aware: [P.apply] selects the dark or light
/// [_Palette] (called once per frame by the app root before building), and
/// the dynamic colors are exposed as static getters so every existing
/// `P.surface` / `PT.small` reference follows the active theme without
/// being rewritten. Brand, status, radii and font families stay `static
/// const`, they are identical in both modes.
class _Palette {
  final Color bg;
  final Color surface;
  final Color tonal;
  final Color tabBar;
  final Color border;
  final Color borderStrong;
  final Color divider;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color inkFaint;

  const _Palette({
    required this.bg,
    required this.surface,
    required this.tonal,
    required this.tabBar,
    required this.border,
    required this.borderStrong,
    required this.divider,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.inkFaint,
  });
}

const _darkPalette = _Palette(
  bg: Color(0xFF111111),
  surface: Color(0xFF1C1C1C),
  tonal: Color(0xFF262626),
  tabBar: Color(0xFF161616),
  border: Color(0xFF2C2C2C),
  borderStrong: Color(0xFF3D3D3D),
  divider: Color(0xFF262626),
  ink: Color(0xFFF5F5F5),
  inkSecondary: Color(0xFFC9C9C9),
  inkMuted: Color(0xFFA3A3A3),
  inkFaint: Color(0xFF6E6E6E),
);

const _lightPalette = _Palette(
  bg: Color(0xFFFAFAFA),
  surface: Color(0xFFFFFFFF),
  tonal: Color(0xFFF0F0F0),
  tabBar: Color(0xFFFFFFFF),
  border: Color(0xFFE5E5E5),
  borderStrong: Color(0xFFD4D4D4),
  divider: Color(0xFFE5E5E5),
  ink: Color(0xFF111111),
  inkSecondary: Color(0xFF3D3D3D),
  inkMuted: Color(0xFF666666),
  inkFaint: Color(0xFF8A8A8A),
);

class P {
  static _Palette _current = _lightPalette;

  /// Select the active palette. The app root calls this at the top of
  /// every build with the resolved brightness.
  static Brightness _brightness = Brightness.light;

  static bool get isDark => _brightness == Brightness.dark;

  static void apply(Brightness brightness) {
    _brightness = brightness;
    _current = brightness == Brightness.light ? _lightPalette : _darkPalette;
  }

  // User custom-color overrides (null = palette default). Set by the app
  // root from AppPreferences every build.
  static Color? _accentOv;
  static Color? _bgOv;
  static Color? _surfaceOv;
  static Color? _tonalOv;

  static void setCustomColors({
    Color? accent,
    Color? bg,
    Color? surface,
    Color? tonal,
  }) {
    // Brand ruling: purple #7223FF is the one primary, everywhere.
    // A stored custom accent from an older build is ignored, never
    // applied, so the accent cannot drift off-brand.
    _accentOv = null;
    _bgOv = bg;
    _surfaceOv = surface;
    _tonalOv = tonal;
  }

  // Brand purple, locked by ruling (see setCustomColors).
  /// Accent for text and indicators. Dark lifts it to the design's
  /// #9A6BFF so purple text keeps contrast on near-black; filled
  /// surfaces use [accentFill], which stays flat brand purple.
  static Color get accent =>
      _accentOv ?? (isDark ? const Color(0xFF9A6BFF) : accentDeep);
  static const accentFill = Color(0xFF7223FF);

  /// The design's purple wash (#EFE7FF in light).
  static Color get accentSoft =>
      isDark ? const Color(0xFF2A1B4D) : const Color(0xFFEFE7FF);
  static const accentDeep = Color(0xFF7223FF);

  /// The handled card and the active tab: black in light, purple in dark
  /// (the design's one colour ruling, both ways).
  static Color get handled => isDark ? accentFill : const Color(0xFF111111);
  static Color get onHandled => Colors.white;

  // Dynamic surfaces
  static Color get bg => _bgOv ?? _current.bg; // page
  static Color get surface => _surfaceOv ?? _current.surface; // cards
  static Color get tonal =>
      _tonalOv ?? _current.tonal; // filled tonal: fields, chips
  static Color get tabBar => _current.tabBar;

  // Dynamic hairlines (never shadows)
  static Color get border => _current.border;
  static Color get borderStrong => _current.borderStrong;
  static Color get divider => _current.divider;

  // Dynamic ink
  static Color get ink => _current.ink;
  static Color get inkSecondary => _current.inkSecondary;
  static Color get inkMuted => _current.inkMuted;
  static Color get inkFaint => _current.inkFaint;

  // Status (identical in both modes)
  static const ok = Color(0xFF1E7A46);
  static const warn = Color(0xFFB26A00);
  static const err = Color(0xFFB3261E);
  static const info = Color(0xFF7223FF);
  static const live = Color(0xFF7223FF);

  // Shape
  static const r4 = 4.0;
  static const r8 = 12.0;
  static const r12 = 16.0;
  static const r14 = 16.0;
  static const r16 = 24.0;
  static const r18 = 24.0;
  static const r20 = 24.0;
  static const r28 = 28.0;

  // Design geometry, named for what they measure. The r* aliases above
  // stay for existing call sites; new code uses these.
  static const pagePadding = 20.0; // screen gutter, every tab root
  static const cardPadding = 18.0;
  static const cardRadius = 24.0;
  static const buttonRadius = 14.0;
  static const fieldRadius = 16.0;
  static const tileRadius = 14.0; // 42dp agent/session tiles
  static const tileSize = 42.0;
  static const sheetRadius = 28.0;
  static const tabBarRadius = 30.0;
  static const tabBarClearance = 120.0; // list bottom padding under the bar

  /// Flat brand purple. Kept under the old name so call sites that asked
  /// for the brand fill get the design's flat primary, never a gradient.
  static const gradient = LinearGradient(
    colors: [Color(0xFF7223FF), Color(0xFF7223FF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Home hero wash: white through the greeting, lilac behind the
  /// suggestion pills, brand purple at the foot (the home mockup).
  /// The stops are sampled from the mockup so the wash runs continuously
  /// behind the bottom bar with no seam.
  static LinearGradient get homeGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        // Stops are the mockup's 844dp fractions mapped onto the device
        // content height (844 - 16 system bar = 828dp), so each colour
        // lands on the same absolute line as the design.
        stops: const [0.0, 0.428, 0.581, 0.673, 0.775, 0.866, 0.968, 1.0],
        colors: isDark
            ? const [
                Color(0xFF111111),
                Color(0xFF111111),
                Color(0xFF1A1129),
                Color(0xFF221438),
                Color(0xFF2C1750),
                Color(0xFF3A1B8F),
                Color(0xFF5B20DA),
                Color(0xFF7223FF),
              ]
            : const [
                Color(0xFFFFFFFF),
                Color(0xFFFFFFFF),
                Color(0xFFF3EDFF),
                Color(0xFFE4D6FF),
                Color(0xFFCFB5FF),
                Color(0xFFA87DFC),
                Color(0xFF8342FF),
                Color(0xFF792EFF),
              ],
      );

  /// Translucent white pill fill over the home wash (the mockup's
  /// suggestion chips take the lilac of the gradient behind them).
  static Color get accentGlass =>
      isDark ? const Color(0x332A1B4D) : const Color(0x80FFFFFF);

  static const scrim = Color(0x99111111);

  /// The page wash every tab page sits on: white over lilac in light,
  /// near-black over deep purple in dark. The home hero wash
  /// ([homeGradient]) runs purple to the foot; the flat tab pages stay
  /// on this lighter wash so their cards keep contrast.
  static LinearGradient get wash => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? const [
                Color(0xFF111111),
                Color(0xFF17102A),
                Color(0xFF241640),
              ]
            : const [
                Color(0xFFFFFFFF),
                Color(0xFFF8F3FF),
                Color(0xFFE7D9FF),
              ],
      );
}

/// Typography: Clash Display (display), Satoshi (body), JetBrains Mono (machine).
///
/// Styles are getters (not const) because they reference the dynamic palette.
class PT {
  static const displayFamily = 'ClashDisplay';
  static const bodyFamily = 'Satoshi';
  static const monoFamily = 'JetBrainsMono';

  /// User-chosen body font (Appearance page). Display and mono stay fixed.
  static String get _bodyFont => AppPreferences.instance.bodyFont.value;

  static TextStyle get screenTitle => TextStyle(
        fontFamily: displayFamily,
        fontSize: 28,
        fontWeight: FontWeight.w600,
        color: P.ink,
        letterSpacing: -0.28,
        height: 1.15,
      );
  static TextStyle get appBarTitle => TextStyle(
        fontFamily: displayFamily,
        fontSize: 22,
        fontWeight: FontWeight.w500,
        color: P.ink,
        letterSpacing: -0.25,
      );
  static TextStyle get sectionTitle => TextStyle(
        fontFamily: displayFamily,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: P.ink,
        letterSpacing: -0.25,
      );
  static TextStyle get cardTitle => TextStyle(
        fontFamily: displayFamily,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: P.ink,
      );
  static TextStyle get body => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: P.ink,
        height: 1.45,
      );
  static TextStyle get rowTitle => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: P.ink,
        height: 1.4,
      );
  static TextStyle get label => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: P.ink,
      );
  static TextStyle get small => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
        color: P.inkSecondary,
        height: 1.4,
      );
  static TextStyle get meta => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: P.inkMuted,
      );
  static TextStyle get faint => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 11,
        fontWeight: FontWeight.w400,
        color: P.inkFaint,
      );

  /// The overline: 11sp uppercase group label. Section headers that
  /// name a group of work use [sectionTitle] instead, as the design
  /// does (Pinned, Today, Now); overlines are for quiet metadata.
  static TextStyle get overline => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: P.inkMuted,
        letterSpacing: 1.1,
      );

  /// Page subtitle under a screen title: 15sp secondary.
  static TextStyle get sub => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 15,
        fontWeight: FontWeight.w400,
        color: P.inkMuted,
        height: 1.45,
      );

  /// Home hero greeting and prompt, per the home mockup: a light display
  /// word and a slate secondary line on the white-to-lilac wash.
  static TextStyle get heroGreeting => TextStyle(
        fontFamily: displayFamily,
        fontSize: 34,
        fontWeight: FontWeight.w400,
        color: P.ink,
        letterSpacing: -0.5,
        height: 1.1,
      );
  static TextStyle get heroSubtitle => TextStyle(
        fontFamily: _bodyFont,
        fontSize: 16.8,
        fontWeight: FontWeight.w400,
        color: P.isDark ? const Color(0xFFB5ADC9) : const Color(0xFF6E6880),
        height: 1.35,
      );

  static TextStyle get monoSm => TextStyle(
        fontFamily: monoFamily,
        fontSize: 11,
        fontWeight: FontWeight.w400,
        color: P.inkSecondary,
      );
  static TextStyle get mono => TextStyle(
        fontFamily: monoFamily,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: P.inkSecondary,
      );
  static TextStyle get monoEyebrow => TextStyle(
        fontFamily: monoFamily,
        fontSize: 10,
        fontWeight: FontWeight.w500,
        color: P.inkFaint,
        letterSpacing: 0.8,
      );
}

/// Build the Pantheon [ThemeData] for [brightness]. Applies the matching
/// palette first so every `P.*` reference captured below belongs to it
/// (colors are immutable, so this is safe to call for both modes in one
/// frame, the caller re-applies the live brightness afterwards).
ThemeData pantheonTheme(Brightness brightness, {bool compact = false}) {
  P.apply(brightness);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: P.accent,
    onPrimary: Colors.white,
    secondary: P.accentDeep,
    onSecondary: Colors.white,
    surface: P.surface,
    onSurface: P.ink,
    error: P.err,
    onError: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: P.bg,
    splashFactory: InkSparkle.splashFactory,
    dividerColor: P.divider,
    visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
    appBarTheme: AppBarTheme(
      backgroundColor: P.bg,
      foregroundColor: P.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: P.pagePadding,
      titleTextStyle: PT.appBarTitle,
    ),
    cardTheme: CardThemeData(
      color: P.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(P.r16),
        side: BorderSide(color: P.border, width: 1),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: P.tonal,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.fieldRadius),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.fieldRadius),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.fieldRadius),
        borderSide: BorderSide(color: P.accent, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.fieldRadius),
        borderSide: BorderSide(color: P.err, width: 2),
      ),
      labelStyle: PT.meta,
      hintStyle: TextStyle(
        fontFamily: PT.bodyFamily,
        fontSize: 15,
        color: P.inkFaint,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: P.surface,
      modalBackgroundColor: P.surface,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(P.sheetRadius)),
      ),
      // Sheets draw their own styled handle (SheetHandle); the framework
      // handle on top of it showed two pills on every sheet.
      showDragHandle: false,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF111111),
      contentTextStyle: PT.small.copyWith(color: Colors.white),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(P.fieldRadius)),
      behavior: SnackBarBehavior.floating,
    ),
    textTheme: TextTheme(
      displayLarge: PT.screenTitle,
      titleLarge: PT.appBarTitle,
      titleMedium: PT.sectionTitle,
      bodyLarge: PT.body,
      bodyMedium: PT.small,
      labelLarge: PT.label,
    ),
  );
}

/// Compact number formatting: 1.2K, 3.4M.
String compactNum(num n) {
  if (n >= 1e9) return '${(n / 1e9).toStringAsFixed(1)}B';
  if (n >= 1e6) return '${(n / 1e6).toStringAsFixed(1)}M';
  if (n >= 1e3) return '${(n / 1e3).toStringAsFixed(1)}K';
  return n.toStringAsFixed(0);
}

String money(num usd) {
  final v = usd.toDouble();
  // Sub-cent but nonzero costs: show the floor as "<$0.01" rather than
  // a misleading "$0.00".
  if (v > 0 && v < 0.01) return '<\$0.01';
  return '\$${v.toStringAsFixed(2)}';
}

/// Absolute clock time: "10:29pm".
String clockTime(int tsMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(tsMs);
  var h = dt.hour % 12;
  if (h == 0) h = 12;
  final ap = dt.hour < 12 ? 'am' : 'pm';
  return '$h:${dt.minute.toString().padLeft(2, '0')}$ap';
}

/// Day divider label: Today / Yesterday / "Sep 28".
String dayLabel(DateTime day) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  return '${months[day.month - 1]} ${day.day}';
}

String timeAgo(int tsMs, {bool future = false}) {
  final dt = DateTime.fromMillisecondsSinceEpoch(tsMs);
  final d =
      future ? dt.difference(DateTime.now()) : DateTime.now().difference(dt);
  String date() =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  if (future) {
    if (d.inMinutes < 1) return 'now';
    if (d.inMinutes < 60) return 'in ${d.inMinutes}m';
    if (d.inMinutes < 24 * 60) return 'in ${d.inHours}h';
    if (d.inDays < 30) return 'in ${d.inDays}d';
    return 'on ${date()}';
  }
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  return date();
}
