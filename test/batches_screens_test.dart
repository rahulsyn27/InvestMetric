import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/app.dart';
import 'package:invest_tracker/core/money.dart';
import 'package:invest_tracker/data/providers.dart';
import 'package:invest_tracker/data/repository.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/member.dart';
import 'package:invest_tracker/ui/goals_screen.dart';
import 'package:invest_tracker/ui/home_shell.dart';
import 'package:invest_tracker/ui/investment_detail_screen.dart';
import 'package:invest_tracker/ui/investment_form_screen.dart';
import 'package:invest_tracker/ui/safety.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _self = Member(
  id: 'self',
  name: 'Ravi Kumar',
  relation: 'Self',
  isSelf: true,
);

InMemoryRepository _repo() => InMemoryRepository(
  members: const [_self],
  investments: [
    Investment(
      id: 's1',
      memberId: 'self',
      type: AssetType.stock,
      name: 'Infosys',
      units: 10,
      avgCost: 1500,
      currentPrice: 1800,
      startDate: DateTime(2024, 1, 1),
    ),
    const Investment(
      id: 'loan',
      memberId: 'self',
      type: AssetType.loan,
      name: 'Home loan',
      institution: 'SBI',
      principal: 3000000,
      currentValue: 2000000,
      ratePct: 8.5,
      monthlyInstalment: 30000,
      sipDay: 5,
    ),
  ],
);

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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MoneyMask.hidden = false;
  });

  testWidgets('Home shows net worth after loans, and Insights opens', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    final repo = _repo();
    await tester.pumpWidget(_app(repo, const HomeShell()));
    await tester.pumpAndSettle();
    expect(find.textContaining('Loans ₹20 L · net worth'), findsOneWidget);
    await tester.tap(find.text('Insights & planning'));
    await tester.pumpAndSettle();
    expect(find.text('Net worth'), findsWidgets);
    expect(find.text('− ₹20,00,000'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Retirement / FIRE'),
      400,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Retirement / FIRE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('privacy mode hides amounts', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1200));
    final repo = _repo();
    await tester.pumpWidget(_app(repo, const HomeShell()));
    await tester.pumpAndSettle();
    expect(find.text('₹18,000'), findsWidgets);
    await tester.tap(find.byTooltip('Hide amounts'));
    await tester.pumpAndSettle();
    expect(find.text('₹18,000'), findsNothing);
    expect(find.text('₹ ••••'), findsWidgets);
    await tester.tap(find.byTooltip('Show amounts'));
    await tester.pumpAndSettle();
    expect(find.text('₹18,000'), findsWidgets);
  });

  testWidgets('record a sale from the holding page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 2000));
    final repo = _repo();
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 's1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Transactions'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, 'Sell'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Units'), '4');
    await tester.enterText(
      find.widgetWithText(TextField, 'Price per unit'),
      '2000',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final inv = repo.investments.firstWhere((i) => i.id == 's1');
    expect(inv.units, 6);
    // Opening balance + the sale.
    expect(repo.transactions, hasLength(2));
    expect(find.text('Gains booked'), findsOneWidget);
  });

  testWidgets('loan page and form', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    final repo = _repo();
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 'loan')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Still owed'), findsWidgets);
    expect(find.text('EMIs left (approx.)'), findsOneWidget);

    await _open(tester, repo, const InvestmentFormScreen(type: AssetType.loan));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Loan'),
      'Car loan',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Lender'),
      'HDFC Bank',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Still owed'),
      '400000',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'EMI'), '12000');
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    final car = repo.investments.firstWhere((i) => i.name == 'Car loan');
    expect(car.currentValue, 400000);
    expect(car.monthlyInstalment, 12000);
  });

  testWidgets('goals: add one and see progress', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    final repo = _repo();
    await _open(tester, repo, const GoalsScreen());
    expect(find.text('No goals yet'), findsOneWidget);
    await tester.tap(find.text('Goal'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Goal'), 'House');
    await tester.enterText(
      find.widgetWithText(TextField, 'Amount needed, in today\'s money'),
      '5000000',
    );
    await tester.tap(find.text('Infosys'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repo.goals.single.linkedIds, ['s1']);
    expect(find.text('House'), findsOneWidget);
    expect(find.text('Extra SIP needed'), findsOneWidget);
  });

  testWidgets('Family tab: safety settings and nominee check', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 2400));
    final repo = _repo();
    await tester.pumpWidget(_app(repo, const HomeShell()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Family').last);
    await tester.pumpAndSettle();
    expect(find.text('Reminders'), findsOneWidget);
    expect(find.text('App lock'), findsOneWidget);
    expect(find.text('Emergency asset map (PDF)'), findsOneWidget);
    expect(find.text('Delete all my data'), findsOneWidget);
    await tester.tap(find.text('Nominee check'));
    await tester.pumpAndSettle();
    expect(find.text('Without a nominee'), findsOneWidget);
    expect(find.text('Infosys'), findsOneWidget);
    expect(find.text('Home loan'), findsNothing); // loans need no nominee
  });

  testWidgets('delete all my data needs DELETE typed', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 2400));
    final repo = _repo();
    await tester.pumpWidget(_app(repo, const HomeShell()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Family').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all my data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete everything'));
    await tester.pumpAndSettle();
    expect(repo.investments, isNotEmpty); // not confirmed
    expect(find.byType(NomineeCheckScreen), findsNothing);
  });
}
