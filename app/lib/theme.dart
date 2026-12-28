import 'package:flutter/material.dart';

import 'models/entry.dart';
import 'models/trends.dart';

/// One tinted colour pair: the circle or header behind an icon, the icon on
/// it, and a deeper line colour for sparklines and charts.
class Tint {
  const Tint(this.bg, this.fg, this.line);

  final Color bg;
  final Color fg;
  final Color line;
}

/// The colour groups entries are drawn in.
enum TintKind { feed, pump, diaper, routine, medicine, measurement, other }

TintKind tintKindOf(EntryType type, [OtherKind kind = OtherKind.other]) => switch (type) {
      EntryType.breast || EntryType.bottle || EntryType.breastMilk => TintKind.feed,
      EntryType.pump => TintKind.pump,
      EntryType.diaper => TintKind.diaper,
      EntryType.routine => TintKind.routine,
      EntryType.other => switch (kind) {
          OtherKind.medicine => TintKind.medicine,
          OtherKind.measurement => TintKind.measurement,
          OtherKind.other => TintKind.other,
        },
    };

/// The app's colours for one brightness. Read with `context.colors`.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.panel,
    required this.card,
    required this.ink,
    required this.muted,
    required this.pill,
    required this.divider,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.selected,
    required this.chosen,
    required this.onChosen,
    required this.danger,
    required this.tints,
  });

  final Color bg;

  /// The curved area at the top of Today.
  final Color panel;
  final Color card;
  final Color ink;
  final Color muted;

  /// Summary pills, round icon buttons and other soft fills on a card.
  final Color pill;
  final Color divider;

  /// Main buttons: filled buttons and the add buttons.
  final Color primary;
  final Color onPrimary;

  /// What is running or switched on, and Material's own highlights. [onPrimary] goes on it.
  final Color accent;

  /// Soft marks: the chosen tab and calendar day, avatars, borders.
  final Color selected;

  /// The fill of a chosen chip or segment, and what is written on it.
  final Color chosen;
  final Color onChosen;

  /// Behind the white bin when an entry is swiped away.
  final Color danger;
  final Map<TintKind, Tint> tints;

  Tint tint(TintKind kind) => tints[kind]!;
  Tint tintFor(EntryType type) => tint(tintKindOf(type));

  static const light = AppColors(
    bg: Color(0xFFE9E7E1),
    panel: Color(0xFFF6F4F1),
    card: Colors.white,
    ink: Color(0xFF263241),
    muted: Color(0xFF5C6570),
    pill: Color(0xFFF1EFEA),
    divider: Color(0xFFE2DFD8),
    primary: Color(0xFF17192C),
    onPrimary: Colors.white,
    accent: Color(0xFF5962A4),
    selected: Color(0xFFDDDFEF),
    chosen: Color(0xFF5962A4),
    onChosen: Colors.white,
    danger: Color(0xFFA33A2E),
    tints: {
      TintKind.feed: Tint(Color(0xFFE8CFC0), Color(0xFF263241), Color(0xFF8E6A57)),
      TintKind.pump: Tint(Color(0xFFC9DAE5), Color(0xFF263241), Color(0xFF4F7189)),
      TintKind.diaper: Tint(Color(0xFFCBDFD8), Color(0xFF263241), Color(0xFF4F7A6C)),
      TintKind.routine: Tint(Color(0xFFDDD5EA), Color(0xFF263241), Color(0xFF6E6290)),
      TintKind.medicine: Tint(Color(0xFFEBD3D6), Color(0xFF263241), Color(0xFF8E5A63)),
      TintKind.measurement: Tint(Color(0xFFE4E0CC), Color(0xFF263241), Color(0xFF6F6640)),
      TintKind.other: Tint(Color(0xFFFFFFFF), Color(0xFF263241), Color(0xFF5C6570)),
    },
  );

  static const dark = AppColors(
    bg: Color(0xFF15191E),
    panel: Color(0xFF1A2026),
    card: Color(0xFF1F262D),
    ink: Color(0xFFE8ECEF),
    muted: Color(0xFFA3ADB7),
    pill: Color(0xFF29313A),
    divider: Color(0xFF2E3740),
    primary: Color(0xFFB9CCD9),
    onPrimary: Color(0xFF15191E),
    accent: Color(0xFFB9CCD9),
    selected: Color(0xFF3D5A73),
    chosen: Color(0xFF3D5A73),
    onChosen: Color(0xFFE8ECEF),
    danger: Color(0xFFA33A2E),
    tints: {
      TintKind.feed: Tint(Color(0xFF5A4237), Color(0xFFF2D6C8), Color(0xFFD9A58C)),
      TintKind.pump: Tint(Color(0xFF34495A), Color(0xFFD3E3EC), Color(0xFF8FB2CB)),
      TintKind.diaper: Tint(Color(0xFF30473F), Color(0xFFD2E6DE), Color(0xFF86C2A9)),
      TintKind.routine: Tint(Color(0xFF433B5C), Color(0xFFE3DDF2), Color(0xFFB2A5DD)),
      TintKind.medicine: Tint(Color(0xFF574046), Color(0xFFF2DADE), Color(0xFFD59BA5)),
      TintKind.measurement: Tint(Color(0xFF494535), Color(0xFFECE8D4), Color(0xFFC0B78A)),
      TintKind.other: Tint(Color(0xFF29313A), Color(0xFFE8ECEF), Color(0xFFB9CCD9)),
    },
  );

  @override
  AppColors copyWith({Color? bg, Color? accent}) => AppColors(
        bg: bg ?? this.bg,
        panel: panel,
        card: card,
        ink: ink,
        muted: muted,
        pill: pill,
        divider: divider,
        primary: primary,
        onPrimary: onPrimary,
        accent: accent ?? this.accent,
        selected: selected,
        chosen: chosen,
        onChosen: onChosen,
        danger: danger,
        tints: tints,
      );

  @override
  AppColors lerp(AppColors? other, double t) => t < 0.5 || other == null ? this : other;
}

extension AppColorsOf on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
}

/// The icon for each kind of entry.
IconData iconFor(EntryType type) => switch (type) {
      EntryType.breast => Icons.favorite_rounded,
      EntryType.bottle => Icons.local_drink_rounded,
      EntryType.breastMilk => Icons.water_drop_rounded,
      EntryType.pump => Icons.opacity_rounded,
      EntryType.diaper => Icons.baby_changing_station_rounded,
      EntryType.routine => Icons.wb_sunny_rounded,
      EntryType.other => Icons.edit_note_rounded,
    };

/// Headings and the interface use Google Sans; the "Oh baby baby!" wordmark
/// keeps Nunito.
const uiFont = 'Google Sans';
const wordmarkFont = 'Nunito';

/// Sign-up, sign-in and "Who are you to the baby?": all navy, on the design's
/// lighter page. It has no dark version, so dark is the app's own.
ThemeData accountTheme(Brightness brightness) => brightness == Brightness.dark
    ? buildTheme(brightness)
    : buildTheme(brightness, AppColors.light.copyWith(bg: AppColors.light.panel, accent: AppColors.light.primary));

ThemeData buildTheme(Brightness brightness, [AppColors? colors]) {
  final c = colors ?? (brightness == Brightness.dark ? AppColors.dark : AppColors.light);
  final scheme = ColorScheme.fromSeed(
    seedColor: c.accent,
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onPrimary,
    surface: c.card,
    onSurface: c.ink,
  );
  final base = brightness == Brightness.dark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  final text = base.textTheme.apply(fontFamily: uiFont, bodyColor: c.ink, displayColor: c.ink);
  final pill = StadiumBorder(side: BorderSide(color: c.ink.withValues(alpha: 0.85)));
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.divider,
    extensions: [c],
    textTheme: text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 30),
      headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, fontSize: 26),
      headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 22),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 20),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, fontSize: 16),
      titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 16),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, color: c.muted),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 15),
    ),
    dividerTheme: DividerThemeData(color: c.divider, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.primary,
        foregroundColor: c.onPrimary,
        minimumSize: const Size.fromHeight(52),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: uiFont, fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.ink,
        side: BorderSide(color: c.ink.withValues(alpha: 0.85)),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: uiFont, fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.ink,
        textStyle: const TextStyle(fontFamily: uiFont, fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.card,
      selectedColor: c.chosen,
      shape: pill,
      labelStyle: TextStyle(
        fontFamily: uiFont,
        color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? c.onChosen : c.ink),
        fontWeight: FontWeight.w700,
        fontSize: 14,
      ),
      side: BorderSide(color: c.ink.withValues(alpha: 0.85)),
      showCheckmark: false,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: false,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.card,
      indicatorColor: c.selected,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStatePropertyAll(TextStyle(fontFamily: uiFont, fontSize: 13, color: c.ink)),
      iconTheme: WidgetStatePropertyAll(IconThemeData(color: c.ink)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.ink,
      contentTextStyle: TextStyle(fontFamily: uiFont, color: c.bg),
      actionTextColor: c.selected,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.onPrimary : c.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.pill),
    ),
    dialogTheme: DialogThemeData(backgroundColor: c.card, surfaceTintColor: Colors.transparent),
    datePickerTheme: DatePickerThemeData(backgroundColor: c.card, surfaceTintColor: Colors.transparent),
    timePickerTheme: TimePickerThemeData(backgroundColor: c.card),
  );
}
