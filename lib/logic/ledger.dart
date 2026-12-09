import 'dart:math' as math;

import '../core/dates.dart';
import '../core/money.dart';
import '../models/investment.dart';
import '../models/ledger_entry.dart';

/// Holdings whose value can come from dated entries.
bool supportsLedger(AssetType t) =>
    t == AssetType.ppf ||
    t == AssetType.epf ||
    t == AssetType.insurance ||
    t == AssetType.other;

/// Interest-bearing passbooks (PPF, EPF).
bool earnsLedgerInterest(AssetType t) =>
    t == AssetType.ppf || t == AssetType.epf;

/// The holding's value comes from its entries.
bool usesLedger(Investment inv) =>
    supportsLedger(inv.type) && inv.entries.isNotEmpty;

/// Entries sorted by date (stable for same-day entries).
List<LedgerEntry> sortedEntries(Investment inv) {
  final list = [...inv.entries];
  final index = {for (final (i, e) in inv.entries.indexed) e.id: i};
  list.sort((a, b) {
    final d = a.date.compareTo(b.date);
    return d != 0 ? d : (index[a.id] ?? 0).compareTo(index[b.id] ?? 0);
  });
  return list;
}

/// Interest rate (% a year) in force on [date].
double rateOn(Investment inv, DateTime date) {
  final periods = [...inv.rateHistory]
    ..sort((a, b) => a.from.compareTo(b.from));
  var rate = inv.ratePct ?? 0;
  for (final p in periods) {
    if (!p.from.isAfter(date)) rate = p.ratePct;
  }
  return rate;
}

/// Months between interest credits for a passbook: the user's choice, or
/// yearly (credited on 31 March), which is how PPF and EPF actually work.
int creditMonths(Investment inv) => switch (inv.compounding) {
  Compounding.monthly => 1,
  Compounding.quarterly => 3,
  Compounding.halfYearly => 6,
  _ => 12,
};

/// Whether interest is credited at the end of [month] (1–12), with periods
/// aligned to the tax year (Apr–Mar): quarterly → Jun/Sep/Dec/Mar.
bool _isCreditMonth(int month, int every) {
  final fyMonth = (month + 8) % 12 + 1; // April = 1 … March = 12
  return fyMonth % every == 0;
}

/// One line of a worked-out passbook.
class StatementLine {
  const StatementLine(
    this.date,
    this.label,
    this.amount,
    this.balance, {
    this.estimated = false,
  });

  final DateTime date;
  final String label;

  /// Signed: + in, − out.
  final double amount;
  final double balance;

  /// Interest the app calculated (not from the passbook).
  final bool estimated;
}

/// A PPF / EPF passbook worked out to a date.
class SavingsLedger {
  SavingsLedger({
    required this.asOf,
    required this.deposited,
    required this.withdrawn,
    required this.interestCredited,
    required this.accrued,
    required this.lines,
    required this.checks,
  });

  final DateTime asOf;
  final double deposited;
  final double withdrawn;

  /// Interest added to the balance so far (passbook + app estimates).
  final double interestCredited;

  /// Interest earned since the last credit, added on the next credit date.
  final double accrued;
  final List<StatementLine> lines;

  /// Passbook balances entered by the user vs the app's balance that day:
  /// (entry, app balance, difference).
  final List<(LedgerEntry, double, double)> checks;

  /// Balance as the passbook would show it (credited interest only).
  double get balance => roundMoney(deposited - withdrawn + interestCredited);

  /// Balance including interest earned but not yet credited.
  double get value => roundMoney(balance + accrued);

  double get netContributed => roundMoney(deposited - withdrawn);
}

/// Works out a PPF / EPF passbook up to and including [asOf].
///
/// Interest is worked out month by month at the rate in force:
/// - PPF: on the lowest balance between the 5th and the end of the month
///   (money in after the 5th earns from the next month);
/// - EPF: on the balance at the start of the month.
/// It is credited at the end of each credit period ([creditMonths]); interest
/// "credited" entries from the passbook replace the estimate for their tax
/// year, so real figures always win.
SavingsLedger savingsLedger(Investment inv, DateTime asOf) {
  final day = dateOnly(asOf);
  final entries = sortedEntries(inv)
      .where((e) => !e.date.isAfter(day))
      .toList();
  var deposited = 0.0, withdrawn = 0.0, credited = 0.0, accrued = 0.0;
  final lines = <StatementLine>[];
  final checks = <(LedgerEntry, double, double)>[];
  if (entries.isEmpty) {
    return SavingsLedger(
      asOf: day,
      deposited: 0,
      withdrawn: 0,
      interestCredited: 0,
      accrued: 0,
      lines: const [],
      checks: const [],
    );
  }
  final actualYears = {
    for (final e in inv.entries)
      if (e.kind == EntryKind.interest) TaxYear.of(e.date).startYear,
  };
  final isPpf = inv.type == AssetType.ppf;
  final every = creditMonths(inv);
  double bal() => deposited - withdrawn + credited;

  void apply(LedgerEntry e) {
    switch (e.kind) {
      case EntryKind.deposit || EntryKind.premium || EntryKind.lent:
        deposited += e.amount;
        lines.add(
          StatementLine(
            e.date,
            e.note.isEmpty ? e.kind.label : e.note,
            e.amount,
            bal(),
          ),
        );
      case EntryKind.withdrawal || EntryKind.repaid:
        withdrawn += e.amount;
        lines.add(
          StatementLine(
            e.date,
            e.note.isEmpty ? e.kind.label : e.note,
            -e.amount,
            bal(),
          ),
        );
      case EntryKind.interest:
        credited += e.amount;
        lines.add(StatementLine(e.date, 'Interest credited', e.amount, bal()));
      case EntryKind.balanceCheck:
        // Compare after everything dated that day (handled below).
        break;
    }
  }

  var i = 0;
  var month = DateTime(entries.first.date.year, entries.first.date.month);
  while (!month.isAfter(day)) {
    final monthEnd = DateTime(month.year, month.month + 1, 0);
    final day5 = DateTime(month.year, month.month, 5);
    final opening = bal();
    double? byDay5;
    var lowest = double.infinity;
    while (i < entries.length && !entries[i].date.isAfter(monthEnd)) {
      final e = entries[i];
      if (byDay5 == null && e.date.isAfter(day5)) {
        byDay5 = bal();
        lowest = byDay5;
      }
      apply(e);
      if (e.kind == EntryKind.balanceCheck) {
        // A passbook balance is checked against everything up to it.
        checks.add((e, roundMoney(bal()), roundMoney(e.amount - bal())));
        lines.add(
          StatementLine(
            e.date,
            'Passbook says ${formatInr(e.amount)}',
            0,
            bal(),
          ),
        );
      }
      if (e.date.isAfter(day5)) lowest = math.min(lowest, bal());
      i++;
    }
    if (monthEnd.isAfter(day)) break; // this month isn't over yet
    byDay5 ??= bal();
    // PPF: lowest balance from the 5th to the month end. EPF: opening balance.
    final base = isPpf ? math.min(byDay5, lowest) : opening;
    final fy = TaxYear.of(month).startYear;
    if (actualYears.contains(fy)) {
      accrued = 0; // the passbook's own interest is used for this year
    } else {
      accrued += math.max(0.0, base) * rateOn(inv, month) / 100 / 12;
      if (_isCreditMonth(month.month, every)) {
        final amount = roundMoney(accrued);
        accrued = 0;
        if (amount > 0) {
          credited += amount;
          lines.add(
            StatementLine(
              monthEnd,
              'Interest (estimated)',
              amount,
              bal(),
              estimated: true,
            ),
          );
        }
      }
    }
    month = DateTime(month.year, month.month + 1);
  }
  return SavingsLedger(
    asOf: day,
    deposited: roundMoney(deposited),
    withdrawn: roundMoney(withdrawn),
    interestCredited: roundMoney(credited),
    accrued: roundMoney(accrued),
    lines: lines,
    checks: checks,
  );
}

/// Interest earned by a PPF / EPF passbook in [from, to) (credited or
/// accrued) — what is counted for a tax year.
double ledgerInterestBetween(Investment inv, DateTime from, DateTime to) {
  final end = savingsLedger(inv, to.subtract(const Duration(days: 1)));
  final start = savingsLedger(inv, from.subtract(const Duration(days: 1)));
  final earned =
      (end.interestCredited + end.accrued) -
      (start.interestCredited + start.accrued);
  return earned < 0 ? 0 : roundMoney(earned);
}

/// Cash kept aside and money lent to people ("Others").
class CashLedger {
  CashLedger(this.cash, this.outstanding, this.lines);

  /// Cash in hand: added − taken out.
  final double cash;

  /// Still owed to you, by person.
  final Map<String, double> outstanding;
  final List<StatementLine> lines;

  double get lentOut => outstanding.values.fold(0.0, (s, v) => s + v);
  double get total => roundMoney(cash + lentOut);
}

CashLedger cashLedger(Investment inv, DateTime asOf) {
  var cash = 0.0;
  final owed = <String, double>{};
  final lines = <StatementLine>[];
  for (final e in sortedEntries(inv).where((e) => !e.date.isAfter(asOf))) {
    final who = e.party.trim().isEmpty ? 'Someone' : e.party.trim();
    switch (e.kind) {
      case EntryKind.deposit || EntryKind.interest || EntryKind.premium:
        cash += e.amount;
      case EntryKind.withdrawal:
        cash -= e.amount;
      case EntryKind.lent:
        owed[who] = (owed[who] ?? 0) + e.amount;
      case EntryKind.repaid:
        owed[who] = (owed[who] ?? 0) - e.amount;
      case EntryKind.balanceCheck:
        break;
    }
    final total = cash + owed.values.fold(0.0, (s, v) => s + v);
    lines.add(
      StatementLine(
        e.date,
        [
          e.kind.label,
          if (e.kind == EntryKind.lent || e.kind == EntryKind.repaid) who,
          if (e.note.isNotEmpty) e.note,
        ].join(' · '),
        e.kind.sign * e.amount,
        total,
      ),
    );
  }
  owed.removeWhere((_, v) => v.abs() < 0.005);
  return CashLedger(roundMoney(cash), {
    for (final e in owed.entries) e.key: roundMoney(e.value),
  }, lines);
}

/// Insurance premiums paid.
class PremiumLog {
  PremiumLog(this.payments);

  final List<LedgerEntry> payments;

  double get total => payments.fold(0.0, (s, e) => s + e.amount);
  DateTime? get last => payments.isEmpty ? null : payments.last.date;
  double paidBetween(DateTime from, DateTime to) => payments
      .where((e) => !e.date.isBefore(from) && e.date.isBefore(to))
      .fold(0.0, (s, e) => s + e.amount);
}

PremiumLog premiumLog(Investment inv) => PremiumLog(
  sortedEntries(inv).where((e) => e.kind == EntryKind.premium).toList(),
);

/// Next premium due: the last payment plus the premium frequency
/// ([Investment.payout]: monthly … yearly; yearly when not set).
DateTime? nextPremiumDue(Investment inv, DateTime today) {
  final last = premiumLog(inv).last;
  if (last == null) return null;
  final months = inv.payout.months == 0 ? 12 : inv.payout.months;
  var d = addMonths(last, months);
  while (d.isBefore(dateOnly(today))) {
    d = addMonths(d, months);
  }
  final end = inv.maturityDate;
  if (end != null && d.isAfter(end)) return null;
  return d;
}

/// (invested, value) of a holding kept as a passbook, on [today].
(double, double) ledgerValuation(Investment inv, DateTime today) {
  switch (inv.type) {
    case AssetType.ppf || AssetType.epf:
      final l = savingsLedger(inv, today);
      return (l.netContributed, l.value);
    case AssetType.other:
      final c = cashLedger(inv, today);
      return (c.total, c.total);
    case AssetType.insurance:
      final paid = roundMoney(premiumLog(inv).total);
      return (paid, inv.currentValue ?? paid);
    default:
      return (inv.investedAmount ?? 0, inv.currentValue ?? 0);
  }
}

/// Monthly entries from [from] to [to] on [day] of the month (EPF / PPF
/// contributions). Ids are made from the date so re-adding is harmless.
List<LedgerEntry> monthlyEntries({
  required double amount,
  required int day,
  required DateTime from,
  required DateTime to,
  String note = 'Monthly contribution',
}) {
  final out = <LedgerEntry>[];
  var m = DateTime(from.year, from.month);
  while (!m.isAfter(to)) {
    final last = DateTime(m.year, m.month + 1, 0).day;
    final d = DateTime(m.year, m.month, day > last ? last : day);
    if (!d.isBefore(dateOnly(from)) && !d.isAfter(to)) {
      out.add(
        LedgerEntry(
          id: 'm${toIsoDate(d)}',
          date: d,
          kind: EntryKind.deposit,
          amount: amount,
          note: note,
        ),
      );
    }
    m = DateTime(m.year, m.month + 1);
  }
  return out;
}
