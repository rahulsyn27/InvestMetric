import '../core/dates.dart';
import '../core/money.dart';

/// What a dated entry in a holding's passbook records.
enum EntryKind {
  /// Money put in (PPF / EPF contribution, cash saved).
  deposit('Deposit', 1),

  /// Money taken out.
  withdrawal('Withdrawal', -1),

  /// Interest actually credited, as printed in the passbook. When a tax
  /// year has one, it replaces the app's estimate for that year.
  interest('Interest credited', 1),

  /// Insurance premium paid.
  premium('Premium paid', 1),

  /// Money given or lent to someone.
  lent('Given / lent', 1),

  /// Money received back from someone.
  repaid('Received back', -1),

  /// The balance printed in the passbook / statement on this date. It isn't
  /// money moving: the app checks its own balance against it.
  balanceCheck('Balance per passbook', 0);

  const EntryKind(this.label, this.sign);
  final String label;

  /// +1 adds to the balance, −1 takes away, 0 changes nothing.
  final int sign;

  static EntryKind fromName(String? n) => EntryKind.values.firstWhere(
    (k) => k.name == n,
    orElse: () => EntryKind.deposit,
  );
}

/// One dated line in a holding's passbook.
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.date,
    required this.kind,
    required this.amount,
    this.note = '',
    this.party = '',
  });

  /// Unique within the holding.
  final String id;
  final DateTime date;
  final EntryKind kind;

  /// Always positive; [kind] says which way it goes.
  final double amount;
  final String note;

  /// Who the money was lent to / received from.
  final String party;

  Map<String, Object?> toMap() => {
    'id': id,
    'date': toIsoDate(date),
    'kind': kind.name,
    'amount': roundMoney(amount),
    'note': note,
    'party': party,
  };

  factory LedgerEntry.fromMap(Map<String, Object?> m) => LedgerEntry(
    id: (m['id'] as String?) ?? '',
    date: fromIsoDate(m['date']) ?? DateTime(2000),
    kind: EntryKind.fromName(m['kind'] as String?),
    amount: (m['amount'] as num?)?.toDouble() ?? 0,
    note: (m['note'] as String?) ?? '',
    party: (m['party'] as String?) ?? '',
  );
}

/// An interest rate that applies from a date (e.g. PPF rates change by
/// government notification).
class RatePeriod {
  const RatePeriod(this.from, this.ratePct);

  final DateTime from;
  final double ratePct;

  Map<String, Object?> toMap() => {'from': toIsoDate(from), 'rate': ratePct};

  factory RatePeriod.fromMap(Map<String, Object?> m) => RatePeriod(
    fromIsoDate(m['from']) ?? DateTime(2000),
    (m['rate'] as num?)?.toDouble() ?? 0,
  );
}
