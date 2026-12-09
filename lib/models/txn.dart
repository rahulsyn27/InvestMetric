import '../core/dates.dart';
import '../core/money.dart';

/// What a transaction did.
enum TxnKind {
  buy('Purchase'),
  sip('SIP'),
  sell('Redemption / sale'),
  switchIn('Switch in'),
  switchOut('Switch out'),
  dividendReinvest('IDCW reinvested'),
  dividendPayout('IDCW paid'),
  charge('Stamp duty / STT / TDS'),
  bonus('Bonus units'),
  split('Split'),
  other('Other');

  /// Money goes into the holding.
  bool get isBuy =>
      this == buy ||
      this == sip ||
      this == switchIn ||
      this == dividendReinvest;

  /// Units leave the holding.
  bool get isSell => this == sell || this == switchOut;

  const TxnKind(this.label);
  final String label;

  static TxnKind fromName(String? name) => TxnKind.values.firstWhere(
    (k) => k.name == name,
    orElse: () => TxnKind.other,
  );
}

/// One dated transaction of a holding, as read from a CAS or broker file.
/// Kept for XIRR and capital gains (the transaction ledger).
class Txn {
  const Txn({
    this.id = '',
    required this.investmentId,
    required this.memberId,
    required this.date,
    required this.kind,
    this.description = '',
    this.amount = 0,
    this.units = 0,
    this.price = 0,
    this.importId = '',
  });

  final String id;
  final String investmentId;
  final String memberId;
  final DateTime date;
  final TxnKind kind;
  final String description;

  /// Money in (+) or out (−) of the holding, as on the statement.
  final double amount;

  /// Units added (+) or removed (−).
  final double units;
  final double price;

  /// The import that wrote it.
  final String importId;

  /// The same transaction always gets the same id, so importing an
  /// overlapping statement again doesn't create duplicates.
  String get naturalId {
    final d = toIsoDate(date).replaceAll('-', '');
    return '${investmentId}_${d}_${kind.name}_${units.toStringAsFixed(3)}_${amount.toStringAsFixed(2)}'
        .replaceAll(RegExp(r'[^A-Za-z0-9_.\-]'), '');
  }

  Txn copyWith({String? id, String? investmentId, String? importId}) => Txn(
    id: id ?? this.id,
    investmentId: investmentId ?? this.investmentId,
    memberId: memberId,
    date: date,
    kind: kind,
    description: description,
    amount: amount,
    units: units,
    price: price,
    importId: importId ?? this.importId,
  );

  Map<String, Object?> toMap() => {
    'investmentId': investmentId,
    'memberId': memberId,
    'date': toIsoDate(date),
    'kind': kind.name,
    'description': description,
    'amount': roundMoney(amount),
    'units': units,
    'price': roundPrice(price),
    'importId': importId,
  };

  factory Txn.fromMap(String id, Map<String, Object?> m) => Txn(
    id: id,
    investmentId: (m['investmentId'] as String?) ?? '',
    memberId: (m['memberId'] as String?) ?? '',
    date: fromIsoDate(m['date']) ?? DateTime(2000),
    kind: TxnKind.fromName(m['kind'] as String?),
    description: (m['description'] as String?) ?? '',
    amount: _d(m['amount']),
    units: _d(m['units']),
    price: _d(m['price']),
    importId: (m['importId'] as String?) ?? '',
  );
}

double _d(Object? v) => v is num ? v.toDouble() : 0;
