import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/core/dates.dart';
import 'package:invest_tracker/logic/form26as_parser.dart';
import 'package:invest_tracker/logic/interest_report.dart';
import 'package:invest_tracker/logic/pension_math.dart';
import 'package:invest_tracker/logic/tax_estimate.dart';
import 'package:invest_tracker/logic/upcoming_events.dart';
import 'package:invest_tracker/logic/valuation.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/member.dart';

import 'support/form26as_fixture.dart';

Investment pension({
  Payout payout = Payout.monthly,
  DateTime? end,
  String memberId = 'm',
}) => Investment(
  id: 'p1',
  memberId: memberId,
  type: AssetType.pension,
  name: 'Jeevan Akshay VII',
  institution: 'LIC',
  principal: 1000000,
  ratePct: 7.5,
  payout: payout,
  startDate: DateTime(2025, 1, 15),
  maturityDate: end,
);

void main() {
  group('Pension maths', () {
    test('payout per frequency', () {
      expect(PensionMath.perPayout(1000000, 7.5, Payout.monthly), 6250);
      expect(PensionMath.perPayout(1000000, 7.5, Payout.quarterly), 18750);
      expect(PensionMath.perPayout(1000000, 7.5, Payout.halfYearly), 37500);
      expect(PensionMath.perPayout(1000000, 7.5, Payout.yearly), 75000);
    });

    test('more frequent payouts are worth more if reinvested', () {
      final c = PensionMath.compare(1000000, 7.5);
      expect(c.map((o) => o.frequency), Payout.pensionChoices);
      expect(c.every((o) => o.perYear == 75000), isTrue);
      expect(c[0].effectiveYearlyPct, closeTo(7.763, 0.001)); // monthly
      expect(c[1].effectiveYearlyPct, closeTo(7.713, 0.001)); // quarterly
      expect(c[2].effectiveYearlyPct, closeTo(7.641, 0.001)); // half-yearly
      expect(c[3].effectiveYearlyPct, closeTo(7.5, 0.0001)); // yearly
    });

    test('payout dates, received amounts and the end date', () {
      final p = pension(end: DateTime(2025, 6, 15));
      expect(PensionMath.payoutDates(p, DateTime(2025), DateTime(2026)), [
        DateTime(2025, 2, 15),
        DateTime(2025, 3, 15),
        DateTime(2025, 4, 15),
        DateTime(2025, 5, 15),
        DateTime(2025, 6, 15),
      ]);
      expect(PensionMath.receivedUntil(p, DateTime(2025, 4, 15)), 3 * 6250);
      expect(PensionMath.payoutsUntil(p, DateTime(2025, 4, 14)), 2);
      // Tax year 2025-26 counts April to June only.
      expect(
        PensionMath.receivedBetween(
          p,
          const TaxYear(2025).start,
          const TaxYear(2025).end,
        ),
        3 * 6250,
      );
      expect(PensionMath.paybackYears(p), closeTo(13.33, 0.01));
    });

    test('quarterly pension in a tax year', () {
      final p = pension(payout: Payout.quarterly);
      // 15 Apr, 15 Jul, 15 Oct 2025, 15 Jan 2026.
      expect(
        PensionMath.receivedBetween(
          p,
          const TaxYear(2025).start,
          const TaxYear(2025).end,
        ),
        4 * 18750,
      );
    });

    test('valued at the purchase price; pension is not bank interest', () {
      final p = pension();
      final v = valuationOf(p, DateTime(2026, 1, 1));
      expect(v.current, 1000000);
      final report = buildInterestReport(
        investments: [p],
        members: const [Member(id: 'm', name: 'A')],
        year: const TaxYear(2025),
      );
      expect(report.payers, isEmpty);
      expect(report.pensionTotal, 12 * 6250);
      expect(report.pensionOf('m'), 12 * 6250);
    });

    test('calendar shows pension payouts', () {
      final events = upcomingEvents(
        [pension()],
        DateTime(2026, 11, 17),
        includeTaxDates: false,
      );
      final e = events.firstWhere((e) => e.kind == EventKind.payout);
      expect(e.title, 'Pension · Jeevan Akshay VII');
      expect(e.date, DateTime(2026, 12, 15));
      expect(e.amount, 6250);
    });
  });

  group('Tax estimate', () {
    test('new-regime slabs, rebate and marginal relief', () {
      expect(newRegimeSlabTax(400000), 0);
      expect(newRegimeSlabTax(1200000), 60000);
      expect(newRegimeSlabTax(1600000), 120000);
      expect(newRegimeSlabTax(2400000), 300000);
      expect(newRegimeSlabTax(3000000), 480000);
      // Up to ₹12 lakh: no tax.
      expect(newRegimeRebate(1200000, 60000), 60000);
      // Just above: tax can't exceed the income above ₹12 lakh.
      final tax = newRegimeSlabTax(1210000);
      expect(tax, 61500);
      expect(tax - newRegimeRebate(1210000, tax), 10000);
      expect(newRegimeRebate(1600000, 120000), 0);
    });

    test('from Form 26AS plus a pension in the app', () {
      final st = readForm26as(
        buildForm26asFixturePdf(),
        password: form26asFixturePassword,
      ).toStatement('m');
      const year = TaxYear(2025);
      final report = buildInterestReport(
        investments: [pension()],
        members: const [Member(id: 'm', name: 'A')],
        year: year,
      );
      final e = estimateTax(
        memberId: 'm',
        year: year,
        report: report,
        statements: [st],
      );
      expect(e.income.map((l) => (l.label, l.amount)), [
        ('Salary', 1440000),
        ('Interest', 50000), // SBI 30,000 + Canara (15G) 20,000
        ('Pension / annuity', 75000),
      ]);
      expect(e.income[1].source, 'Form 26AS');
      expect(e.standardDeduction, 75000);
      expect(e.taxableIncome, 1490000);
      expect(e.taxBeforeRebate, 103500);
      expect(e.rebate, 0);
      expect(e.cess, closeTo(4140, 0.01));
      expect(e.tdsCredit, 96000 + 3000 + 3000);
      expect(e.tcsCredit, 25000);
      expect(e.taxPaid, 15000);
      expect(e.balance, closeTo(107640 - 142000, 0.01));
      expect(e.advanceTaxNeeded, isFalse);
      // Cash-withdrawal TDS is a credit, but the withdrawal isn't income.
      expect(e.notCounted.single.amount, 30000);
    });

    test('only app data: interest under ₹12 lakh owes nothing', () {
      final e = estimateTax(
        memberId: 'm',
        year: const TaxYear(2025),
        report: buildInterestReport(
          investments: [pension()],
          members: const [Member(id: 'm', name: 'A')],
          year: const TaxYear(2025),
        ),
        statements: const [],
      );
      expect(e.totalTax, 0);
      expect(e.balance, 0);
      expect(e.creditSource, '');
    });
  });
}
