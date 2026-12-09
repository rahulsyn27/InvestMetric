import 'dart:math' as math;

import '../core/dates.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import 'deposit_math.dart';
import 'ledger.dart';
import '../models/ledger_entry.dart';
import 'pension_math.dart';
import 'valuation.dart';

/// A dated cash flow: negative = money put in, positive = money taken out
/// (or what the holding is worth today).
typedef CashFlow = (DateTime, double);

/// XIRR: the yearly return that makes the dated cash flows add up to zero.
/// Returns a fraction (0.12 = 12% a year), or null when it can't be found
/// (no money in, no money out, or too short a period to mean much).
double? xirr(List<CashFlow> flows) {
  final f = flows.where((c) => c.$2.abs() > 0.005).toList()
    ..sort((a, b) => a.$1.compareTo(b.$1));
  if (f.length < 2) return null;
  if (!f.any((c) => c.$2 < 0) || !f.any((c) => c.$2 > 0)) return null;
  final t0 = f.first.$1;
  final years = [for (final c in f) daysBetween(t0, c.$1) / 365.0];
  if (years.last < 1 / 365) return null;

  double npv(double r) {
    var s = 0.0;
    for (var i = 0; i < f.length; i++) {
      s += f[i].$2 / math.pow(1 + r, years[i]);
    }
    return s;
  }

  double dnpv(double r) {
    var s = 0.0;
    for (var i = 0; i < f.length; i++) {
      s -= years[i] * f[i].$2 / math.pow(1 + r, years[i] + 1);
    }
    return s;
  }

  // Newton–Raphson from 10%.
  var r = 0.1;
  for (var i = 0; i < 60; i++) {
    final v = npv(r);
    final d = dnpv(r);
    if (d == 0 || v.isNaN || d.isNaN) break;
    final next = r - v / d;
    if (next <= -0.9999 || next.isNaN || next.isInfinite) break;
    if ((next - r).abs() < 1e-9) return next;
    r = next;
  }
  // Fall back to bisection between -99.99% and +10,000%.
  var lo = -0.9999, hi = 100.0;
  var flo = npv(lo), fhi = npv(hi);
  if (flo.sign == fhi.sign) return null;
  for (var i = 0; i < 300; i++) {
    final mid = (lo + hi) / 2;
    final fm = npv(mid);
    if (fm.abs() < 1e-7) return mid;
    if (fm.sign == flo.sign) {
      lo = mid;
      flo = fm;
    } else {
      hi = mid;
      fhi = fm;
    }
  }
  return (lo + hi) / 2;
}

/// Cash flows of one holding up to [today].
///
/// With transactions (from a CAS, a broker file or entered by hand) every buy,
/// sale and dividend is used. Without them the holding is treated as bought
/// for what was invested on its start date. Today's value is the last flow,
/// unless the holding is closed.
List<CashFlow> cashFlowsOf(Investment inv, List<Txn> txns, DateTime today) {
  final day = dateOnly(today);
  final out = <CashFlow>[];
  if (inv.type.isLiability || inv.type.isProtection) return out;
  final mine = txns.where((t) => !t.date.isAfter(day)).toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  final v = valuationOf(inv, day);

  if (inv.type.kind == ValuationKind.market && mine.isNotEmpty) {
    var units = 0.0;
    for (final t in mine) {
      final amt = t.amount.abs();
      if (t.kind.isBuy && t.kind != TxnKind.dividendReinvest) {
        out.add((t.date, -amt));
      } else if (t.kind.isSell) {
        out.add((t.date, amt));
      } else if (t.kind == TxnKind.dividendPayout) {
        out.add((t.date, amt));
      } else if (t.kind == TxnKind.charge) {
        out.add((t.date, -amt));
      }
      units += t.units;
    }
    // Units held before the transactions start (e.g. a CAS that begins
    // with an opening balance): count them as bought at average cost.
    final held = inv.isClosed ? 0.0 : (inv.units ?? 0);
    final missing = held - units;
    if (missing > 0.001 && !inv.costUnknown) {
      out.add((
        inv.startDate ?? mine.first.date,
        -missing * (inv.avgCost ?? 0),
      ));
    }
  } else if (inv.type.kind == ValuationKind.deposit) {
    final start = inv.startDate;
    if (start == null) return const [];
    if (inv.isRecurring) {
      final m = inv.monthlyInstalment ?? 0;
      for (final d in DepositMath.rdInstalmentDates(inv)) {
        if (!d.isAfter(day)) out.add((d, -m));
      }
    } else {
      out.add((start, -(inv.principal ?? 0)));
      if (inv.type == AssetType.pension) {
        for (final d in PensionMath.payoutDates(
          inv,
          start,
          day.add(const Duration(days: 1)),
        )) {
          out.add((d, PensionMath.payoutOf(inv)));
        }
      } else if (inv.payout != Payout.cumulative) {
        final amount =
            (inv.principal ?? 0) *
            (inv.ratePct ?? 0) /
            100 *
            inv.payout.months /
            12;
        for (var k = 1; k < 2400; k++) {
          final d = addMonths(start, k * inv.payout.months);
          final m = inv.maturityDate;
          if (d.isAfter(day) || (m != null && d.isAfter(m))) break;
          out.add((d, amount));
        }
      }
    }
  } else if (usesLedger(inv)) {
    // Every deposit, premium and sum lent is money in; withdrawals and money
    // received back are money out.
    for (final e in sortedEntries(inv)) {
      if (e.date.isAfter(day)) break;
      switch (e.kind) {
        case EntryKind.deposit || EntryKind.premium || EntryKind.lent:
          out.add((e.date, -e.amount));
        case EntryKind.withdrawal || EntryKind.repaid:
          out.add((e.date, e.amount));
        case EntryKind.interest || EntryKind.balanceCheck:
          break;
      }
    }
  } else {
    final start = inv.startDate;
    if (start == null || inv.costUnknown) return const [];
    out.add((start, -v.invested));
  }

  if (!inv.isClosed && v.current > 0) out.add((day, v.current));
  return out;
}

/// XIRR of one holding, as a fraction, or null.
double? holdingXirr(Investment inv, List<Txn> txns, DateTime today) =>
    xirr(cashFlowsOf(inv, txns, today));

/// XIRR of many holdings together (a member, or the whole family).
double? portfolioXirr(
  Iterable<Investment> items,
  List<Txn> txns,
  DateTime today,
) {
  final byInv = <String, List<Txn>>{};
  for (final t in txns) {
    byInv.putIfAbsent(t.investmentId, () => []).add(t);
  }
  return xirr([
    for (final i in items) ...cashFlowsOf(i, byInv[i.id] ?? const [], today),
  ]);
}
