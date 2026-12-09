import '../core/dates.dart';
import '../data/repository.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import 'capital_gains.dart';
import 'deposit_math.dart';
import 'pension_math.dart';

/// Applies a transaction to a market holding and saves both.
///
/// The first time a holding typed in by hand gets a transaction, its current
/// units are recorded as an opening purchase (at average cost, on its start
/// date) so capital gains and XIRR have a full history.
///
/// - buy / SIP / switch in / IDCW reinvest: units go up, average cost is
///   re-weighted
/// - sale / switch out: units go down (closed at zero)
/// - bonus a:b — [ratio] = a / b extra units per unit held, at zero cost
/// - split — [ratio] = new units per old unit (e.g. 10 for a ₹10 → ₹1 split)
/// - IDCW paid: income only, no change to units
Future<Investment> recordTransaction(
  Repository repo,
  Investment inv,
  List<Txn> existing, {
  required TxnKind kind,
  required DateTime date,
  double units = 0,
  double price = 0,
  double? amount,
  double ratio = 0,
  String description = '',
}) async {
  final held = inv.units ?? 0;
  final avg = inv.avgCost ?? 0;
  final toSave = <Txn>[];
  if (existing.isEmpty && held > 0 && !inv.costUnknown) {
    final open = inv.startDate ?? date;
    toSave.add(
      _withId(
        Txn(
          investmentId: inv.id,
          memberId: inv.memberId,
          date: open.isAfter(date) ? date : open,
          kind: TxnKind.buy,
          description: 'Opening balance',
          amount: held * avg,
          units: held,
          price: avg,
        ),
      ),
    );
  }

  var newUnits = held;
  var newAvg = avg;
  double txnUnits;
  double txnAmount;
  switch (kind) {
    case TxnKind.buy ||
        TxnKind.sip ||
        TxnKind.switchIn ||
        TxnKind.dividendReinvest:
      txnUnits = units;
      txnAmount = amount ?? units * price;
      newUnits = held + units;
      newAvg = newUnits > 0 ? (held * avg + txnAmount) / newUnits : avg;
    case TxnKind.sell || TxnKind.switchOut:
      final u = units > held ? held : units;
      txnUnits = -u;
      txnAmount = -(amount ?? u * price);
      newUnits = held - u;
    case TxnKind.bonus:
      txnUnits = held * ratio;
      txnAmount = 0;
      newUnits = held + txnUnits;
      newAvg = newUnits > 0 ? held * avg / newUnits : avg;
    case TxnKind.split:
      txnUnits = held * (ratio - 1);
      txnAmount = 0;
      newUnits = held * ratio;
      newAvg = ratio > 0 ? avg / ratio : avg;
    case TxnKind.dividendPayout || TxnKind.charge || TxnKind.other:
      txnUnits = 0;
      txnAmount = amount ?? units * price;
  }
  toSave.add(
    _withId(
      Txn(
        investmentId: inv.id,
        memberId: inv.memberId,
        date: dateOnly(date),
        kind: kind,
        description: description.isNotEmpty ? description : kind.label,
        amount: txnAmount,
        units: txnUnits,
        price: kind == TxnKind.bonus || kind == TxnKind.split ? 0 : price,
      ),
    ),
  );
  await repo.saveTransactions(toSave);

  final start = inv.startDate;
  final updated = Investment.fromMap(inv.id, {
    ...inv.toMap(),
    'units': newUnits < 0.0005 ? 0.0 : newUnits,
    'avgCost': newAvg,
    'startDate': toIsoDateOrNull(
      start == null || date.isBefore(start) && kind.isBuy ? date : start,
    ),
    'isClosed': newUnits < 0.0005,
  });
  await repo.saveInvestment(updated);
  return updated;
}

Txn _withId(Txn t) => Txn(
  id: t.naturalId,
  investmentId: t.investmentId,
  memberId: t.memberId,
  date: t.date,
  kind: t.kind,
  description: t.description,
  amount: t.amount,
  units: t.units,
  price: t.price,
  importId: t.importId,
);

/// Income actually received in one month.
class MonthIncome {
  MonthIncome(this.month);

  final DateTime month;
  double dividends = 0;
  double interest = 0;
  double pension = 0;

  double get total => dividends + interest + pension;
}

/// Dividends (IDCW paid), interest paid out by deposits, and pension, by
/// month, for [from, to). Cumulative deposits pay at maturity, so their
/// interest isn't "received" until then and isn't listed here.
List<MonthIncome> incomeByMonth(
  Iterable<Investment> investments,
  List<Txn> txns,
  DateTime from,
  DateTime to,
) {
  final months = <DateTime, MonthIncome>{};
  MonthIncome at(DateTime d) {
    final k = DateTime(d.year, d.month);
    return months.putIfAbsent(k, () => MonthIncome(k));
  }

  final ids = {for (final i in investments) i.id};
  for (final t in txns) {
    if (t.kind != TxnKind.dividendPayout || !ids.contains(t.investmentId)) {
      continue;
    }
    if (t.date.isBefore(from) || !t.date.isBefore(to)) continue;
    at(t.date).dividends += t.amount.abs();
  }
  for (final inv in investments) {
    if (inv.type == AssetType.pension) {
      for (final d in PensionMath.payoutDates(inv, from, to)) {
        at(d).pension += PensionMath.payoutOf(inv);
      }
      continue;
    }
    if (inv.type.kind != ValuationKind.deposit ||
        inv.isRecurring ||
        inv.payout == Payout.cumulative) {
      continue;
    }
    var d = DepositMath.nextPayout(inv, from);
    while (d != null && d.$1.isBefore(to)) {
      at(d.$1).interest += d.$2;
      d = DepositMath.nextPayout(inv, d.$1.add(const Duration(days: 1)));
    }
  }
  return months.values.toList()..sort((a, b) => a.month.compareTo(b.month));
}

/// Units and average cost from a holding's transactions (open FIFO lots),
/// or null when it has none.
(double, double)? positionFromTransactions(Investment inv, List<Txn> txns) {
  if (txns.isEmpty) return null;
  final (_, lots) = replayLots(inv, txns);
  final units = lots.fold(0.0, (s, l) => s + l.units);
  final cost = lots.fold(0.0, (s, l) => s + l.units * l.costPerUnit);
  return (units, units > 1e-9 ? cost / units : 0);
}

/// Whether the transactions explain every unit held (the history is
/// complete), so the holding can safely be worked out from them.
bool historyComplete(Investment inv, List<Txn> txns) {
  final p = positionFromTransactions(inv, txns);
  if (p == null) return false;
  return (p.$1 - (inv.isClosed ? 0 : (inv.units ?? 0))).abs() < 0.001;
}

/// Sets units and average cost from the transactions.
Future<Investment> recomputeFromTransactions(
  Repository repo,
  Investment inv,
  List<Txn> txns,
) async {
  final p = positionFromTransactions(inv, txns);
  if (p == null) return inv;
  final updated = Investment.fromMap(inv.id, {
    ...inv.toMap(),
    'units': p.$1 < 0.0005 ? 0.0 : p.$1,
    'avgCost': p.$2,
    'isClosed': p.$1 < 0.0005,
  });
  await repo.saveInvestment(updated);
  return updated;
}
