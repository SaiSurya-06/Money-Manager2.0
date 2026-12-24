import 'dart:math';
import '../core/utils/money.dart';
import 'account.dart';

const _keep = Object();

class DebtLoan {
  final int? id;
  final String name;
  final String type; // 'loan', 'credit_card'
  final double balance;
  final double originalAmount;
  final double interestRate; // Annual interest rate in percent (e.g. 5.5) - NOT monetary
  final double monthlyPayment;
  final DateTime startDate;
  final DateTime createdAt;

  /// The card or loan account that holds this same liability, if the user linked one.
  final int? linkedAccountId;

  DebtLoan({
    this.id,
    required this.name,
    required this.type,
    required this.balance,
    required this.originalAmount,
    required this.interestRate,
    required this.monthlyPayment,
    required this.startDate,
    required this.createdAt,
    this.linkedAccountId,
  });

  int get balanceMinorUnits => Money.fromMajorUnits(balance).minorUnits;
  int get originalAmountMinorUnits => Money.fromMajorUnits(originalAmount).minorUnits;
  int get monthlyPaymentMinorUnits => Money.fromMajorUnits(monthlyPayment).minorUnits;

  /// One month's interest on the balance, in paise (the rate is a yearly percentage).
  int get monthInterestMinor => (balanceMinorUnits * interestRate / 1200).round();

  /// The debt as the screens show it: one linked to an active account owes what
  /// that account owes, as net worth counts it (#66). Any other debt keeps its balance.
  DebtLoan withLinkedBalance(Iterable<Account> accounts) {
    for (final a in accounts) {
      if (linkedAccountId != null && a.id == linkedAccountId && !a.isArchived) {
        return copyWith(balance: max(0, -a.balanceMinorUnits) / 100);
      }
    }
    return this;
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'balance': balance,
      'balance_minor': balanceMinorUnits,
      'original_amount': originalAmount,
      'original_amount_minor': originalAmountMinorUnits,
      'interest_rate': interestRate,
      'monthly_payment': monthlyPayment,
      'monthly_payment_minor': monthlyPaymentMinorUnits,
      'start_date': startDate.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'linked_account_id': linkedAccountId,
    };
  }

  factory DebtLoan.fromMap(Map<String, dynamic> map) {
    double bal;
    double orig;
    double payment;

    if (map['balance_minor'] != null) {
      bal = Money.fromMinorUnits(map['balance_minor'] as int).toMajorUnits();
    } else {
      bal = Money.fromMajorUnits((map['balance'] as num).toDouble()).toMajorUnits();
    }

    if (map['original_amount_minor'] != null) {
      orig = Money.fromMinorUnits(map['original_amount_minor'] as int).toMajorUnits();
    } else {
      orig = Money.fromMajorUnits((map['original_amount'] as num).toDouble()).toMajorUnits();
    }

    if (map['monthly_payment_minor'] != null) {
      payment = Money.fromMinorUnits(map['monthly_payment_minor'] as int).toMajorUnits();
    } else {
      payment = Money.fromMajorUnits((map['monthly_payment'] as num).toDouble()).toMajorUnits();
    }

    return DebtLoan(
      id: map['id'] as int?,
      name: map['name'] as String,
      type: map['type'] as String,
      balance: bal,
      originalAmount: orig,
      interestRate: (map['interest_rate'] as num).toDouble(),
      monthlyPayment: payment,
      startDate: DateTime.parse(map['start_date'] as String),
      createdAt: DateTime.parse(map['created_at'] as String),
      linkedAccountId: map['linked_account_id'] as int?,
    );
  }

  DebtLoan copyWith({
    int? id,
    String? name,
    String? type,
    double? balance,
    double? originalAmount,
    double? interestRate,
    double? monthlyPayment,
    DateTime? startDate,
    DateTime? createdAt,
    Object? linkedAccountId = _keep, // null unlinks
  }) {
    return DebtLoan(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      balance: balance ?? this.balance,
      originalAmount: originalAmount ?? this.originalAmount,
      interestRate: interestRate ?? this.interestRate,
      monthlyPayment: monthlyPayment ?? this.monthlyPayment,
      startDate: startDate ?? this.startDate,
      createdAt: createdAt ?? this.createdAt,
      linkedAccountId: identical(linkedAccountId, _keep)
          ? this.linkedAccountId
          : linkedAccountId as int?,
    );
  }

  /// Calculates the estimated number of months to pay off the debt.
  /// Returns -1 if it will never be paid off with the current monthly payment.
  int get monthsToPayoff {
    if (balance <= 0) return 0;
    if (monthlyPayment <= 0) return -1;

    // A remainder of up to one rupee per instalment joins the last one, as lenders
    // do with an EMI rounded to the rupee or paisa; a larger one is a month more.
    int whole(double months) {
      final full = months.floor();
      return full >= 1 && (months - full) * monthlyPayment <= full ? full : months.ceil();
    }

    if (interestRate <= 0) {
      return whole(balance / monthlyPayment);
    }

    final double monthlyRate = (interestRate / 100) / 12;

    // If interest accrued is higher than the payment, it never gets paid off
    if (balance * monthlyRate >= monthlyPayment) {
      return -1;
    }

    try {
      final double valuation = 1 - (monthlyRate * balance) / monthlyPayment;
      final double months = -log(valuation) / log(1 + monthlyRate);
      return whole(months);
    } catch (_) {
      return -1;
    }
  }

  /// Snowball or avalanche on [order]: each month every debt is charged a month's
  /// interest and gets its own payment, and whatever a paid-off debt was paying goes
  /// to the first debt still owed. Returns the months to be debt-free and the
  /// interest paid on the way, or after 50 years the first debt still owed ([stuck]).
  static ({int months, int interestMinor, DebtLoan? stuck}) payoffPlan(List<DebtLoan> order) {
    final owed = [for (final d in order) d.balanceMinorUnits];
    final pool = order.fold<int>(0, (sum, d) => sum + d.monthlyPaymentMinorUnits);
    var interest = 0;
    for (var month = 1; month <= 600; month++) {
      var left = pool;
      for (var i = 0; i < order.length; i++) {
        if (owed[i] <= 0) continue;
        final charge = (owed[i] * order[i].interestRate / 1200).round();
        interest += charge;
        final pay = min(owed[i] + charge, order[i].monthlyPaymentMinorUnits);
        owed[i] += charge - pay;
        left -= pay;
      }
      for (var i = 0; i < order.length && left > 0; i++) {
        final pay = min(max(owed[i], 0), left);
        owed[i] -= pay;
        left -= pay;
      }
      if (owed.every((o) => o <= 0)) {
        // A last payment of up to a rupee per instalment joins the one before, as in monthsToPayoff.
        final fold = month > 1 && pool - left <= (month - 1) * 100;
        return (months: fold ? month - 1 : month, interestMinor: interest, stuck: null);
      }
      // Each month takes at most the pool off the total, so more than the months left can pay is
      // stuck; stopping here also keeps a compounding balance from overflowing its paise.
      if (owed.fold<int>(0, (sum, o) => sum + max(o, 0)) > (600 - month) * pool) break;
    }
    return (months: 600, interestMinor: interest, stuck: order[owed.indexWhere((o) => o > 0)]);
  }

  /// Calculates total interest paid over the payoff timeline
  double get totalInterestPaid {
    final int months = monthsToPayoff;
    if (months <= 0 || interestRate <= 0) return 0.0;
    // Month by month, because the last payment is usually smaller (#61).
    final rate = interestRate / 100 / 12;
    var owed = balance, total = 0.0;
    for (var i = 0; i < months && owed > 0; i++) {
      final interest = owed * rate;
      total += interest;
      owed = max(0.0, owed + interest - monthlyPayment);
    }
    return (total * 100).round() / 100;
  }
}
