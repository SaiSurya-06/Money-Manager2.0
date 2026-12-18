import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/database/database.dart';
import '../models/transaction_template.dart';

class TransactionTemplatesState {
  final List<TransactionTemplate> templates;
  final bool isLoading;
  final String? errorMessage;

  TransactionTemplatesState({
    required this.templates,
    this.isLoading = false,
    this.errorMessage,
  });

  TransactionTemplatesState copyWith({
    List<TransactionTemplate>? templates,
    bool? isLoading,
    String? errorMessage,
  }) {
    return TransactionTemplatesState(
      templates: templates ?? this.templates,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class TransactionTemplatesNotifier extends StateNotifier<TransactionTemplatesState> {
  TransactionTemplatesNotifier() : super(TransactionTemplatesState(templates: [], isLoading: true)) {
    loadTemplates();
  }

  Future<void> loadTemplates() async {
    try {
      state = state.copyWith(isLoading: true);
      final db = await AppDatabase.instance.database;
      final List<Map<String, dynamic>> maps = await db.query('transaction_template');
      final templates = maps.map((m) => TransactionTemplate.fromMap(m)).toList();
      state = TransactionTemplatesState(templates: templates, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: 'Failed to load templates: $e');
    }
  }

  Future<bool> addTemplate({
    required String title,
    required double amount,
    required String type,
    int? categoryId,
    required int accountId,
    int? destinationAccountId,
  }) async {
    try {
      final db = await AppDatabase.instance.database;
      final template = TransactionTemplate(
        title: title,
        amount: amount,
        type: type,
        categoryId: type == 'transfer' ? null : categoryId,
        accountId: accountId,
        destinationAccountId: type == 'transfer' ? destinationAccountId : null,
      );
      await db.transaction((txn) async {
        final accounts = await txn.query('account', columns: ['id'],
            where: 'id = ? AND is_archived = 0', whereArgs: [accountId]);
        if (accounts.isEmpty) throw StateError('Select an active account.');
        if (type == 'transfer') {
          final to = destinationAccountId == null
              ? const <Map<String, Object?>>[]
              : await txn.query('account', columns: ['id'],
                  where: 'id = ? AND is_archived = 0 AND id != ?',
                  whereArgs: [destinationAccountId, accountId]);
          if (to.isEmpty) throw StateError('Select a different active account to receive the transfer.');
        } else if (categoryId == null) {
          throw StateError('Select a category for the template.');
        }
        await txn.insert('transaction_template', template.toMap());
      });
      await loadTemplates();
      return true;
    } catch (e, s) {
      if (e is! StateError) debugPrint('[templates] add failed: $e\n$s');
      state = state.copyWith(
          errorMessage: e is StateError ? e.message : 'The template could not be saved.');
      return false;
    }
  }

  Future<bool> deleteTemplate(int id) async {
    try {
      final db = await AppDatabase.instance.database;
      await db.delete(
        'transaction_template',
        where: 'id = ?',
        whereArgs: [id],
      );
      await loadTemplates();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to delete template: $e');
      return false;
    }
  }
}

final transactionTemplatesProvider = StateNotifierProvider<TransactionTemplatesNotifier, TransactionTemplatesState>((ref) {
  return TransactionTemplatesNotifier();
});
