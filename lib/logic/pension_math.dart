import 'dart:math' as math;

import '../core/dates.dart';
import '../models/investment.dart';

/// What one payout frequency gives for a pension / annuity.
class PensionOption {
  const PensionOption({
    required this.frequency,
    required this.perPayout,
    required this.perYear,
    required this.effectiveYearlyPct,
  });

  final Payout frequency;

  /// Amount of each payout.
  final double perPayout;

  /// Total paid in a year (same at every frequency for a given rate).
  final double perYear;

  /// Yearly return if every payout were reinvested at the same rate:
  /// more frequent payouts are worth slightly more.
  final double effectiveYearlyPct;
}

/// Pension / annuity maths (LIC, SBI Life, ICICI Prudential Life…).
///
/// The annuity rate is entered by the user from their policy: it is the
/// yearly pension as a % of the purchase price. Each payout is
/// `purchase price × rate × months between payouts / 12`, paid at the end of
/// each period (in arrears), as immediate annuities do.
class PensionMath {
  const PensionMath._();

  /// Amount of one payout.
  static double perPayout(double purchasePrice, double ratePct, Payout freq) {
    if (freq == Payout.cumulative) return 0;
    return purchasePrice * ratePct / 100 * freq.months / 12;
  }

  /// Yearly return if payouts are reinvested at the same rate.
  static double effectiveYearlyPct(double ratePct, Payout freq) {
    final n = freq.perYear;
    if (n <= 0) return ratePct;
    return (math.pow(1 + ratePct / 100 / n, n) - 1) * 100;
  }

  static PensionOption option(
    double purchasePrice,
    double ratePct,
    Payout freq,
  ) => PensionOption(
    frequency: freq,
    perPayout: perPayout(purchasePrice, ratePct, freq),
    perYear: purchasePrice * ratePct / 100,
    effectiveYearlyPct: effectiveYearlyPct(ratePct, freq),
  );

  /// The same purchase price and rate at every payout frequency.
  static List<PensionOption> compare(double purchasePrice, double ratePct) => [
    for (final f in Payout.pensionChoices) option(purchasePrice, ratePct, f),
  ];

  /// Payout dates of [inv] that fall in [from, to).
  static List<DateTime> payoutDates(
    Investment inv,
    DateTime from,
    DateTime to,
  ) {
    final start = inv.startDate;
    final months = inv.payout.months;
    if (start == null || months <= 0) return const [];
    final end = inv.maturityDate;
    final out = <DateTime>[];
    for (var k = 1; k <= 2400; k++) {
      final d = addMonths(start, k * months);
      if (end != null && d.isAfter(end)) break;
      if (!d.isBefore(to)) break;
      if (!d.isBefore(from)) out.add(d);
    }
    return out;
  }

  /// Amount of each payout of [inv].
  static double payoutOf(Investment inv) =>
      perPayout(inv.principal ?? 0, inv.ratePct ?? 0, inv.payout);

  /// Pension actually received in [from, to) — what is taxed in that year.
  static double receivedBetween(Investment inv, DateTime from, DateTime to) =>
      payoutDates(inv, from, to).length * payoutOf(inv);

  /// Pension received from the start up to and including [date].
  static double receivedUntil(Investment inv, DateTime date) {
    final start = inv.startDate;
    if (start == null) return 0;
    return receivedBetween(
      inv,
      start,
      dateOnly(date).add(const Duration(days: 1)),
    );
  }

  /// Number of payouts received up to and including [date].
  static int payoutsUntil(Investment inv, DateTime date) {
    final start = inv.startDate;
    if (start == null) return 0;
    return payoutDates(
      inv,
      start,
      dateOnly(date).add(const Duration(days: 1)),
    ).length;
  }

  /// Years of pension needed to get the purchase price back.
  static double? paybackYears(Investment inv) {
    final rate = inv.ratePct;
    if (rate == null || rate <= 0) return null;
    return 100 / rate;
  }
}
