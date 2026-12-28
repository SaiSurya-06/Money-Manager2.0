import 'category_delete_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/category.dart';
import '../../../providers/categories_provider.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../../widgets/common/toast_notification.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/segment_track.dart';
import '../../../widgets/common/status_pill.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/color_swatch_button.dart';
import '../../widgets/common/menu_text.dart';

class CategoryForm extends ConsumerStatefulWidget {
  final Category? category;

  const CategoryForm({super.key, this.category});

  @override
  ConsumerState<CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends ConsumerState<CategoryForm> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _spendingLimitController;
  int? _selectedParentId;
  late String _selectedType; // 'income', 'expense', 'both'
  late String _selectedIcon;
  late String _selectedColor;
  String _iconSearchQuery = '';

  final List<String> _colors = [
    'E53935', // Red
    '4CAF50', // Green
    '1E88E5', // Blue
    'FFB300', // Amber
    '8E24AA', // Purple
    '00ACC1', // Cyan
    'FB8C00', // Orange
    'F06292', // Pink
    '4DB6AC', // Teal
    '795548', // Brown
    '757575', // Grey
    '3F51B5', // Indigo
  ];

  late List<String> _icons;

  String _getDarkVariant(String lightHex) {
    switch (lightHex.toUpperCase()) {
      case 'E53935': return 'B71C1C';
      case '4CAF50': return '1B5E20';
      case '1E88E5': return '0D47A1';
      case 'FFB300': return 'FF6F00';
      case '8E24AA': return '4A148C';
      case '00ACC1': return '006064';
      case 'FB8C00': return 'E65100';
      case 'F06292': return '880E4F';
      case '4DB6AC': return '004D40';
      case '795548': return '3E2723';
      case '757575': return '212121';
      case '3F51B5': return '1A237E';
      default: return '212121';
    }
  }

  @override
  void initState() {
    super.initState();
    final cat = widget.category;
    _nameController = TextEditingController(text: cat?.name ?? '');
    _nameController.addListener(() {
      if (mounted) setState(() {});
    });
    _spendingLimitController = TextEditingController(
      text: cat?.spendingLimit != null ? cat!.spendingLimit.toString() : '',
    );
    _selectedParentId = cat?.parentId;
    _selectedType = cat?.type ?? 'expense';
    _selectedIcon = cat?.icon ?? 'category';
    _selectedColor = cat?.color ?? '757575';
    _icons = CategoryIconHelper.getSelectableIcons();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _spendingLimitController.dispose();
    super.dispose();
  }

  bool _saving = false;

  /// One save at a time, so a double tap cannot add the category twice.
  Future<void> _saveOnce() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _save();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameController.text.trim();
    final isEdit = widget.category != null;
    final limitText = _spendingLimitController.text.trim();
    final spendingLimit = limitText.isNotEmpty ? double.tryParse(limitText) : null;

    bool success;
    if (isEdit) {
      final updated = widget.category!.copyWith(
        name: name,
        type: _selectedType,
        icon: _selectedIcon,
        color: _selectedColor,
        parentId: _selectedParentId,
        spendingLimit: spendingLimit,
        darkColor: _getDarkVariant(_selectedColor),
      );
      success = await ref.read(categoriesProvider.notifier).updateCategory(updated);
    } else {
      final newCat = Category(
        name: name,
        type: _selectedType,
        icon: _selectedIcon,
        color: _selectedColor,
        isDefault: false,
        parentId: _selectedParentId,
        spendingLimit: spendingLimit,
        darkColor: _getDarkVariant(_selectedColor),
      );
      final newId = await ref.read(categoriesProvider.notifier).addCategory(newCat);
      success = newId != null;
    }

    if (success && mounted) {
      ToastNotification.show(
        context,
        isEdit ? 'Category updated successfully!' : 'Category created successfully!',
      );
      Navigator.pop(context, true);
    } else if (mounted) {
      final error = ref.read(categoriesProvider).errorMessage ?? 'An error occurred';
      ToastNotification.show(context, error, isError: true);
    }
  }

  Future<void> _delete() async {
    final category = widget.category;
    if (category?.id == null) return;
    // The same dialog as the category list, so the message matches the action (#54).
    final message = await confirmAndDeleteCategory(context, ref, category!);
    if (!mounted) return;
    if (message != null) {
      ToastNotification.show(context, message);
      Navigator.pop(context, true);
      return;
    }
    final error = ref.read(categoriesProvider).errorMessage;
    if (error != null) ToastNotification.show(context, error, isError: true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    return Padding(
      // Outside the scroll view, so a focused field is never left behind the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.category == null ? 'Create Category' : 'Edit Category',
                style: text.titleLarge,
              ),
              const SizedBox(height: 16),

              // Live Preview Card
              Text('Live Preview', style: text.labelMedium),
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final hex = '0xFF${_selectedColor.replaceAll("#", "")}';
                  final color = Color(int.tryParse(hex) ?? 0xFF757575);
                  final iconData = CategoryIconHelper.getIcon(_selectedIcon);
                  final unnamed = _nameController.text.trim().isEmpty;
                  final name = unnamed ? 'Category Name' : _nameController.text;
                  final displayType = _selectedType == 'both' ? 'EXPENSE & INCOME' : _selectedType.toUpperCase();

                  return GlassmorphismCard(
                    child: Row(
                      children: [
                        IconTile(iconData, color: color, size: 56),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.headlineMedium?.copyWith(color: unnamed ? palette.muted : null),
                              ),
                              const SizedBox(height: 4),
                              StatusPill(displayType),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }
              ),
              const SizedBox(height: 24),

              // Name Field
              TextFormField(
                controller: _nameController,
                keyboardType: TextInputType.text,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Category Name',
                  prefixIcon: Icon(Icons.label_outline),
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Please enter a name';
                  return null;
                },
              ),
              const SizedBox(height: 24),

              // Type Selector Row
              Text('Category Type', style: text.labelMedium),
              const SizedBox(height: 8),
              SegmentTrack([
                for (final (type, label, color) in [
                  ('expense', 'Expense', palette.expense),
                  ('income', 'Income', palette.income),
                  ('both', 'Both', null),
                  ('person', 'Person', null),
                ])
                  (
                    label: label,
                    selected: _selectedType == type,
                    color: color,
                    onTap: () => setState(() => _selectedType = type),
                  ),
              ]),
              const SizedBox(height: 24),

              // Color Selector: all of them in view, so the chosen one is never off the edge
              Text('Select Color', style: text.labelMedium),
              const SizedBox(height: 8),
              Transform.translate(
                offset: const Offset(-4, 0), // the circles line up with the margin, not their touch targets
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (index, colorHex) in _colors.indexed)
                      ColorSwatchButton(
                        color: Color(int.parse('0xFF$colorHex')),
                        label: 'Colour ${index + 1} of ${_colors.length}',
                        selected: _selectedColor == colorHex,
                        size: 40,
                        ringColor: palette.ink,
                        onTap: () => setState(() => _selectedColor = colorHex),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Icon Selector with Search
              Text('Select Icon', style: text.labelMedium),
              const SizedBox(height: 8),
              TextField(
                onChanged: (val) {
                  setState(() {
                    _iconSearchQuery = val.toLowerCase().trim();
                  });
                },
                decoration: const InputDecoration(
                  hintText: 'Search icons...',
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                // Every icon in view, so the chosen one is never out of sight and only the sheet scrolls.
                // The height of all five rows stays while a search shows fewer, so nothing below jumps.
                constraints: const BoxConstraints(minHeight: 272),
                decoration: BoxDecoration(color: palette.well, borderRadius: BorderRadius.circular(12)),
                child: () {
                  final filteredIcons = _icons.where((iconKey) => iconKey.toLowerCase().contains(_iconSearchQuery)).toList();
                  if (filteredIcons.isEmpty) {
                    return Center(
                      child: Text('No icons found', style: text.bodyMedium?.copyWith(color: palette.muted)),
                    );
                  }
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 6,
                      crossAxisSpacing: 4,
                      mainAxisSpacing: 4,
                      mainAxisExtent: 48,
                    ),
                    itemCount: filteredIcons.length,
                    itemBuilder: (context, index) {
                      final iconKey = filteredIcons[index];
                      final iconData = CategoryIconHelper.getIcon(iconKey);
                      final isSelected = _selectedIcon == iconKey;

                      return Semantics(
                        button: true,
                        selected: isSelected,
                        label: iconKey.replaceAll('_', ' '),
                        child: GestureDetector(
                          onTap: () => setState(() => _selectedIcon = iconKey),
                          child: Container(
                            decoration: BoxDecoration(
                              color: isSelected ? palette.goldTint : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              border: isSelected ? Border.all(color: palette.gold, width: 2) : null,
                            ),
                            child: Icon(iconData, color: isSelected ? palette.gold : palette.muted),
                          ),
                        ),
                      );
                    },
                  );
                }(),
              ),
              const SizedBox(height: 24),

              // Parent Category & Spending Limit
              () {
                final categoriesState = ref.watch(categoriesProvider);
                final allCategories = categoriesState.categories;

                Set<int> getDescendantIds(int parentId, List<Category> allCats) {
                  final descendants = <int>{};
                  void traverse(int pid) {
                    for (var c in allCats) {
                      if (c.parentId == pid && c.id != null) {
                        if (descendants.add(c.id!)) {
                          traverse(c.id!);
                        }
                      }
                    }
                  }
                  traverse(parentId);
                  return descendants;
                }

                final descendants = widget.category?.id != null
                    ? getDescendantIds(widget.category!.id!, allCategories)
                    : <int>{};

                final parentCategories = allCategories.where((c) {
                  if (c.id == null) return false;
                  final isOwn = widget.category != null && c.id == widget.category!.id;
                  final isDescendant = descendants.contains(c.id);
                  // The present parent stays listed, whatever it has become since.
                  return !isOwn && (c.id == widget.category?.parentId ||
                      (c.parentId == null && !isDescendant && !c.isArchived && !c.isSystem));
                }).toList();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (parentCategories.isNotEmpty) ...[
                      DropdownButtonFormField<int?>(
                        isExpanded: true,
                        value: _selectedParentId,
                        decoration: const InputDecoration(
                          labelText: 'Parent Category (Optional)',
                          prefixIcon: Icon(Icons.folder_open),
                        ),
                        style: text.dropdown,
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: MenuText('None (Primary Category)'),
                          ),
                          ...parentCategories.map((c) => DropdownMenuItem<int?>(
                            value: c.id,
                            child: MenuText(c.name),
                          )),
                        ],
                        onChanged: (val) {
                          setState(() {
                            _selectedParentId = val;
                          });
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _spendingLimitController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Monthly Spending Limit (Optional)',
                        floatingLabelBehavior: FloatingLabelBehavior.always, // too long for the field at large text
                        prefixIcon: Icon(Icons.speed),
                        hintText: 'e.g. 500',
                      ),
                      validator: (val) {
                        if (val != null && val.trim().isNotEmpty) {
                          if (double.tryParse(val) == null || double.parse(val) < 0) {
                            return 'Please enter a valid positive number';
                          }
                        }
                        return null;
                      },
                    ),
                  ],
                );
              }(),
              const SizedBox(height: 24),

              // Action Buttons
              ElevatedButton(
                style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _saving ? null : _saveOnce,
                child: Text(widget.category == null ? 'Create Category' : 'Save Changes'),
              ),
              if (widget.category != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.expense,
                    iconColor: palette.expense,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _delete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete Category'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
