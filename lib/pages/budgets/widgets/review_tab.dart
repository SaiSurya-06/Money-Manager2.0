import 'package:flutter/material.dart';
import 'financial_info.dart';
import '../../../providers/monthly_budget_summary_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../core/utils/currency_formatter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/planning_state_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/page_hero.dart';

class ReviewTab extends ConsumerStatefulWidget {
  const ReviewTab({super.key});

  @override
  ConsumerState<ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends ConsumerState<ReviewTab> {
  String? _selectedMood;
  final Set<String> _selectedReasonTags = {};
  final _notesController = TextEditingController();

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planningStateProvider);
    final notifier = ref.read(planningStateProvider.notifier);

    final currentMonth = DateTime.now().toIso8601String().substring(0, 7);
    final checkins = state.checkins
        .where((checkin) => checkin.weekEndDate.startsWith('${state.selectedMonth}-'))
        .toList();

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    final summary = ref.watch(monthlyBudgetSummaryProvider(null));
    final currency = ref.watch(authProvider.select((state) => state.profile?.preferredCurrency)) ?? 'INR';
    const checkinTitle = 'Sunday Weekly Check-in', historyTitle = 'Review History';
    // Without a budget there is no figure, so the first heading leads the page.
    final lead = summary.totalBudgetMinor > 0
        ? null
        : state.selectedMonth == currentMonth
            ? checkinTitle
            : checkins.isNotEmpty
                ? historyTitle
                : null;
    return SingleChildScrollView(
      clipBehavior: Clip.none, // the hero is also painted behind the app bar
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (summary.totalBudgetMinor > 0)
            PageHero(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), // 24 with the empty space under the last figure
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FinancialValue(FinancialMetric.utilization,
                    '${(100 * summary.totalSpentMinor / summary.totalBudgetMinor).toStringAsFixed(1)}%',
                    style: text.displayMedium),
                  const SizedBox(height: 8),
                  FinancialValue(
                    summary.remainingMinor < 0 ? FinancialMetric.exceeded
                        : state.selectedMonth.compareTo(currentMonth) < 0 ? FinancialMetric.savings
                        : FinancialMetric.remainingBudget,
                    CurrencyFormatter.format(summary.remainingMinor.abs() / 100, currency),
                    style: text.titleMedium?.copyWith(color: summary.remainingMinor < 0 ? palette.expense : null),
                  ),
                ],
              ),
            ),
          if (lead != null) PageHero(child: Text(lead, style: text.headlineMedium)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.selectedMonth == currentMonth) ...[
                  // 1. Sunday Weekly Check-in Card
                  if (lead != checkinTitle) ...[
                    Text(checkinTitle, style: text.titleMedium),
                    const SizedBox(height: 8),
                  ],
                  GlassmorphismCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('How did your spending go this week?', style: text.titleSmall),
                        const SizedBox(height: 16),

                        // Mood Selector Row
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildMoodButton('😀', 'great'),
                            _buildMoodButton('🙂', 'good'),
                            _buildMoodButton('😐', 'okay'),
                            _buildMoodButton('😟', 'bad'),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Reason Tags (visible if mood is neutral or bad)
                        if (_selectedMood != null) ...[
                          Text(
                            _selectedMood == 'bad' || _selectedMood == 'okay'
                                ? 'What unexpected events happened?'
                                : 'Any specific drivers this week?',
                            style: text.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8, // the chips' touch targets keep the lines apart
                            children: [
                              _buildReasonChip('Unexpected Bills'),
                              _buildReasonChip('Medical'),
                              _buildReasonChip('Travel'),
                              _buildReasonChip('Shopping'),
                              _buildReasonChip('Dining Out'),
                              _buildReasonChip('Other'),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Notes input
                        TextField(
                          controller: _notesController,
                          maxLines: 2,
                          decoration: const InputDecoration(labelText: 'Add some details / notes...'),
                        ),
                        const SizedBox(height: 16),

                        ElevatedButton(
                          onPressed: _selectedMood != null
                              ? () async {
                                  final tags = _selectedReasonTags.join(',');
                                  final saved = await notifier.submitWeeklyCheckin(
                                    _selectedMood!,
                                    tags.isNotEmpty ? tags : null,
                                    _notesController.text.isNotEmpty ? _notesController.text : null,
                                  );

                                  if (!mounted || !context.mounted) return;
                                  if (!saved) {
                                    // The entries stay so the user can try again (#29).
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('The check-in could not be saved. Please try again.'),
                                        backgroundColor: AppColors.expenseDark,
                                      ),
                                    );
                                    return;
                                  }
                                  setState(() {
                                    _selectedMood = null;
                                    _selectedReasonTags.clear();
                                    _notesController.clear();
                                  });

                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Weekly check-in submitted successfully!')),
                                  );
                                }
                              : null,
                          child: const Text('Submit Weekly Review'),
                        ),
                      ],
                    ),
                  ),
                ],

                if (state.selectedMonth != currentMonth && summary.totalBudgetMinor <= 0 && checkins.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 64),
                    child: EmptyState('No budget or check-ins for this month.', icon: Icons.event_note_outlined),
                  ),

                // 2. Previous Check-ins History
                if (checkins.isNotEmpty) ...[
                  if (lead != historyTitle) ...[
                    if (state.selectedMonth == currentMonth) const SizedBox(height: 24),
                    Text(historyTitle, style: text.titleMedium),
                    const SizedBox(height: 8),
                  ],
                  GlassmorphismCard(
                    padding: EdgeInsets.zero,
                    child: ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      itemCount: checkins.length,
                      separatorBuilder: (context, index) => const Divider(height: 1, indent: 72),
                      itemBuilder: (context, index) {
                        final checkin = checkins[index];

                        String moodEmoji = '😀';
                        if (checkin.mood == 'good') moodEmoji = '🙂';
                        if (checkin.mood == 'okay') moodEmoji = '😐';
                        if (checkin.mood == 'bad') moodEmoji = '😟';

                        return ListTile(
                          leading: _emoji(moodEmoji, 40),
                          title: Text('Week Ending: ${checkin.weekEndDate}', style: text.titleSmall),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (checkin.reasonTags != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text('Drivers: ${checkin.reasonTags}', style: text.bodySmall),
                                ),
                              if (checkin.notes != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text('Notes: ${checkin.notes}', style: text.bodySmall),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// [emoji] in the middle of a box of [size], smaller only if very large text needs it.
  Widget _emoji(String emoji, double size) => SizedBox.square(
        dimension: size,
        child: Center(
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(emoji, style: Theme.of(context).textTheme.headlineMedium)),
        ),
      );

  Widget _buildMoodButton(String emoji, String moodValue) {
    final palette = AppPalette.of(context);
    final isSelected = _selectedMood == moodValue;
    return Semantics(
      button: true,
      selected: isSelected,
      label: moodValue,
      child: GestureDetector(
        onTap: () => setState(() => _selectedMood = moodValue),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isSelected ? palette.goldTint : palette.well,
            shape: BoxShape.circle,
            border: Border.all(color: isSelected ? palette.gold : palette.line, width: isSelected ? 2 : 1),
          ),
          child: _emoji(emoji, 56),
        ),
      ),
    );
  }

  Widget _buildReasonChip(String tag) {
    final isSelected = _selectedReasonTags.contains(tag);
    return ChoiceChip(
      label: Text(tag),
      selected: isSelected,
      onSelected: (selected) {
        setState(() {
          if (selected) {
            _selectedReasonTags.add(tag);
          } else {
            _selectedReasonTags.remove(tag);
          }
        });
      },
    );
  }
}
