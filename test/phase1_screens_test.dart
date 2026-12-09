import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/app.dart';
import 'package:invest_tracker/data/providers.dart';
import 'package:invest_tracker/data/repository.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/ledger_entry.dart';
import 'package:invest_tracker/models/member.dart';
import 'package:invest_tracker/models/txn.dart';
import 'package:invest_tracker/ui/home_shell.dart';
import 'package:invest_tracker/ui/investment_detail_screen.dart';
import 'package:invest_tracker/ui/investment_form_screen.dart';
import 'package:invest_tracker/ui/reconcile_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _self = Member(id: 'self', name: 'Ravi', relation: 'Self', isSelf: true);

Widget _app(InMemoryRepository repo, Widget home) => ProviderScope(
  overrides: [
    repositoryProvider.overrideWithValue(repo),
    currentUserProvider.overrideWithValue(null),
    todayProvider.overrideWithValue(DateTime(2026, 11, 17)),
  ],
  child: InvestTrackerApp(home: home),
);

Future<void> _open(
  WidgetTester tester,
  InMemoryRepository repo,
  Widget screen,
) async {
  await tester.pumpWidget(
    _app(
      repo,
      Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  Navigator.of(ctx)
                      .push(MaterialPageRoute(builder: (_) => screen)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

LedgerEntry _e(
  String id,
  DateTime d,
  EntryKind k,
  double a, {
  String party = '',
}) => LedgerEntry(id: id, date: d, kind: k, amount: a, party: party);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('PPF passbook: entries, interest, passbook check, add entry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 2400));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: [
        Investment(
          id: 'ppf',
          memberId: 'self',
          type: AssetType.ppf,
          name: 'PPF – SBI',
          ratePct: 7.1,
          compounding: Compounding.yearly,
          entries: [
            _e('a', DateTime(2025, 4, 3), EntryKind.deposit, 150000),
            _e('c', DateTime(2026, 4, 1), EntryKind.balanceCheck, 160650),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 'ppf')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Passbook'), findsOneWidget);
    expect(find.text('Balance today'), findsOneWidget);
    expect(find.text('₹1,60,650'), findsWidgets);
    expect(find.textContaining('matches your passbook'), findsOneWidget);
    expect(
      find.textContaining('Worked out from 1 dated entry'),
      findsOneWidget,
    );

    await tester.tap(find.text('Add').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '50000');
    await tester.tap(find.text('Save entry'));
    await tester.pumpAndSettle();
    final ppf = repo.investments.single;
    expect(ppf.entries, hasLength(3));
    expect(ppf.entries.last.kind, EntryKind.deposit);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Others: money lent to a person', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 2000));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: [
        Investment(
          id: 'o',
          memberId: 'self',
          type: AssetType.other,
          name: 'Cash & lent',
          entries: [_e('1', DateTime(2026, 1, 1), EntryKind.deposit, 50000)],
        ),
      ],
    );
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 'o')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Given / lent'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '20000');
    await tester.tap(find.text('Save entry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Who was it given'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Given / lent to'),
      'Suresh',
    );
    await tester.tap(find.text('Save entry'));
    await tester.pumpAndSettle();
    expect(find.text('Suresh owes'), findsOneWidget);
    expect(find.text('₹20,000'), findsWidgets);
  });

  testWidgets('insurance premiums and next due date', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 2000));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: [
        Investment(
          id: 'i',
          memberId: 'self',
          type: AssetType.insurance,
          name: 'LIC Jeevan Anand',
          payout: Payout.yearly,
          monthlyInstalment: 24000,
          entries: [
            _e('1', DateTime(2025, 6, 10), EntryKind.premium, 24000),
            _e('2', DateTime(2026, 6, 10), EntryKind.premium, 24000),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 'i')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Premiums paid'), findsWidgets);
    expect(find.text('₹48,000'), findsWidgets);
    expect(find.text('Next due'), findsOneWidget);
    expect(find.text('10 Jun 2027'), findsOneWidget);
  });

  testWidgets('plot: area × rate per sq ft', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 2400));
    final repo = InMemoryRepository(members: const [_self]);
    await _open(
      tester,
      repo,
      const InvestmentFormScreen(type: AssetType.realEstate),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Name'),
      'Plot, Mysuru',
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Plot'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Location / place'),
      'Vijayanagar, Mysuru',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Area'), '1200');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Purchased rate per sq ft'),
      '2500',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Current rate per sq ft'),
      '4000',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Bought for ₹30,00,000 · worth ₹48,00,000 today'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    final plot = repo.investments.single;
    expect(plot.location, 'Vijayanagar, Mysuru');
    expect(plot.investedAmount, 3000000);

    await tester.pumpWidget(
      _app(repo, InvestmentDetailScreen(investmentId: plot.id)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Property value today'), findsOneWidget);
    expect(find.text('₹4,000 / sq ft'), findsOneWidget);
    expect(find.text('Vijayanagar, Mysuru'), findsOneWidget);
  });

  testWidgets(
    'gold page and Holdings row show average, current price and P/L',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      final repo = InMemoryRepository(
        members: const [_self],
        investments: [
          Investment(
            id: 'g',
            memberId: 'self',
            type: AssetType.gold,
            name: 'Gold coins',
            units: 20,
            avgCost: 6000,
            currentPrice: 7500,
            priceDate: DateTime(2026, 11, 15),
            priceSource: 'Typed',
          ),
        ],
      );
      await tester.pumpWidget(
        _app(repo, const InvestmentDetailScreen(investmentId: 'g')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Average purchase price'), findsOneWidget);
      expect(find.text('Market price on 15 Nov (Typed)'), findsOneWidget);
      expect(find.text("Today's total value"), findsOneWidget);
      expect(find.text('₹1,50,000'), findsWidgets);

      await tester.pumpWidget(_app(repo, const HomeShell()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Holdings').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('20 g/u · avg ₹6,000.00 · now ₹7,500.00'),
        findsOneWidget,
      );
      expect(find.text('+₹30,000 · +25.0%'), findsOneWidget);
    },
  );

  testWidgets('Checks: units that don\'t match the transactions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: [
        Investment(
          id: 's',
          memberId: 'self',
          type: AssetType.stock,
          name: 'Infosys',
          units: 10,
          avgCost: 1500,
          currentPrice: 1800,
          priceDate: DateTime(2026, 11, 16),
        ),
      ],
    );
    await repo.saveTransactions([
      Txn(
        id: 't1',
        investmentId: 's',
        memberId: 'self',
        date: DateTime(2025, 1, 1),
        kind: TxnKind.buy,
        units: 15,
        amount: 22500,
      ),
    ]);
    await _open(tester, repo, const ReconcileScreen());
    expect(
      find.text('Infosys: units don\'t match the transactions'),
      findsOneWidget,
    );
    expect(
      find.textContaining('add up to 15 units but the holding has 10'),
      findsOneWidget,
    );
  });
}
