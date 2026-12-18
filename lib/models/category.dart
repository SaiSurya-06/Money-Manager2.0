import 'package:freezed_annotation/freezed_annotation.dart';
import '../core/utils/money.dart';

part 'category.freezed.dart';
part 'category.g.dart';

@freezed
class Category with _$Category {
  const Category._();

  const factory Category({
    int? id,
    required String name,
    required String icon,
    required String color,
    @JsonKey(name: 'is_default') required bool isDefault,
    @Default('both') String type,
    @JsonKey(name: 'parent_id') int? parentId,
    @JsonKey(name: 'spending_limit') double? spendingLimit,
    @JsonKey(name: 'dark_color') String? darkColor,
    @JsonKey(name: 'is_archived') @Default(false) bool isArchived,
    @JsonKey(name: 'is_system') @Default(false) bool isSystem,
  }) = _Category;

  factory Category.fromJson(Map<String, dynamic> json) => _$CategoryFromJson(json);

  Map<String, dynamic> toMap() {
    final map = toJson();
    map['is_default'] = isDefault ? 1 : 0;
    map['is_archived'] = isArchived ? 1 : 0;
    map['is_system'] = isSystem ? 1 : 0;
    // The minor-unit column is kept in step with the amount the form edits.
    map['spending_limit_minor'] =
        spendingLimit == null ? null : Money.fromMajorUnits(spendingLimit!).minorUnits;
    return map;
  }

  factory Category.fromMap(Map<String, dynamic> map) {
    final adjustedMap = Map<String, dynamic>.from(map);
    adjustedMap['is_default'] = (map['is_default'] as int) == 1;
    adjustedMap['is_archived'] = map['is_archived'] == 1 || map['is_archived'] == true;
    adjustedMap['is_system'] = map['is_system'] == 1 || map['is_system'] == true;
    if (map['spending_limit_minor'] != null) {
      adjustedMap['spending_limit'] =
          Money.fromMinorUnits(map['spending_limit_minor'] as int).toMajorUnits();
    }
    return Category.fromJson(adjustedMap);
  }
}
