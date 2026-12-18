import '../../models/transaction.dart';

/// Single source of truth for how ledger rows count (Day 2: #7, #8, #10, #40).
///
/// * Split: the parent row (parent_id NULL) carries the total and is the only
///   row that moves balances. Parts only allocate categories.
/// * Internal movement: type 'transfer', or an 'expense' that has a
///   destination account (card payment). It moves balances and shows in
///   history but is never income or spending.
/// * Totals use top-level, non-internal rows. Category figures use split parts
///   in place of a parent that has parts. A part takes type, date, budget flag
///   and destination from its parent.
class LedgerRules {
  LedgerRules._();

  // The app writes these prefixes at the very start of a note, so only a note
  // that starts with one is generated metadata; the same text typed mid-note is not.
  static final _transferNote = RegExp(r'^Transfer to target account ID: (\d+)');
  static final _cardNote = RegExp(r'^Credit Card [Pp]ayment to (?:target )?account ID: (\d+)');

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

  static bool isInternal(String type, int? column, String? note) =>
      type == 'transfer' ||
      (type == 'expense' && destinationOf(type, column, note) != null);

  /// Rows that count as income or spending: top-level rows that are not internal
  /// moves. Split parts are left out because their parent carries the total (#7, NEW-026).
  static List<Transaction> totalTransactions(Iterable<Transaction> transactions) => [
        for (final t in transactions)
          if (t.parentId == null && !isInternal(t.type, t.transferToAccountId, t.note)) t,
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
            !isInternal((byId[t.parentId] ?? t).type, (byId[t.parentId] ?? t).transferToAccountId,
                (byId[t.parentId] ?? t).note))
          t,
    ];
  }

  /// Ids of split parents that have at least one part.
  static Set<int> splitParentIds(Iterable<int?> parentIds) =>
      {for (final id in parentIds) if (id != null) id};

  static String amountMinorSql(String t) =>
      'COALESCE($t.amount_minor, CAST(ROUND($t.amount * 100) AS INTEGER))';

  static const _internalNote =
      "(COALESCE(p.note, t.note, '') GLOB 'Credit Card [Pp]ayment to account ID: [0-9]*' "
      "OR COALESCE(p.note, t.note, '') GLOB 'Credit Card [Pp]ayment to target account ID: [0-9]*' "
      "OR COALESCE(p.note, t.note, '') GLOB 'Transfer to target account ID: [0-9]*')";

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

  static String income(String r) => "$r.type = 'income'";

  /// Spending that counts against a budget. Every budget comparison uses this (#20).
  static String budgetSpending(String r) =>
      '${spending(r)} AND $r.is_budget_included = 1';
}
