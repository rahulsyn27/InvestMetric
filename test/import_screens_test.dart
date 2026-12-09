import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/app.dart';
import 'package:invest_tracker/data/providers.dart';
import 'package:invest_tracker/data/repository.dart';
import 'package:invest_tracker/logic/amfi.dart';
import 'package:invest_tracker/models/import_record.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/member.dart';
import 'package:invest_tracker/ui/home_shell.dart';
import 'package:invest_tracker/ui/import_hub_screen.dart';
import 'package:invest_tracker/ui/investment_detail_screen.dart';
import 'package:invest_tracker/ui/spreadsheet_import_screen.dart';
import 'package:invest_tracker/ui/statement_import_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/import_fixtures.dart';

const _self = Member(
  id: 'self',
  name: 'Ravi Kumar',
  relation: 'Self',
  pan: 'ABCDE1234F',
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

/// Opens [screen] above a launcher page so that popping it works.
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

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  // Build it (the list is lazy), then bring it fully on screen.
  await tester.scrollUntilVisible(
    f,
    300,
    // The page's list, not a text field's own scrollable.
    scrollable: find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Holdings opens the import hub', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    final repo = InMemoryRepository(members: const [_self]);
    await tester.pumpWidget(_app(repo, const HomeShell()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Holdings').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Import holdings'));
    await tester.pumpAndSettle();
    expect(find.text('Import holdings'), findsOneWidget);
    expect(find.text('Mutual fund CAS'), findsOneWidget);
    expect(find.text('Demat CAS (NSDL / CDSL)'), findsOneWidget);
    expect(find.text('Broker or Excel file'), findsOneWidget);
    expect(find.text('Nothing imported yet.'), findsOneWidget);
  });

  testWidgets('mutual fund CAS: read, preview, import, links AMFI codes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    final repo = InMemoryRepository(members: const [_self]);
    final pdf = buildMfCasFixturePdf();
    await _open(
      tester,
      repo,
      StatementImportScreen(
        kind: ImportKind.mfCas,
        pickFile: () async => ('CAS_Oct2026.pdf', pdf),
        loadNavs: () async => [
          AmfiScheme(
            code: '118955',
            name: 'HDFC Flexi Cap Fund - Direct Plan - Growth',
            nav: 1500,
            date: DateTime(2026, 10, 31),
            isins: const ['INF179K01UT0'],
          ),
        ],
      ),
    );
    await tester.tap(find.text('Choose CAS PDF'));
    await tester.pumpAndSettle();
    // Password guessed from the PAN.
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'ABCDE1234F',
    );
    await tester.tap(find.text('Read CAS'));
    await tester.pumpAndSettle();
    expect(find.text('What will be imported'), findsOneWidget);
    expect(
      find.text('HDFC Flexi Cap Fund - Direct Plan - Growth Option'),
      findsOneWidget,
    );
    await _scrollTo(tester, find.text('Import 3 holdings'));
    await tester.tap(find.text('Import 3 holdings'));
    await tester.pumpAndSettle();

    final hdfc = repo.investments.firstWhere((i) => i.isin == 'INF179K01UT0');
    expect(hdfc.schemeCode, '118955');
    expect(hdfc.reference, '1234567/89');
    expect(repo.transactions, isNotEmpty);
    expect(repo.imports.single.kind, ImportKind.mfCas);
  });

  testWidgets('demat CAS: wrong password, then accounts by broker', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    final repo = InMemoryRepository(members: const [_self]);
    final pdf = buildDematCasFixturePdf();
    await _open(
      tester,
      repo,
      StatementImportScreen(
        kind: ImportKind.dematCas,
        pickFile: () async => ('NSDL_CAS.pdf', pdf),
      ),
    );
    await tester.tap(find.text('Choose CAS PDF'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'WRONG');
    await tester.tap(find.text('Read CAS'));
    await tester.pumpAndSettle();
    expect(find.textContaining('NSDL and CDSL use your PAN'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ABCDE1234F');
    await tester.tap(find.text('Read CAS'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('New trading account: MOTILAL OSWAL'),
      findsOneWidget,
    );
    expect(find.textContaining('cost unknown'), findsWidgets);
    await _scrollTo(tester, find.text('Import 4 holdings'));
    await tester.tap(find.text('Import 4 holdings'));
    await tester.pumpAndSettle();
    final accounts = repo.investments
        .where((i) => i.type == AssetType.tradingAccount)
        .map((i) => i.name)
        .toSet();
    expect(accounts, {'Motilal Oswal demat', 'Zerodha demat'});
  });

  testWidgets('broker CSV into a Motilal Oswal account; mapping remembered', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: const [
        Investment(
          id: 'mo',
          memberId: 'self',
          type: AssetType.tradingAccount,
          name: 'Motilal Oswal trading account',
          institution: 'Motilal Oswal',
        ),
      ],
    );
    final csv = Uint8List.fromList(utf8.encode(zerodhaCsv));
    await _open(
      tester,
      repo,
      SpreadsheetImportScreen(
        accountId: 'mo',
        pickFile: () async => ('holdings.csv', csv),
      ),
    );
    await tester.tap(find.text('Choose Excel, CSV or PDF file'));
    await tester.pumpAndSettle();
    expect(find.text('Columns'), findsOneWidget);
    expect(find.text('Instrument'), findsOneWidget);
    await _scrollTo(tester, find.text('Import 2 holdings'));
    await tester.tap(find.text('Import 2 holdings'));
    await tester.pumpAndSettle();
    final infy = repo.investments.firstWhere((i) => i.name == 'INFY');
    expect(infy.accountId, 'mo');
    expect(infy.institution, 'Motilal Oswal');
    expect(infy.avgCost, 1500);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith('sheetMapping:')),
      hasLength(1),
    );

    // Same file again: recognised, nothing new.
    await _open(
      tester,
      repo,
      SpreadsheetImportScreen(
        accountId: 'mo',
        pickFile: () async => ('holdings.csv', csv),
      ),
    );
    await tester.tap(find.text('Choose Excel, CSV or PDF file'));
    await tester.pumpAndSettle();
    expect(
      find.text('Using the columns you chose last time for this file type.'),
      findsOneWidget,
    );
    await _scrollTo(tester, find.text('Import 0 holdings'));
    expect(find.text('Import 0 holdings'), findsOneWidget);

    // The account page shows them.
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 'mo')),
    );
    await tester.pumpAndSettle();
    expect(find.text('INFY'), findsOneWidget);
    expect(find.text('TCS'), findsOneWidget);
  });

  testWidgets('Motilal Oswal holdings PDF with a password', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    final repo = InMemoryRepository(members: const [_self]);
    final pdf = buildBrokerHoldingsFixturePdf();
    await _open(
      tester,
      repo,
      SpreadsheetImportScreen(pickFile: () async => ('holdings.pdf', pdf)),
    );
    await tester.tap(find.text('Choose Excel, CSV or PDF file'));
    await tester.pumpAndSettle();
    expect(
      find.text('This PDF is password protected. Enter its password below.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'WRONG1234X');
    await tester.tap(find.text('Open PDF'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wrong password'), findsOneWidget);
    await tester.enterText(find.byType(TextField), casPassword);
    await tester.tap(find.text('Open PDF'));
    await tester.pumpAndSettle();
    expect(find.text('Columns'), findsOneWidget);
    await _scrollTo(tester, find.text('Import 2 holdings'));
    await tester.tap(find.text('Import 2 holdings'));
    await tester.pumpAndSettle();
    final bank = repo.investments.firstWhere((i) => i.isin == 'INE000A01011');
    expect(bank.name, 'SOME BANK LIMITED');
    expect(bank.units, 750);
    expect(bank.avgCost, 20.11);
    final wheel = repo.investments.firstWhere((i) => i.isin == 'INE000B01022');
    expect(wheel.units, 100);
    expect(wheel.avgCost, 84);
  });

  testWidgets('undo from import history', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    final repo = InMemoryRepository(members: const [_self]);
    final csv = Uint8List.fromList(utf8.encode(zerodhaCsv));
    await _open(
      tester,
      repo,
      SpreadsheetImportScreen(pickFile: () async => ('zerodha.csv', csv)),
    );
    await tester.tap(find.text('Choose Excel, CSV or PDF file'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Import 2 holdings'));
    await tester.tap(find.text('Import 2 holdings'));
    await tester.pumpAndSettle();
    expect(repo.investments, hasLength(2));

    await tester.pumpWidget(_app(repo, const ImportHubScreen()));
    await tester.pumpAndSettle();
    expect(find.text('zerodha.csv'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo import'));
    await tester.pumpAndSettle();
    expect(repo.investments, isEmpty);
    expect(find.text('Nothing imported yet.'), findsOneWidget);
  });

  testWidgets('cost-unknown holding shows the badge and a fix', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1200));
    final repo = InMemoryRepository(
      members: const [_self],
      investments: const [
        Investment(
          id: 's1',
          memberId: 'self',
          type: AssetType.stock,
          name: 'Infosys',
          units: 10,
          currentPrice: 1800,
        ),
      ],
    );
    await tester.pumpWidget(
      _app(repo, const InvestmentDetailScreen(investmentId: 's1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Purchase cost unknown'), findsOneWidget);
    expect(find.text('Add cost'), findsOneWidget);
    expect(find.text('₹18,000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
