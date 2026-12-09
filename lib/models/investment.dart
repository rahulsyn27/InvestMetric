import 'dart:ui' show Color;

import '../core/dates.dart';
import '../core/money.dart';
import 'ledger_entry.dart';

/// How an investment's value is worked out.
enum ValuationKind {
  /// Units × price (mutual funds, stocks, gold bonds).
  market,

  /// Principal + interest from a rate (FD, RD, bonds, post office schemes).
  deposit,

  /// A balance you update yourself (PPF, EPF, NPS, property, insurance).
  balance,
}

enum AssetType {
  mutualFund('Mutual fund', 'MF', Color(0xFF6E9BFF), ValuationKind.market),
  stock('Stock', 'EQ', Color(0xFF3CC8B4), ValuationKind.market),
  foreignStock(
    'US / foreign stock',
    'US',
    Color(0xFF4FA3E0),
    ValuationKind.market,
  ),
  esop('ESOP / RSU', 'ES', Color(0xFF7FC8A9), ValuationKind.market),
  sif('SIF', 'SIF', Color(0xFF8C9EFF), ValuationKind.market),
  reit('REIT / InvIT', 'RT', Color(0xFFB0A060), ValuationKind.market),
  crypto('Crypto', 'CR', Color(0xFFF0B45A), ValuationKind.market),
  tradingAccount(
    'Trading account',
    'TA',
    Color(0xFF5FB0D8),
    ValuationKind.balance,
  ),
  fixedDeposit('Fixed deposit', 'FD', Color(0xFFF2A65A), ValuationKind.deposit),
  recurringDeposit(
    'Recurring deposit',
    'RD',
    Color(0xFFE88A5C),
    ValuationKind.deposit,
  ),
  postOffice(
    'Post office scheme',
    'PO',
    Color(0xFFD98C9E),
    ValuationKind.deposit,
  ),
  bond('Bond', 'BD', Color(0xFFB59CF0), ValuationKind.deposit),
  ppf('PPF', 'PPF', Color(0xFF9F86F5), ValuationKind.balance),
  epf('EPF', 'EPF', Color(0xFF8A7BD8), ValuationKind.balance),
  nps('NPS', 'NPS', Color(0xFFE77FB3), ValuationKind.balance),
  pension('Pension / annuity', 'PN', Color(0xFFC79BE0), ValuationKind.deposit),
  gratuity('Gratuity', 'GR', Color(0xFFA48FD0), ValuationKind.balance),
  gold('Gold / SGB', 'AU', Color(0xFFE0C068), ValuationKind.market),
  realEstate('Property', 'RE', Color(0xFF8FB8A8), ValuationKind.balance),
  insurance('Insurance', 'IN', Color(0xFF9AB0C9), ValuationKind.balance),
  protection(
    'Term / health cover',
    'TH',
    Color(0xFF7D93AE),
    ValuationKind.balance,
  ),
  loan('Loan', 'LN', Color(0xFFE07A7A), ValuationKind.balance),
  other('Other', 'OT', Color(0xFFA0A8B8), ValuationKind.balance);

  const AssetType(this.label, this.code, this.color, this.kind);

  final String label;
  final String code;
  final Color color;
  final ValuationKind kind;

  /// Interest on these is tax-free (so no TDS / taxable interest).
  bool get interestTaxFree => this == ppf || this == epf;

  /// Banks / post office usually deduct TDS on this interest.
  bool get tdsByDefault =>
      this == fixedDeposit || this == recurringDeposit || this == postOffice;

  /// Can sit in a trading / demat account (Motilal Oswal, Zerodha…).
  bool get canBeInTradingAccount =>
      this == stock ||
      this == mutualFund ||
      this == gold ||
      this == reit ||
      this == sif;

  /// Money owed (home, car, personal loans): subtracted from net worth.
  bool get isLiability => this == loan;

  /// Cover, not savings (term life, health): not part of net worth.
  bool get isProtection => this == protection;

  /// Counts towards what the family owns.
  bool get isAsset => !isLiability && !isProtection;

  /// Funds picked from the AMFI list (NAV refresh).
  bool get usesAmfi => this == mutualFund || this == sif;

  static AssetType fromName(String? name) => AssetType.values.firstWhere(
    (t) => t.name == name,
    orElse: () => AssetType.other,
  );
}

/// How often interest is added to the balance.
enum Compounding {
  simple('Simple interest', 0),
  monthly('Monthly', 12),
  quarterly('Quarterly', 4),
  halfYearly('Half-yearly', 2),
  yearly('Yearly', 1);

  const Compounding(this.label, this.perYear);
  final String label;
  final int perYear;

  static Compounding fromName(String? name) => Compounding.values.firstWhere(
    (c) => c.name == name,
    orElse: () => Compounding.quarterly,
  );
}

/// Whether interest stays in the deposit or is paid out to the bank account.
enum Payout {
  cumulative('Added to deposit (cumulative)', 0),
  monthly('Paid out monthly', 1),
  quarterly('Paid out quarterly', 3),
  halfYearly('Paid out half-yearly', 6),
  yearly('Paid out yearly', 12);

  const Payout(this.label, this.months);
  final String label;

  /// Months between payouts (0 = cumulative).
  final int months;

  /// Payouts in a year (0 = cumulative).
  int get perYear => months == 0 ? 0 : 12 ~/ months;

  /// "Monthly", "Quarterly"… (for pensions).
  String get frequency => switch (this) {
    cumulative => 'At the end',
    monthly => 'Monthly',
    quarterly => 'Quarterly',
    halfYearly => 'Half-yearly',
    yearly => 'Yearly',
  };

  /// "month", "quarter"… for "₹6,250 a month".
  String get periodWord => switch (this) {
    cumulative => 'term',
    monthly => 'month',
    quarterly => 'quarter',
    halfYearly => 'half-year',
    yearly => 'year',
  };

  /// The payout choices a pension can have.
  static const pensionChoices = [monthly, quarterly, halfYearly, yearly];

  static Payout fromName(String? name) => Payout.values.firstWhere(
    (p) => p.name == name,
    orElse: () => Payout.cumulative,
  );
}

/// One holding: an FD, a mutual fund, a PPF account…
///
/// A single flexible record; which fields matter depends on [type].kind.
class Investment {
  const Investment({
    required this.id,
    required this.memberId,
    required this.type,
    required this.name,
    this.institution = '',
    this.reference = '',
    this.notes = '',
    this.startDate,
    this.isClosed = false,
    // deposit
    this.principal,
    this.monthlyInstalment,
    this.ratePct,
    this.maturityDate,
    this.compounding = Compounding.quarterly,
    this.payout = Payout.cumulative,
    this.tdsApplicable = false,
    this.form15Submitted = false,
    // market
    this.units,
    this.avgCost,
    this.currentPrice,
    this.priceDate,
    this.schemeCode,
    this.sipAmount,
    this.sipDay,
    this.accountId,
    // balance
    this.investedAmount,
    this.currentValue,
    // trading account
    this.dematId = '',
    // imports
    this.isin,
    this.importId,
    // more asset types
    this.currency = 'INR',
    this.fxRate,
    this.pledgedUnits,
    this.lockedUnits,
    this.sumAssured,
    this.fmv2018,
    this.nominees = const [],
    // passbook / property / sources
    this.entries = const [],
    this.rateHistory = const [],
    this.location = '',
    this.propertyKind = '',
    this.area,
    this.purchaseRate,
    this.currentRate,
    this.priceSource = '',
  });

  final String id;
  final String memberId;
  final AssetType type;

  /// "SBI FD", "Nifty 50 Index Fund – Direct Growth", "HDFC Bank".
  final String name;

  /// Bank / AMC / broker / post office. FD interest is grouped by this for TDS.
  final String institution;

  /// FD number, folio, account number (store only the last digits).
  final String reference;
  final String notes;

  /// Date opened / bought.
  final DateTime? startDate;

  /// Matured, sold or closed: kept for history, left out of totals.
  final bool isClosed;

  // ---- deposit fields ----
  final double? principal;

  /// RD only: amount paid every month.
  final double? monthlyInstalment;

  /// Interest rate, % per year (also used to estimate PPF/EPF interest).
  final double? ratePct;
  final DateTime? maturityDate;
  final Compounding compounding;
  final Payout payout;
  final bool tdsApplicable;

  /// Form 15G/15H given to the bank for the current tax year.
  final bool form15Submitted;

  // ---- market fields ----
  final double? units;

  /// Average buying price per unit.
  final double? avgCost;
  final double? currentPrice;
  final DateTime? priceDate;

  /// AMFI scheme code, used to refresh mutual fund NAVs.
  final String? schemeCode;
  final double? sipAmount;

  /// Day of month the SIP is debited (1–28).
  final int? sipDay;

  /// The trading account (another investment of type
  /// [AssetType.tradingAccount]) this holding sits in, if any.
  final String? accountId;

  // ---- balance fields ----
  final double? investedAmount;
  final double? currentValue;

  // ---- trading account fields ----
  /// Demat BO ID / DP ID (store only the last digits). The client code goes
  /// in [reference].
  final String dematId;

  /// ISIN (INE…, INF…), when known. Used to match imports to holdings.
  final String? isin;

  /// The import that created this holding, if any.
  final String? importId;

  /// Currency of [currentPrice] for foreign stocks ("USD"); [avgCost] is
  /// always what was paid per unit in rupees.
  final String currency;

  /// Rupees per unit of [currency], for valuing foreign holdings.
  final double? fxRate;

  /// Units pledged for margin or a loan against securities.
  final double? pledgedUnits;

  /// Units not yet usable: unvested ESOPs, lock-in.
  final double? lockedUnits;

  /// Term / health cover amount.
  final double? sumAssured;

  /// Price on 31 Jan 2018, for grandfathering equity bought before
  /// 1 Feb 2018.
  final double? fmv2018;
  final List<Nominee> nominees;

  bool get isForeign => currency != 'INR';

  /// Dated passbook entries (PPF, EPF, insurance premiums, cash and money
  /// lent). When present, balances are worked out from these.
  final List<LedgerEntry> entries;

  /// Interest rates by date (newest wins); [ratePct] is used before the
  /// first one or when there are none.
  final List<RatePeriod> rateHistory;

  /// Property: town / locality.
  final String location;

  /// Property: "Flat", "House", "Plot", "Commercial", "Agricultural land".
  final String propertyKind;

  /// Property: area in sq ft.
  final double? area;

  /// Plot: rate per sq ft when bought, and today.
  final double? purchaseRate;
  final double? currentRate;

  /// Where [currentPrice] came from: "AMFI", "CoinGecko", "CAS", "Typed"…
  final String priceSource;

  bool get isPlot =>
      propertyKind == 'Plot' || propertyKind == 'Agricultural land';

  /// A market holding whose purchase cost isn't known (e.g. it came from a
  /// demat CAS, which has balances but no buy prices). It counts in net
  /// worth, but gains and returns leave it out until the cost is filled in.
  bool get costUnknown =>
      type.kind == ValuationKind.market &&
      (units ?? 0) > 0 &&
      (avgCost == null || avgCost! <= 0);

  bool get isRecurring => type == AssetType.recurringDeposit;

  Investment copyWith({
    String? id,
    String? memberId,
    double? currentPrice,
    DateTime? priceDate,
    bool? isClosed,
    bool? form15Submitted,
  }) => Investment.fromMap(id ?? this.id, {
    ...toMap(),
    'memberId': memberId ?? this.memberId,
    'currentPrice': currentPrice ?? this.currentPrice,
    'priceDate': toIsoDateOrNull(priceDate ?? this.priceDate),
    'isClosed': isClosed ?? this.isClosed,
    'form15Submitted': form15Submitted ?? this.form15Submitted,
  });

  Map<String, Object?> toMap() => {
    'memberId': memberId,
    'type': type.name,
    'name': name,
    'institution': institution,
    'reference': reference,
    'notes': notes,
    'startDate': toIsoDateOrNull(startDate),
    'isClosed': isClosed,
    'principal': roundMoneyOrNull(principal),
    'monthlyInstalment': roundMoneyOrNull(monthlyInstalment),
    'ratePct': ratePct,
    'maturityDate': toIsoDateOrNull(maturityDate),
    'compounding': compounding.name,
    'payout': payout.name,
    'tdsApplicable': tdsApplicable,
    'form15Submitted': form15Submitted,
    'units': units,
    'avgCost': avgCost,
    'currentPrice': currentPrice,
    'priceDate': toIsoDateOrNull(priceDate),
    'schemeCode': schemeCode,
    'sipAmount': roundMoneyOrNull(sipAmount),
    'sipDay': sipDay,
    'accountId': accountId,
    'investedAmount': roundMoneyOrNull(investedAmount),
    'currentValue': roundMoneyOrNull(currentValue),
    'dematId': dematId,
    'isin': isin,
    'importId': importId,
    'currency': currency,
    'fxRate': fxRate,
    'pledgedUnits': pledgedUnits,
    'lockedUnits': lockedUnits,
    'sumAssured': roundMoneyOrNull(sumAssured),
    'fmv2018': fmv2018,
    'nominees': [for (final n in nominees) n.toMap()],
    'entries': [for (final e in entries) e.toMap()],
    'rateHistory': [for (final r in rateHistory) r.toMap()],
    'location': location,
    'propertyKind': propertyKind,
    'area': area,
    'purchaseRate': purchaseRate,
    'currentRate': currentRate,
    'priceSource': priceSource,
  };

  factory Investment.fromMap(String id, Map<String, Object?> m) => Investment(
    id: id,
    memberId: (m['memberId'] as String?) ?? '',
    type: AssetType.fromName(m['type'] as String?),
    name: (m['name'] as String?) ?? '',
    institution: (m['institution'] as String?) ?? '',
    reference: (m['reference'] as String?) ?? '',
    notes: (m['notes'] as String?) ?? '',
    startDate: fromIsoDate(m['startDate']),
    isClosed: (m['isClosed'] as bool?) ?? false,
    principal: _d(m['principal']),
    monthlyInstalment: _d(m['monthlyInstalment']),
    ratePct: _d(m['ratePct']),
    maturityDate: fromIsoDate(m['maturityDate']),
    compounding: Compounding.fromName(m['compounding'] as String?),
    payout: Payout.fromName(m['payout'] as String?),
    tdsApplicable: (m['tdsApplicable'] as bool?) ?? false,
    form15Submitted: (m['form15Submitted'] as bool?) ?? false,
    units: _d(m['units']),
    avgCost: _d(m['avgCost']),
    currentPrice: _d(m['currentPrice']),
    priceDate: fromIsoDate(m['priceDate']),
    schemeCode: m['schemeCode'] as String?,
    sipAmount: _d(m['sipAmount']),
    sipDay: (m['sipDay'] as num?)?.toInt(),
    accountId: m['accountId'] as String?,
    investedAmount: _d(m['investedAmount']),
    currentValue: _d(m['currentValue']),
    dematId: (m['dematId'] as String?) ?? '',
    isin: m['isin'] as String?,
    importId: m['importId'] as String?,
    currency: (m['currency'] as String?) ?? 'INR',
    fxRate: _d(m['fxRate']),
    pledgedUnits: _d(m['pledgedUnits']),
    lockedUnits: _d(m['lockedUnits']),
    sumAssured: _d(m['sumAssured']),
    fmv2018: _d(m['fmv2018']),
    nominees: [
      for (final n in (m['nominees'] as List?) ?? const [])
        Nominee.fromMap(Map<String, Object?>.from(n as Map)),
    ],
    entries: [
      for (final e in (m['entries'] as List?) ?? const [])
        LedgerEntry.fromMap(Map<String, Object?>.from(e as Map)),
    ],
    rateHistory: [
      for (final r in (m['rateHistory'] as List?) ?? const [])
        RatePeriod.fromMap(Map<String, Object?>.from(r as Map)),
    ],
    location: (m['location'] as String?) ?? '',
    propertyKind: (m['propertyKind'] as String?) ?? '',
    area: _d(m['area']),
    purchaseRate: _d(m['purchaseRate']),
    currentRate: _d(m['currentRate']),
    priceSource: (m['priceSource'] as String?) ?? '',
  );
}

String? toIsoDateOrNull(DateTime? d) => d == null ? null : toIsoDate(d);

double? _d(Object? v) => v is num ? v.toDouble() : null;

/// Someone who receives a holding if the owner dies.
class Nominee {
  const Nominee({required this.name, this.relation = '', this.sharePct = 100});

  final String name;
  final String relation;

  /// Share of the holding, in %.
  final double sharePct;

  Map<String, Object?> toMap() => {
    'name': name,
    'relation': relation,
    'sharePct': sharePct,
  };

  factory Nominee.fromMap(Map<String, Object?> m) => Nominee(
    name: (m['name'] as String?) ?? '',
    relation: (m['relation'] as String?) ?? '',
    sharePct: _d(m['sharePct']) ?? 100,
  );
}
