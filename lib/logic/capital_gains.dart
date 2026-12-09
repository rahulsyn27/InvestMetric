import 'dart:math' as math;

import '../core/dates.dart';
import '../core/tax_rules.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import 'valuation.dart';

/// How a holding's gains are taxed (Income-tax Act, 2025, from 2026-27; the
/// same rates applied from 23 July 2024).
enum GainClass {
  /// Listed shares, equity funds, REITs/InvITs: long-term after 12 months;
  /// short-term 20%, long-term 12.5% above ₹1.25 lakh a year.
  equity('Equity', 12),

  /// Debt funds bought from 1 April 2023: always at the slab rate.
  debtSlab('Debt fund (slab rate)', 0),

  /// Debt funds bought before April 2023, gold funds, unlisted shares,
  /// foreign shares: long-term after 24 months at 12.5%, else slab.
  other24('Other (24-month rule)', 24),

  /// Gold ETFs, SGBs and other listed securities: long-term after 12 months
  /// at 12.5%, else slab.
  listed12('Listed (12-month rule)', 12),

  /// Crypto (virtual digital assets): 30% flat, losses can't be set off.
  vda('Crypto (VDA)', 0);

  const GainClass(this.label, this.longTermMonths);
  final String label;

  /// Months after which a gain is long-term (0 = no long-term).
  final int longTermMonths;
}

final _equityWords = RegExp(
  r'equity|index|nifty|sensex|flexi|large|mid ?cap|small ?cap|multi ?cap|'
  r'elss|tax ?saver|focused|value|bluechip|contra|dividend yield|thematic|'
  r'sectoral|banking|pharma|infra|technology|consumption|arbitrage|'
  r'balanced advantage|aggressive hybrid|equity savings',
  caseSensitive: false,
);
final _debtWords = RegExp(
  r'liquid|overnight|money market|debt|gilt|bond|corporate|credit|duration|'
  r'treasury|banking (and|&) psu|floater|fixed maturity|fmp|ultra short|'
  r'low duration|psu|dynamic bond|savings fund',
  caseSensitive: false,
);

/// Whether a mutual fund is equity-oriented, from its name.
bool isEquityFund(String name) {
  final n = name.toLowerCase();
  if (n.contains('gold') || n.contains('silver')) return false;
  if (_equityWords.hasMatch(n)) return true;
  if (_debtWords.hasMatch(n)) return false;
  return true;
}

/// Lock-in for ELSS / tax saver funds (3 years per instalment).
bool isElss(String name) =>
    RegExp(r'elss|tax ?saver', caseSensitive: false).hasMatch(name);

GainClass gainClassOf(Investment inv, {DateTime? boughtOn}) {
  final n = inv.name.toLowerCase();
  switch (inv.type) {
    case AssetType.stock || AssetType.reit:
      return GainClass.equity;
    case AssetType.crypto:
      return GainClass.vda;
    case AssetType.mutualFund || AssetType.sif:
      if (isEquityFund(inv.name)) return GainClass.equity;
      if (n.contains('gold') || n.contains('silver')) {
        return n.contains('etf') || n.contains('bees')
            ? GainClass.listed12
            : GainClass.other24;
      }
      final b = boughtOn ?? inv.startDate;
      if (b == null || !b.isBefore(DateTime(2023, 4, 1))) {
        return GainClass.debtSlab;
      }
      return GainClass.other24;
    case AssetType.gold:
      return n.contains('etf') ||
              n.contains('bees') ||
              n.contains('sgb') ||
              n.contains('sovereign')
          ? GainClass.listed12
          : GainClass.other24;
    default:
      return GainClass.other24;
  }
}

/// An open purchase lot.
class Lot {
  Lot(this.date, this.units, this.costPerUnit);

  final DateTime date;
  double units;
  double costPerUnit;
}

/// One matched sale (or part of one) against a purchase lot.
class RealisedGain {
  const RealisedGain({
    required this.investment,
    required this.boughtOn,
    required this.soldOn,
    required this.units,
    required this.cost,
    required this.proceeds,
    required this.gainClass,
    required this.longTerm,
  });

  final Investment investment;
  final DateTime boughtOn;
  final DateTime soldOn;
  final double units;
  final double cost;
  final double proceeds;
  final GainClass gainClass;
  final bool longTerm;

  double get gain => proceeds - cost;
}

/// An open lot valued today.
class UnrealisedLot {
  const UnrealisedLot({
    required this.investment,
    required this.boughtOn,
    required this.units,
    required this.cost,
    required this.value,
    required this.gainClass,
    required this.longTerm,
  });

  final Investment investment;
  final DateTime boughtOn;
  final double units;
  final double cost;
  final double value;
  final GainClass gainClass;
  final bool longTerm;

  double get gain => value - cost;
}

bool _isLong(GainClass c, DateTime bought, DateTime sold) {
  if (c.longTermMonths == 0) return false;
  // Long-term when held for MORE than the period.
  return sold.isAfter(addMonths(bought, c.longTermMonths));
}

/// Cost of an equity lot bought before 1 Feb 2018 (grandfathering): the
/// higher of the actual cost and the lower of the 31 Jan 2018 price and the
/// sale price.
double grandfatheredCost(
  double actual,
  double? fmv2018,
  double salePrice,
  DateTime bought,
) {
  if (fmv2018 == null || !bought.isBefore(DateTime(2018, 2, 1))) return actual;
  return math.max(actual, math.min(fmv2018, salePrice));
}

/// Replays a holding's transactions FIFO: purchases make lots, bonuses add
/// zero-cost lots, splits re-scale lots, sales use the oldest lots first.
/// Without transactions, the holding is one lot at its average cost.
(List<RealisedGain>, List<Lot>) replayLots(Investment inv, List<Txn> txns) {
  final lots = <Lot>[];
  final realised = <RealisedGain>[];
  final sorted = [...txns]
    ..sort((a, b) {
      final d = a.date.compareTo(b.date);
      if (d != 0) return d;
      // Same day: buys before sells.
      return (a.kind.isSell ? 1 : 0).compareTo(b.kind.isSell ? 1 : 0);
    });
  if (sorted.isEmpty) {
    final u = inv.units ?? 0;
    if (u > 0 && !inv.costUnknown && !inv.isClosed) {
      lots.add(Lot(inv.startDate ?? DateTime(2000), u, inv.avgCost ?? 0));
    }
    return (realised, lots);
  }
  for (final t in sorted) {
    if (t.kind.isBuy && t.units > 0) {
      lots.add(Lot(t.date, t.units, t.amount.abs() / t.units));
    } else if (t.kind == TxnKind.bonus && t.units > 0) {
      lots.add(Lot(t.date, t.units, 0));
    } else if (t.kind == TxnKind.split) {
      final held = lots.fold(0.0, (s, l) => s + l.units);
      if (held <= 0) continue;
      final factor = (held + t.units) / held;
      for (final l in lots) {
        l.units *= factor;
        l.costPerUnit /= factor;
      }
    } else if (t.kind.isSell && t.units < 0) {
      var left = -t.units;
      final pricePerUnit = t.amount.abs() / -t.units;
      while (left > 1e-9 && lots.isNotEmpty) {
        final l = lots.first;
        final take = math.min(l.units, left);
        final cls = gainClassOf(inv, boughtOn: l.date);
        final cost =
            take *
            (cls == GainClass.equity
                ? grandfatheredCost(
                    l.costPerUnit,
                    inv.fmv2018,
                    pricePerUnit,
                    l.date,
                  )
                : l.costPerUnit);
        realised.add(
          RealisedGain(
            investment: inv,
            boughtOn: l.date,
            soldOn: t.date,
            units: take,
            cost: cost,
            proceeds: take * pricePerUnit,
            gainClass: cls,
            longTerm: _isLong(cls, l.date, t.date),
          ),
        );
        l.units -= take;
        left -= take;
        if (l.units <= 1e-9) lots.removeAt(0);
      }
    }
  }
  return (realised, lots);
}

/// Open lots of [inv] valued at today's price.
List<UnrealisedLot> unrealisedLots(
  Investment inv,
  List<Txn> txns,
  DateTime today,
) {
  if (inv.isClosed || inv.type.kind != ValuationKind.market) return const [];
  final (_, lots) = replayLots(inv, txns);
  final v = valuationOf(inv, today);
  final units = inv.units ?? 0;
  final pricePerUnit = units > 0 ? v.current / units : 0.0;
  return [
    for (final l in lots)
      if (l.units > 1e-9)
        UnrealisedLot(
          investment: inv,
          boughtOn: l.date,
          units: l.units,
          cost: l.units * l.costPerUnit,
          value: l.units * pricePerUnit,
          gainClass: gainClassOf(inv, boughtOn: l.date),
          longTerm: _isLong(gainClassOf(inv, boughtOn: l.date), l.date, today),
        ),
  ];
}

/// Gains of one tax year, by tax treatment, after setting off losses.
class GainsSummary {
  GainsSummary(this.year, this.items);

  final TaxYear year;
  final List<RealisedGain> items;

  double _sum(bool Function(RealisedGain g) f) =>
      items.where(f).fold(0.0, (s, g) => s + g.gain);

  /// Short-term on equity (20%).
  double get equityShort =>
      _sum((g) => g.gainClass == GainClass.equity && !g.longTerm);

  /// Long-term on equity (12.5% above the exemption).
  double get equityLong =>
      _sum((g) => g.gainClass == GainClass.equity && g.longTerm);

  /// Long-term on everything else (12.5%).
  double get otherLong => _sum(
    (g) =>
        g.gainClass != GainClass.equity &&
        g.gainClass != GainClass.vda &&
        g.longTerm,
  );

  /// Short-term / debt-fund gains taxed at the slab rate.
  double get slabRate => _sum(
    (g) =>
        g.gainClass != GainClass.equity &&
        g.gainClass != GainClass.vda &&
        !g.longTerm,
  );

  /// Crypto: 30%, a loss on one coin can't reduce a gain on another.
  double get vdaGains => items
      .where((g) => g.gainClass == GainClass.vda && g.gain > 0)
      .fold(0.0, (s, g) => s + g.gain);
  double get vdaLosses => items
      .where((g) => g.gainClass == GainClass.vda && g.gain < 0)
      .fold(0.0, (s, g) => s - g.gain);

  /// Set-off: short-term losses reduce short- and long-term gains; long-term
  /// losses reduce only long-term gains. Returns (equityShort, slab,
  /// equityLong, otherLong, unused short loss, unused long loss), all ≥ 0.
  (double, double, double, double, double, double) afterSetOff({
    double broughtForwardShort = 0,
    double broughtForwardLong = 0,
  }) {
    var eS = equityShort, sl = slabRate, eL = equityLong, oL = otherLong;
    var stLoss = broughtForwardShort, ltLoss = broughtForwardLong;
    if (eS < 0) {
      stLoss += -eS;
      eS = 0;
    }
    if (sl < 0) {
      stLoss += -sl;
      sl = 0;
    }
    if (eL < 0) {
      ltLoss += -eL;
      eL = 0;
    }
    if (oL < 0) {
      ltLoss += -oL;
      oL = 0;
    }
    double use(double gain, double Function() get, void Function(double) set) {
      final loss = get();
      final x = math.min(gain, loss);
      set(loss - x);
      return gain - x;
    }

    // Long-term losses: only against long-term gains (other first: it has
    // no exemption, so it saves more tax).
    oL = use(oL, () => ltLoss, (v) => ltLoss = v);
    eL = use(eL, () => ltLoss, (v) => ltLoss = v);
    // Short-term losses: slab gains first (highest rate), then equity.
    sl = use(sl, () => stLoss, (v) => stLoss = v);
    eS = use(eS, () => stLoss, (v) => stLoss = v);
    oL = use(oL, () => stLoss, (v) => stLoss = v);
    eL = use(eL, () => stLoss, (v) => stLoss = v);
    return (eS, sl, eL, oL, stLoss, ltLoss);
  }

  /// Tax at special rates (before cess): equity STCG 20%, LTCG 12.5% above
  /// the exemption, other LTCG 12.5%, crypto 30%. Slab-rate gains are taxed
  /// with income (see [slabRate]).
  double specialRateTax({
    double broughtForwardShort = 0,
    double broughtForwardLong = 0,
  }) {
    final (eS, _, eL, oL, _, _) = afterSetOff(
      broughtForwardShort: broughtForwardShort,
      broughtForwardLong: broughtForwardLong,
    );
    final taxableLtcg = math.max(0.0, eL - TaxRules.equityLtcgExemption);
    return eS * TaxRules.equityStcgRate +
        taxableLtcg * TaxRules.equityLtcgRate +
        oL * TaxRules.equityLtcgRate +
        vdaGains * TaxRules.vdaRate;
  }
}

/// Every sale of [investments] in [year], from their transactions.
GainsSummary gainsForYear(
  Iterable<Investment> investments,
  List<Txn> txns,
  TaxYear year,
) {
  final byInv = <String, List<Txn>>{};
  for (final t in txns) {
    byInv.putIfAbsent(t.investmentId, () => []).add(t);
  }
  final items = <RealisedGain>[];
  for (final inv in investments) {
    final (realised, _) = replayLots(inv, byInv[inv.id] ?? const []);
    items.addAll(realised.where((g) => year.contains(g.soldOn)));
  }
  items.sort((a, b) => a.soldOn.compareTo(b.soldOn));
  return GainsSummary(year, items);
}

/// A suggestion to sell and buy back equity to use the yearly LTCG
/// exemption ("tax-gain harvesting").
class HarvestSuggestion {
  const HarvestSuggestion(this.investment, this.units, this.gain);

  final Investment investment;
  final double units;
  final double gain;
}

/// Equity lots held over a year with gains, oldest first, until the unused
/// part of the ₹1.25 lakh exemption is used. ELSS units still in their 3-year
/// lock-in, pledged units and lots under a year old (where exit loads
/// usually apply) are left out.
List<HarvestSuggestion> harvestSuggestions({
  required Iterable<Investment> investments,
  required List<Txn> txns,
  required DateTime today,
  required double ltcgAlreadyBooked,
}) {
  var room = TaxRules.equityLtcgExemption - math.max(0.0, ltcgAlreadyBooked);
  if (room <= 0) return const [];
  final byInv = <String, List<Txn>>{};
  for (final t in txns) {
    byInv.putIfAbsent(t.investmentId, () => []).add(t);
  }
  final candidates = <UnrealisedLot>[];
  for (final inv in investments) {
    if (inv.costUnknown) continue;
    for (final l in unrealisedLots(inv, byInv[inv.id] ?? const [], today)) {
      if (l.gainClass != GainClass.equity || !l.longTerm || l.gain <= 0) {
        continue;
      }
      if (isElss(inv.name) && today.isBefore(addMonths(l.boughtOn, 36))) {
        continue;
      }
      candidates.add(l);
    }
  }
  candidates.sort((a, b) => a.boughtOn.compareTo(b.boughtOn));
  final out = <String, HarvestSuggestion>{};
  for (final l in candidates) {
    if (room <= 0) break;
    final pledged = l.investment.pledgedUnits ?? 0;
    final free = math.max(0.0, l.units - pledged);
    if (free <= 0) continue;
    final gainPerUnit = l.gain / l.units;
    final units = math.min(free, room / gainPerUnit);
    final gain = units * gainPerUnit;
    room -= gain;
    final prev = out[l.investment.id];
    out[l.investment.id] = HarvestSuggestion(
      l.investment,
      (prev?.units ?? 0) + units,
      (prev?.gain ?? 0) + gain,
    );
  }
  return out.values.toList();
}

/// Tax that would be due if every open lot were sold today (a rough
/// figure: it ignores the yearly exemption already used and slab rates are
/// taken as 30%).
double taxIfSoldToday(
  Iterable<Investment> investments,
  List<Txn> txns,
  DateTime today, {
  double slabRate = 0.30,
}) {
  final byInv = <String, List<Txn>>{};
  for (final t in txns) {
    byInv.putIfAbsent(t.investmentId, () => []).add(t);
  }
  var eS = 0.0, eL = 0.0, oL = 0.0, sl = 0.0, vda = 0.0;
  for (final inv in investments) {
    if (inv.costUnknown) continue;
    for (final l in unrealisedLots(inv, byInv[inv.id] ?? const [], today)) {
      switch (l.gainClass) {
        case GainClass.equity:
          l.longTerm ? eL += l.gain : eS += l.gain;
        case GainClass.vda:
          if (l.gain > 0) vda += l.gain;
        default:
          l.longTerm ? oL += l.gain : sl += l.gain;
      }
    }
  }
  final tax =
      math.max(0.0, eS) * TaxRules.equityStcgRate +
      math.max(0.0, eL - TaxRules.equityLtcgExemption) *
          TaxRules.equityLtcgRate +
      math.max(0.0, oL) * TaxRules.equityLtcgRate +
      math.max(0.0, sl) * slabRate +
      vda * TaxRules.vdaRate;
  return tax * (1 + TaxRules.cessRate);
}
