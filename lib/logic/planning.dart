import 'dart:math' as math;

import '../models/app_settings.dart';
import '../models/goal.dart';
import '../models/investment.dart';
import '../models/snapshot.dart';
import 'capital_gains.dart';
import 'valuation.dart';

/// Which broad asset class a holding belongs to.
AssetClass assetClassOf(Investment inv) {
  final n = inv.name.toLowerCase();
  switch (inv.type) {
    case AssetType.stock || AssetType.foreignStock || AssetType.esop:
      return AssetClass.equity;
    case AssetType.mutualFund || AssetType.sif:
      if (n.contains('gold') || n.contains('silver')) return AssetClass.gold;
      return isEquityFund(inv.name) ? AssetClass.equity : AssetClass.debt;
    case AssetType.gold:
      return AssetClass.gold;
    case AssetType.realEstate || AssetType.reit:
      return AssetClass.realEstate;
    case AssetType.tradingAccount:
      return AssetClass.cash;
    case AssetType.crypto || AssetType.other:
      return AssetClass.other;
    default:
      return AssetClass.debt;
  }
}

/// Current value by asset class (assets only), largest first.
List<(AssetClass, double)> allocationByClass(
  Iterable<Investment> items,
  DateTime today,
) {
  final m = <AssetClass, double>{};
  for (final i in items.where((i) => !i.isClosed && i.type.isAsset)) {
    m[assetClassOf(i)] =
        (m[assetClassOf(i)] ?? 0) + valuationOf(i, today).current;
  }
  return m.entries.map((e) => (e.key, e.value)).toList()
    ..sort((a, b) => b.$2.compareTo(a.$2));
}

/// How far each class is from its target: (class, actual %, target %,
/// rupees to add (+) or reduce (−) to get back on target).
List<(AssetClass, double, double, double)> allocationDrift(
  Iterable<Investment> items,
  Map<AssetClass, double> target,
  DateTime today,
) {
  final alloc = {for (final (c, v) in allocationByClass(items, today)) c: v};
  final total = alloc.values.fold(0.0, (s, v) => s + v);
  if (total <= 0) return const [];
  return [
    for (final c in AssetClass.values)
      if ((alloc[c] ?? 0) > 0 || (target[c] ?? 0) > 0)
        (
          c,
          (alloc[c] ?? 0) / total * 100,
          target[c] ?? 0,
          (target[c] ?? 0) / 100 * total - (alloc[c] ?? 0),
        ),
  ];
}

/// How quickly money can be had.
enum Liquidity {
  now('Cash now'),
  week('Within a week (sell)'),
  penalty('Can break, with a penalty'),
  locked('Locked in / long term');

  const Liquidity(this.label);
  final String label;
}

Liquidity liquidityOf(Investment inv, DateTime today) {
  final n = inv.name.toLowerCase();
  switch (inv.type) {
    case AssetType.tradingAccount:
      return Liquidity.now;
    case AssetType.mutualFund || AssetType.sif:
      if (n.contains('liquid') || n.contains('overnight')) return Liquidity.now;
      if (isElss(inv.name)) {
        final s = inv.startDate;
        if (s != null && today.isBefore(DateTime(s.year + 3, s.month, s.day))) {
          return Liquidity.locked;
        }
      }
      return Liquidity.week;
    case AssetType.stock ||
        AssetType.foreignStock ||
        AssetType.crypto ||
        AssetType.reit:
      return Liquidity.week;
    case AssetType.gold:
      return n.contains('etf') || n.contains('bees')
          ? Liquidity.week
          : (n.contains('sgb') || n.contains('sovereign')
                ? Liquidity.locked
                : Liquidity.week);
    case AssetType.fixedDeposit ||
        AssetType.recurringDeposit ||
        AssetType.postOffice ||
        AssetType.bond:
      return Liquidity.penalty;
    default:
      return Liquidity.locked;
  }
}

/// Value by liquidity bucket (pledged and unvested units are locked).
Map<Liquidity, double> liquidityBuckets(
  Iterable<Investment> items,
  DateTime today,
) {
  final m = {for (final l in Liquidity.values) l: 0.0};
  for (final i in items.where((i) => !i.isClosed && i.type.isAsset)) {
    final v = valuationOf(i, today).current;
    final units = i.units ?? 0;
    final pledged = (i.pledgedUnits ?? 0).clamp(0, units);
    final pledgedValue = units > 0 ? v * pledged / units : 0.0;
    m[liquidityOf(i, today)] = m[liquidityOf(i, today)]! + v - pledgedValue;
    m[Liquidity.locked] = m[Liquidity.locked]! + pledgedValue;
  }
  return m;
}

/// The biggest single holdings and institutions, as a share of the total.
(List<(String, double)>, List<(String, double)>) concentration(
  Iterable<Investment> items,
  DateTime today,
) {
  final assets = items.where((i) => !i.isClosed && i.type.isAsset).toList();
  final total = assets.fold(0.0, (s, i) => s + valuationOf(i, today).current);
  if (total <= 0) return (const [], const []);
  final holdings = [
    for (final i in assets)
      (i.name, valuationOf(i, today).current / total * 100),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final byInst = <String, double>{};
  for (final i in assets) {
    final k = i.institution.trim().isEmpty
        ? i.type.label
        : i.institution.trim();
    byInst[k] = (byInst[k] ?? 0) + valuationOf(i, today).current;
  }
  final inst = [for (final e in byInst.entries) (e.key, e.value / total * 100)]
    ..sort((a, b) => b.$2.compareTo(a.$2));
  return (holdings.take(5).toList(), inst.take(5).toList());
}

/// Regular-plan mutual funds and roughly what the extra commission costs a
/// year (about 0.75% of the value more than the direct plan).
List<(Investment, double)> regularPlans(
  Iterable<Investment> items,
  DateTime today, {
  double extraPct = 0.75,
}) => [
  for (final i in items)
    if (!i.isClosed &&
        i.type.usesAmfi &&
        i.name.toLowerCase().contains('regular'))
      (i, valuationOf(i, today).current * extraPct / 100),
];

/// Value of all assets on each snapshot day, minus loans (net worth line).
List<(DateTime, double)> netWorthHistory(
  List<ValueSnapshot> snapshots,
  Map<String, Investment> byId,
) => [
  for (final s in snapshots)
    (
      s.date,
      s.items.entries.fold(0.0, (sum, e) {
        final inv = byId[e.key];
        if (inv != null && inv.type.isProtection) return sum;
        if (inv != null && inv.type.isLiability) return sum - e.value.value;
        return sum + e.value.value;
      }),
    ),
];

/// Future value of a monthly investment of [monthly] for [months] at
/// [yearlyPct] (paid at the start of each month).
double sipFutureValue(double monthly, double yearlyPct, int months) {
  if (months <= 0) return 0;
  final i = math.pow(1 + yearlyPct / 100, 1 / 12) - 1;
  if (i == 0) return monthly * months;
  return monthly * (math.pow(1 + i, months) - 1) / i * (1 + i);
}

/// Monthly investment needed to reach [target] in [months] at [yearlyPct].
double sipNeeded(double target, double yearlyPct, int months) {
  if (target <= 0) return 0;
  if (months <= 0) return target;
  final unit = sipFutureValue(1, yearlyPct, months);
  return unit <= 0 ? target : target / unit;
}

class GoalProgress {
  const GoalProgress({
    required this.goal,
    required this.saved,
    required this.targetThen,
    required this.projected,
    required this.sipNeeded,
    required this.months,
  });

  final Goal goal;

  /// What the linked holdings are worth today.
  final double saved;

  /// The target in rupees of the target year (after inflation).
  final double targetThen;

  /// What today's savings + the SIP grow to by then.
  final double projected;

  /// Extra monthly SIP needed to close the gap (0 = on track).
  final double sipNeeded;
  final int months;

  bool get onTrack => projected >= targetThen;
  double get fractionSaved =>
      targetThen <= 0 ? 1 : (saved / targetThen).clamp(0, 1);
}

GoalProgress goalProgress(
  Goal g,
  Iterable<Investment> items,
  AppSettings s,
  DateTime today,
) {
  final linked = items.where((i) => g.linkedIds.contains(i.id) && !i.isClosed);
  final saved = linked.fold(
    0.0,
    (sum, i) => sum + valuationOf(i, today).current,
  );
  final months = math.max(
    0,
    (g.targetDate.year - today.year) * 12 + g.targetDate.month - today.month,
  );
  final years = months / 12;
  final targetThen = g.targetAmount * math.pow(1 + s.inflationPct / 100, years);
  // Long goals lean on equity; short ones on debt.
  final rate = years >= 5 ? s.equityReturnPct : s.debtReturnPct;
  final grown = saved * math.pow(1 + rate / 100, years);
  final projected = grown + sipFutureValue(g.monthlySip, rate, months);
  final gap = math.max(0.0, targetThen - projected);
  return GoalProgress(
    goal: g,
    saved: saved,
    targetThen: targetThen.toDouble(),
    projected: projected.toDouble(),
    sipNeeded: sipNeeded(gap, rate, months),
    months: months,
  );
}

/// Net worth if equity (and equity funds) fell by [fallPct] today.
double afterEquityFall(
  Iterable<Investment> items,
  DateTime today,
  double fallPct,
) {
  var nw = netWorth(items, today);
  for (final i in items.where((i) => !i.isClosed && i.type.isAsset)) {
    if (assetClassOf(i) == AssetClass.equity) {
      nw -= valuationOf(i, today).current * fallPct / 100;
    }
  }
  return nw;
}

/// Prepaying a loan vs investing the same amount, over [years]:
/// (interest saved by prepaying, investment gain after 12.5% LTCG tax).
(double, double) prepayVsInvest({
  required double amount,
  required double loanRatePct,
  required double investReturnPct,
  required double years,
}) {
  final saved = amount * (math.pow(1 + loanRatePct / 100, years) - 1);
  final grown = amount * (math.pow(1 + investReturnPct / 100, years) - 1);
  final taxable = math.max(0.0, grown - 125000);
  return (saved.toDouble(), grown - taxable * 0.125);
}

/// Corpus needed at retirement to pay [monthlyExpenseToday] (rising with
/// inflation) until [lifeAge], and the monthly SIP to get there.
(double corpus, double sip) retirementPlan({
  required int age,
  required int retireAge,
  required int lifeAge,
  required double monthlyExpenseToday,
  required double savedToday,
  required double inflationPct,
  required double preReturnPct,
  required double postReturnPct,
}) {
  final yearsToRetire = math.max(0, retireAge - age);
  final yearsInRetirement = math.max(1, lifeAge - retireAge);
  final firstYear =
      monthlyExpenseToday *
      12 *
      math.pow(1 + inflationPct / 100, yearsToRetire);
  // Present value (at retirement) of a growing annuity.
  final r = postReturnPct / 100, g = inflationPct / 100;
  final corpus = (r - g).abs() < 1e-9
      ? firstYear * yearsInRetirement
      : firstYear *
            (1 - math.pow((1 + g) / (1 + r), yearsInRetirement)) /
            (r - g);
  final savedThen =
      savedToday * math.pow(1 + preReturnPct / 100, yearsToRetire);
  final gap = math.max(0.0, corpus - savedThen);
  return (corpus.toDouble(), sipNeeded(gap, preReturnPct, yearsToRetire * 12));
}
