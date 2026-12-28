import 'package:flutter/material.dart';

import '../../../core/agent/ui_adapter.dart';
import '../../../theme/app_theme.dart';
import '../../dashboard/widgets/summary_cards.dart' show healthScoreBand;

/// The assistant's health score card. Shows a number only for a score that
/// came from FinancialHealthCalculator.
class HealthScoreComponent extends StatelessWidget {
  const HealthScoreComponent({super.key, required this.data});
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final score =
        data['source'] == financialHealthSource ? (data['overallScore'] as num?)?.toDouble() : null;
    final text = Theme.of(context).textTheme;
    if (score == null) {
      return Text(
          data['noRecords'] == true ? 'Not enough data to score this period yet' : 'Health score unavailable',
          style: text.bodySmall);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 40,
          height: 40,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(
                value: score / 100.0,
                color: AppPalette.of(context).state(healthScoreBand(score).color),
                strokeAlign: CircularProgressIndicator.strokeAlignInside,
              ),
              Center(
                child: FittedBox(child: Text(score.toStringAsFixed(0), style: text.titleSmall)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text('Health Score', style: text.labelMedium),
      ],
    );
  }
}

/// Removes scores that older builds wrote into saved assistant messages.
String withoutLegacyScores(String text) => text
    .split('\n')
    .where((line) => !line.contains('**Savings Rate**:') && !line.contains('savings rate is healthy ('))
    .join('\n')
    .replaceAll(RegExp(r'\**\d+(\.\d+)?\s*/\s*100\**'), 'unavailable');
