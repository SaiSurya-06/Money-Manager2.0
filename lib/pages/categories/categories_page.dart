import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/category.dart';
import '../../../providers/categories_provider.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../widgets/common/status_pill.dart';
import 'category_delete_dialog.dart';
import 'category_form.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glass_sheet.dart';

class CategoriesPage extends ConsumerStatefulWidget {
  const CategoriesPage({super.key});

  @override
  ConsumerState<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends ConsumerState<CategoriesPage> {
  bool _showArchived = false;

  void _openCategoryForm(BuildContext context, [Category? category]) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => CategoryForm(category: category),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categoriesState = ref.watch(categoriesProvider);
    final visible = categoriesState.categories
        .where((c) =>
            c.type != 'transfer' &&
            !(c.isSystem && c.name == 'Uncategorized') &&
            (_showArchived || !c.isArchived))
        .toList();
    final hasArchived = categoriesState.categories.any((c) => c.isArchived);

    final expenseCategories = visible.where((c) => c.type == 'expense' && c.parentId == null).toList();
    final incomeCategories = visible.where((c) => c.type == 'income' && c.parentId == null).toList();
    final bothCategories = visible.where((c) => c.type == 'both' && c.parentId == null).toList();
    final personCategories = visible.where((c) => c.type == 'person' && c.parentId == null).toList();

    // Get sub-categories maps
    final Map<int, List<Category>> subCategories = {};
    for (var c in visible) {
      if (c.parentId != null) {
        subCategories.putIfAbsent(c.parentId!, () => []).add(c);
      }
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: const BarTitle('Manage Categories'),
        actions: [
          if (hasArchived || _showArchived)
            IconButton(
              tooltip: _showArchived ? 'Hide archived categories' : 'Show archived categories',
              icon: Icon(_showArchived ? Icons.inventory_2 : Icons.inventory_2_outlined),
              onPressed: () => setState(() => _showArchived = !_showArchived),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add category',
        onPressed: () => _openCategoryForm(context),
        child: const Icon(Icons.add),
      ),
      // The hero stays in place while the groups below it reload after a change.
      body: ListView(
        clipBehavior: Clip.none, // the hero is also painted behind the app bar
        // The last row clears the add button, and the phone's own buttons when the User Guide opened this page.
        padding: EdgeInsets.only(bottom: 88 + MediaQuery.paddingOf(context).bottom),
        children: [
          const PageHero(child: PageName('Manage Categories')),
          if (categoriesState.isLoading)
            const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
          else ...[
            if (expenseCategories.isNotEmpty)
              _buildGroup('Expense Categories', expenseCategories, subCategories),
            if (incomeCategories.isNotEmpty)
              _buildGroup('Income Categories', incomeCategories, subCategories),
            if (personCategories.isNotEmpty)
              _buildGroup('Person to Person (P2P) Categories', personCategories, subCategories),
            if (bothCategories.isNotEmpty)
              _buildGroup('Expense & Income Categories', bothCategories, subCategories),
          ],
        ],
      ),
    );
  }

  /// One pane per group. A sub-category follows its parent, set in and a size smaller, with no line between them.
  Widget _buildGroup(String title, List<Category> categories, Map<int, List<Category>> subCategories) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Read on its own, also when the group has a single row.
          Semantics(
            container: true,
            header: true,
            child: Text(title.toUpperCase(), style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: 8),
          GlassmorphismCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, category) in categories.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 72),
                  _buildCategoryTile(context, ref, category),
                  if (subCategories.containsKey(category.id))
                    ...subCategories[category.id]!.map((sub) => _buildCategoryTile(context, ref, sub, isSub: true)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryTile(BuildContext context, WidgetRef ref, Category category, {bool isSub = false}) {
    final hex = '0xFF${category.color.replaceAll("#", "")}';
    final color = Color(int.tryParse(hex) ?? 0xFF757575);
    final iconData = CategoryIconHelper.getIcon(category.icon);
    final text = Theme.of(context).textTheme;

    return Dismissible(
      key: Key('category_${category.id}'),
      direction: (category.isSystem || category.isArchived)
          ? DismissDirection.none
          : DismissDirection.endToStart,
      // The tile only disappears once the (explicit, confirmed) operation
      // succeeds and the list reloads; cancelling leaves everything as is.
      confirmDismiss: (direction) async {
        final message = await confirmAndDeleteCategory(context, ref, category);
        if (!context.mounted) return false;
        final messenger = ScaffoldMessenger.of(context);
        if (message != null) {
          messenger.showSnackBar(SnackBar(content: Text(message)));
        } else {
          final error = ref.read(categoriesProvider).errorMessage;
          if (error != null) {
            messenger.showSnackBar(SnackBar(content: Text(error), backgroundColor: AppColors.expenseDark));
          }
        }
        return false;
      },
      background: Container(
        color: AppColors.expenseDark,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      child: ListTile(
        onTap: () => _openCategoryForm(context, category),
        contentPadding:
            EdgeInsets.fromLTRB(isSub ? 40 : 16, 4, category.isArchived ? 4 : 16, 4), // Restore pads itself
        leading: IconTile(iconData, color: color, size: isSub ? 32 : 40),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              category.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: isSub ? text.labelLarge : text.titleSmall,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                StatusPill(category.type == 'both' ? 'EXPENSE & INCOME' : category.type.toUpperCase()),
                if (category.isArchived) const StatusPill('ARCHIVED'),
              ],
            ),
          ],
        ),
        trailing: category.isArchived
            ? TextButton(
                onPressed: () => ref.read(categoriesProvider.notifier).restoreCategory(category.id!),
                child: const Text('Restore'),
              )
            : const Icon(Icons.edit_outlined, size: 20),
      ),
    );
  }
}
