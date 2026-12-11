import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/credit_cards/card_billing.dart';
import 'package:money_manager/core/database/daos/account_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/transaction.dart';

void main() {
  late Database db;
  late AccountDao accountDao;
  late TransactionDao transactionDao;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    AppDatabase.setMockDatabase(db);
    accountDao = AccountDao();
    transactionDao = TransactionDao();

    await db.execute('''
      CREATE TABLE account (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0.0,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        initial_balance REAL NOT NULL DEFAULT 0.0,
        initial_balance_minor INTEGER NOT NULL DEFAULT 0,
        icon TEXT NOT NULL,
        color TEXT NOT NULL,
        is_shared INTEGER NOT NULL DEFAULT 1,
        is_archived INTEGER NOT NULL DEFAULT 0,
        archived_at TEXT,
        billing_cycle_start_day INTEGER,
        statement_due_day INTEGER,
        minimum_due REAL,
        minimum_due_minor INTEGER,
        limit_amount REAL,
        limit_amount_minor INTEGER,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL,
        date TEXT NOT NULL,
        note TEXT,
        recurrence TEXT NOT NULL DEFAULT 'none',
        recurrence_end_date TEXT,
        is_private INTEGER NOT NULL DEFAULT 0,
        tags TEXT NOT NULL DEFAULT '',
        parent_id INTEGER,
        transfer_to_account_id INTEGER,
        created_at TEXT NOT NULL,
        subcategory_id INTEGER,
        is_budget_included INTEGER NOT NULL DEFAULT 1
      )
    ''');
  });

  tearDown(() async {
    await db.close();
  });

  test('v16 migration and billing preserve the ledger through close and real payments', () async {
    final start = DateTime.utc(2026, 11, 30);
    Account sample(String type, double balance) => Account(
      name: type, type: type, balance: balance, icon: 'credit_card',
      color: '#D4AF37', isShared: false, createdAt: start,
      limitAmount: type == 'Credit Card' ? 100000 : null,
    );
    final bank = await accountDao.insertAccount(sample('Bank', 50000));
    final id = await accountDao.insertAccount(sample('Credit Card', -20000));
    final before = await db.query('account', orderBy: 'id');
    await AppDatabase.instance.upgradeDatabase(db, 16, 17);
    final migrated = await db.query('account', orderBy: 'id');
    for (var i = 0; i < before.length; i++) {
      expect(migrated[i]['billing_configuration'], isNull);
      expect(Map.of(migrated[i])..remove('billing_configuration'), before[i]);
    }

    final existing = (await accountDao.getAccount(id))!;
    final config = BillingConfiguration(
      enabled: true, initialOutstanding: 2000000, initialBilled: 1000000,
      initialDue: DateTime.utc(2026, 12, 5),
      rules: [BillingRule(start, 15, 5)],
    ).encode();
    final updated = existing.copyWith(billingConfiguration: config);
    await expectLater(accountDao.updateAccount(
      updated.copyWith(billingConfiguration: BillingConfiguration(
        enabled: true, initialOutstanding: 1999999, initialBilled: 1000000,
        initialDue: DateTime.utc(2026, 12, 5),
        rules: [BillingRule(start, 15, 5)],
      ).encode()), billingPrevious: existing), throwsStateError);
    await accountDao.updateAccount(updated, billingPrevious: existing);
    final activated = (await accountDao.getAccount(id))!;
    expect(activated.billingConfiguration, config);
    expect(activated.toMap().containsKey('billing_configuration'), isFalse);
    expect(activated.toJson().containsKey('billingConfiguration'), isFalse);
    final closed = CardBilling.calculate(activated, [], DateTime.utc(2026, 12, 15));
    expect((closed.billed, closed.unbilled), (2000000, 0));
    expect(await db.query('transaction_log'), isEmpty);
    final afterClose = await db.query('account', orderBy: 'id');
    for (var i = 0; i < before.length; i++) {
      expect(Map.of(afterClose[i])..remove('billing_configuration'), before[i]);
    }

    Future<void> post(String type, int day, double major, {bool payment = false}) async {
      final date = DateTime.utc(2026, 12, day);
      await transactionDao.insertTransaction(Transaction(
        title: type, type: type, date: date, createdAt: date, categoryId: 1,
        accountId: payment ? bank : id, transferToAccountId: payment ? id : null,
        isBudgetIncluded: !payment, isPrivate: false, amount: major,
      ));
    }
    Future<void> reconcile(int billed, int unbilled, int bankAmount,
        int netWorth, int expectedCredit, int day) async {
      final card = (await accountDao.getAccount(id))!;
      final rows = await transactionDao.getAllTransactions();
      final estimate = CardBilling.calculate(card, rows, DateTime.utc(2026, 12, day));
      expect((estimate.billed, estimate.unbilled, card.pendingPaymentMinorUnits),
          (billed, unbilled, billed + unbilled));
      expect(card.availableCreditMinorUnits, expectedCredit);
      final payer = (await accountDao.getAccount(bank))!;
      expect(payer.balanceMinorUnits, bankAmount);
      expect(payer.balanceMinorUnits + card.balanceMinorUnits, netWorth);
      expect(card.openingBalanceMinor, -2000000);
      expect(rows.where((row) => row.type == 'expense' && row.isBudgetIncluded).length,
          day == 1 ? 0 : 1);
    }
    await post('transfer', 1, 4000, payment: true);
    await reconcile(600000, 1000000, 4600000, 3000000, 8400000, 1);
    await post('expense', 2, 3000);
    await reconcile(600000, 1300000, 4600000, 2700000, 8100000, 2);
    await post('transfer', 3, 10000, payment: true);
    await reconcile(0, 900000, 3600000, 2700000, 9100000, 3);

    await accountDao.archiveAccount(id);
    expect(await accountDao.getAllAccounts(includeArchived: false), hasLength(1));
    expect((await accountDao.getAccount(id))!.billingConfiguration, config);
    await expectLater(accountDao.updateAccount(updated, billingPrevious: existing), throwsStateError);
  });

  final opened = DateTime.utc(2026, 11, 30);
  final due = DateTime.utc(2026, 12, 5);
  final paymentDay = DateTime.utc(2026, 12, 2);
  Account makeAccount(String type, int balance) => Account(
    name: type, type: type, balance: balance / 100, icon: 'credit_card',
    color: '#D4AF37', isShared: false, createdAt: opened,
    limitAmount: type == 'Credit Card' ? 102000 : null,
  );
  BillingConfiguration hsbc({bool enabled = true}) => BillingConfiguration(
    enabled: enabled, initialOutstanding: 9034401, initialBilled: 5546100,
    initialDue: due, rules: [BillingRule(opened, 21, 5)],
  );

  for (final (phase, amount, billed, unbilled, available, bankBalance, credit) in [
    ('A', 1000000, 4546100, 3488301, 2165599, 14000000, 0),
    ('B', 5546100, 0, 3488301, 6711699, 9453900, 0),
    ('C', 6000000, 0, 3034401, 7165599, 9000000, 0),
    ('D', 9034401, 0, 0, 10200000, 5965599, 0),
    ('E', 9500000, 0, 0, 10200000, 5500000, 465599),
  ]) {
    test('HSBC settlement $phase reconciles the card and paying bank to zero paise', () async {
      await AppDatabase.instance.upgradeDatabase(db, 16, 17);
      final bank = await accountDao.insertAccount(makeAccount('Bank', 15000000));
      final cardId = await accountDao.insertAccount(makeAccount('Credit Card', -9034401)
          .copyWith(billingConfiguration: hsbc().encode()));
      final payment = Transaction(title: 'Card settlement', amount: amount / 100,
          type: 'transfer', accountId: bank, transferToAccountId: cardId,
          categoryId: 1, date: paymentDay, createdAt: paymentDay,
          isPrivate: false, isBudgetIncluded: false);
      final id = await transactionDao.insertTransaction(payment);

      Future<void> check(int debit, int expectedBank, int expectedBilled,
          int expectedUnbilled, int expectedAvailable, int expectedCredit) async {
        final payer = (await accountDao.getAccount(bank))!;
        final card = (await accountDao.getAccount(cardId))!;
        final rows = await transactionDao.getAllTransactions();
        final estimate = CardBilling.calculate(card, rows, paymentDay);
        expect((estimate.billed, estimate.unbilled, estimate.credit),
            (expectedBilled, expectedUnbilled, expectedCredit));
        expect(estimate.oldestDue, expectedBilled > 0 ? due : null);
        expect(card.balanceMinorUnits, -9034401 + debit);
        expect(payer.balanceMinorUnits, expectedBank);
        expect(card.availableCreditMinorUnits, expectedAvailable);
        expect(card.pendingPaymentMinorUnits, expectedBilled + expectedUnbilled);
        expect(card.balanceMinorUnits + payer.balanceMinorUnits, 5965599);
        expect((card.openingBalanceMinor, payer.openingBalanceMinor),
            (-9034401, 15000000));
        expect(rows.where((row) => row.type == 'expense'), isEmpty);
      }

      expect(await transactionDao.getAllTransactions(), hasLength(1));
      await check(amount, bankBalance, billed, unbilled, available, credit);
      final saved = (await transactionDao.getTransaction(id))!;
      if (phase == 'A') {
        // Replace the amount and backdate the same settlement.
        await transactionDao.updateTransaction(
            saved.copyWith(amount: 20000, date: DateTime.utc(2026, 12, 1)), saved);
        await check(2000000, 13000000, 3546100, 3488301, 3165599, 0);
        expect(await transactionDao.getAllTransactions(), hasLength(1));
      }
      await transactionDao.deleteTransaction((await transactionDao.getTransaction(id))!);
      expect(await transactionDao.getAllTransactions(), isEmpty);
      await check(0, 15000000, 5546100, 3488301, 1165599, 0);
    });
  }

  test('enabling and disabling legacy card billing only changes its metadata', () async {
    await AppDatabase.instance.upgradeDatabase(db, 16, 17);
    final bank = await accountDao.insertAccount(makeAccount('Bank', 15000000));
    final id = await accountDao.insertAccount(makeAccount('Credit Card', 0));
    final purchase = Transaction(title: 'Card purchase', amount: 90344.01,
        type: 'expense', accountId: id, categoryId: 1, date: opened,
        createdAt: opened, isPrivate: false);
    await transactionDao.insertTransaction(purchase);
    final baselineRows = await db.query('account', orderBy: 'id');
    final baselineTransactions = await db.query('transaction_log');
    final legacy = (await accountDao.getAccount(id))!;
    expect(legacy.billingConfiguration, isNull);
    expect(legacy.availableCreditMinorUnits, 1165599);
    var previous = legacy;
    for (final enabled in [true, false]) {
      await accountDao.updateAccount(
        previous.copyWith(billingConfiguration: hsbc(enabled: enabled).encode()),
        billingPrevious: previous,
      );
      previous = (await accountDao.getAccount(id))!;
      expect(BillingConfiguration.decode(previous.billingConfiguration!).enabled, enabled);
      final actualRows = await db.query('account', orderBy: 'id');
      for (var i = 0; i < baselineRows.length; i++) {
        expect(Map.of(actualRows[i])..remove('billing_configuration'),
            Map.of(baselineRows[i])..remove('billing_configuration'));
      }
      expect(await db.query('transaction_log'), baselineTransactions);
      expect((await accountDao.getAccount(bank))!.balanceMinorUnits +
          previous.balanceMinorUnits, 5965599);
    }
  });

  group('F03: Credit Card Management & Non-Duplicate Accounting Tests', () {
    test('Credit Card creation, available credit calculation, and billing cycle fields', () async {
      final cc = Account(
        name: 'ICICI Amazon Pay',
        type: 'Credit Card',
        balance: 0.00,
        icon: 'credit_card',
        color: '#E53935',
        isShared: true,
        createdAt: DateTime(2026, 1, 1),
        limitAmount: 100000.00,
        billingCycleStartDay: 12,
        statementDueDay: 2,
        minimumDue: 2500.00,
      );

      final ccId = await accountDao.insertAccount(cc);
      final fetched = await accountDao.getAccount(ccId);

      expect(fetched, isNotNull);
      expect(fetched!.limitAmount, equals(100000.00));
      expect(fetched.availableCredit, equals(100000.00));
      expect(fetched.pendingPayment, equals(0.00));
      expect(fetched.billingCycleStartDay, equals(12));
      expect(fetched.statementDueDay, equals(2));
      expect(fetched.minimumDue, equals(2500.00));
    });

    test('Purchase increases CC liability, and settlement transfer eliminates duplicate expense', () async {
      // 1. Create Bank Account with ₹50,000
      final bank = Account(
        name: 'HDFC Salary',
        type: 'Bank',
        balance: 50000.00,
        icon: 'account_balance',
        color: '#1E88E5',
        isShared: true,
        createdAt: DateTime(2026, 1, 1),
      );
      final bankId = await accountDao.insertAccount(bank);

      // 2. Create Credit Card with ₹100,000 limit
      final cc = Account(
        name: 'SBI Card',
        type: 'Credit Card',
        balance: 0.00,
        icon: 'credit_card',
        color: '#E53935',
        isShared: true,
        createdAt: DateTime(2026, 1, 1),
        limitAmount: 100000.00,
      );
      final ccId = await accountDao.insertAccount(cc);

      // 3. User makes an expense purchase of ₹15,000 on the Credit Card
      final purchaseTx = Transaction(
        accountId: ccId,
        categoryId: 1, // Electronics
        title: 'New Monitor',
        amount: 15000.00,
        type: 'expense',
        date: DateTime(2026, 10, 5),
        isPrivate: false,
        isBudgetIncluded: true,
        createdAt: DateTime.now(),
      );
      await transactionDao.insertTransaction(purchaseTx);

      // Verify Credit Card balance and available credit
      var updatedCC = (await accountDao.getAccount(ccId))!;
      expect(updatedCC.balance, equals(-15000.00)); // Negative balance represents debt
      expect(updatedCC.pendingPayment, equals(15000.00)); // Liability to pay
      expect(updatedCC.availableCredit, equals(85000.00)); // 100,000 - 15,000 = 85,000 available

      // Verify Bank balance is untouched yet
      var updatedBank = (await accountDao.getAccount(bankId))!;
      expect(updatedBank.balance, equals(50000.00));

      // 4. Bill payment: transfer ₹15,000 from Bank to Credit Card (settlement)
      final paymentTx = Transaction(
        accountId: bankId,
        categoryId: 2, // Credit Card Payment
        title: 'SBI Card Bill Payment',
        amount: 15000.00,
        type: 'transfer',
        transferToAccountId: ccId,
        date: DateTime(2026, 10, 25),
        isPrivate: false,
        isBudgetIncluded: false, // Liability settlement is NOT an expense deduction
        createdAt: DateTime.now(),
      );
      await transactionDao.insertTransaction(paymentTx);

      // 5. Verify balances after payment:
      // Bank balance debited: 50,000 - 15,000 = 35,000
      updatedBank = (await accountDao.getAccount(bankId))!;
      expect(updatedBank.balance, equals(35000.00));

      // Credit Card liability extinguished: -15,000 + 15,000 = 0.0
      updatedCC = (await accountDao.getAccount(ccId))!;
      expect(updatedCC.balance, equals(0.00));
      expect(updatedCC.pendingPayment, equals(0.00));
      expect(updatedCC.availableCredit, equals(100000.00)); // Restored to full limit
    });
  });
}
