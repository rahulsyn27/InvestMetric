import '../core/dates.dart';
import '../core/tax_rules.dart';
import '../models/ais.dart';
import '../models/app_settings.dart';
import 'capital_gains.dart';
import 'interest_report.dart';

/// One line of income in the estimate, and where the number came from.
class IncomeLine {
  const IncomeLine(this.label, this.amount, this.source);

  final String label;
  final double amount;

  /// "Form 26AS", "AIS", "App estimate"…
  final String source;
}

/// A rough income-tax estimate for one member and one tax year, under the
/// new regime, from what the app knows plus imported AIS / Form 26AS.
///
/// Leaves out capital gains, business income, deductions other than the
/// standard deduction, and surcharge. It's a planning aid, not a return.
class TaxEstimate {
  const TaxEstimate({
    required this.year,
    required this.income,
    required this.standardDeduction,
    required this.taxBeforeRebate,
    required this.rebate,
    required this.cess,
    required this.tdsCredit,
    required this.tcsCredit,
    required this.taxPaid,
    required this.creditSource,
    required this.notCounted,
    required this.slabsKnown,
    this.gains,
    this.capitalGainsTax = 0,
    this.gainsTotalIncome = 0,
  });

  final TaxYear year;
  final List<IncomeLine> income;
  final double standardDeduction;
  final double taxBeforeRebate;

  /// Section 87A rebate (incl. marginal relief).
  final double rebate;
  final double cess;

  /// TDS and TCS credited to the PAN.
  final double tdsCredit;
  final double tcsCredit;

  /// Advance / self-assessment tax paid.
  final double taxPaid;

  /// Which statement the credits came from ("Form 26AS", "AIS" or "").
  final String creditSource;

  /// Reported amounts that are not income (cash withdrawal, property sale…)
  /// or not handled here, so the user knows they were left out.
  final List<IncomeLine> notCounted;

  /// False for years before the slabs in [TaxRules] apply.
  final bool slabsKnown;

  /// Capital gains of the year (from sales recorded in the app).
  final GainsSummary? gains;

  /// Tax on gains at special rates (equity, long-term, crypto), before cess.
  final double capitalGainsTax;

  /// Special-rate gains (after set-off), counted for the ₹12 lakh rebate test.
  final double gainsTotalIncome;

  double get grossIncome => income.fold(0, (s, l) => s + l.amount);
  double get taxableIncome =>
      (grossIncome - standardDeduction).clamp(0, double.infinity);
  double get taxAfterRebate => taxBeforeRebate - rebate + capitalGainsTax;
  double get totalTax => taxAfterRebate + cess;
  double get credits => tdsCredit + tcsCredit + taxPaid;

  /// Positive: still to pay. Negative: refund due.
  double get balance => totalTax - credits;

  bool get surchargeLeftOut => taxableIncome > TaxRules.surchargeFrom;

  /// Tax still due is large enough that advance tax applies.
  bool get advanceTaxNeeded => balance >= TaxRules.advanceTaxMin;
}

/// Tax on [taxable] income at the new-regime slabs (before rebate and cess).
double newRegimeSlabTax(double taxable) {
  var tax = 0.0;
  var lower = 0.0;
  for (final (upper, rate) in TaxRules.newRegimeSlabs) {
    if (taxable <= lower) break;
    final inSlab = (taxable < upper ? taxable : upper) - lower;
    tax += inSlab * rate;
    lower = upper;
  }
  return tax;
}

/// Section 87A rebate in the new regime, with marginal relief: no tax up to
/// ₹12 lakh, and just above it the tax can't exceed the income above ₹12 lakh.
double newRegimeRebate(double taxable, double tax) {
  if (taxable <= TaxRules.rebateIncomeLimit) {
    return tax < TaxRules.rebateMax ? tax : TaxRules.rebateMax;
  }
  final excess = taxable - TaxRules.rebateIncomeLimit;
  return tax > excess ? tax - excess : 0;
}

bool _isIncome(AisRecord r) {
  final d = r.description.toLowerCase();
  return d.contains('dividend') ||
      d.contains('rent') ||
      d.contains('professional') ||
      d.contains('commission') ||
      d.contains('contractor') ||
      d.contains('business trust') ||
      d.contains('mutual fund income');
}

/// Builds the estimate for [memberId]. [statements] may hold that member's
/// AIS and / or Form 26AS for [year]; Form 26AS is preferred for credits
/// because it is the statement the tax department gives credit from.
TaxEstimate estimateTax({
  required String memberId,
  required TaxYear year,
  required InterestReport report,
  required Iterable<AisStatement> statements,
  GainsSummary? gains,
  CarriedLoss carried = const CarriedLoss(),
}) {
  final mine = statements
      .where((s) => s.memberId == memberId && s.year == year)
      .toList();
  final s26 = mine.where((s) => s.is26as).firstOrNull;
  final ais = mine.where((s) => !s.is26as).firstOrNull;
  final primary = s26 ?? ais;
  final tdsRecords = primary?.records.where((r) => r.isTds).toList() ?? [];
  final tcsRecords = primary?.records.where((r) => r.isTcs).toList() ?? [];

  final income = <IncomeLine>[];
  final notCounted = <IncomeLine>[];
  final src = primary?.label ?? '';

  // Salary: only from the statements (the app doesn't track salary).
  final salary = tdsRecords
      .where((r) => r.isSalary)
      .fold(0.0, (a, r) => a + r.total);
  if (salary > 0) income.add(IncomeLine('Salary', salary, src));

  // Interest: the app's full-year estimate, or what was reported if more.
  final appInterest = report.interestOf(memberId);
  double interestIn(AisStatement? st, {bool tdsOnly = false}) => st == null
      ? 0.0
      : st.records
            .where((r) => r.isInterest && (!tdsOnly || r.isTds))
            .fold(0.0, (a, r) => a + r.total);
  final reported26 = interestIn(s26, tdsOnly: true);
  final reportedAis = interestIn(ais);
  final reported = reported26 > reportedAis ? reported26 : reportedAis;
  if (reported > appInterest) {
    income.add(
      IncomeLine(
        'Interest',
        reported,
        reported26 >= reportedAis ? s26!.label : 'AIS',
      ),
    );
  } else if (appInterest > 0) {
    income.add(IncomeLine('Interest', appInterest, 'App estimate'));
  }

  final pension = report.pensionOf(memberId);
  if (pension > 0) {
    income.add(IncomeLine('Pension / annuity', pension, 'App'));
  }

  for (final r in tdsRecords.where((r) => !r.isSalary && !r.isInterest)) {
    final line = IncomeLine(
      r.description.isEmpty ? r.code : r.description,
      r.total,
      r.source,
    );
    (_isIncome(r) ? income : notCounted).add(line);
  }

  // Capital gains: slab-rate gains join income; the rest is taxed at
  // special rates (and can't use the 87A rebate).
  var specialGains = 0.0;
  var gainsTax = 0.0;
  if (gains != null && gains.items.isNotEmpty) {
    final (eS, slab, eL, oL, _, _) = gains.afterSetOff(
      broughtForwardShort: carried.shortTerm,
      broughtForwardLong: carried.longTerm,
    );
    if (slab > 0) {
      income.add(IncomeLine('Capital gains at slab rate', slab, 'Sales'));
    }
    specialGains = eS + eL + oL + gains.vdaGains;
    gainsTax = gains.specialRateTax(
      broughtForwardShort: carried.shortTerm,
      broughtForwardLong: carried.longTerm,
    );
  }

  final slabsKnown = year.startYear >= TaxRules.newRegimeSlabsFrom;
  final std = salary > 0
      ? (salary < TaxRules.standardDeduction
            ? salary
            : TaxRules.standardDeduction)
      : 0.0;
  final gross = income.fold(0.0, (s, l) => s + l.amount);
  final taxable = (gross - std).clamp(0.0, double.infinity);
  final tax = newRegimeSlabTax(taxable);
  // The ₹12 lakh test looks at total income, special-rate gains included.
  final rebate = taxable + specialGains <= TaxRules.rebateIncomeLimit
      ? newRegimeRebate(taxable, tax)
      : (specialGains > 0 ? 0.0 : newRegimeRebate(taxable, tax));
  final cess = (tax - rebate + gainsTax) * TaxRules.cessRate;

  return TaxEstimate(
    year: year,
    income: income,
    standardDeduction: std,
    taxBeforeRebate: tax,
    rebate: rebate,
    cess: cess,
    tdsCredit: tdsRecords.fold(0.0, (a, r) => a + r.tdsDeducted),
    tcsCredit: tcsRecords.fold(0.0, (a, r) => a + r.tdsDeducted),
    taxPaid: _paid(
      (s26?.payments.isNotEmpty ?? false) ? s26!.payments : ais?.payments,
    ),
    creditSource: src,
    notCounted: notCounted,
    slabsKnown: slabsKnown,
    gains: gains,
    capitalGainsTax: gainsTax,
    gainsTotalIncome: specialGains,
  );
}

double _paid(List<AisTaxPayment>? payments) =>
    (payments ?? const <AisTaxPayment>[])
        .where((p) => p.countsAsPaidForYear)
        .fold(0.0, (a, p) => a + p.amount);
