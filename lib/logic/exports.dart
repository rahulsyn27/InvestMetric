import '../core/dates.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../models/txn.dart';
import 'capital_gains.dart';
import 'valuation.dart';

String _cell(Object? v) {
  final s = v == null ? '' : (v is double ? v.toStringAsFixed(2) : '$v');
  return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

String _csv(List<List<Object?>> rows) =>
    rows.map((r) => r.map(_cell).join(',')).join('\n');

/// Capital gains of a year, one row per matched sale (for a CA / the ITR).
String capitalGainsCsv(GainsSummary g, Map<String, Member> members) => _csv([
  [
    'Member',
    'Holding',
    'ISIN',
    'Tax treatment',
    'Bought on',
    'Sold on',
    'Units',
    'Cost',
    'Sale value',
    'Gain',
    'Term',
  ],
  for (final x in g.items)
    [
      members[x.investment.memberId]?.name ?? '',
      x.investment.name,
      x.investment.isin ?? '',
      x.gainClass.label,
      toIsoDate(x.boughtOn),
      toIsoDate(x.soldOn),
      x.units,
      x.cost,
      x.proceeds,
      x.gain,
      x.longTerm ? 'Long-term' : 'Short-term',
    ],
]);

/// Every holding with its value today.
String holdingsCsv(
  Iterable<Investment> items,
  Map<String, Member> members,
  DateTime today,
) => _csv([
  [
    'Member',
    'Type',
    'Name',
    'Institution',
    'ISIN / code',
    'Units',
    'Invested',
    'Value today',
    'Start',
    'Maturity',
    'Rate %',
    'Closed',
  ],
  for (final i in items)
    [
      members[i.memberId]?.name ?? '',
      i.type.label,
      i.name,
      i.institution,
      i.isin ?? i.schemeCode ?? '',
      i.units,
      valuationOf(i, today).invested,
      i.type.isProtection ? i.sumAssured : valuationOf(i, today).current,
      i.startDate == null ? '' : toIsoDate(i.startDate!),
      i.maturityDate == null ? '' : toIsoDate(i.maturityDate!),
      i.ratePct,
      i.isClosed ? 'yes' : '',
    ],
]);

/// Every transaction.
String transactionsCsv(
  List<Txn> txns,
  Map<String, Investment> byId,
  Map<String, Member> members,
) => _csv([
  [
    'Member',
    'Holding',
    'Date',
    'Type',
    'Description',
    'Units',
    'Price',
    'Amount',
  ],
  for (final t in [...txns]..sort((a, b) => a.date.compareTo(b.date)))
    [
      members[t.memberId]?.name ?? '',
      byId[t.investmentId]?.name ?? '',
      toIsoDate(t.date),
      t.kind.label,
      t.description,
      t.units,
      t.price,
      t.amount,
    ],
]);
