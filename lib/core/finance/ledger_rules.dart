import '../../models/transaction.dart';

/// Single source of truth for how ledger rows count (Day 2: #7, #8, #10, #40).
///
/// * Split: the parent row (parent_id NULL) carries the total and is the only
///   row that moves balances. Parts only allocate categories.
/// * Internal movement: type 'transfer', or an 'expense' that has a
///   destination account (card payment). It moves balances and shows in
///   history but is never income or spending.
/// * Goal move: money moved into, out of or back from a savings goal. It is
///   stored as an expense or income in `entry_kind`/`entry_owner_id`, moves
///   balances, and is internal like a transfer: never income, spending,
///   savings or budget use (the goal itself is an asset in net worth).
/// * Totals use top-level, non-internal rows. Category figures use split parts
///   in place of a parent that has parts. A part takes type, date, budget flag
///   and destination from its parent.
class LedgerRules {
  LedgerRules._();

  // The app writes these prefixes at the very start of a note, so only a note
  // that starts with one is generated metadata; the same text typed mid-note is not.
  static final _transferNote = RegExp(r'^Transfer to target account ID: (\d+)');
  static final _cardNote = RegExp(r'^Credit Card [Pp]ayment to (?:target )?account ID: (\d+)');

  /// SQL (GLOB) forms of the same two legacy notes, for queries that cannot call
  /// the parsers above. Keep the three in step.
  static const transferNoteGlob = "'Transfer to target account ID: [0-9]*'";
  static const cardNoteGlobs = [
    "'Credit Card [Pp]ayment to account ID: [0-9]*'",
    "'Credit Card [Pp]ayment to target account ID: [0-9]*'",
  ];

  static const goalContribution = 'goal_contribution';
  static const goalWithdrawal = 'goal_withdrawal';
  static const goalRefund = 'goal_refund';
  static const debtPayment = 'debt_payment';

  /// Goal moves are internal; a debt payment keeps its own treatment.
  static bool isGoalKind(String? kind) =>
      kind == goalContribution || kind == goalWithdrawal || kind == goalRefund;

  static final _ownedNote = RegExp(
      r'^(Contribution to savings goal|Withdrawal from savings goal|Payment towards debt/loan) "(.+)"\.$',
      dotAll: true);
  static const _ownedKinds = {
    'Contribution to savings goal': (kind: goalContribution, title: 'Savings: ', types: ['expense']),
    'Withdrawal from savings goal': (kind: goalWithdrawal, title: 'Withdrawal: ', types: ['income']),
    'Payment towards debt/loan': (kind: debtPayment, title: 'Debt Payment: ', types: ['expense', 'transfer']),
  };

  /// Reads a goal or debt entry written before schema 25 (no stored owner) from
  /// its note. When [title] and [type] are given they must also be the ones the
  /// app wrote. Returns the kind and the owner's name, or null for anything else.
  static ({String kind, String name})? parseOwnedEntry(String? note,
      {String? title, String? type, bool hasDestination = false}) {
    final match = note == null ? null : _ownedNote.firstMatch(note);
    if (match == null) return null;
    final owned = _ownedKinds[match.group(1)]!;
    if (title != null && !title.startsWith(owned.title)) return null;
    if (type != null && !owned.types.contains(type)) return null;
    if (hasDestination && type != null && type != 'transfer') return null;
    return (kind: owned.kind, name: match.group(2)!);
  }

  static int? parseTransferNote(String? note) => _firstId(_transferNote, note);
  static int? parseCardNote(String? note) => _firstId(_cardNote, note);

  static int? _firstId(RegExp re, String? note) {
    if (note == null || note.trim().isEmpty) return null;
    return int.tryParse(re.firstMatch(note)?.group(1) ?? '');
  }

  /// The one destination function: stored column first, then old note formats.
  static int? destinationOf(String type, int? column, String? note) {
    if (type != 'expense' && type != 'transfer') return null;
    return column ?? parseCardNote(note) ?? parseTransferNote(note);
  }

  static bool isInternal(String type, int? column, String? note, [String? entryKind]) =>
      type == 'transfer' ||
      isGoalKind(entryKind) ||
      (type == 'expense' && destinationOf(type, column, note) != null);

  /// Rows that count as income or spending: top-level rows that are not internal
  /// moves. Split parts are left out because their parent carries the total (#7, NEW-026).
  static List<Transaction> totalTransactions(Iterable<Transaction> transactions) => [
        for (final t in transactions)
          if (t.parentId == null && !t.isInternal) t,
      ];

  /// Rows for category figures: split parts stand in for a parent that has parts,
  /// and internal moves are left out (NEW-026).
  static List<Transaction> categoryTransactions(Iterable<Transaction> transactions) {
    final all = transactions.toList();
    final parents = splitParentIds(all.map((t) => t.parentId));
    final byId = {for (final t in all) if (t.id != null) t.id!: t};
    return [
      for (final t in all)
        if (!parents.contains(t.id) &&
            !(byId[t.parentId] ?? t).isInternal)
          t,
    ];
  }

  /// Ids of split parents that have at least one part.
  static Set<int> splitParentIds(Iterable<int?> parentIds) =>
      {for (final id in parentIds) if (id != null) id};

  static String amountMinorSql(String t) =>
      'COALESCE($t.amount_minor, CAST(ROUND($t.amount * 100) AS INTEGER))';

  static final _internalNote =
      "(COALESCE(p.note, t.note, '') GLOB ${cardNoteGlobs[0]} "
      "OR COALESCE(p.note, t.note, '') GLOB ${cardNoteGlobs[1]} "
      "OR COALESCE(p.note, t.note, '') GLOB $transferNoteGlob)";
  static const _goalKinds = "('$goalContribution', '$goalWithdrawal', '$goalRefund')";

  static String get _attrs => '''
        t.id AS id, t.parent_id AS parent_id, t.account_id AS account_id,
        t.category_id AS category_id, t.subcategory_id AS subcategory_id,
        t.title AS title, t.is_private AS is_private, t.tags AS tags,
        t.created_at AS created_at,
        COALESCE(p.type, t.type) AS type,
        COALESCE(p.date, t.date) AS date,
        ${amountMinorSql('t')} AS amount_minor,
        COALESCE(p.is_budget_included, t.is_budget_included, 1) AS is_budget_included,
        CASE WHEN COALESCE(p.type, t.type) = 'transfer' THEN 1
             WHEN COALESCE(p.type, t.type) = 'expense' AND
                  (COALESCE(p.transfer_to_account_id, t.transfer_to_account_id) IS NOT NULL
                   OR $_internalNote) THEN 1
             WHEN COALESCE(p.entry_kind, t.entry_kind) IN $_goalKinds THEN 1
             ELSE 0 END AS is_internal''';

  /// Rows for totals: top-level only.
  static String get totalRows => '''(SELECT $_attrs
      FROM transaction_log t LEFT JOIN transaction_log p ON p.id = t.parent_id
      WHERE t.parent_id IS NULL)''';

  /// Rows for category figures: split parts plus rows that have no parts.
  static String get categoryRows => '''(SELECT $_attrs
      FROM transaction_log t LEFT JOIN transaction_log p ON p.id = t.parent_id
      WHERE NOT EXISTS (SELECT 1 FROM transaction_log c WHERE c.parent_id = t.id))''';

  /// Condition on a [totalRows]/[categoryRows] alias for spending.
  static String spending(String r) =>
      "$r.type = 'expense' AND $r.is_internal = 0";

  static String income(String r) => "$r.type = 'income' AND $r.is_internal = 0";

  /// Spending that counts against a budget. Every budget comparison uses this (#20).
  static String budgetSpending(String r) =>
      '${spending(r)} AND $r.is_budget_included = 1';

  /// Whether category alias [c] is the system 'Total Budget' category, whose budget is the
  /// Budgets page's overall cap (as overallBudgetCategoryId reads it).
  static String isOverallCap(String c) =>
      "($c.name = 'Total Budget' AND ($c.is_system = 1 OR $c.is_default = 1))";

  /// Paise that budget alias [b] (its category aliased [c]) has spent in its month. The overall
  /// cap counts all budget spending but its own category, as the Budgets page does (FR-4).
  static String budgetSpentMinor(String b, String c) => '''COALESCE((SELECT SUM(r.amount_minor)
      FROM $categoryRows r
      WHERE ${budgetSpending('r')} AND r.date >= $b.month || '-01' AND r.date < date($b.month || '-01', '+1 month')
        AND CASE WHEN ${isOverallCap(c)} THEN r.category_id != $b.category_id
          ELSE r.category_id = $b.category_id END), 0)''';
}
