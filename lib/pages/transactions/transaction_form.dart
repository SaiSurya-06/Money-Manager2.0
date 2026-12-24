import '../../core/utils/currency_formatter.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../models/transaction.dart';
import '../../../models/category.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/transactions_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/transaction_templates_provider.dart';
import '../../../widgets/common/toast_notification.dart';
import '../../../core/utils/ai_categorization_helper.dart';
import '../../core/database/category_rules.dart';
import '../../core/finance/input_rules.dart';
import '../../core/utils/money.dart';
import '../categories/category_form.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/color_swatch_button.dart';

class TransactionForm extends ConsumerStatefulWidget {
  final Transaction? transaction;
  final DateTime? initialDate;
  final String? initialType; // 'income', 'expense', 'transfer'
  final String? initialTitle;
  final double? initialAmount;
  final int? initialAccountId;
  final int? initialCategoryId;
  final int? initialTargetAccountId;
  final bool? initialIsBudgetIncluded;

  const TransactionForm({
    super.key,
    this.transaction,
    this.initialDate,
    this.initialType,
    this.initialTitle,
    this.initialAmount,
    this.initialAccountId,
    this.initialCategoryId,
    this.initialTargetAccountId,
    this.initialIsBudgetIncluded,
  });

  @override
  ConsumerState<TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends ConsumerState<TransactionForm> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _titleController;
  late TextEditingController _amountController;
  late TextEditingController _noteController;
  late TextEditingController _tagsController;
  
  late String _selectedType; // 'income', 'expense', 'transfer'
  int? _selectedAccountId;
  bool _initializedAccountDefaults = false;
  int? _selectedTargetAccountId; // Only for transfers
  int? _selectedCreditCardAccountId; // Target credit card for payback category
  int? _selectedCategoryId;
  int? _selectedSubcategoryId;
  late DateTime _selectedDate;
  late String _selectedRecurrence; // 'none', 'daily', 'weekly', 'monthly', 'yearly'
  DateTime? _selectedRecurrenceEndDate;
  final List<String> _recurrenceOptions = ['none', 'daily', 'weekly', 'monthly', 'yearly'];

  String _categorizeMode = 'category'; // 'category' or 'person'
  bool _initializedMode = false;
  late bool _isBudgetIncluded;
  late bool _isPrivate;

  bool _isSplitMode = false;
  List<Map<String, dynamic>> _splits = [];
  int _splitSeq = 0; // stable key per split row, so removing one keeps the others' text
  bool _saveAsTemplate = false;
  bool _isAutoCategorized = false;
  bool _categoryChosenByUser = false;
  Timer? _autoCategorizeTimer;

  // canPop is read when the form builds and typing alone does not rebuild it, so the
  // controllers ask for a rebuild whenever the form turns dirty or clean.
  bool _dirty = false;

  void _syncDirty() {
    if (mounted && _hasUnsavedChanges() != _dirty) setState(() {});
  }

  bool _hasUnsavedChanges() {
    final tx = widget.transaction;
    if (tx == null) {
      return _titleController.text.trim().isNotEmpty ||
             _amountController.text.trim().isNotEmpty ||
             _noteController.text.trim().isNotEmpty ||
             _tagsController.text.trim().isNotEmpty;
    } else {
      final titleChanged = _titleController.text.trim() != tx.title;
      final amountChanged = (double.tryParse(_amountController.text.trim()) ?? 0.0) != tx.amount;
      
      // The box shows the note without the generated destination text, so compare like with like.
      String originalNote = InputRules.userNote(tx.note);
      String currentNote = _noteController.text.trim();
      
      final noteChanged = currentNote != originalNote;
      final tagsChanged = _tagsController.text.trim() != tx.tags;
      final typeChanged = _selectedType != tx.type;
      final accountChanged = _selectedAccountId != tx.accountId;
      final categoryChanged = _selectedCategoryId != tx.categoryId;
      final subcategoryChanged = _selectedSubcategoryId != tx.subcategoryId;
      DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
      final dateChanged = day(_selectedDate) != day(tx.date);
      final recurrenceChanged = _selectedRecurrence != tx.recurrence ||
          (_selectedRecurrence != 'none' &&
              (_selectedRecurrenceEndDate == null) != (tx.recurrenceEndDate == null)) ||
          (_selectedRecurrence != 'none' && _selectedRecurrenceEndDate != null &&
              tx.recurrenceEndDate != null &&
              day(_selectedRecurrenceEndDate!) != day(tx.recurrenceEndDate!));
      final destinationChanged = (_selectedType == 'transfer'
              ? _selectedTargetAccountId
              : _selectedCreditCardAccountId) !=
          tx.effectiveDestinationAccountId;
      final flagsChanged = _isPrivate != tx.isPrivate ||
          (_selectedType == 'expense' && _isBudgetIncluded != tx.isBudgetIncluded);

      return titleChanged || amountChanged || noteChanged || tagsChanged || typeChanged || accountChanged ||
          categoryChanged || subcategoryChanged || dateChanged || recurrenceChanged || flagsChanged ||
          (_selectedType != 'income' && destinationChanged);
    }
  }

  @override
  void initState() {
    super.initState();
    final tx = widget.transaction;
    _titleController = TextEditingController(text: tx?.title ?? widget.initialTitle ?? '');
    _amountController = TextEditingController(
      text: tx != null
          ? tx.amount.toString()
          : (widget.initialAmount != null ? widget.initialAmount.toString() : ''),
    );
    _noteController = TextEditingController(text: InputRules.userNote(tx?.note));
    _tagsController = TextEditingController(text: tx?.tags ?? '');
    for (final controller in [_titleController, _amountController, _noteController, _tagsController]) {
      controller.addListener(_syncDirty);
    }
    
    _selectedType = tx?.type ?? widget.initialType ?? 'expense';
    _selectedAccountId = tx?.accountId ?? widget.initialAccountId;
    _isBudgetIncluded = tx?.isBudgetIncluded ?? widget.initialIsBudgetIncluded ?? true;
    _isPrivate = tx?.isPrivate ?? false;
    _selectedRecurrence = tx?.recurrence ?? 'none';
    _selectedRecurrenceEndDate = tx?.recurrenceEndDate;
    _selectedDate = tx?.date ?? widget.initialDate ?? DateTime.now();

    if (_selectedType == 'transfer') {
      _selectedTargetAccountId = tx?.effectiveDestinationAccountId ?? widget.initialTargetAccountId;
    }
    
    _selectedCreditCardAccountId = tx?.effectiveDestinationAccountId;

    _selectedCategoryId = tx?.categoryId ?? widget.initialCategoryId;
    _selectedSubcategoryId = tx?.subcategoryId;

    if (tx != null && tx.id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadExistingSplits(tx.id!);
      });
    }
  }

  Future<void> _loadExistingSplits(int parentId) async {
    final splits = await ref.read(transactionsProvider.notifier).getSplitsForParent(parentId);
    if (!mounted) return;
    if (splits.isNotEmpty) {
      setState(() {
        _isSplitMode = true;
        _splits = splits.map((s) => {
          'key': _splitSeq++,
          'categoryId': s.categoryId,
          'amount': s.amount,
          'note': s.note ?? '',
          'tags': s.tags,
        }).toList();
      });
    }
  }

  @override
  void dispose() {
    _autoCategorizeTimer?.cancel();
    _titleController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    _tagsController.dispose();
    for (final controller in _dialogControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  // Quick-add dialogs keep animating after they close, so their controllers
  // are disposed with the form instead of when the dialog is dismissed.
  final List<TextEditingController> _dialogControllers = [];

  TextEditingController _ownedController([String text = '']) {
    final controller = TextEditingController(text: text);
    _dialogControllers.add(controller);
    return controller;
  }

  void _suggestTags() {
    final title = _titleController.text.trim();
    final note = _noteController.text.trim();
    final text = '$title $note'.toLowerCase();
    
    // Auto-detect hashtag words like #vacation, #dining, #gift
    final RegExp hashRegex = RegExp(r'#(\w+)');
    final List<String> currentTags = _tagsController.text
        .split(',')
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toList();
        
    bool changed = false;
    for (var match in hashRegex.allMatches('$title $note')) {
      final tag = match.group(1);
      if (tag != null && !currentTags.contains(tag.toLowerCase())) {
        currentTags.add(tag.toLowerCase());
        changed = true;
      }
    }
    
    // Keywords suggestions
    final keywordMap = {
      'vacation': ['trip', 'flight', 'hotel', 'airbnb', 'tourist', 'booking'],
      'dining': ['swiggy', 'zomato', 'restaurant', 'dinner', 'cafe', 'foodie'],
      'gift': ['gift', 'birthday', 'anniversary', 'present', 'wrapping'],
      'utilities': ['electricity', 'water', 'internet', 'broadband', 'gas bill', 'wifi'],
      'commute': ['uber', 'ola', 'metro', 'train ticket', 'bus ticket', 'cab'],
    };
    
    keywordMap.forEach((tag, keywords) {
      if (!currentTags.contains(tag)) {
        for (var keyword in keywords) {
          if (text.contains(keyword)) {
            currentTags.add(tag);
            changed = true;
            break;
          }
        }
      }
    });

    if (changed) {
      _tagsController.text = currentTags.join(', ');
    }
  }

  /// One rule for "is this a card payment": the protected category, or an
  /// existing card payment whose category was not changed (so an old entry
  /// under a renamed category keeps crediting its card).
  bool _isCardPayment(Category? category) {
    if (_selectedType == 'transfer') return false;
    if (category != null && CategoryRules.isCardPayment(category)) return true;
    final saved = widget.transaction;
    return saved != null &&
        saved.type == 'expense' &&
        _selectedType == 'expense' &&
        saved.effectiveDestinationAccountId != null &&
        saved.categoryId == _selectedCategoryId;
  }

  void _autoCategorize(String text) {
    final title = text.trim();
    // Suggest only while no category was chosen: never when editing or after a manual pick (#50).
    if (title.isEmpty || widget.transaction != null || _categoryChosenByUser) return;

    final categories = ref.read(categoriesProvider).selectableCategories;
    final transactions = ref.read(transactionsProvider).transactions;
    final filteredCategories = categories.where((cat) {
      if (_selectedType == 'income') {
        return cat.type == 'income' || cat.type == 'both' || cat.type == 'person';
      } else if (_selectedType == 'expense') {
        return cat.type == 'expense' || cat.type == 'both' || cat.type == 'person';
      }
      return true;
    }).toList();

    if (filteredCategories.isEmpty) return;

    // Only a sure guess is applied, by the same rules as Quick add.
    final targetCategoryId =
        AiCategorizationHelper.guess(title, _selectedType, transactions, filteredCategories).categoryId;
    final matchedCat = categories.where((c) => c.id == targetCategoryId).firstOrNull;
    if (matchedCat == null) return;
    // A subcategory is shown under its parent, as when it is picked by hand.
    final categoryId = matchedCat.parentId ?? matchedCat.id;
    final subcategoryId = matchedCat.parentId == null ? null : matchedCat.id;
    if (categoryId == _selectedCategoryId && (subcategoryId == null || subcategoryId == _selectedSubcategoryId)) return;
    setState(() {
      if (subcategoryId != null || categoryId != _selectedCategoryId) _selectedSubcategoryId = subcategoryId;
      _selectedCategoryId = categoryId;
      _isAutoCategorized = true;
      _categorizeMode = matchedCat.type == 'person' ? 'person' : 'category';
    });
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: InputRules.dateLimits(_selectedDate).first,
      lastDate: InputRules.dateLimits(_selectedDate).last,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppColors.expense,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  Future<void> _selectRecurrenceEndDate() async {
    // The last repeat cannot come before the first entry.
    final first = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
    final last = InputRules.dateLimits(_selectedRecurrenceEndDate).last;
    var initial = _selectedRecurrenceEndDate ?? _selectedDate.add(const Duration(days: 30));
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppColors.expense,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _selectedRecurrenceEndDate = picked;
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    
    if (_selectedAccountId == null) {
      ToastNotification.show(context, 'Please select an account', isError: true);
      return;
    }

    final accounts = ref.read(accountsProvider).accounts;
    final selectedAcc = accounts.where((a) => a.id == _selectedAccountId).firstOrNull;
    if (selectedAcc == null ||
        (selectedAcc.isArchived && widget.transaction?.accountId != selectedAcc.id)) {
      ToastNotification.show(context, 'Account no longer available — please select an active account', isError: true);
      return;
    }

    final categories = ref.read(categoriesProvider).categories;
    final selectedCategory = categories.firstWhere(
      (c) => c.id == _selectedCategoryId,
      orElse: () => const Category(id: -1, name: '', icon: '', color: '', isDefault: false, type: 'both'),
    );
    final isCreditCardPayment = _isCardPayment(selectedCategory);

    if (_selectedType == 'transfer') {
      if (_selectedTargetAccountId == null) {
        ToastNotification.show(context, 'Please select a destination account', isError: true);
        return;
      }
      final destAcc = accounts.where((a) => a.id == _selectedTargetAccountId).firstOrNull;
      if (destAcc == null ||
          (destAcc.isArchived && (widget.transaction?.type != 'transfer' ||
              widget.transaction?.effectiveDestinationAccountId != destAcc.id))) {
        ToastNotification.show(context, 'Destination account no longer available — please select an active account', isError: true);
        return;
      }
      if (_selectedAccountId == _selectedTargetAccountId) {
        ToastNotification.show(context, 'Source and destination accounts must be different', isError: true);
        return;
      }
    } else if (isCreditCardPayment) {
      if (_selectedCreditCardAccountId == null) {
        ToastNotification.show(context, 'Please select a Credit Card to pay back', isError: true);
        return;
      }
      final card = accounts.where((a) => a.id == _selectedCreditCardAccountId).firstOrNull;
      final oldCardId = widget.transaction?.effectiveDestinationAccountId;
      if (card == null || card.type != 'Credit Card' ||
          (card.isArchived && (widget.transaction?.type != 'expense' || card.id != oldCardId))) {
        ToastNotification.show(context, 'Select an eligible active credit card', isError: true);
        return;
      }
      if (_selectedAccountId == _selectedCreditCardAccountId) {
        ToastNotification.show(context, 'Source and Credit Card accounts must be different', isError: true);
        return;
      }
    }

    final repeatEnd = _selectedRecurrenceEndDate;
    if (_selectedRecurrence != 'none' && repeatEnd != null &&
        DateTime(repeatEnd.year, repeatEnd.month, repeatEnd.day)
            .isBefore(DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day))) {
      ToastNotification.show(context, 'The repeat end date cannot be before the start date', isError: true);
      return;
    }

    final title = _titleController.text.trim();
    final amountText = _amountController.text.trim();
    if (amountText.isEmpty) {
      ToastNotification.show(context, 'Please enter an amount', isError: true);
      return;
    }
    final amountError = InputRules.amountError(amountText);
    if (amountError != null) {
      ToastNotification.show(context, amountError, isError: true);
      return;
    }
    final amountMinor = InputRules.minorUnits(amountText)!;
    final amount = amountMinor / 100.0;
    final tags = _tagsController.text.trim();
    
    // Create correct notes formatting for transfer tracking
    String? note = _noteController.text.trim();
    if (_selectedType == 'transfer') {
      final destAcc = ref.read(accountsProvider).accounts.firstWhere((a) => a.id == _selectedTargetAccountId);
      note = 'Transfer to target account ID: $_selectedTargetAccountId (${destAcc.name}). ${note.isEmpty ? "" : note}';
    } else if (isCreditCardPayment) {
      final ccAcc = ref.read(accountsProvider).accounts.firstWhere((a) => a.id == _selectedCreditCardAccountId);
      note = 'Credit Card Payment to target account ID: $_selectedCreditCardAccountId (${ccAcc.name}). ${note.isEmpty ? "" : note}';
    }

    // Splits validation
    if (_isSplitMode && _selectedType != 'transfer') {
      if (_splits.isEmpty) {
        ToastNotification.show(context, 'Please add at least one category split', isError: true);
        return;
      }
      if (isCreditCardPayment) {
        ToastNotification.show(context, 'A credit card payment cannot be split', isError: true);
        return;
      }
      final splitOptions = ref.read(categoriesProvider).categories;
      if (_splits.any((s) => s['categoryId'] == null ||
          splitOptions.any((c) => c.id == s['categoryId'] && CategoryRules.isCardPayment(c)))) {
        ToastNotification.show(
            context, 'Choose a category for every split part. Credit Card Payment is only for card payments.',
            isError: true);
        return;
      }
      var splitMinor = 0;
      for (var s in _splits) {
        splitMinor += Money.fromMajorUnits(s['amount'] as double).minorUnits;
      }
      if (splitMinor != amountMinor) {
        ToastNotification.show(
          context,
          'Sum of category splits (${(splitMinor / 100).toStringAsFixed(2)}) must match the total transaction amount (${amount.toStringAsFixed(2)})',
          isError: true,
        );
        return;
      }
    }

    // Transfers are category-free: the DAO substitutes the protected Transfer
    // category, so this placeholder is never persisted.
    final categoryId = _selectedType == 'transfer' ? 0 : _selectedCategoryId!;
    final transferToAccountId = _selectedType == 'transfer'
        ? _selectedTargetAccountId
        : (isCreditCardPayment ? _selectedCreditCardAccountId : null);

    bool success;
    int? parentId;

    if (widget.transaction == null) {
      parentId = await ref.read(transactionsProvider.notifier).addTransactionAndReturnId(
            accountId: _selectedAccountId!,
            categoryId: categoryId,
            title: title,
            amount: amount,
            type: _selectedType,
            date: _selectedDate,
            note: note.isEmpty ? null : note,
            recurrence: _selectedRecurrence,
            recurrenceEndDate: _selectedRecurrence == 'none' ? null : _selectedRecurrenceEndDate,
            isPrivate: _isPrivate,
            tags: tags,
            transferToAccountId: transferToAccountId,
            subcategoryId: _selectedSubcategoryId,
            isBudgetIncluded: _selectedType == 'expense' ? _isBudgetIncluded : true,
            splits: _isSplitMode && _selectedType != 'transfer' ? _splits : null,
          );
      success = parentId != null;
    } else {
      parentId = widget.transaction!.id;
      final updated = widget.transaction!.copyWith(
        accountId: _selectedAccountId!,
        categoryId: categoryId,
        title: title,
        amount: amount,
        type: _selectedType,
        date: _selectedDate,
        note: note.isEmpty ? null : note,
        recurrence: _selectedRecurrence,
        recurrenceEndDate: _selectedRecurrence == 'none' ? null : _selectedRecurrenceEndDate,
        isPrivate: _isPrivate,
        tags: tags,
        transferToAccountId: transferToAccountId,
        subcategoryId: _selectedSubcategoryId,
        isBudgetIncluded: _selectedType == 'expense' ? _isBudgetIncluded : true,
      );
      
      // Parent and split parts are saved in one database transaction.
      success = await ref.read(transactionsProvider.notifier).updateTransaction(
            updated,
            widget.transaction!,
            splits: _isSplitMode && _selectedType != 'transfer' ? _splits : <Map<String, dynamic>>[],
          );
    }

    if (!success || parentId == null) {
      if (mounted) {
        ToastNotification.show(
          context,
          ref.read(transactionsProvider).errorMessage ?? 'The transaction could not be saved.',
          isError: true,
        );
      }
      return;
    }
    {

      // Save as Template if checked
      var templateSaved = true;
      if (_saveAsTemplate && widget.transaction == null) {
        templateSaved = await ref.read(transactionTemplatesProvider.notifier).addTemplate(
              title: title,
              amount: amount,
              type: _selectedType,
              categoryId: _selectedType == 'transfer' ? null : categoryId,
              accountId: _selectedAccountId!,
              destinationAccountId: _selectedType == 'transfer' ? _selectedTargetAccountId : null,
            );
      }

      if (mounted) {
        ToastNotification.show(
          context,
          widget.transaction == null ? 'Transaction logged successfully!' : 'Transaction updated successfully!',
        );
        if (!templateSaved) {
          ToastNotification.show(
            context,
            ref.read(transactionTemplatesProvider).errorMessage ?? 'The template could not be saved.',
            isError: true,
          );
        }
        Navigator.pop(context);
      }
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Transaction'),
        content: const Text('Are you sure you want to delete this transaction? This will modify your account balance.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.expense,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final success = await ref.read(transactionsProvider.notifier).deleteTransaction(widget.transaction!);
      if (!mounted) return;
      if (success) {
        ToastNotification.show(context, 'Transaction deleted.');
        Navigator.pop(context); // Close TransactionForm
      } else {
        ToastNotification.show(context, ref.read(transactionsProvider).errorMessage ?? 'The transaction could not be deleted.', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider).accounts;
    final categoriesState = ref.watch(categoriesProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Archived/protected categories are hidden from new entries, but the
    // category already saved on the transaction being edited must stay
    // selectable so saving never silently reclassifies it.
    final allCategories = categoriesState.categories
        .where((c) =>
            c.type != 'transfer' &&
            (c.id == _selectedCategoryId ||
                (!c.isArchived && !(c.isSystem && c.name == 'Uncategorized'))))
        .toList();
    final isLoadingCategories = categoriesState.isLoading;

    final filteredCategories = allCategories.where((cat) {
      if (_selectedType == 'income') {
        return cat.type == 'income' || cat.type == 'both' || cat.type == 'person';
      } else if (_selectedType == 'expense') {
        return cat.type == 'expense' || cat.type == 'both' || cat.type == 'person';
      }
      return true;
    }).toList();

    // The dedicated card payment flow is the only way to record a card payment (NEW-010).
    final splitCategories = filteredCategories.where((cat) => !CategoryRules.isCardPayment(cat)).toList();

    final standardCategories = allCategories.where((cat) {
      if (_selectedType == 'income') {
        return (cat.type == 'income' || cat.type == 'both') && cat.type != 'person' && cat.parentId == null;
      } else if (_selectedType == 'expense') {
        return (cat.type == 'expense' || cat.type == 'both') && cat.type != 'person' && cat.parentId == null;
      }
      return cat.type != 'person' && cat.parentId == null;
    }).toList();

    final personCategories = allCategories.where((cat) => cat.type == 'person' && cat.parentId == null).toList();

    if (!_initializedMode && !isLoadingCategories) {
      _initializedMode = true;
      if (widget.transaction != null && _selectedCategoryId != null) {
        final txCategory = allCategories.firstWhere(
          (c) => c.id == _selectedCategoryId,
          orElse: () => const Category(id: -1, name: '', icon: '', color: '', isDefault: false, type: 'both'),
        );
        if (txCategory.type == 'person') {
          _categorizeMode = 'person';
        }
        if (txCategory.parentId != null) {
          _selectedSubcategoryId = txCategory.id;
          _selectedCategoryId = txCategory.parentId;
        } else {
          _selectedSubcategoryId = widget.transaction!.subcategoryId;
        }
      }
    }

    final activeAccounts = accounts.where((account) => !account.isArchived).toList();
    final original = widget.transaction;
    final sourceChoices = accounts.where((account) => !account.isArchived ||
        (account.id == original?.accountId && account.id == _selectedAccountId)).toList();
    final transferChoices = accounts.where((account) =>
        account.id != _selectedAccountId && (!account.isArchived ||
            (original?.type == 'transfer' &&
             account.id == original?.effectiveDestinationAccountId &&
             account.id == _selectedTargetAccountId))).toList();
    if (!_initializedAccountDefaults && accounts.isNotEmpty) {
      _initializedAccountDefaults = true;
      if (original == null && widget.initialAccountId == null) {
        _selectedAccountId ??= activeAccounts.firstOrNull?.id;
      }
    }

    // Set default selected category if null/invalid
    if (_selectedType != 'transfer' && !isLoadingCategories) {
      if (_categorizeMode == 'category' && standardCategories.isNotEmpty) {
        if (_selectedCategoryId == null || !standardCategories.any((c) => c.id == _selectedCategoryId)) {
          _selectedCategoryId = standardCategories.first.id;
        }
      } else if (_categorizeMode == 'person' && personCategories.isNotEmpty) {
        if (_selectedCategoryId == null || !personCategories.any((c) => c.id == _selectedCategoryId)) {
          _selectedCategoryId = personCategories.first.id;
        }
      }
    }

    _dirty = _hasUnsavedChanges();
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            return AlertDialog(
              backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
              title: const Text('Discard Changes?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              content: const Text('You have unsaved changes. Are you sure you want to discard them?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.expense,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Discard'),
                ),
              ],
            );
          },
        );
        if (confirmed == true && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.insetDark : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: 24,
        ),
        child: SingleChildScrollView(
          child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Pull Bar Indicator
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              
              Text(
                widget.transaction == null ? 'Log Transaction' : 'Edit Transaction',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  ),
              ),
              
              const SizedBox(height: 16),

              // Transaction Type Selector Row
              Row(
                children: [
                  _buildTypeButton('expense', 'Expense', AppColors.expense),
                  const SizedBox(width: 8),
                  _buildTypeButton('income', 'Income', isDark ? AppColors.income : AppColors.incomeLight),
                  const SizedBox(width: 8),
                  _buildTypeButton('transfer', 'Transfer', isDark ? AppColors.goldHighlightDk : AppColors.gold),
                ],
              ),
              
              const SizedBox(height: 20),

              // Title Field
              TextFormField(
                controller: _titleController,
                keyboardType: TextInputType.text,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  prefixIcon: Icon(Icons.title),
                ),
                onChanged: (val) {
                  if (_selectedType == 'expense') {
                    _autoCategorizeTimer?.cancel();
                    _autoCategorizeTimer = Timer(const Duration(milliseconds: 600), () {
                      if (mounted) _autoCategorize(val);
                    });
                  }
                },
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Please enter a title';
                  return null;
                },
              ),
              
              const SizedBox(height: 16),

              // Amount Field
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                validator: (val) {
                  return InputRules.amountError(val);
                },
              ),

              const SizedBox(height: 16),

              // Account dropdown
              if (sourceChoices.isEmpty)
                const Text('No eligible active accounts. Add or restore an account to continue.'),
              if (sourceChoices.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        isExpanded: true,
                        key: ValueKey(sourceChoices.any((a) => a.id == _selectedAccountId) ? _selectedAccountId : null),
                        value: sourceChoices.any((a) => a.id == _selectedAccountId) ? _selectedAccountId : null,
                        decoration: InputDecoration(
                          labelText: _selectedType == 'transfer' ? 'Source Account' : 'Account',
                          prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
                        ),
                        dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                        items: sourceChoices.map((acc) {
                          return DropdownMenuItem(
                            value: acc.id,
                            enabled: !acc.isArchived,
                            child: Row(
                              children: [
                                Text(acc.name),
                                if (acc.isArchived) ...[
                                  const SizedBox(width: 6),
                                  const Text(
                                    '(Archived)',
                                    style: TextStyle(
                                      color: Colors.redAccent,
                                      fontSize: 11,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedAccountId = val;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline, color: AppColors.expense),
                      onPressed: () => _showQuickAddAccountDialog(context),
                      tooltip: 'Quick Add Account',
                    ),
                  ],
                ),
                () {
                  final selectedAcc = accounts.where((a) => a.id == _selectedAccountId).firstOrNull;
                  if (selectedAcc != null && selectedAcc.isArchived && selectedAcc.id == original?.accountId) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 6.0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, size: 16, color: Colors.amber),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Archived account. Select an active account to change this association.',
                                style: TextStyle(color: Colors.amber, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                }(),
              ],

              const SizedBox(height: 16),

              if (_selectedRecurrence != 'none' &&
                  accounts.any((account) => account.isArchived &&
                    (account.id == _selectedAccountId ||
                     (_selectedType == 'transfer' && account.id == _selectedTargetAccountId) ||
                     (original?.effectiveDestinationAccountId == account.id &&
                        account.id == _selectedCreditCardAccountId))))
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('Recurring posting is paused. Select an active account to resume future occurrences.'),
                ),

              // Target Account dropdown (Only for transfers)
              if (_selectedType == 'transfer') ...[
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  key: ValueKey(transferChoices.any((a) => a.id == _selectedTargetAccountId) ? _selectedTargetAccountId : null),
                  value: transferChoices.any((a) => a.id == _selectedTargetAccountId) ? _selectedTargetAccountId : null,
                  decoration: const InputDecoration(
                    labelText: 'Destination Account',
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                  items: transferChoices.map((acc) {
                    return DropdownMenuItem(value: acc.id, enabled: !acc.isArchived, child: Text(acc.isArchived ? '${acc.name} (Archived)' : acc.name));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _selectedTargetAccountId = val;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
              ],

              // Split transaction toggle (only for non-transfers)
              if (_selectedType != 'transfer') ...[
                SwitchListTile(
                  value: _isSplitMode,
                  activeColor: AppColors.expense,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Split transaction across categories', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  onChanged: (val) {
                    setState(() {
                      _isSplitMode = val;
                      if (val && _splits.isEmpty) {
                        _splits.add({
                          'key': _splitSeq++,
                          'categoryId': splitCategories.isNotEmpty ? splitCategories.first.id : null,
                          'amount': 0.0,
                          'note': '',
                        });
                      }
                    });
                  },
                ),
                const SizedBox(height: 16),
              ],

              // Category vs Person toggle and dropdown (Shown only if not in split mode and not transfer)
              if (_selectedType != 'transfer' && !_isSplitMode && !isLoadingCategories) ...[
                // Categorize By Segmented Toggle (Category vs Person)
                const Text(
                  'Categorize By',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _categorizeMode = 'category';
                            if (standardCategories.isNotEmpty) {
                              _selectedCategoryId = standardCategories.first.id;
                            }
                          });
                        },
                        child: Container(
                          height: 40,
                          decoration: BoxDecoration(
                            color: _categorizeMode == 'category'
                                ? AppColors.expense
                                : (isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02)),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _categorizeMode == 'category'
                                  ? AppColors.expense
                                  : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              'Category',
                              style: TextStyle(
                                color: _categorizeMode == 'category' ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                                fontWeight: _categorizeMode == 'category' ? FontWeight.bold : FontWeight.w500,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _categorizeMode = 'person';
                            if (personCategories.isNotEmpty) {
                              _selectedCategoryId = personCategories.first.id;
                            } else {
                              _selectedCategoryId = null;
                            }
                          });
                        },
                        child: Container(
                          height: 40,
                          decoration: BoxDecoration(
                            color: _categorizeMode == 'person'
                                ? Colors.purple
                                : (isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02)),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _categorizeMode == 'person'
                                  ? Colors.purple
                                  : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              'Person',
                              style: TextStyle(
                                color: _categorizeMode == 'person' ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                                fontWeight: _categorizeMode == 'person' ? FontWeight.bold : FontWeight.w500,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Now show the actual dropdown or "Add Person" message
                if (_categorizeMode == 'category' && standardCategories.isNotEmpty) ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          isExpanded: true,
                          value: _selectedCategoryId,
                          decoration: const InputDecoration(
                            labelText: 'Category',
                            prefixIcon: Icon(Icons.category_outlined),
                          ),
                          dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                          items: standardCategories.map((cat) {
                            return DropdownMenuItem(
                              value: cat.id,
                              child: Text(cat.name),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedCategoryId = val;
                                _selectedSubcategoryId = null; // Reset subcategory when category changes
                                _isAutoCategorized = false;
                                _categoryChosenByUser = true;
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline, color: AppColors.expense),
                        onPressed: () => _showQuickAddCategoryDialog(context),
                        tooltip: 'Quick Add Category',
                      ),
                    ],
                  ),
                  if (_isAutoCategorized) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.auto_awesome, size: 12, color: Colors.purple),
                        const SizedBox(width: 4),
                        Text(
                          'AI Auto-categorized',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.purple[200] : Colors.purple[700],
                            ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),

                  // Sub-category Selector Section
                  () {
                    final subcategories = allCategories.where((c) => c.parentId == _selectedCategoryId).toList();
                    if (subcategories.isEmpty) return const SizedBox.shrink();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int?>(
                                isExpanded: true,
                                value: subcategories.any((sub) => sub.id == _selectedSubcategoryId)
                                    ? _selectedSubcategoryId
                                    : null,
                                decoration: const InputDecoration(
                                  labelText: 'Sub-category (Optional)',
                                  prefixIcon: Icon(Icons.subdirectory_arrow_right),
                                ),
                                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                                items: [
                                  const DropdownMenuItem<int?>(
                                    value: null,
                                    child: Text('None'),
                                  ),
                                  ...subcategories.map((sub) {
                                    return DropdownMenuItem<int?>(
                                      value: sub.id,
                                      child: Text(sub.name),
                                    );
                                  }),
                                ],
                                onChanged: (val) {
                                  setState(() {
                                    _selectedSubcategoryId = val;
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              icon: const Icon(Icons.add_circle_outline, color: AppColors.expense),
                              onPressed: () => _showQuickAddSubcategoryDialog(context),
                              tooltip: 'Quick Add Sub-category',
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                    );
                  }(),
                ] else if (_categorizeMode == 'person') ...[
                  if (personCategories.isNotEmpty) ...[
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            isExpanded: true,
                            value: _selectedCategoryId,
                            decoration: const InputDecoration(
                              labelText: 'Select Person',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                            dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                            items: personCategories.map((cat) {
                              return DropdownMenuItem(
                                value: cat.id,
                                child: Text(cat.name),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _selectedCategoryId = val;
                                  _isAutoCategorized = false;
                                  _categoryChosenByUser = true;
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline, color: AppColors.expense),
                          onPressed: () => _showQuickAddPersonDialog(context),
                          tooltip: 'Quick Add Person',
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.purple.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.purple.withValues(alpha: 0.2)),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'No persons registered yet. Add a person category first.',
                            style: TextStyle(fontSize: 13, color: Colors.purple),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.purple,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(120, 36),
                            ),
                            onPressed: () async {
                              final added = await showModalBottomSheet<bool>(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (context) => const CategoryForm(),
                              );
                              if (added == true) {
                                // Categories provider will auto refresh
                              }
                            },
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add Person Category', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ]
                ],

                // Credit Card target selector if the "Credit Card Payment" category is selected
                () {
                  final selectedCategory = allCategories.firstWhere(
                    (c) => c.id == _selectedCategoryId,
                    orElse: () => const Category(id: -1, name: '', icon: '', color: '', isDefault: false, type: 'both'),
                  );
                  final isCreditCardPayment = _isCardPayment(selectedCategory);
                  if (isCreditCardPayment) {
                    final oldCardId = original?.effectiveDestinationAccountId;
                    final creditCards = accounts.where((a) =>
                        a.type == 'Credit Card' && a.id != _selectedAccountId &&
                        (!a.isArchived || (original?.type == 'expense' &&
                            a.id == oldCardId && a.id == _selectedCreditCardAccountId))).toList();
                    if (creditCards.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16.0),
                        child: Text(
                          'No Credit Card accounts found. Please add a Credit Card account in the Accounts tab first.',
                          style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
                        ),
                      );
                    }
                    final selectedCard = creditCards.any((cc) => cc.id == _selectedCreditCardAccountId)
                        ? _selectedCreditCardAccountId : null;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          key: ValueKey(selectedCard),
                          value: selectedCard,
                          decoration: const InputDecoration(
                            labelText: 'Select Credit Card to Pay',
                            prefixIcon: Icon(Icons.credit_card_outlined),
                          ),
                          dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                          items: creditCards.map((cc) {
                            return DropdownMenuItem(value: cc.id, enabled: !cc.isArchived, child: Text(cc.isArchived ? '${cc.name} (Archived)' : cc.name));
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedCreditCardAccountId = val;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 16),
                      ],
                    );
                  }
                  return const SizedBox.shrink();
                }(),
              ],

              // Split transaction details allocation UI
              if (_selectedType != 'transfer' && _isSplitMode && !isLoadingCategories && filteredCategories.isNotEmpty) ...[
                Text('Category Splits', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? Colors.white70 : Colors.black87)),
                const SizedBox(height: 8),
                ...List.generate(_splits.length, (idx) {
                  final split = _splits[idx];
                  return Container(
                    key: ValueKey(split['key']),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: isDark ? Colors.white10 : Colors.black12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: DropdownButtonFormField<int>(
                                isExpanded: true,
                                // An older split saved with Credit Card Payment shows no choice until the user picks one.
                                value: splitCategories.any((c) => c.id == split['categoryId']) ? split['categoryId'] as int? : null,
                                hint: const Text('Choose a category'),
                                decoration: const InputDecoration(labelText: 'Split Category', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                                items: splitCategories.map((cat) {
                                  return DropdownMenuItem(value: cat.id, child: Text(cat.name));
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() {
                                      _splits[idx]['categoryId'] = val;
                                    });
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                initialValue: (split['amount'] as num) > 0 ? split['amount'].toString() : '',
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'Amount', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                                validator: (v) => (v == null || v.isEmpty) ? 'Required' : InputRules.amountError(v) == null ? null : 'Invalid',
                                onChanged: (val) {
                                  final amt = (InputRules.minorUnits(val) ?? 0) / 100.0;
                                  setState(() {
                                    _splits[idx]['amount'] = amt;
                                  });
                                },
                              ),
                            ),
                            if (_splits.length > 1) ...[
                              IconButton(tooltip: 'Remove', 
                                icon: const Icon(Icons.remove_circle_outline, color: AppColors.expense),
                                onPressed: () {
                                  setState(() {
                                    _splits.removeAt(idx);
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          initialValue: split['note'] as String?,
                          decoration: const InputDecoration(labelText: 'Split Note (Optional)', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                          onChanged: (val) {
                            setState(() {
                              _splits[idx]['note'] = val;
                            });
                          },
                        ),
                      ],
                    ),
                  );
                }),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _splits.add({
                          'key': _splitSeq++,
                          'categoryId': splitCategories.isNotEmpty ? splitCategories.first.id : null,
                          'amount': 0.0,
                          'note': '',
                        });
                      });
                    },
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add Split Category'),
                  ),
                ),
                Builder(
                  builder: (context) {
                    final totalMinor = InputRules.minorUnits(_amountController.text) ?? 0;
                    var allocatedMinor = 0;
                    for (var s in _splits) {
                      allocatedMinor += Money.fromMajorUnits(s['amount'] as double).minorUnits;
                    }
                    final totalAmount = totalMinor / 100.0;
                    final allocatedSum = allocatedMinor / 100.0;
                    final diff = (totalMinor - allocatedMinor) / 100.0;
                    final isMatched = totalMinor == allocatedMinor;
                    
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isMatched ? Colors.green.withValues(alpha: 0.08) : AppColors.expense.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isMatched ? Colors.green.withValues(alpha: 0.2) : AppColors.expense.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Sum: ${CurrencyFormatter.symbol}${allocatedSum.toStringAsFixed(2)} / ${CurrencyFormatter.symbol}${totalAmount.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: isMatched ? Colors.green : AppColors.expense,
                            ),
                          ),
                          Text(
                            isMatched ? 'Fully Allocated' : 'Remaining: ${CurrencyFormatter.symbol}${diff.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: isMatched ? Colors.green : AppColors.expense,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                ),
                const SizedBox(height: 16),
              ],



              SwitchListTile(
                key: const Key('transaction-private-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Private',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                subtitle: const Text(
                  'Not sent to your partner. A shared account balance still includes it.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                value: _isPrivate,
                activeColor: AppColors.expense,
                onChanged: (val) => setState(() => _isPrivate = val),
              ),

              // Deduct from Budget toggle (Only visible for Expense transactions)
              if (_selectedType == 'expense') ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Deduct from Budget',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Include this expense in monthly budget tracking and daily rollover',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  value: _isBudgetIncluded,
                  activeColor: AppColors.expense,
                  onChanged: (val) {
                    setState(() {
                      _isBudgetIncluded = val;
                    });
                  },
                ),
                const SizedBox(height: 12),
              ],

              // Date Picker
              InkWell(
                onTap: _selectDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Date',
                    prefixIcon: Icon(Icons.calendar_today_outlined),
                  ),
                  child: Text(
                    DateFormat('MMMM dd, yyyy').format(_selectedDate),
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Note Field
              TextFormField(
                controller: _noteController,
                keyboardType: TextInputType.text,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Note (Optional)',
                  prefixIcon: Icon(Icons.notes),
                ),
                onChanged: (_) => _suggestTags(),
              ),

              const SizedBox(height: 16),

              // Tags Field
              TextFormField(
                controller: _tagsController,
                keyboardType: TextInputType.text,
                decoration: const InputDecoration(
                  labelText: 'Tags (Optional, comma-separated)',
                  prefixIcon: Icon(Icons.tag),
                  hintText: 'e.g. vacation, dining, gift',
                ),
              ),

              const SizedBox(height: 16),

              // Recurrence Selector
              DropdownButtonFormField<String>(
                isExpanded: true,
                value: _selectedRecurrence,
                decoration: const InputDecoration(
                  labelText: 'Recurrence',
                  prefixIcon: Icon(Icons.autorenew),
                ),
                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                items: _recurrenceOptions.map((opt) {
                  return DropdownMenuItem(value: opt, child: Text(opt.toUpperCase()));
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedRecurrence = val;
                      if (val != 'none' && _selectedRecurrenceEndDate == null) {
                        _selectedRecurrenceEndDate = _selectedDate.add(const Duration(days: 30));
                      }
                    });
                  }
                },
              ),

              const SizedBox(height: 16),

              // Recurrence End Date Picker
              if (_selectedRecurrence != 'none') ...[
                InkWell(
                  onTap: _selectRecurrenceEndDate,
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Recurrence End Date',
                      prefixIcon: Icon(Icons.calendar_today_outlined),
                    ),
                    child: Text(
                      _selectedRecurrenceEndDate != null
                          ? DateFormat('MMMM dd, yyyy').format(_selectedRecurrenceEndDate!)
                          : 'Select end date',
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              const SizedBox(height: 24),

              // Save as Template switch (only when logging new transaction)
              if (widget.transaction == null) ...[
                SwitchListTile(
                  value: _saveAsTemplate,
                  activeColor: AppColors.expense,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Save as Quick-Add Template', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  onChanged: (val) {
                    setState(() {
                      _saveAsTemplate = val;
                    });
                  },
                ),
                const SizedBox(height: 16),
              ],

              // Save Action Button
              ElevatedButton(
                onPressed: _save,
                child: Text(widget.transaction == null ? 'Log Transaction' : 'Save Changes'),
              ),
              if (widget.transaction != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.expense,
                    side: const BorderSide(color: AppColors.expense),
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _delete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete Transaction', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
              SizedBox(height: MediaQuery.of(context).viewInsets.bottom),
            ],
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildTypeButton(String type, String label, Color color) {
    final active = _selectedType == type;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _selectedType = type;
            _initializedMode = false;
            
            // Re-evaluate defaults on type change
            final categoriesState = ref.read(categoriesProvider);
            if (!categoriesState.isLoading) {
              final filtered = categoriesState.selectableCategories.where((cat) {
                if (cat.parentId != null) return false;
                if (_selectedType == 'income') {
                  return cat.type == 'income' || cat.type == 'both' || cat.type == 'person';
                } else if (_selectedType == 'expense') {
                  return cat.type == 'expense' || cat.type == 'both' || cat.type == 'person';
                }
                return cat.type != 'person';
              }).toList();
              if (filtered.isNotEmpty) {
                if (_selectedCategoryId == null || !filtered.any((c) => c.id == _selectedCategoryId)) {
                  _selectedCategoryId = filtered.first.id;
                  _selectedSubcategoryId = null;
                }
              }
            }
          });
        },
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: active 
                ? color 
                : (isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02)),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active 
                  ? color 
                  : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
              width: 1,
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                fontWeight: active ? FontWeight.bold : FontWeight.w500,
                fontSize: 13,
                ),
            ),
          ),
        ),
      ),
    );
  }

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

  void _showQuickAddCategoryDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final nameController = _ownedController();
    String selectedType = _selectedType == 'transfer' ? 'expense' : _selectedType;
    String selectedColor = '757575'; // default Grey
    String selectedIcon = 'category'; // default

    final List<String> popularColors = [
      'E53935', // Red
      '4CAF50', // Green
      '1E88E5', // Blue
      'FFB300', // Amber
      '8E24AA', // Purple
    ];

    showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
              title: const Text('Quick Add Category', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Category Name',
                        hintText: 'e.g. Shopping',
                      ),
                      textCapitalization: TextCapitalization.sentences,
                    ),
                    const SizedBox(height: 16),
                    const Text('Type', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _buildDialogTypeBtn(setDialogState, 'expense', 'Expense', AppColors.expense, selectedType, (type) {
                          selectedType = type;
                        }),
                        const SizedBox(width: 8),
                        _buildDialogTypeBtn(setDialogState, 'income', 'Income', isDark ? AppColors.income : AppColors.incomeLight, selectedType, (type) {
                          selectedType = type;
                        }),
                        const SizedBox(width: 8),
                        _buildDialogTypeBtn(setDialogState, 'both', 'Both', isDark ? AppColors.goldHighlightDk : AppColors.gold, selectedType, (type) {
                          selectedType = type;
                        }),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text('Select Color', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final entry in popularColors.asMap().entries)
                          ColorSwatchButton(
                            color: Color(int.parse('0xFF${entry.value}')),
                            label: 'Colour ${entry.key + 1} of ${popularColors.length}',
                            selected: selectedColor == entry.value,
                            ringColor: isDark ? Colors.white : Colors.black,
                            onTap: () => setDialogState(() => selectedColor = entry.value),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.expense,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty) return;

                    final newCat = Category(
                      name: name,
                      type: selectedType,
                      icon: selectedIcon,
                      color: selectedColor,
                      isDefault: false,
                      darkColor: _getDarkVariant(selectedColor),
                    );

                    final newId = await ref.read(categoriesProvider.notifier).addCategory(newCat);
                    if (newId != null && context.mounted) {
                      setState(() {
                        _selectedCategoryId = newId;
                    _categoryChosenByUser = true;
                        _selectedSubcategoryId = null;
                      });
                      Navigator.pop(context);
                    }
                  },
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDialogTypeBtn(
    StateSetter setDialogState,
    String type,
    String label,
    Color color,
    String currentSelectedType,
    ValueChanged<String> onSelected,
  ) {
    final active = currentSelectedType == type;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Expanded(
      child: GestureDetector(
        onTap: () {
          setDialogState(() {
            onSelected(type);
          });
        },
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            color: active ? color : (isDark ? const Color(0xFF282838) : Colors.black.withValues(alpha: 0.02)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                fontWeight: active ? FontWeight.bold : FontWeight.normal,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showQuickAddSubcategoryDialog(BuildContext context) {
    if (_selectedCategoryId == null) return;

    final allCats = ref.read(categoriesProvider).categories;
    final parentCat = allCats.firstWhere(
      (c) => c.id == _selectedCategoryId,
      orElse: () => const Category(name: '', icon: 'category', color: '757575', isDefault: false),
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final nameController = _ownedController();

    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
          title: Text('Quick Add Sub-category under ${parentCat.name}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: TextField(
            controller: nameController,
            decoration: const InputDecoration(
              labelText: 'Sub-category Name',
              hintText: 'e.g. Zomato',
            ),
            textCapitalization: TextCapitalization.sentences,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.expense,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) return;

                final newSub = Category(
                  name: name,
                  type: parentCat.type,
                  icon: parentCat.icon,
                  color: parentCat.color,
                  isDefault: false,
                  parentId: parentCat.id,
                  darkColor: parentCat.darkColor,
                );

                final newId = await ref.read(categoriesProvider.notifier).addCategory(newSub);
                if (newId != null && context.mounted) {
                  setState(() {
                    _selectedSubcategoryId = newId;
                  });
                  Navigator.pop(context);
                }
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  void _showQuickAddPersonDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final nameController = _ownedController();

    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
          title: const Text('Quick Add Person', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          content: TextField(
            controller: nameController,
            decoration: const InputDecoration(
              labelText: 'Person Name',
              hintText: 'e.g. John Doe',
            ),
            textCapitalization: TextCapitalization.words,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.expense,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) return;

                final newPerson = Category(
                  name: name,
                  type: 'person',
                  icon: 'person',
                  color: '8E24AA',
                  isDefault: false,
                  darkColor: '4A148C',
                );

                final newId = await ref.read(categoriesProvider.notifier).addCategory(newPerson);
                if (newId != null && context.mounted) {
                  setState(() {
                    _selectedCategoryId = newId;
                    _categoryChosenByUser = true;
                    _selectedSubcategoryId = null;
                  });
                  Navigator.pop(context);
                }
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  void _showQuickAddAccountDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final nameController = _ownedController();
    final balanceController = _ownedController('0');
    String selectedType = 'Bank';
    String selectedColor = '1E88E5'; // default Blue

    final types = ['Bank', 'Credit Card', 'Cash', 'Investment', 'Other'];

    showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
              title: const Text('Quick Add Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Account Name',
                        hintText: 'e.g. HDFC Bank',
                      ),
                      textCapitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      value: selectedType,
                      decoration: const InputDecoration(
                        labelText: 'Account Type',
                      ),
                      dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                      items: types.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            selectedType = val;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: balanceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Initial Balance',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.expense,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty) return;

                    final balanceError = InputRules.balanceError(balanceController.text);
                    if (balanceError != null) {
                      ToastNotification.show(context, balanceError, isError: true);
                      return;
                    }
                    final balance = double.parse(balanceController.text.trim());
                    const isShared = false;

                    final newId = await ref.read(accountsProvider.notifier).addAccount(
                      name,
                      selectedType,
                      balance,
                      'account_balance',
                      selectedColor,
                      isShared,
                    );

                    if (newId != null && context.mounted) {
                      setState(() {
                        _selectedAccountId = newId;
                      });
                      Navigator.pop(context);
                    }
                  },
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
