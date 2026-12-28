// lib/theme/app_theme.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/common/premium_background.dart';

/// Fixed colours. For anything that differs between the dark and light theme use [AppPalette].
abstract class AppColors {
  // Dark palette
  static const darkBackground   = Color(0xFF0B0B10);
  static const darkOnSurface    = Color(0xFFEAEAF0);

  // Light palette
  static const lightBackground  = Color(0xFFF4F4F8);
  static const lightOnSurface   = Color(0xFF0D0D1A);
  static const lightOnSurfaceMut = Color(0xFF5A5A72);

  // Semantic — shared
  static const gold             = Color(0xFFD4AF37); // primary gold token
  static const expense          = Color(0xFFE53935);
  static const expenseDark      = Color(0xFFC62828); // small text on light bg
  static const income           = Color(0xFF00E676); // dark mode
  static const error            = Color(0xFFCF6679); // Material error (not expense)
  static const shimmerBase      = Color(0xFF1C1C2E); // dark shimmer
  static const shimmerHighlight = Color(0xFF2E2E45); // dark shimmer highlight
  static const shimmerBaseLt    = Color(0xFFE8E9EF); // light shimmer
  static const shimmerHighLt    = Color(0xFFF4F5F8); // light shimmer highlight
  static const dialogDark       = Color(0xFF1E1E2E); // dialogs and sheets, dark mode
  static const inkDark          = Color(0xFF1A1A26); // dark text on light surfaces
  static const mutedText        = Color(0xFF6C6C7D);
}

/// Colours by meaning, for the current theme. Text colours here pass 4.5:1 on the page and on glass.
class AppPalette {
  const AppPalette._({
    required this.dark,
    required this.ink,
    required this.muted,
    required this.gold,
    required this.income,
    required this.expense,
    required this.incomeMark,
    required this.expenseMark,
    required this.canvas,
    required this.raised,
    required this.well,
    required this.line,
    required this.glass,
    required this.lamp,
    required this.cool,
  });

  static AppPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;

  final bool dark;

  /// Main text, and secondary text.
  final Color ink, muted;

  /// Gold as text or an icon: what is selected or can be tapped. Buttons are filled with [AppColors.gold].
  final Color gold;

  /// Money in or under budget. Money out, over budget, errors and delete.
  final Color income, expense;

  /// The same two as bars, lines and slices of a chart. Their lightness differs too, so they stay apart for someone
  /// who does not see red and green as different.
  final Color incomeMark, expenseMark;

  /// The page itself, and what floats above it (dialogs, menus).
  final Color canvas, raised;

  /// Something pressed into the glass (fields, bar tracks), and a hairline.
  final Color well, line;

  /// The fill of a glass surface, from the lit corner to the far one.
  final List<Color> glass;

  /// The light in the room: a warm lamp and cool daylight.
  final Color lamp, cool;

  /// The phone's own bars: no colour of theirs, and icons that read on the page.
  SystemUiOverlayStyle get systemBars => (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: canvas,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      );

  /// [color] as text or an icon: a colour someone picked, or one made for the other theme, moved towards the ink
  /// until it reads at 4.5:1 on the page and on what floats above it. [tint] is how much of that colour already lies
  /// under it. Small text on a card needs [pane] as its [ground]; an icon there reads without, and keeps more colour.
  Color legible(Color color, {double tint = 0, Color? ground}) {
    // Of page and raised, the one that is closer to the ink.
    final surface = Color.alphaBlend(color.withValues(alpha: tint), ground ?? (dark ? raised : canvas));
    double contrast(Color c) {
      final a = c.computeLuminance() + 0.05, b = surface.computeLuminance() + 0.05;
      return a > b ? a / b : b / a;
    }

    var result = color;
    for (var step = 1; step <= 10 && contrast(result) < 4.5; step++) {
      result = Color.lerp(color, ink, step / 10)!;
    }
    return result;
  }

  /// A card where its glass is lightest.
  Color get pane => Color.alphaBlend(glass.first, raised);

  /// The ground of a field or a track. In the light it is opaque: seen through, the gold light of a hero turns it tan.
  Color get field => dark ? well : Color.alphaBlend(well, raised);

  /// Gold under what is chosen, and under an icon without a colour of its own.
  Color get goldTint => AppColors.gold.withValues(alpha: dark ? 0.18 : 0.28);

  /// The outline of the chosen one among several, so that it is not told by its hue alone.
  Color chosen([Color? color]) => (color ?? gold).withValues(alpha: dark ? 0.6 : 0.8);

  /// The parts of a whole, from the largest to the smallest: one gold in five steps, each still apart from the next
  /// and from the card.
  List<Color> get goldSteps => dark
      ? [for (final alpha in const [1.0, 0.74, 0.54, 0.4, 0.29]) gold.withValues(alpha: alpha)]
      : const [Color(0xFF7D5F05), Color(0xFF9F7D17), Color(0xFFC09B2E), Color(0xFFD8BC5E), Color(0xFFE2CC8C)];

  /// The soft shadow under a pane. On the dark page there is nothing for it to darken.
  List<BoxShadow>? get shadow =>
      dark ? null : const [BoxShadow(color: Color(0x0F0D0D1A), blurRadius: 24, offset: Offset(0, 8))];

  /// The palette's shade for a state that a shared rule (healthScoreBand, safeTodayNote) names with a stock colour.
  Color state(Color? color) => switch (color) {
        Colors.greenAccent || Colors.tealAccent || Colors.green => income,
        Colors.orangeAccent => gold,
        AppColors.expense => expense,
        null => ink,
        _ => muted,
      };

  static const _dark = AppPalette._(
    dark: true,
    ink: AppColors.darkOnSurface,
    muted: Color(0xFFB8B8CB), // 4.5:1 even where the lamp of a hero is brightest
    gold: AppColors.gold,
    income: Color(0xFF3DDC97),
    expense: Color(0xFFFF7B73),
    incomeMark: Color(0xFF35B57E),
    expenseMark: Color(0xFFD13F37),
    canvas: AppColors.darkBackground,
    raised: Color(0xFF1C1C26),
    well: Color(0x4D000000),
    line: Color(0x1AFFFFFF),
    glass: [Color(0x17FFFFFF), Color(0x0AFFFFFF)],
    lamp: Color(0xFFE8A93A),
    cool: Color(0xFF5B6AA8),
  );

  static const _light = AppPalette._(
    dark: false,
    ink: AppColors.lightOnSurface,
    muted: AppColors.lightOnSurfaceMut,
    gold: Color(0xFF735700),
    income: Color(0xFF116535), // 4.5:1 on the engraving of a hero too
    expense: AppColors.expenseDark,
    incomeMark: Color(0xFF2E9E68),
    expenseMark: Color(0xFFB3261E),
    canvas: AppColors.lightBackground,
    raised: Color(0xFFFFFFFF),
    well: Color(0x0D0D0D1A),
    line: Color(0x1A0D0D1A),
    glass: [Color(0xE6FFFFFF), Color(0x99FFFFFF)],
    lamp: Color(0xFFF5C65A),
    cool: Color(0xFFB9C2EE),
  );
}

/// The rim of every glass surface. It catches the lamp at the top left and fades towards the far corner.
class GlassEdge extends ShapeBorder {
  const GlassEdge(this.radius, {required this.dark});

  final BorderRadius radius;
  final bool dark;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(radius.toRRect(rect));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.drawRRect(
      radius.toRRect(rect).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0x57FFE9BF), Color(0x1FFFFFFF), Color(0x0FFFFFFF)]
              : const [Color(0x00FFFFFF), Color(0x140D0D1A), Color(0x1F0D0D1A)],
          stops: const [0, 0.4, 1],
        ).createShader(rect),
    );
  }

  @override
  ShapeBorder scale(double t) => GlassEdge(radius * t, dark: dark);

  @override
  bool operator ==(Object other) => other is GlassEdge && other.radius == radius && other.dark == dark;

  @override
  int get hashCode => Object.hash(radius, dark);
}

/// Gives every page its own lit canvas. The light belongs to the page, so nothing shows through while one page
/// replaces another; pages only make their Scaffold transparent.
class _LitPageTransitions extends PageTransitionsBuilder {
  const _LitPageTransitions(this.base);

  final PageTransitionsBuilder base;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => base.delegatedTransition;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      base.buildTransitions(route, context, animation, secondaryAnimation, PremiumBackground(child: child));
}

/// The type scale: 11 12 14 16 20 24 32 40 48, each on a line height that is a multiple of 4.
/// Pages use these through Theme.of(context).textTheme. 11 is for chart axes, calendar cells and badges only.
TextTheme _typeScale(Color ink, Color muted) {
  TextStyle s(double size, double line, FontWeight weight, {double tracking = 0, Color? color}) => TextStyle(
        fontSize: size,
        height: line / size,
        fontWeight: weight,
        letterSpacing: tracking,
        leadingDistribution: TextLeadingDistribution.even,
        color: color ?? ink,
      );
  const bold = FontWeight.w600, medium = FontWeight.w500, regular = FontWeight.w400;
  return TextTheme(
    displayLarge: s(48, 56, bold, tracking: -1),
    displayMedium: s(40, 48, bold, tracking: -0.5), // the one lead figure of a page
    displaySmall: s(32, 40, bold, tracking: -0.5),
    headlineLarge: s(32, 40, bold, tracking: -0.5),
    headlineMedium: s(24, 32, bold, tracking: -0.25),
    headlineSmall: s(20, 28, bold),
    titleLarge: s(20, 28, bold),
    titleMedium: s(16, 24, bold),
    titleSmall: s(14, 20, bold),
    bodyLarge: s(16, 24, regular),
    bodyMedium: s(14, 20, regular),
    bodySmall: s(12, 16, regular, color: muted),
    labelLarge: s(14, 20, medium),
    labelMedium: s(12, 16, medium, color: muted),
    labelSmall: s(11, 16, medium, color: muted),
  );
}

/// The value of a dropdown: bodyLarge on a tight line. A dropdown clips its value to a box one font size high, which
/// cuts the tails off g and y once the phone's text is larger than normal.
extension DropdownText on TextTheme {
  TextStyle? get dropdown => bodyLarge?.copyWith(height: 1, leadingDistribution: TextLeadingDistribution.proportional);
}

class AppTheme {
  static ThemeData get dark => _buildTheme(AppPalette._dark);
  static ThemeData get light => _buildTheme(AppPalette._light);

  // Backwards compatibility getters
  static ThemeData get darkTheme => dark;
  static ThemeData get lightTheme => light;

  static ThemeData _buildTheme(AppPalette c) {
    final text = _typeScale(c.ink, c.muted);
    const onGold = AppColors.darkBackground;
    RoundedRectangleBorder rounded(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
    GlassEdge glassEdge(double r) => GlassEdge(BorderRadius.circular(r), dark: c.dark);
    OutlineInputBorder fieldBorder(Color color, [double width = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color, width: width),
        );
    WidgetStateProperty<T> selected<T>(T on, T off) =>
        WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? on : off);
    final filledButton = ElevatedButton.styleFrom(
      backgroundColor: AppColors.gold,
      foregroundColor: onGold,
      disabledBackgroundColor: c.line,
      disabledForegroundColor: c.muted,
      iconColor: onGold, // without it Flutter paints icons in the primary colour: gold on gold
      disabledIconColor: c.muted,
      elevation: 0,
      minimumSize: const Size(64, 48),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      shape: rounded(12),
      textStyle: text.titleSmall,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: c.dark ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme(
        brightness: c.dark ? Brightness.dark : Brightness.light,
        primary: AppColors.gold,
        onPrimary: onGold,
        primaryContainer: c.dark ? const Color(0xFF332A12) : const Color(0xFFF7E9BE),
        onPrimaryContainer: c.dark ? const Color(0xFFF3D98B) : c.gold,
        secondary: AppColors.gold,
        onSecondary: onGold,
        secondaryContainer: c.dark ? const Color(0xFF332A12) : const Color(0xFFF7E9BE),
        onSecondaryContainer: c.dark ? const Color(0xFFF3D98B) : c.gold,
        error: c.expense,
        onError: c.dark ? onGold : Colors.white,
        errorContainer: c.dark ? const Color(0xFF3A1618) : const Color(0xFFFFDAD6),
        onErrorContainer: c.dark ? const Color(0xFFFFB3AD) : const Color(0xFF410002),
        surface: c.canvas,
        onSurface: c.ink,
        onSurfaceVariant: c.muted,
        surfaceContainerHighest: c.raised,
        surfaceContainerHigh: c.raised,
        surfaceContainer: c.raised,
        surfaceContainerLow: c.raised,
        outline: c.line,
        outlineVariant: c.line,
        scrim: Colors.black,
        inverseSurface: c.ink,
        onInverseSurface: c.canvas,
        inversePrimary: AppColors.gold,
      ),
      textTheme: text,
      // Stays opaque: the privacy cover hides balances with it.
      scaffoldBackgroundColor: c.canvas,
      canvasColor: c.raised,
      cardColor: c.raised,
      dividerColor: c.line,
      hintColor: c.muted,
      splashColor: AppColors.gold.withValues(alpha: 0.10),
      highlightColor: AppColors.gold.withValues(alpha: 0.06),
      iconTheme: IconThemeData(color: c.ink, size: 24),
      pageTransitionsTheme: PageTransitionsTheme(builders: {
        for (final platform in TargetPlatform.values)
          platform: _LitPageTransitions(
              const PageTransitionsTheme().builders[platform] ?? const ZoomPageTransitionsBuilder()),
      }),

      // Bars
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: c.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        systemOverlayStyle: c.systemBars,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: Colors.transparent,
        selectedItemColor: c.gold,
        unselectedItemColor: c.muted,
        selectedLabelStyle: text.labelMedium!.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: text.labelMedium,
        showUnselectedLabels: true,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.gold,
        unselectedLabelColor: c.muted,
        labelStyle: text.titleSmall,
        unselectedLabelStyle: text.labelLarge,
        indicator: UnderlineTabIndicator(
          borderSide: const BorderSide(color: AppColors.gold, width: 2),
          borderRadius: BorderRadius.circular(2),
        ),
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: c.line,
      ),

      // Surfaces
      cardTheme: CardThemeData(
        color: c.glass.first,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: glassEdge(16),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 24,
        shadowColor: Colors.black54,
        insetPadding: const EdgeInsets.all(24),
        shape: glassEdge(24),
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.raised,
        surfaceTintColor: Colors.transparent,
        shape: GlassEdge(const BorderRadius.vertical(top: Radius.circular(24)), dark: c.dark),
        showDragHandle: true,
        dragHandleColor: c.muted.withValues(alpha: 0.5),
      ),
      drawerTheme: DrawerThemeData(
        shape: GlassEdge(const BorderRadius.horizontal(right: Radius.circular(24)), dark: c.dark),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: glassEdge(16),
        textStyle: text.bodyMedium,
        labelTextStyle: WidgetStatePropertyAll(text.bodyMedium),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF262633),
        contentTextStyle: text.bodyMedium!.copyWith(color: Colors.white),
        actionTextColor: const Color(0xFFF3D98B),
        shape: rounded(12),
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.all(16),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: const Color(0xFF262633), borderRadius: BorderRadius.circular(8)),
        textStyle: text.bodySmall!.copyWith(color: Colors.white),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
      // Without this Android paints scrollbars in the highlight colour, which is gold here.
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(c.muted.withValues(alpha: 0.5)),
        thickness: const WidgetStatePropertyAll(4),
        radius: const Radius.circular(4),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: c.muted,
        selectedColor: c.gold,
        selectedTileColor: c.goldTint,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        shape: rounded(12),
        titleTextStyle: text.titleSmall,
        subtitleTextStyle: text.bodySmall,
      ),
      expansionTileTheme: ExpansionTileThemeData(
        iconColor: c.gold,
        collapsedIconColor: c.muted,
        textColor: c.gold,
        collapsedTextColor: c.ink,
        childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        shape: const Border(),
        collapsedShape: const Border(),
      ),

      // Buttons
      elevatedButtonTheme: ElevatedButtonThemeData(style: filledButton),
      filledButtonTheme: FilledButtonThemeData(style: filledButton),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          iconColor: c.gold,
          backgroundColor: c.glass.last,
          side: BorderSide(color: c.line),
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: rounded(12),
          textStyle: text.titleSmall,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.gold,
          iconColor: c.gold,
          minimumSize: const Size(48, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          textStyle: text.titleSmall,
          shape: rounded(12),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.gold,
        foregroundColor: onGold,
        elevation: 4,
        shape: rounded(16),
        extendedTextStyle: text.titleSmall!.copyWith(color: onGold),
      ),

      // Choices and fields
      chipTheme: ChipThemeData(
        backgroundColor: c.well,
        selectedColor: c.goldTint,
        disabledColor: c.line,
        labelStyle: text.labelLarge!.copyWith(
            color: WidgetStateColor.resolveWith((states) => states.contains(WidgetState.selected) ? c.gold : c.ink)),
        secondaryLabelStyle: text.labelLarge!.copyWith(color: c.gold),
        side: WidgetStateBorderSide.resolveWith(
            (states) => BorderSide(color: states.contains(WidgetState.selected) ? c.chosen() : c.line)),
        shape: const StadiumBorder(),
        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        iconTheme: IconThemeData(color: c.muted, size: 16),
        checkmarkColor: c.gold,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: selected(onGold, c.muted),
        trackColor: selected(AppColors.gold, c.well),
        trackOutlineColor: selected(Colors.transparent, c.line),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: selected(AppColors.gold, Colors.transparent),
        checkColor: const WidgetStatePropertyAll(onGold),
        side: BorderSide(color: c.muted, width: 2),
        shape: rounded(4),
      ),
      radioTheme: RadioThemeData(fillColor: selected(c.gold, c.muted)),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.gold,
        inactiveTrackColor: c.line,
        thumbColor: AppColors.gold,
        overlayColor: AppColors.gold.withValues(alpha: 0.12),
        valueIndicatorColor: c.raised,
        valueIndicatorTextStyle: text.labelSmall!.copyWith(color: c.ink),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.field,
        contentPadding: const EdgeInsets.all(16),
        border: fieldBorder(c.line),
        enabledBorder: fieldBorder(c.line),
        disabledBorder: fieldBorder(c.line),
        focusedBorder: fieldBorder(AppColors.gold, 2),
        errorBorder: fieldBorder(c.expense),
        focusedErrorBorder: fieldBorder(c.expense, 2),
        errorMaxLines: 3,
        hintStyle: text.bodyLarge!.copyWith(color: c.muted),
        labelStyle: text.bodyLarge!.copyWith(color: c.muted),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) => text.bodyLarge!.copyWith(
            color: states.contains(WidgetState.error)
                ? c.expense
                : states.contains(WidgetState.focused)
                    ? c.gold
                    : c.muted)),
        prefixIconColor: c.muted,
        suffixIconColor: c.muted,
        helperStyle: text.bodySmall,
        errorStyle: text.bodySmall!.copyWith(color: c.expense),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppColors.gold,
        selectionColor: AppColors.gold.withValues(alpha: 0.3),
        selectionHandleColor: AppColors.gold,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: AppColors.gold,
        linearTrackColor: c.line,
        circularTrackColor: c.line,
        linearMinHeight: 8,
        refreshBackgroundColor: c.raised,
      ),

      // Pickers
      datePickerTheme: DatePickerThemeData(
        backgroundColor: c.raised,
        rangePickerBackgroundColor: c.raised,
        surfaceTintColor: Colors.transparent,
        headerForegroundColor: c.ink,
        shape: glassEdge(24),
        dayForegroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
            ? onGold
            : states.contains(WidgetState.disabled)
                ? c.muted.withValues(alpha: 0.5)
                : c.ink),
        dayBackgroundColor: selected(AppColors.gold, Colors.transparent),
        todayForegroundColor: selected(onGold, c.gold),
        todayBackgroundColor: selected(AppColors.gold, Colors.transparent),
        todayBorder: const BorderSide(color: AppColors.gold),
        rangeSelectionBackgroundColor: c.goldTint,
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: c.raised,
        shape: glassEdge(24),
        hourMinuteColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected) ? c.goldTint : c.well),
        dialBackgroundColor: c.well,
        dialHandColor: AppColors.gold,
        dayPeriodColor: c.goldTint,
        dayPeriodTextColor: c.ink,
        dayPeriodBorderSide: BorderSide(color: c.line),
      ),
    );
  }
}
