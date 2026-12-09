import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/core/dates.dart';
import 'package:invest_tracker/core/money.dart';
import 'package:invest_tracker/data/repository.dart';
import 'package:invest_tracker/logic/capital_gains.dart';
import 'package:invest_tracker/logic/emergency_pdf.dart';
import 'package:invest_tracker/logic/exports.dart';
import 'package:invest_tracker/logic/holding_actions.dart';
import 'package:invest_tracker/logic/interest_report.dart';
import 'package:invest_tracker/logic/planning.dart';
import 'package:invest_tracker/logic/tax_estimate.dart';
import 'package:invest_tracker/logic/upcoming_events.dart';
import 'package:invest_tracker/logic/valuation.dart';
import 'package:invest_tracker/logic/xirr.dart';
import 'package:invest_tracker/models/app_settings.dart';
import 'package:invest_tracker/models/goal.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/member.dart';
import 'package:invest_tracker/models/txn.dart';

Txn tx(
  String inv,
  DateTime d,
  TxnKind k, {
  double units = 0,
  double amount = 0,
  String member = 'm',
}) => Txn(
  id: '$inv-${d.toIso8601String()}-${k.name}-$units',
  investmentId: inv,
  memberId: member,
  date: d,
  kind: k,
  units: units,
  amount: amount,
);

Investment stock({
  String id = 's',
  String name = 'Infosys',
  double units = 100,
  double avg = 100,
  double price = 150,
  DateTime? start,
  AssetType type = AssetType.stock,
}) => Investment(
  id: id,
  memberId: 'm',
  type: type,
  name: name,
  units: units,
  avgCost: avg,
  currentPrice: price,
  startDate: start ?? DateTime(2024, 1, 1),
);

void main() {
  group('XIRR', () {
    test('one year, 10%', () {
      final r = xirr([
        (DateTime(2025, 1, 1), -100),
        (DateTime(2026, 1, 1), 110),
      ]);
      expect(r, closeTo(0.10, 1e-6));
    });

    test('losses and no-solution cases', () {
      expect(
        xirr([(DateTime(2025, 1, 1), -100), (DateTime(2026, 1, 1), 80)]),
        closeTo(-0.2, 1e-6),
      );
      expect(xirr([(DateTime(2025, 1, 1), -100)]), isNull);
      expect(
        xirr([(DateTime(2025, 1, 1), 100), (DateTime(2026, 1, 1), 100)]),
        isNull,
      );
    });

    test('holding with transactions and a dividend', () {
      final inv = stock(units: 10, avg: 100, price: 120);
      final txns = [
        tx('s', DateTime(2025, 1, 1), TxnKind.buy, units: 10, amount: 1000),
        tx('s', DateTime(2025, 7, 1), TxnKind.dividendPayout, amount: 50),
      ];
      final flows = cashFlowsOf(inv, txns, DateTime(2026, 1, 1));
      expect(flows.map((f) => f.$2), [-1000, 50, 1200]);
      expect(holdingXirr(inv, txns, DateTime(2026, 1, 1)), greaterThan(0.2));
    });

    test('FD with quarterly payouts and a portfolio', () {
      final fd = Investment(
        id: 'fd',
        memberId: 'm',
        type: AssetType.fixedDeposit,
        name: 'FD',
        principal: 100000,
        ratePct: 8,
        payout: Payout.quarterly,
        startDate: DateTime(2025, 1, 1),
        maturityDate: DateTime(2027, 1, 1),
      );
      final x = holdingXirr(fd, const [], DateTime(2026, 1, 1));
      expect(x, closeTo(0.0824, 0.002)); // 8% paid quarterly ≈ 8.24% a year
      final all = portfolioXirr([fd, stock()], const [], DateTime(2026, 1, 1));
      expect(all, isNotNull);
    });
  });

  group('Recording transactions', () {
    test('buy, sale, bonus and split update the holding', () async {
      final repo = InMemoryRepository(
        investments: [stock(units: 10, avg: 100)],
      );
      var inv = repo.investments.single;
      inv = await recordTransaction(
        repo,
        inv,
        const [],
        kind: TxnKind.buy,
        date: DateTime(2025, 3, 1),
        units: 10,
        price: 200,
      );
      expect(inv.units, 20);
      expect(inv.avgCost, 150);
      // The hand-typed 10 units became an opening purchase.
      expect(repo.transactions, hasLength(2));
      expect(
        repo.transactions.any((t) => t.description == 'Opening balance'),
        isTrue,
      );

      inv = await recordTransaction(
        repo,
        inv,
        repo.transactions,
        kind: TxnKind.bonus,
        date: DateTime(2025, 4, 1),
        ratio: 1,
      );
      expect(inv.units, 40);
      expect(inv.avgCost, 75);
      inv = await recordTransaction(
        repo,
        inv,
        repo.transactions,
        kind: TxnKind.split,
        date: DateTime(2025, 5, 1),
        ratio: 2,
      );
      expect(inv.units, 80);
      expect(inv.avgCost, 37.5);
      inv = await recordTransaction(
        repo,
        inv,
        repo.transactions,
        kind: TxnKind.sell,
        date: DateTime(2025, 6, 1),
        units: 80,
        price: 60,
      );
      expect(inv.units, 0);
      expect(inv.isClosed, isTrue);
    });
  });

  group('Capital gains', () {
    test('FIFO, long vs short term, bonus lots at zero cost', () {
      final inv = stock();
      final txns = [
        tx('s', DateTime(2024, 1, 1), TxnKind.buy, units: 100, amount: 10000),
        tx('s', DateTime(2024, 9, 1), TxnKind.buy, units: 100, amount: 12000),
        tx('s', DateTime(2025, 1, 10), TxnKind.bonus, units: 200),
        // 150 units: 100 from Jan 2024 (LT) + 50 from Sep 2024 (ST).
        tx(
          's',
          DateTime(2025, 3, 1),
          TxnKind.sell,
          units: -150,
          amount: -15000,
        ),
      ];
      final (realised, lots) = replayLots(inv, txns);
      expect(realised, hasLength(2));
      expect(realised[0].longTerm, isTrue);
      expect(realised[0].gain, closeTo(100 * 100 - 10000, 1e-6));
      expect(realised[1].longTerm, isFalse);
      expect(realised[1].gain, closeTo(50 * 100 - 50 * 120, 1e-6));
      // Left: 50 (Sep 2024 @120) + 200 bonus @0.
      expect(lots.map((l) => (l.units, l.costPerUnit)), [
        (50.0, 120.0),
        (200.0, 0.0),
      ]);
    });

    test('tax treatment by asset', () {
      expect(gainClassOf(stock()), GainClass.equity);
      expect(
        gainClassOf(
          stock(type: AssetType.mutualFund, name: 'HDFC Liquid Fund'),
        ),
        GainClass.debtSlab,
      );
      expect(
        gainClassOf(
          stock(type: AssetType.mutualFund, name: 'ABC Corporate Bond Fund'),
          boughtOn: DateTime(2022, 1, 1),
        ),
        GainClass.other24,
      );
      expect(
        gainClassOf(stock(type: AssetType.gold, name: 'Nippon Gold BeES ETF')),
        GainClass.listed12,
      );
      expect(
        gainClassOf(stock(type: AssetType.crypto, name: 'Bitcoin')),
        GainClass.vda,
      );
      expect(isEquityFund('Parag Parikh Flexi Cap Fund'), isTrue);
      expect(isEquityFund('ICICI Overnight Fund'), isFalse);
      expect(isElss('Mirae Asset ELSS Tax Saver Fund'), isTrue);
    });

    test('grandfathering for equity bought before Feb 2018', () {
      expect(grandfatheredCost(100, 300, 250, DateTime(2017, 5, 1)), 250);
      expect(grandfatheredCost(100, 300, 400, DateTime(2017, 5, 1)), 300);
      expect(grandfatheredCost(100, 300, 400, DateTime(2019, 5, 1)), 100);
    });

    test('set-off and special-rate tax', () {
      final inv = stock();
      final g = GainsSummary(const TaxYear(2025), [
        RealisedGain(
          investment: inv,
          boughtOn: DateTime(2023, 1, 1),
          soldOn: DateTime(2025, 5, 1),
          units: 1,
          cost: 0,
          proceeds: 300000,
          gainClass: GainClass.equity,
          longTerm: true,
        ),
        RealisedGain(
          investment: inv,
          boughtOn: DateTime(2025, 1, 1),
          soldOn: DateTime(2025, 6, 1),
          units: 1,
          cost: 50000,
          proceeds: 0,
          gainClass: GainClass.equity,
          longTerm: false,
        ),
      ]);
      // ST loss 50,000 reduces LTCG to 2,50,000; 12.5% above 1,25,000.
      expect(g.specialRateTax(), closeTo(125000 * 0.125, 1e-6));
      // A brought-forward long-term loss of 1,00,000 reduces it further.
      expect(
        g.specialRateTax(broughtForwardLong: 100000),
        closeTo(25000 * 0.125, 1e-6),
      );
    });

    test(
      'harvesting suggestions use the unused exemption, skip ELSS in lock-in',
      () {
        final today = DateTime(2026, 11, 1);
        final a = stock(
          id: 'a',
          units: 100,
          avg: 1000,
          price: 2000,
          start: DateTime(2023, 1, 1),
        );
        final elss = stock(
          id: 'e',
          type: AssetType.mutualFund,
          name: 'XYZ ELSS Tax Saver Fund',
          units: 100,
          avg: 100,
          price: 300,
          start: DateTime(2025, 1, 1),
        );
        final h = harvestSuggestions(
          investments: [a, elss],
          txns: const [],
          today: today,
          ltcgAlreadyBooked: 25000,
        );
        expect(h.single.investment.id, 'a');
        expect(h.single.gain, closeTo(100000, 1e-6));
        expect(h.single.units, closeTo(100, 1e-6));
      },
    );

    test('tax estimate includes gains', () {
      final inv = stock();
      final txns = [
        tx('s', DateTime(2023, 1, 1), TxnKind.buy, units: 100, amount: 100000),
        tx(
          's',
          DateTime(2025, 6, 1),
          TxnKind.sell,
          units: -100,
          amount: -400000,
        ),
      ];
      const year = TaxYear(2025);
      final e = estimateTax(
        memberId: 'm',
        year: year,
        report: buildInterestReport(
          investments: const [],
          members: const [],
          year: year,
        ),
        statements: const [],
        gains: gainsForYear([inv], txns, year),
      );
      // LTCG 3,00,000 → 12.5% of 1,75,000 = 21,875, + 4% cess.
      expect(e.capitalGainsTax, closeTo(21875, 1e-6));
      expect(e.totalTax, closeTo(21875 * 1.04, 1e-6));
    });
  });

  group('More asset types', () {
    test('foreign stock, loan, cover, gratuity', () {
      final today = DateTime(2026, 11, 1);
      final us = Investment(
        id: 'us',
        memberId: 'm',
        type: AssetType.foreignStock,
        name: 'Apple',
        units: 10,
        avgCost: 15000,
        currentPrice: 200,
        currency: 'USD',
        fxRate: 85,
      );
      expect(valuationOf(us, today).current, 170000);
      expect(valuationOf(us, today).invested, 150000);
      const loan = Investment(
        id: 'l',
        memberId: 'm',
        type: AssetType.loan,
        name: 'Home loan',
        principal: 3000000,
        currentValue: 2000000,
      );
      const cover = Investment(
        id: 'c',
        memberId: 'm',
        type: AssetType.protection,
        name: 'Term plan',
        sumAssured: 10000000,
      );
      final items = [us, loan, cover];
      expect(totalValuation(items, today).current, 170000);
      expect(liabilitiesTotal(items, today), 2000000);
      expect(netWorth(items, today), 170000 - 2000000);
      final g = Investment(
        id: 'g',
        memberId: 'm',
        type: AssetType.gratuity,
        name: 'Gratuity',
        monthlyInstalment: 52000,
        startDate: DateTime(2016, 4, 1), // 10 yr 7 mo → 11 years
      );
      expect(gratuityEstimate(g, today), closeTo(52000 * 15 / 26 * 11, 1e-6));
      expect(
        Investment.fromMap('x', {
          ...us.toMap(),
          'nominees': [const Nominee(name: 'Asha', sharePct: 60).toMap()],
        }).nominees.single.sharePct,
        60,
      );
    });

    test('EMI and premium reminders', () {
      final events = upcomingEvents(
        [
          const Investment(
            id: 'l',
            memberId: 'm',
            type: AssetType.loan,
            name: 'Car loan',
            monthlyInstalment: 15000,
            sipDay: 5,
            currentValue: 300000,
          ),
          Investment(
            id: 'c',
            memberId: 'm',
            type: AssetType.protection,
            name: 'Health cover',
            investedAmount: 25000,
            maturityDate: DateTime(2026, 12, 20),
          ),
        ],
        DateTime(2026, 11, 17),
        includeTaxDates: false,
      );
      expect(events.map((e) => e.title), [
        'EMI · Car loan',
        'Premium due · Health cover',
      ]);
      expect(events.first.date, DateTime(2026, 12, 5));
    });

    test('income by month', () {
      final fd = Investment(
        id: 'fd',
        memberId: 'm',
        type: AssetType.fixedDeposit,
        name: 'FD',
        principal: 120000,
        ratePct: 10,
        payout: Payout.monthly,
        startDate: DateTime(2026, 3, 15),
        maturityDate: DateTime(2028, 3, 15),
      );
      final months = incomeByMonth(
        [fd, stock()],
        [tx('s', DateTime(2026, 5, 20), TxnKind.dividendPayout, amount: 500)],
        const TaxYear(2026).start,
        const TaxYear(2026).end,
      );
      expect(months, hasLength(12));
      expect(months.first.interest, closeTo(1000, 1e-6));
      expect(months[1].dividends, 500);
    });
  });

  group('Planning', () {
    test('allocation, drift, liquidity, concentration', () {
      final today = DateTime(2026, 11, 1);
      final items = [
        stock(units: 100, avg: 100, price: 600),
        Investment(
          id: 'fd',
          memberId: 'm',
          type: AssetType.fixedDeposit,
          name: 'FD',
          principal: 40000,
          ratePct: 0,
          startDate: DateTime(2026, 1, 1),
          maturityDate: DateTime(2027, 1, 1),
        ),
        stock(id: 'p', units: 100, avg: 0.5, price: 600).copyWith(id: 'p'),
      ];
      final alloc = allocationByClass(items.take(2), today);
      expect(alloc.first, (AssetClass.equity, 60000.0));
      final drift = allocationDrift(items.take(2), {
        AssetClass.equity: 50,
        AssetClass.debt: 50,
      }, today);
      final eq = drift.firstWhere((d) => d.$1 == AssetClass.equity);
      expect(eq.$2, closeTo(60, 1e-9));
      expect(eq.$4, closeTo(-10000, 1e-6));
      final pledged = Investment.fromMap('s', {
        ...stock().toMap(),
        'pledgedUnits': 40.0,
      });
      final b = liquidityBuckets([pledged], today);
      expect(b[Liquidity.week], closeTo(60 * 150, 1e-6));
      expect(b[Liquidity.locked], closeTo(40 * 150, 1e-6));
      final (top, _) = concentration(items.take(2), today);
      expect(top.first.$2, closeTo(60, 1e-9));
    });

    test('SIP maths, goals, retirement, prepay', () {
      expect(sipFutureValue(1000, 0, 12), 12000);
      final need = sipNeeded(sipFutureValue(5000, 12, 120), 12, 120);
      expect(need, closeTo(5000, 1e-6));
      final p = goalProgress(
        Goal(
          name: 'House',
          targetAmount: 1000000,
          targetDate: DateTime(2031, 11, 1),
          linkedIds: const ['s'],
        ),
        [stock(units: 100, avg: 100, price: 2000)],
        const AppSettings(inflationPct: 6, equityReturnPct: 12),
        DateTime(2026, 11, 1),
      );
      expect(p.saved, 200000);
      expect(p.months, 60);
      expect(p.targetThen, closeTo(1000000 * 1.3382255776, 1));
      expect(p.onTrack, isFalse);
      expect(p.sipNeeded, greaterThan(0));
      final (corpus, sip) = retirementPlan(
        age: 35,
        retireAge: 60,
        lifeAge: 85,
        monthlyExpenseToday: 50000,
        savedToday: 0,
        inflationPct: 6,
        preReturnPct: 11,
        postReturnPct: 7,
      );
      expect(corpus, greaterThan(5e7));
      expect(sip, greaterThan(0));
      final (saved, gained) = prepayVsInvest(
        amount: 100000,
        loanRatePct: 9,
        investReturnPct: 12,
        years: 10,
      );
      expect(saved, closeTo(136736, 1));
      expect(gained, greaterThan(saved));
    });
  });

  group('Records and privacy', () {
    test('exports, PDF, settings and goal round-trips, masking', () {
      final members = {'m': const Member(id: 'm', name: 'Ravi, "Jr"')};
      final csv = holdingsCsv([stock()], members, DateTime(2026, 11, 1));
      expect(csv.split('\n').first, startsWith('Member,Type,Name'));
      expect(csv, contains('"Ravi, ""Jr"""'));
      final pdf = buildEmergencyPdf(
        members: members.values.toList(),
        investments: [stock()],
        today: DateTime(2026, 11, 1),
        password: 'family',
      );
      expect(pdf.length, greaterThan(500));
      final s = AppSettings(
        targetAllocation: const {AssetClass.equity: 60},
        carriedLosses: const {'m': CarriedLoss(shortTerm: 10, longTerm: 20)},
        remindersOn: true,
      );
      expect(AppSettings.fromMap(s.toMap()).toMap(), s.toMap());
      final g = Goal(
        name: 'X',
        targetAmount: 5,
        targetDate: DateTime(2030),
        linkedIds: const ['a'],
      );
      expect(Goal.fromMap('', g.toMap()).toMap(), g.toMap());
      MoneyMask.hidden = true;
      expect(formatInr(1234), '₹ ••••');
      expect(formatPct(12.3), '12.3%');
      MoneyMask.hidden = false;
      expect(formatInr(1234), '₹1,234');
    });
  });
}
