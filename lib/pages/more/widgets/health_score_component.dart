import 'package:flutter/material.dart';

import '../../../core/agent/ui_adapter.dart';

/// The assistant's health score card. Shows a number only for a score that
/// came from FinancialHealthCalculator.
class HealthScoreComponent extends StatelessWidget {
  const HealthScoreComponent({super.key, required this.data});
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final score =
        data['source'] == financialHealthSource ? (data['overallScore'] as num?)?.toDouble() : null;
    const color = Colors.tealAccent;
    if (score == null) {
      return Text(
          data['noRecords'] == true ? 'Not enough data to score this period yet' : 'Health score unavailable',
          style: const TextStyle(fontSize: 12, color: Colors.grey));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 32,
          height: 32,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(
                value: score / 100.0,
                strokeWidth: 2,
                backgroundColor: color.withValues(alpha: 0.1),
                valueColor: const AlwaysStoppedAnimation<Color>(color),
              ),
              Center(
                child: Text(score.toStringAsFixed(0),
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: color)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Text('Health Score',
            style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.w600)),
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
