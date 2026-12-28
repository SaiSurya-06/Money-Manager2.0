import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/finance/partner_filter.dart';

void main() {
  bool shows(PartnerFilter f, {String type = 'expense', String account = 'A', String category = 'Food', DateTime? date}) =>
      f.matches(type: type, account: account, category: category, date: date ?? DateTime(2026, 12, 5));

  test('nothing chosen shows everything', () {
    expect(const PartnerFilter().count, 0);
    expect(shows(const PartnerFilter()), isTrue);
  });

  test('each filter narrows, and all of them have to hold', () {
    const f = PartnerFilter(type: 'expense', accounts: {'A', 'B'}, categories: {'Food'});
    expect(f.count, 3);
    expect(shows(f), isTrue);
    expect(shows(f, account: 'B'), isTrue);
    expect(shows(f, account: 'C'), isFalse);
    expect(shows(f, type: 'transfer'), isFalse);
    expect(shows(f, category: 'Fuel'), isFalse);
  });

  test('the first and the last day are both included, whatever the time', () {
    final f = PartnerFilter(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 31));
    expect(f.count, 1);
    expect(shows(f, date: DateTime(2026, 12, 1)), isTrue);
    expect(shows(f, date: DateTime(2026, 12, 31, 23, 59)), isTrue);
    expect(shows(f, date: DateTime.utc(2026, 12, 31, 23, 59)), isTrue);
    expect(shows(f, date: DateTime(2026, 11, 30, 23, 59)), isFalse);
    expect(shows(f, date: DateTime(2027, 1, 1)), isFalse);
  });

  test('a choice the partner no longer shares hides nothing', () {
    const f = PartnerFilter(type: 'income', accounts: {'Old'}, categories: {'Food', 'Gone'});
    final kept = f.keeping(accounts: {'A'}, categories: {'Food'});
    expect(kept.accounts, isEmpty);
    expect(kept.categories, {'Food'});
    expect(kept.type, 'income');
  });
}
