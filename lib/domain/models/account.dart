/// A place money sits: a card, a cash stash, a deposit.
///
/// [balance] is the single source of truth for "how much do I have" — planned
/// operations never change it (see `projectBalance`); only the user editing the
/// balance or a transfer does.
class Account {
  final String id;
  final String userId;
  final String name;
  final String currencyCode;

  /// Current balance in minor units of [currencyCode]. Can be negative.
  final int balance;

  /// Archived accounts stay for history but drop out of totals, forecasts and
  /// the base-currency candidate set.
  final bool archived;

  final int sortOrder;

  /// Optional short reminder, e.g. who owes what. Always trimmed; an empty or
  /// whitespace-only note is stored as `null`, so «no note» has one shape.
  final String? note;

  /// Upper bound for [note] in Unicode code points — the unit Postgres
  /// `char_length` counts in `accounts_note_check`. Not graphemes: one family
  /// emoji is a single grapheme but five code points.
  static const noteMaxLength = 40;

  Account({
    required this.id,
    required this.userId,
    required this.name,
    required this.currencyCode,
    this.balance = 0,
    this.archived = false,
    this.sortOrder = 0,
    String? note,
  }) : note = normalizeNote(note);

  /// Trims [note] and turns an empty result into `null`.
  static String? normalizeNote(String? note) {
    final trimmed = note?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  /// [note]: `null` keeps the current note, an empty or blank string clears it.
  Account copyWith({
    String? name,
    String? currencyCode,
    int? balance,
    bool? archived,
    int? sortOrder,
    String? note,
  }) => Account(
    id: id,
    userId: userId,
    name: name ?? this.name,
    currencyCode: currencyCode ?? this.currencyCode,
    balance: balance ?? this.balance,
    archived: archived ?? this.archived,
    sortOrder: sortOrder ?? this.sortOrder,
    note: note ?? this.note,
  );

  @override
  bool operator ==(Object other) =>
      other is Account &&
      other.id == id &&
      other.userId == userId &&
      other.name == name &&
      other.currencyCode == currencyCode &&
      other.balance == balance &&
      other.archived == archived &&
      other.sortOrder == sortOrder &&
      other.note == note;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    name,
    currencyCode,
    balance,
    archived,
    sortOrder,
    note,
  );
}
