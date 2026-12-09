/// Tax numbers the app relies on, kept in one place so they are easy to
/// update when the Budget changes them.
///
/// Values are for tax year 2026-27 (Income-tax Act, 2025). They are used for
/// estimates and reminders only: always confirm with the bank / a CA.
class TaxRules {
  const TaxRules._();

  /// TDS on interest from a bank, co-operative bank or post office kicks in
  /// once interest from that payer in a tax year crosses this amount.
  static const double interestTdsThreshold = 50000;

  /// Same threshold for senior citizens (60+).
  static const double interestTdsThresholdSenior = 100000;

  /// TDS rate on interest when PAN is given.
  static const double interestTdsRate = 0.10;

  /// Age from which someone counts as a senior citizen.
  static const int seniorAge = 60;

  /// Long-term gains on listed equity / equity funds that are tax-free each year.
  static const double equityLtcgExemption = 125000;
  static const double equityLtcgRate = 0.125;
  static const double equityStcgRate = 0.20;

  /// Crypto / virtual digital assets: flat rate, no loss set-off.
  static const double vdaRate = 0.30;

  /// Equity counts as long-term after this many months.
  static const int equityLongTermMonths = 12;

  /// New tax regime slabs (the default regime), unchanged by Budget 2026:
  /// (upper limit of the slab, rate). Apply from tax year 2025-26.
  static const List<(double, double)> newRegimeSlabs = [
    (400000, 0),
    (800000, 0.05),
    (1200000, 0.10),
    (1600000, 0.15),
    (2000000, 0.20),
    (2400000, 0.25),
    (double.infinity, 0.30),
  ];

  /// First tax year the slabs above apply to.
  static const int newRegimeSlabsFrom = 2025;

  /// Standard deduction on salary / pension from an employer (new regime).
  static const double standardDeduction = 75000;

  /// No tax up to this taxable income in the new regime (rebate), with
  /// marginal relief just above it.
  static const double rebateIncomeLimit = 1200000;
  static const double rebateMax = 60000;

  /// Health and education cess on the tax.
  static const double cessRate = 0.04;

  /// Surcharge starts above this income (not included in the estimate).
  static const double surchargeFrom = 5000000;

  /// Advance tax is needed when the tax left after TDS is at least this.
  static const double advanceTaxMin = 10000;

  /// Cumulative advance tax due by each date (day, month, share of the year's tax).
  static const List<(int, int, double)> advanceTaxInstalments = [
    (15, 6, 0.15),
    (15, 9, 0.45),
    (15, 12, 0.75),
    (15, 3, 1.00),
  ];
}
