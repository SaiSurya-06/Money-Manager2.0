import 'package:flutter/material.dart';

/// A month (or a year) between two arrows.
class MonthRow extends StatelessWidget {
  const MonthRow(
    this.label, {
    super.key,
    required this.onPrevious,
    required this.onNext,
    this.previous = 'Previous',
    this.next = 'Next',
  });

  final String label;
  final VoidCallback? onPrevious, onNext;

  /// The arrows' tooltips.
  final String previous, next;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          IconButton(tooltip: previous, onPressed: onPrevious, icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          ),
          IconButton(tooltip: next, onPressed: onNext, icon: const Icon(Icons.chevron_right)),
        ],
      );
}
