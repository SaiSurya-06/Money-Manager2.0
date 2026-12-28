/// What to show of the partner's transactions. Nothing chosen shows everything. The partner's rows carry names, not
/// ids, so accounts and categories are chosen by name.
class PartnerFilter {
  const PartnerFilter({this.type, this.accounts = const {}, this.categories = const {}, this.from, this.to});

  /// 'expense', 'income' or 'transfer'; null for all.
  final String? type;
  final Set<String> accounts;
  final Set<String> categories;

  /// The first and the last day shown, both included.
  final DateTime? from;
  final DateTime? to;

  /// How many of the four kinds of filter are on.
  int get count => [type != null, accounts.isNotEmpty, categories.isNotEmpty, from != null || to != null].where((on) => on).length;

  bool matches({required String type, required String account, required String category, required DateTime date}) {
    final day = DateTime(date.year, date.month, date.day);
    return (this.type == null || type == this.type) &&
        (accounts.isEmpty || accounts.contains(account)) &&
        (categories.isEmpty || categories.contains(category)) &&
        (from == null || !day.isBefore(from!)) &&
        (to == null || !day.isAfter(to!));
  }

  /// Without the accounts and categories a sync took away, so none of them hides every row unseen.
  PartnerFilter keeping({required Set<String> accounts, required Set<String> categories}) => PartnerFilter(
        type: type,
        accounts: this.accounts.intersection(accounts),
        categories: this.categories.intersection(categories),
        from: from,
        to: to,
      );
}
