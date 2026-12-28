import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/finance/partner_filter.dart';
import '../../../providers/partner_sync_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glass_sheet.dart';
import '../../../widgets/common/picker_theme.dart';

extension PartnerFilterRows on PartnerFilter {
  /// This filter as it applies to [rows]: a choice they no longer hold is dropped.
  PartnerFilter on(List<PartnerTransaction> rows) => keeping(
        accounts: {for (final r in rows) r.accountName},
        categories: {for (final r in rows) r.categoryName},
      );

  bool shows(PartnerTransaction r) =>
      matches(type: r.type, account: r.accountName, category: r.categoryName, date: r.date);
}

/// Opens the filter of the partner's transactions, and shows how many filters are on.
class PartnerFilterButton extends StatelessWidget {
  const PartnerFilterButton({super.key, required this.filter, required this.rows, required this.onChanged});

  final PartnerFilter filter;

  /// The rows before any filter: what can be chosen is what they hold.
  final List<PartnerTransaction> rows;
  final ValueChanged<PartnerFilter> onChanged;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: filter.count == 0 ? 'Filters' : 'Filters, ${filter.count} on',
        icon: Badge(
          isLabelVisible: filter.count > 0,
          backgroundColor: AppColors.gold,
          textColor: AppColors.darkBackground,
          label: Text('${filter.count}'),
          child: const Icon(Icons.tune),
        ),
        onPressed: () async {
          FocusManager.instance.primaryFocus?.unfocus();
          final chosen = await showGlassSheet<PartnerFilter>(
            context: context,
            isScrollControlled: true,
            builder: (_) => PartnerFilterSheet(filter: filter, rows: rows),
          );
          if (chosen != null) onChanged(chosen);
        },
      );
}

/// Returns the chosen [PartnerFilter], or null when it is closed without a choice.
class PartnerFilterSheet extends StatefulWidget {
  const PartnerFilterSheet({super.key, required this.filter, required this.rows});
  final PartnerFilter filter;
  final List<PartnerTransaction> rows;

  @override
  State<PartnerFilterSheet> createState() => _PartnerFilterSheetState();
}

class _PartnerFilterSheetState extends State<PartnerFilterSheet> {
  late String? _type = widget.filter.type;
  late final Set<String> _accounts = {...widget.filter.accounts};
  late final Set<String> _categories = {...widget.filter.categories};
  late DateTime? _from = widget.filter.from;
  late DateTime? _to = widget.filter.to;

  PartnerFilter get _filter =>
      PartnerFilter(type: _type, accounts: {..._accounts}, categories: {..._categories}, from: _from, to: _to);

  static List<String> _names(Iterable<String> all) =>
      all.toSet().toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  Future<void> _pickDays() async {
    final today = DateUtils.dateOnly(DateTime.now());
    var first = today;
    var last = today;
    for (final day in [
      for (final r in widget.rows) DateUtils.dateOnly(r.date),
      if (_from != null) _from!,
      if (_to != null) _to!,
    ]) {
      if (day.isBefore(first)) first = day;
      if (day.isAfter(last)) last = day;
    }
    final from = _from;
    final to = _to;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: from == null || to == null ? null : DateTimeRange(start: from, end: to),
      builder: pickerTheme,
    );
    if (picked != null && mounted) {
      setState(() {
        _from = picked.start;
        _to = picked.end;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final month = (from: DateTime(now.year, now.month), to: DateTime(now.year, now.month + 1, 0));
    final before = (from: DateTime(now.year, now.month - 1), to: DateTime(now.year, now.month, 0));
    final days = (from: _from, to: _to);
    final anyTime = _from == null && _to == null;
    final own = !anyTime && days != month && days != before;
    final accounts = _names([for (final r in widget.rows) r.accountName]);
    final categories = _names([for (final r in widget.rows) r.categoryName]);
    final shown = widget.rows.where(_filter.shows).length;

    Widget group(String title, List<Widget> chips) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
              Wrap(spacing: 8, children: chips),
            ],
          ),
        );
    Widget one(String label, bool selected, VoidCallback choose) =>
        ChoiceChip(
          label: Text(label),
          // 'All' is narrower than its touch target and would stand off the margin.
          labelPadding: label == 'All' ? const EdgeInsets.symmetric(horizontal: 11) : null,
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => setState(choose),
        );
    Widget many(String label, Set<String> chosen) => FilterChip(
          label: Text(label),
          selected: chosen.contains(label),
          onSelected: (on) => setState(() => on ? chosen.add(label) : chosen.remove(label)),
        );
    void setDays(DateTime? from, DateTime? to) {
      _from = from;
      _to = to;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                group('Type', [
                  one('All', _type == null, () => _type = null),
                  one('Expense', _type == 'expense', () => _type = 'expense'),
                  one('Income', _type == 'income', () => _type = 'income'),
                  one('Transfer', _type == 'transfer', () => _type = 'transfer'),
                ]),
                group('Dates', [
                  one('Any time', anyTime, () => setDays(null, null)),
                  one('This month', days == month, () => setDays(month.from, month.to)),
                  one('Last month', days == before, () => setDays(before.from, before.to)),
                  ChoiceChip(
                    label: Text(own && _from != null && _to != null
                        ? '${DateFormat('d MMM y').format(_from!)} to ${DateFormat('d MMM y').format(_to!)}'
                        : 'Choose dates'),
                    selected: own,
                    showCheckmark: false,
                    onSelected: (_) => _pickDays(),
                  ),
                ]),
                if (accounts.length > 1) group('Accounts', [for (final a in accounts) many(a, _accounts)]),
                if (categories.length > 1) group('Categories', [for (final c in categories) many(c, _categories)]),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Row(
            children: [
              TextButton(
                onPressed: _filter.count == 0 ? null : () => Navigator.pop(context, const PartnerFilter()),
                child: const Text('Clear all'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, _filter),
                  child: Text(shown == 1 ? 'Show 1 transaction' : 'Show $shown transactions'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
