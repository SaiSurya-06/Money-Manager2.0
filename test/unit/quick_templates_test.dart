import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/transaction_template.dart';

void main() {
  group('Quick-Add Templates with Account Name (F04)', () {
    test('TransactionTemplate holds valid accountId and categoryId', () {
      final tmpl = TransactionTemplate(
        id: 1,
        title: 'Morning Metro',
        amount: 50.0,
        type: 'expense',
        categoryId: 5,
        accountId: 2,
      );

      expect(tmpl.id, 1);
      expect(tmpl.title, 'Morning Metro');
      expect(tmpl.amount, 50.0);
      expect(tmpl.amountMinorUnits, 5000);
      expect(tmpl.categoryId, 5);
      expect(tmpl.accountId, 2);
      expect(tmpl.type, 'expense');

      final map = tmpl.toMap();
      expect(map['account_id'], 2);
      expect(map['category_id'], 5);
      expect(map['amount_minor'], 5000);

      final fromMap = TransactionTemplate.fromMap(map);
      expect(fromMap.accountId, 2);
      expect(fromMap.categoryId, 5);
      expect(fromMap.amountMinorUnits, 5000);
    });
  });
}
