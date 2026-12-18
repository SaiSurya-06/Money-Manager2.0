import 'package:freezed_annotation/freezed_annotation.dart';
import '../core/utils/money.dart';
import '../core/finance/ledger_rules.dart';

part 'transaction.freezed.dart';
part 'transaction.g.dart';

@freezed
class Transaction with _$Transaction {
  const Transaction._();

  const factory Transaction({
    int? id,
    @JsonKey(name: 'account_id') required int accountId,
    @JsonKey(name: 'category_id') required int categoryId,
    required String title,
    required double amount,
    required String type,
    required DateTime date,
    String? note,
    @Default('none') String recurrence,
    @JsonKey(name: 'recurrence_end_date') DateTime? recurrenceEndDate,
    @JsonKey(name: 'is_private') required bool isPrivate,
    @Default('') String tags,
    @JsonKey(name: 'parent_id') int? parentId,
    @JsonKey(name: 'transfer_to_account_id') int? transferToAccountId,
    @JsonKey(name: 'created_at') required DateTime createdAt,
    @JsonKey(name: 'subcategory_id') int? subcategoryId,
    @JsonKey(name: 'is_budget_included') @Default(true) bool isBudgetIncluded,
    // Goal or debt entry: what it is and which goal or debt owns it (see LedgerRules).
    @JsonKey(name: 'entry_kind') String? entryKind,
    @JsonKey(name: 'entry_owner_id') int? entryOwnerId,
  }) = _Transaction;

  int get amountMinorUnits => Money.fromMajorUnits(amount).minorUnits;

  factory Transaction.fromJson(Map<String, dynamic> json) => _$TransactionFromJson(json);

  Map<String, dynamic> toMap() {
    final map = toJson();
    map['is_private'] = isPrivate ? 1 : 0;
    map['is_budget_included'] = isBudgetIncluded ? 1 : 0;
    map['date'] = date.toIso8601String().substring(0, 10);
    if (recurrenceEndDate != null) {
      map['recurrence_end_date'] = recurrenceEndDate!.toIso8601String().substring(0, 10);
    }
    map['amount_minor'] = amountMinorUnits;
    // Left out when unset so a plain entry never needs the goal/debt columns.
    if (entryKind == null) {
      map.remove('entry_kind');
      map.remove('entry_owner_id');
    }
    return map;
  }

  factory Transaction.fromMap(Map<String, dynamic> map) {
    final adjustedMap = Map<String, dynamic>.from(map);
    adjustedMap['is_private'] = (map['is_private'] as int) == 1;
    adjustedMap['is_budget_included'] = map['is_budget_included'] != null
        ? (map['is_budget_included'] as int) == 1
        : true;

    if (map['amount_minor'] != null) {
      adjustedMap['amount'] = Money.fromMinorUnits(map['amount_minor'] as int).toMajorUnits();
    } else {
      adjustedMap['amount'] = Money.fromMajorUnits((map['amount'] as num).toDouble()).toMajorUnits();
    }
    return Transaction.fromJson(adjustedMap);
  }

  bool get isGoalMove => LedgerRules.isGoalKind(entryKind);

  /// Transfers, card payments and goal moves: they move balances but are never income or spending.
  bool get isInternal => LedgerRules.isInternal(type, transferToAccountId, note, entryKind);

  int? get effectiveDestinationAccountId {
    return LedgerRules.destinationOf(type, transferToAccountId, note);
  }
}
