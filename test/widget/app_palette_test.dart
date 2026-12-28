import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/analytics/widgets/overview_tab.dart' show safeTodayNote;
import 'package:money_manager/pages/dashboard/widgets/summary_cards.dart' show healthScoreBand;
import 'package:money_manager/theme/app_theme.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
    testWidgets('any colour reads as text in the ${theme.brightness.name} theme', (tester) async {
      late AppPalette palette;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Builder(builder: (context) {
          palette = AppPalette.of(context);
          return const SizedBox();
        }),
      ));

      final own = [palette.ink, palette.muted, palette.gold, palette.income, palette.expense];
      final picked = [
        for (var hue = 0; hue < 360; hue += 30)
          for (final lightness in [0.0, 0.2, 0.5, 0.8, 1.0])
            HSLColor.fromAHSL(1, hue.toDouble(), 1, lightness).toColor(),
      ];
      for (final surface in [palette.canvas, palette.raised]) {
        // The outline of what is chosen has to stand out without its hue.
        expect(_contrast(Color.alphaBlend(palette.chosen(), surface), surface), greaterThanOrEqualTo(3));
        for (final color in own) {
          expect(_contrast(color, surface), greaterThanOrEqualTo(4.5), reason: '$color on $surface');
        }
        for (final color in picked) {
          expect(_contrast(palette.legible(color), surface), greaterThanOrEqualTo(4.5), reason: '$color on $surface');
          final pill = Color.alphaBlend(color.withValues(alpha: 0.14), surface);
          expect(_contrast(palette.legible(color, tint: 0.14), pill), greaterThanOrEqualTo(4.5), reason: '$color on $pill');
        }
      }
      // A pill on a card.
      for (final color in picked) {
        final pill = Color.alphaBlend(color.withValues(alpha: 0.14), palette.pane);
        expect(_contrast(palette.legible(color, tint: 0.14, ground: palette.pane), pill), greaterThanOrEqualTo(4.5), reason: '$color');
      }
      // The chosen segment of a track: in gold, or in the choice's own colour.
      final track = Color.alphaBlend(palette.field, palette.raised);
      expect(_contrast(palette.gold, Color.alphaBlend(palette.goldTint, track)), greaterThanOrEqualTo(4.5));
      for (final color in [palette.income, palette.expense]) {
        final chosen = Color.alphaBlend(color.withValues(alpha: 0.2), track);
        expect(_contrast(palette.legible(color, tint: 0.2), chosen), greaterThanOrEqualTo(4.5), reason: '$color');
      }
      // A colour that already reads keeps the person's choice.
      expect(palette.legible(palette.gold), palette.gold);

      // The shared rules' stock colours become this theme's own; an unknown one would turn grey.
      expect([90.0, 72.0, 55.0, 30.0, null].map((score) => palette.state(healthScoreBand(score).color)),
          [palette.income, palette.income, palette.gold, palette.expense, palette.muted]);
      expect([100.0, 0.0, -1.0].map((left) => palette.state(safeTodayNote(left, hasLimit: true, capped: true).color)),
          [palette.income, palette.ink, palette.expense]);
    });
  }
}
