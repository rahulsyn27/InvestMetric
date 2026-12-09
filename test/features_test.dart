import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/app.dart';
import 'package:invest_tracker/core/dates.dart';
import 'package:invest_tracker/data/providers.dart';
import 'package:invest_tracker/data/repository.dart';
import 'package:invest_tracker/models/ais.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/member.dart';
import 'package:invest_tracker/ui/ais_import_screen.dart';
import 'package:invest_tracker/ui/home_shell.dart';
import 'package:invest_tracker/ui/investment_detail_screen.dart';
import 'package:invest_tracker/ui/investment_form_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/form26as_fixture.dart';

const _self = Member(
  id: 'self',
  name: 'Ravi Kumar',
  relation: 'Self',
  isSelf: true,
);

Widget _app(InMemoryRepository repo, Widget home) => ProviderScope(
  overrides: [
    repositoryProvider.overrideWithValue(repo),
    currentUserProvider.overrideWithValue(null),
    todayProvider.overrideWithValue(DateTime(2026, 11, 17)),
  ],
  child: InvestTrackerApp(home: home),
);

/// Opens [screen] on top of a launcher page, as the app does, so that
/// saving (which pops the form) has somewhere to go back to.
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

Finder _formScroll() => find
    .descendant(of: find.byType(Form), matching: find.byType(Scrollable))
    .first;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('pension form: insurer, plan and returns by frequency', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    final repo = InMemoryRepository(members: const [_self]);
    await tester.pumpWidget(
      _app(repo, const InvestmentFormScreen(type: AssetType.pension)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add Pension / annuity'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'LIC'));
    await tester.pumpAndSettle();
    expect(find.text('Common LIC plans'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, 'Jeevan Akshay VII'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextFormField, 'Jeevan Akshay VII'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Purchase price'),
      '10,00,000',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Annuity rate'),
      '7.5',
    );
    await tester.pumpAndSettle();
    expect(find.text('₹6,250 every month'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Quarterly'));
    await tester.pumpAndSettle();
    expect(find.text('₹18,750 every quarter'), findsOneWidget);
    // The comparison lists every frequency.
    expect(find.text('₹37,500'), findsOneWidget);
    expect(find.text('₹75,000'), findsOneWidget);

    // Start date is required.
    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Add'),
      300,
      scrollable: _formScroll(),
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    // The error is on a date field near the top: scroll back to it.
    await tester.scrollUntilVisible(
      find.text('Required').first,
      -300,
      scrollable: find
          .descendant(of: find.byType(Form), matching: find.byType(Scrollable))
          .first,
    );
    expect(find.text('Required'), findsWidgets);
    expect(repo.investments, isEmpty);
  });

  testWidgets('pension detail shows payouts and other frequencies', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 2000));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: [
        Investment(
          id: 'p1',
          memberId: 'self',
          type: AssetType.pension,
          name: 'Smart Annuity Plus',
          institution: 'SBI Life',
          principal: 1200000,
          ratePct: 7,
          payout: Payout.monthly,
          startDate: DateTime(2026, 1, 10),
        ),
      ],
    );
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 'p1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Monthly payout'), findsOneWidget);
    expect(find.text('₹7,000'), findsWidgets);
    expect(find.text('For life'), findsOneWidget);
    // 10 Feb … 10 Nov 2026 = 10 payouts by 17 Nov.
    expect(find.text('10'), findsOneWidget);
    expect(find.text('₹70,000'), findsWidgets);
    expect(find.text('₹7,000 on 10 Dec'), findsOneWidget);
    expect(find.text('Other payout frequencies'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Motilal Oswal trading account with a share in it', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    final repo = InMemoryRepository(members: const [_self]);
    await _open(
      tester,
      repo,
      const InvestmentFormScreen(type: AssetType.tradingAccount),
    );

    await tester.tap(find.widgetWithText(ChoiceChip, 'Motilal Oswal'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Client code (optional)'),
      '4321',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cash balance (optional)'),
      '25,000',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Add'),
      300,
      scrollable: _formScroll(),
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    final account = repo.investments.single;
    expect(account.type, AssetType.tradingAccount);
    expect(account.name, 'Motilal Oswal trading account');
    expect(account.institution, 'Motilal Oswal');
    expect(account.reference, '4321');
    expect(account.currentValue, 25000);
    expect(account.investedAmount, 25000);

    // A share added from the account's page is held in it.
    await _open(
      tester,
      repo,
      InvestmentFormScreen(
        type: AssetType.stock,
        initialAccountId: account.id,
        initialMemberId: 'self',
      ),
    );
    expect(find.text('Held in'), findsOneWidget);
    expect(find.text('Motilal Oswal trading account · 4321'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Company'),
      'Infosys',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Shares'), '10');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount invested'),
      '15000',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Current price per unit (optional)'),
      '1800',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Add'),
      300,
      scrollable: _formScroll(),
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    final share = repo.investments.firstWhere((i) => i.name == 'Infosys');
    expect(share.accountId, account.id);

    // The account page adds cash and the share together.
    await tester.pumpWidget(
      _app(repo, InvestmentDetailScreen(investmentId: account.id)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Account value (cash + holdings)'), findsOneWidget);
    expect(find.text('₹43,000'), findsOneWidget); // 25,000 + 10 × 1,800
    expect(find.text('Holdings in this account'), findsOneWidget);
    expect(find.text('Infosys'), findsOneWidget);
    expect(find.text('4321'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('importing Form 26AS', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    final repo = InMemoryRepository(
      members: [
        Member(
          id: 'mom',
          name: 'Asha Kumar',
          relation: 'Mother',
          pan: 'ABCDE1234F',
          dateOfBirth: DateTime(1960, 1, 1),
        ),
      ],
    );
    final pdf = buildForm26asFixturePdf();
    await tester.pumpWidget(
      _app(
        repo,
        AisImportScreen(
          kind: StatementKind.form26as,
          pickFile: () async => ('26AS.pdf', pdf),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Import Form 26AS'), findsOneWidget);

    await tester.tap(find.text('Choose Form 26AS file'));
    await tester.pumpAndSettle();
    expect(find.text('26AS.pdf'), findsOneWidget);
    expect(
      find.text(
        'Filled in from their date of birth (used only if the file has a password)',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Read Form 26AS'));
    await tester.pumpAndSettle();
    expect(find.text('Found in Form 26AS · 2025-26'), findsOneWidget);
    expect(find.text('ACME STEEL LIMITED'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Save Form 26AS for 2025-26'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save Form 26AS for 2025-26'));
    await tester.pumpAndSettle();
    final saved = repo.aisStatements.single;
    expect(saved.kind, StatementKind.form26as);
    expect(saved.memberId, 'mom');
    expect(saved.docId, 'mom_2025_26as');
  });

  testWidgets('Tax tab: 26AS section and tax estimate', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    final repo = InMemoryRepository(members: const [_self]);
    await tester.pumpWidget(_app(repo, const HomeShell()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tax').last);
    await tester.pumpAndSettle();
    expect(find.text('Import Form 26AS'), findsOneWidget);

    // Last tax year (2025-26) is where the fixture's 26AS belongs.
    await tester.tap(find.byTooltip('Previous year'));
    await tester.pumpAndSettle();
    final st = AisStatement(
      memberId: 'self',
      year: const TaxYear(2025),
      kind: StatementKind.form26as,
      records: const [
        AisRecord(
          part: 'I',
          code: 'TDS-192',
          description: 'Salary (Section 192)',
          source: 'ACME STEEL LIMITED',
          amount: 1440000,
          tdsTotal: 96000,
        ),
      ],
    );
    await repo.saveAisStatement(st);
    await tester.pumpAndSettle();
    expect(find.text('Tax estimate · 2025-26'), findsOneWidget);
    // 14,40,000 − 75,000 = 13,65,000 taxable.
    await tester.scrollUntilVisible(
      find.text('₹13,65,000'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('₹13,65,000'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('FORM 26AS · RAVI KUMAR'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('FORM 26AS · RAVI KUMAR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
