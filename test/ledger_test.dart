import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/core/dates.dart';
import 'package:invest_tracker/logic/interest_report.dart';
import 'package:invest_tracker/logic/ledger.dart';
import 'package:invest_tracker/logic/valuation.dart';
import 'package:invest_tracker/logic/xirr.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/ledger_entry.dart';

LedgerEntry e(
  String id,
  DateTime d,
  EntryKind k,
  double a, {
  String party = '',
}) => LedgerEntry(id: id, date: d, kind: k, amount: a, party: party);

Investment ppf(
  List<LedgerEntry> entries, {
  Compounding c = Compounding.yearly,
  double rate = 7.1,
}) => Investment(
  id: 'p',
  memberId: 'm',
  type: AssetType.ppf,
  name: 'PPF',
  ratePct: rate,
  compounding: c,
  entries: entries,
);

void main() {
  group('PPF', () {
    test('deposit by the 5th earns the full year, credited 31 March', () {
      final inv = ppf([
        e('a', DateTime(2025, 4, 3), EntryKind.deposit, 150000),
      ]);
      final l = savingsLedger(inv, DateTime(2026, 3, 31));
      expect(l.interestCredited, 10650); // 1,50,000 × 7.1%
      expect(l.balance, 160650);
      expect(l.accrued, 0);
      // The day before, the interest is earned but not credited yet.
      final before = savingsLedger(inv, DateTime(2026, 3, 30));
      expect(before.interestCredited, 0);
      expect(before.accrued, closeTo(150000 * 0.071 * 11 / 12, 0.01));
    });

    test('a deposit after the 5th misses that month', () {
      final inv = ppf([
        e('a', DateTime(2025, 4, 10), EntryKind.deposit, 150000),
      ]);
      final l = savingsLedger(inv, DateTime(2026, 3, 31));
      expect(l.interestCredited, 9762.5); // 11 months
    });

    test('a withdrawal mid-month lowers that month\'s base', () {
      final inv = ppf([
        e('a', DateTime(2025, 4, 1), EntryKind.deposit, 120000),
        e('b', DateTime(2025, 4, 20), EntryKind.withdrawal, 60000),
      ]);
      final l = savingsLedger(inv, DateTime(2026, 3, 31));
      expect(l.interestCredited, closeTo(60000 * 0.071, 0.01));
    });

    test(
      'quarterly credit compounds; passbook interest replaces the estimate',
      () {
        final yearly = savingsLedger(
          ppf([e('a', DateTime(2025, 4, 1), EntryKind.deposit, 100000)]),
          DateTime(2026, 3, 31),
        );
        final quarterly = savingsLedger(
          ppf([
            e('a', DateTime(2025, 4, 1), EntryKind.deposit, 100000),
          ], c: Compounding.quarterly),
          DateTime(2026, 3, 31),
        );
        expect(quarterly.balance, greaterThan(yearly.balance));
        expect(quarterly.lines.where((l) => l.estimated), hasLength(4));

        final actual = savingsLedger(
          ppf([
            e('a', DateTime(2025, 4, 1), EntryKind.deposit, 100000),
            e('i', DateTime(2026, 3, 31), EntryKind.interest, 7099),
          ]),
          DateTime(2026, 3, 31),
        );
        expect(actual.interestCredited, 7099);
        expect(actual.lines.any((l) => l.estimated), isFalse);
      },
    );

    test('rate history and passbook checks', () {
      final inv = Investment(
        id: 'p',
        memberId: 'm',
        type: AssetType.ppf,
        name: 'PPF',
        ratePct: 8.0,
        compounding: Compounding.yearly,
        rateHistory: [RatePeriod(DateTime(2025, 10, 1), 7.0)],
        entries: [
          e('a', DateTime(2025, 4, 1), EntryKind.deposit, 120000),
          e('c', DateTime(2026, 4, 2), EntryKind.balanceCheck, 129000),
        ],
      );
      final l = savingsLedger(inv, DateTime(2026, 4, 30));
      // 6 months at 8% + 6 months at 7% on 1,20,000 = 4,800 + 4,200.
      expect(l.interestCredited, closeTo(9000, 0.01));
      expect(l.checks.single.$2, 129000);
      expect(l.checks.single.$3, 0);
    });

    test('balance as on any date, value, tax-free interest, XIRR', () {
      final inv = ppf([
        e('a', DateTime(2024, 4, 1), EntryKind.deposit, 150000),
        e('b', DateTime(2025, 4, 1), EntryKind.deposit, 150000),
      ]);
      final v = valuationOf(inv, DateTime(2026, 3, 31));
      expect(v.invested, 300000);
      final y1 = 150000 * 0.071;
      final y2 = (150000 + y1 + 150000) * 0.071;
      expect(v.current, closeTo(300000 + y1 + y2, 0.02));
      final report = buildInterestReport(
        investments: [inv],
        members: const [],
        year: const TaxYear(2025),
      );
      expect(report.taxFreeTotal, closeTo(y2, 0.02));
      expect(
        holdingXirr(inv, const [], DateTime(2026, 3, 31)),
        closeTo(0.071, 0.002),
      );
    });
  });

  test('EPF: interest on the opening balance each month', () {
    final inv = Investment(
      id: 'e',
      memberId: 'm',
      type: AssetType.epf,
      name: 'EPF',
      ratePct: 8.25,
      compounding: Compounding.yearly,
      entries: monthlyEntries(
        amount: 10000,
        day: 15,
        from: DateTime(2025, 4, 1),
        to: DateTime(2026, 3, 31),
      ),
    );
    expect(inv.entries, hasLength(12));
    final l = savingsLedger(inv, DateTime(2026, 3, 31));
    // Opening balances 0, 10k, 20k … 1.1 L → 6.6 L month-balances × 8.25% / 12.
    expect(l.interestCredited, closeTo(660000 * 0.0825 / 12, 0.01));
    expect(l.deposited, 120000);
  });

  test('Others: cash and money lent, by person', () {
    final inv = Investment(
      id: 'o',
      memberId: 'm',
      type: AssetType.other,
      name: 'Cash & lent',
      entries: [
        e('1', DateTime(2026, 1, 1), EntryKind.deposit, 50000),
        e('2', DateTime(2026, 2, 1), EntryKind.lent, 20000, party: 'Suresh'),
        e('3', DateTime(2026, 3, 1), EntryKind.repaid, 5000, party: 'Suresh'),
        e('4', DateTime(2026, 3, 5), EntryKind.withdrawal, 10000),
      ],
    );
    final c = cashLedger(inv, DateTime(2026, 4, 1));
    expect(c.cash, 40000);
    expect(c.outstanding, {'Suresh': 15000});
    expect(valuationOf(inv, DateTime(2026, 4, 1)).current, 55000);
  });

  test('Insurance: premiums paid and next due date', () {
    final inv = Investment(
      id: 'i',
      memberId: 'm',
      type: AssetType.insurance,
      name: 'LIC Jeevan Anand',
      payout: Payout.yearly,
      entries: [
        e('1', DateTime(2024, 6, 10), EntryKind.premium, 24000),
        e('2', DateTime(2025, 6, 10), EntryKind.premium, 24000),
      ],
    );
    expect(premiumLog(inv).total, 48000);
    expect(nextPremiumDue(inv, DateTime(2026, 1, 1)), DateTime(2026, 6, 10));
    expect(valuationOf(inv, DateTime(2026, 1, 1)).invested, 48000);
  });

  test('plot valued from area × rate per sq ft', () {
    const plot = Investment(
      id: 'r',
      memberId: 'm',
      type: AssetType.realEstate,
      name: 'Plot, Mysuru',
      propertyKind: 'Plot',
      area: 1200,
      purchaseRate: 2500,
      currentRate: 4000,
    );
    final v = valuationOf(plot, DateTime(2026, 1, 1));
    expect(v.invested, 3000000);
    expect(v.current, 4800000);
  });
}
