import 'dart:math' as math;

import '../core/dates.dart';
import '../models/investment.dart';
import 'deposit_math.dart';
import 'ledger.dart';

class Valuation {
  const Valuation({required this.invested, required this.current});

  static const zero = Valuation(invested: 0, current: 0);

  final double invested;
  final double current;

  double get gain => current - invested;

  /// Gain as % of invested, or null when nothing was invested.
  double? get gainPct => invested > 0 ? gain / invested * 100 : null;

  Valuation operator +(Valuation o) =>
      Valuation(invested: invested + o.invested, current: current + o.current);
}

Valuation valuationOf(Investment inv, DateTime today) {
  switch (inv.type.kind) {
    case ValuationKind.market:
      final units = inv.units ?? 0;
      final cost = inv.avgCost ?? 0;
      // Foreign prices are in their currency; cost is in rupees.
      final price = inv.currentPrice == null
          ? cost
          : inv.currentPrice! * (inv.isForeign ? (inv.fxRate ?? 0) : 1);
      final current = units * price;
      // Unknown cost: count the value, but show no gain or loss.
      return Valuation(
        invested: inv.costUnknown ? current : units * cost,
        current: current,
      );
    case ValuationKind.deposit:
      return Valuation(
        invested: DepositMath.investedOn(inv, today),
        current: DepositMath.valueOn(inv, today),
      );
    case ValuationKind.balance:
      if (usesLedger(inv)) {
        final (invested, value) = ledgerValuation(inv, today);
        return Valuation(invested: invested, current: value);
      }
      if (inv.type == AssetType.realEstate &&
          (inv.area ?? 0) > 0 &&
          (inv.currentRate ?? 0) > 0) {
        // Plot / land: area × today's rate per sq ft.
        final value = inv.area! * inv.currentRate!;
        final paid =
            inv.investedAmount ??
            ((inv.purchaseRate ?? 0) > 0
                ? inv.area! * inv.purchaseRate!
                : value);
        return Valuation(invested: paid, current: value);
      }
      if (inv.type == AssetType.gratuity) {
        final g = gratuityEstimate(inv, today);
        return Valuation(invested: g, current: g);
      }
      if (inv.type.isLiability) {
        // What is still owed (shown as a negative in net worth).
        final owed = inv.currentValue ?? inv.principal ?? 0;
        return Valuation(invested: owed, current: owed);
      }
      final invested = inv.investedAmount ?? 0;
      return Valuation(
        invested: invested,
        current: inv.currentValue ?? invested,
      );
  }
}

/// Gratuity earned so far: 15 days' salary (basic + DA ÷ 26 × 15) for each
/// year of service, counting 6+ months as a full year. Paid after 5 years
/// of service (or on death / disability).
double gratuityEstimate(Investment inv, DateTime today) {
  final start = inv.startDate;
  final salary = inv.monthlyInstalment ?? 0;
  if (start == null || salary <= 0) return inv.currentValue ?? 0;
  final months = monthsBetween(start, today);
  if (months < 0) return 0;
  final years = months ~/ 12 + (months % 12 >= 6 ? 1 : 0);
  return salary * 15 / 26 * years;
}

/// What the holdings are worth: assets only (loans and cover-only insurance
/// are left out; see [liabilitiesTotal] and [netWorth]).
Valuation totalValuation(Iterable<Investment> items, DateTime today) => items
    .where((i) => !i.isClosed && i.type.isAsset)
    .fold(Valuation.zero, (sum, i) => sum + valuationOf(i, today));

/// Sum of open holdings of any kind (for one group on the Holdings tab).
Valuation sumValuation(Iterable<Investment> items, DateTime today) => items
    .where((i) => !i.isClosed)
    .fold(Valuation.zero, (sum, i) => sum + valuationOf(i, today));

/// Money still owed on open loans.
double liabilitiesTotal(Iterable<Investment> items, DateTime today) => items
    .where((i) => !i.isClosed && i.type.isLiability)
    .fold(0.0, (s, i) => s + valuationOf(i, today).current);

/// Assets minus loans.
double netWorth(Iterable<Investment> items, DateTime today) =>
    totalValuation(items, today).current - liabilitiesTotal(items, today);

/// Yearly growth rate (CAGR) in %, only meaningful after about a year.
/// Returns null when there isn't enough information.
double? annualisedReturnPct(Investment inv, DateTime today) {
  final start = inv.startDate;
  if (start == null) return null;
  final days = daysBetween(start, today);
  if (days < 365) return null;
  if (inv.type.kind == ValuationKind.deposit) return inv.ratePct;
  final v = valuationOf(inv, today);
  if (v.invested <= 0 || v.current <= 0) return null;
  return (math.pow(v.current / v.invested, 365 / days) - 1) * 100;
}

/// Totals by asset type, largest first.
List<(AssetType, Valuation)> byAssetType(
  Iterable<Investment> items,
  DateTime today,
) {
  final map = <AssetType, Valuation>{};
  for (final i in items.where((i) => !i.isClosed && i.type.isAsset)) {
    map[i.type] = (map[i.type] ?? Valuation.zero) + valuationOf(i, today);
  }
  final list = map.entries.map((e) => (e.key, e.value)).toList()
    ..sort((a, b) => b.$2.current.compareTo(a.$2.current));
  return list;
}
