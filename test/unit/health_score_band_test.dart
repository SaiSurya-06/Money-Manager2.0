import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/dashboard/widgets/summary_cards.dart';
import 'package:money_manager/theme/app_theme.dart';

/// The dashboard card and the Trend Analytics ring take their label and colour from one
/// helper, so a score of 72 is teal 'Good' and 48 red 'Critical' on both (MISS-4).
void main() {
  test('MISS-4 every screen uses the dashboard score bands', () {
    expect(healthScoreBand(null), (label: 'Unavailable', color: Colors.grey));
    expect(healthScoreBand(48), (label: 'Critical', color: AppColors.expense));
    expect(healthScoreBand(50), (label: 'Fair', color: Colors.orangeAccent));
    expect(healthScoreBand(72), (label: 'Good', color: Colors.tealAccent));
    expect(healthScoreBand(85), (label: 'Excellent', color: Colors.greenAccent));
  });
}
