import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/daos/category_dao.dart';
import '../../core/utils/currency_formatter.dart';
import '../../models/category.dart';
import '../../providers/auth_provider.dart';
import '../../providers/categories_provider.dart';
import '../../theme/app_theme.dart';

/// Asks what should happen to a category's records and performs the choice.
/// Returns a short confirmation message, or null when the user cancelled or
/// the operation failed (in which case nothing was changed).
Future<String?> confirmAndDeleteCategory(
  BuildContext context,
  WidgetRef ref,
  Category category,
) async {
  final notifier = ref.read(categoriesProvider.notifier);
  final usage = await notifier.getUsage(category.id!);
  if (!context.mounted) return null;
  final currency = ref.read(authProvider).profile?.preferredCurrency ?? 'INR';

  final choice = await showDialog<_Choice>(
    context: context,
    builder: (_) => _DeleteDialog(category: category, usage: usage, currency: currency),
  );
  if (choice == null) return null;

  final ok = await notifier.deleteCategory(
    category.id!,
    action: choice.action,
    targetId: choice.targetId,
  );
  if (!ok) {
    return null;
  }
  return switch (choice.action) {
    CategoryDeleteAction.archive when usage.isInUse =>
      '"${category.name}" archived. History is unchanged.',
    CategoryDeleteAction.moveToUncategorized =>
      '"${category.name}" deleted. Transactions moved to Uncategorized.',
    CategoryDeleteAction.moveToCategory =>
      '"${category.name}" deleted. Transactions moved.',
    _ => '"${category.name}" deleted.',
  };
}

class _Choice {
  final CategoryDeleteAction action;
  final int? targetId;
  const _Choice(this.action, this.targetId);
}

class _DeleteDialog extends ConsumerStatefulWidget {
  final Category category;
  final CategoryUsage usage;
  final String currency;
  const _DeleteDialog({
    required this.category,
    required this.usage,
    required this.currency,
  });

  @override
  ConsumerState<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends ConsumerState<_DeleteDialog> {
  CategoryDeleteAction _action = CategoryDeleteAction.archive;
  int? _targetId;

  List<Category> _targets() {
    final source = widget.category;
    return ref
        .read(categoriesProvider)
        .selectableCategories
        .where((c) =>
            c.id != source.id &&
            c.type != 'person' &&
            (source.type == 'both' ? c.type == 'both' : c.type == source.type || c.type == 'both'))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final usage = widget.usage;
    final name = widget.category.name;
    final text = Theme.of(context).textTheme;
    final deleteStyle =
        ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white);

    if (!usage.isInUse) {
      return AlertDialog(
        title: Text('Delete $name?'),
        content: const Text('Nothing uses this category, so it will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
            style: deleteStyle,
            onPressed: () =>
                Navigator.pop(context, const _Choice(CategoryDeleteAction.archive, null)),
            child: const Text('Delete'),
          ),
        ],
      );
    }

    final total = CurrencyFormatter.formatMinorUnits(
        CurrencyFormatter.fromStored(usage.transactionTotalMinor, widget.currency), widget.currency);
    final targets = _targets();
    final canConfirm =
        _action != CategoryDeleteAction.moveToCategory || _targetId != null;

    return AlertDialog(
      title: Text('Delete $name?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(TextSpan(
              text: 'This category contains ${usage.transactionCount} '
                  'transaction${usage.transactionCount == 1 ? '' : 's'} totaling ',
              children: [
                TextSpan(text: total, style: text.titleSmall),
                if (usage.budgetCount > 0)
                  TextSpan(text: ', ${usage.budgetCount} budget${usage.budgetCount == 1 ? '' : 's'}'),
                if (usage.templateCount > 0)
                  TextSpan(text: ', ${usage.templateCount} saved template${usage.templateCount == 1 ? '' : 's'}'),
                const TextSpan(text: '.'),
              ],
            )),
            const SizedBox(height: 8),
            const Text('Choose what should happen to them. Nothing is changed until you confirm.'),
            RadioListTile<CategoryDeleteAction>(
              contentPadding: EdgeInsets.zero,
              value: CategoryDeleteAction.archive,
              groupValue: _action,
              onChanged: (v) => setState(() => _action = v!),
              title: const Text('Archive category (recommended)'),
              subtitle: const Text('Keeps every historical classification and report.'),
            ),
            RadioListTile<CategoryDeleteAction>(
              contentPadding: EdgeInsets.zero,
              value: CategoryDeleteAction.moveToUncategorized,
              groupValue: _action,
              onChanged: (v) => setState(() => _action = v!),
              title: const Text('Move to Uncategorized'),
            ),
            RadioListTile<CategoryDeleteAction>(
              contentPadding: EdgeInsets.zero,
              value: CategoryDeleteAction.moveToCategory,
              groupValue: _action,
              onChanged: targets.isEmpty ? null : (v) => setState(() => _action = v!),
              title: const Text('Move to another category'),
            ),
            if (_action == CategoryDeleteAction.moveToCategory) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                isExpanded: true,
                value: _targetId,
                style: text.dropdown,
                hint: const Text('Select a category'),
                items: [
                  for (final c in targets)
                    DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _targetId = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          style: _action == CategoryDeleteAction.archive ? null : deleteStyle,
          onPressed: canConfirm
              ? () => Navigator.pop(context, _Choice(_action, _targetId))
              : null,
          child: Text(_action == CategoryDeleteAction.archive ? 'Archive' : 'Delete'),
        ),
      ],
    );
  }
}
