import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/data/repository.dart';
import 'package:invest_tracker/logic/ais_pdf.dart';
import 'package:invest_tracker/logic/demat_cas_parser.dart';
import 'package:invest_tracker/logic/import_plan.dart';
import 'package:invest_tracker/logic/mf_cas_parser.dart';
import 'package:invest_tracker/logic/spreadsheet.dart';
import 'package:invest_tracker/logic/valuation.dart';
import 'package:invest_tracker/models/import_record.dart';
import 'package:invest_tracker/models/investment.dart';
import 'package:invest_tracker/models/member.dart';
import 'package:invest_tracker/models/txn.dart';

import 'support/import_fixtures.dart';

const _self = Member(id: 'self', name: 'Ravi', isSelf: true);

void main() {
  group('Mutual fund CAS', () {
    late final r = readMfCasPdf(buildMfCasFixturePdf(), password: casPassword);

    test('reads schemes, balances and transactions', () {
      expect(r.looksLikeCas, isTrue);
      expect(r.isSummary, isFalse);
      expect(r.statementDate, DateTime(2026, 10, 31));
      expect(r.schemes, hasLength(3));

      final hdfc = r.schemes[0];
      expect(hdfc.amc, 'HDFC Mutual Fund');
      expect(hdfc.folio, '1234567/89');
      expect(hdfc.isin, 'INF179K01UT0');
      expect(hdfc.name, 'HDFC Flexi Cap Fund - Direct Plan - Growth Option');
      expect(hdfc.registrar, 'CAMS');
      expect(hdfc.closingUnits, 4.952);
      expect(hdfc.nav, 1500);
      expect(hdfc.navDate, DateTime(2026, 10, 31));
      expect(hdfc.costValue, 7092.5);
      expect(hdfc.marketValue, 7428);
      expect(hdfc.txns.map((t) => t.kind), [
        TxnKind.sip,
        TxnKind.charge,
        TxnKind.sip,
        TxnKind.charge,
        TxnKind.sell,
      ]);
      expect(hdfc.txns.last.amount, -2906.6);
      expect(hdfc.txns.last.units, -2);
      expect(hdfc.txns.first.price, 1423.597);

      // Name split over two lines; "Valuation on" instead of "Market Value".
      final icici = r.schemes[1];
      expect(
        icici.name,
        'ICICI Prudential Nifty 50 Index Fund - Direct Plan - Growth',
      );
      expect(icici.folio, '99887766');
      expect(icici.openingUnits, 100);
      expect(icici.marketValue, 37500);
    });

    test('becomes holdings: cost, start date, running SIP, redeemed fund', () {
      final items = casToItems(r);
      final hdfc = items[0];
      expect(hdfc.type, AssetType.mutualFund);
      expect(hdfc.units, 4.952);
      expect(hdfc.avgCost, closeTo(7092.5 / 4.952, 1e-9));
      expect(hdfc.startDate, DateTime(2026, 9, 10));
      expect(hdfc.sipAmount, 5000);
      expect(hdfc.sipDay, 10);
      expect(hdfc.institution, 'HDFC Mutual Fund');
      expect(hdfc.reference, '1234567/89');
      expect(items[1].sipAmount, isNull);
      expect(items[2].units, 0);
    });

    test('password errors', () {
      final bytes = buildMfCasFixturePdf();
      expect(() => readMfCasPdf(bytes), throwsA(isA<AisPdfException>()));
      expect(
        () => readMfCasPdf(bytes, password: 'nope'),
        throwsA(
          isA<AisPdfException>().having(
            (e) => e.error,
            'error',
            AisPdfError.wrongPassword,
          ),
        ),
      );
      expect(mfCasPasswordGuess('abcde1234f'), 'ABCDE1234F');
    });

    test('summary CAS rows', () {
      final s = parseMfCasLines([
        'Consolidated Account Summary',
        'Folio No. ISIN Scheme Name Cost Value Unit Balance NAV Date NAV Market Value Registrar',
        '1234567/89 INF179K01UT0 HDFC Flexi Cap Fund - Direct Growth 7,092.50 4.952 31-Oct-2026 1,500.000 7,428.00 CAMS',
      ]);
      expect(s.isSummary, isTrue);
      final x = s.schemes.single;
      expect(x.folio, '1234567/89');
      expect(x.name, 'HDFC Flexi Cap Fund - Direct Growth');
      expect(x.costValue, 7092.5);
      expect(x.closingUnits, 4.952);
      expect(x.nav, 1500);
      expect(x.marketValue, 7428);
    });

    test('transaction kinds from descriptions', () {
      expect(casTxnKind('Switch-Out - To Liquid Fund', -5), TxnKind.switchOut);
      expect(casTxnKind('Switch In - From Equity Fund', 5), TxnKind.switchIn);
      expect(casTxnKind('IDCW Reinvestment', 1), TxnKind.dividendReinvest);
      expect(casTxnKind('IDCW Paid', 0), TxnKind.dividendPayout);
      expect(casTxnKind('Purchase - NFO', 10), TxnKind.buy);
      expect(casTxnKind('STT Paid', 0), TxnKind.charge);
    });
  });

  group('Demat CAS', () {
    late final r = readDematCasPdf(
      buildDematCasFixturePdf(),
      password: casPassword,
    );

    test('reads accounts and holdings', () {
      expect(r.looksLikeCas, isTrue);
      expect(r.statementDate, DateTime(2026, 10, 31));
      expect(r.accounts, hasLength(2));
      final mo = r.accounts[0];
      expect(mo.dpName, 'MOTILAL OSWAL FINANCIAL SERVICES LIMITED');
      expect(mo.clientId, '1208160012345678');
      expect(mo.holdings, hasLength(3));
      expect(mo.holdings[0].quantity, 10);
      expect(mo.holdings[0].price, 1800);
      // 15 free + 5 pledged: the full 20 is the balance that matches value.
      expect(mo.holdings[1].quantity, 20);
      expect(mo.holdings[1].name, 'HDFC BANK LIMITED - NEW EQUITY SHARES');
      final z = r.accounts[1];
      expect(z.dpName, 'ZERODHA BROKING LIMITED');
      expect(z.dpId, 'IN303028');
      expect(z.clientId, '87654321');
      expect(z.holdings.single.isin, 'IN0020200153');
    });

    test('becomes accounts + holdings with unknown cost', () {
      final (accounts, items) = dematToItems(r);
      expect(accounts.map((a) => a.broker), [
        'MOTILAL OSWAL FINANCIAL SERVICES LIMITED',
        'ZERODHA BROKING LIMITED',
      ]);
      expect(accounts.first.last4, '5678');
      expect(items.map((i) => (i.name, i.type)), [
        ('INFOSYS LIMITED', AssetType.stock),
        ('HDFC BANK LIMITED', AssetType.stock),
        ('NIPPON INDIA ETF GOLD BEES', AssetType.gold),
        ('SGB 2020-21 SERIES V', AssetType.gold),
      ]);
      expect(items.every((i) => i.avgCost == null), isTrue);
      expect(items.first.priceDate, DateTime(2026, 10, 31));
      expect(
        shortBrokerName('MOTILAL OSWAL FINANCIAL SERVICES LIMITED'),
        'Motilal Oswal',
      );
      expect(shortBrokerName('ZERODHA BROKING LIMITED'), 'Zerodha');
      expect(dematCasPasswordFor('abcde1234f'), 'ABCDE1234F');
    });
  });

  group('Broker / Excel files', () {
    test('CSV with a title line, quotes and a total row', () {
      final rows = parseCsv(zerodhaCsv);
      final header = findHeaderRow(rows);
      expect(header, 1);
      final mapping = {
        for (final (i, h) in rows[header].indexed) i: guessField(h),
      };
      expect(mapping.values.toList(), [
        Field.name,
        Field.isin,
        Field.units,
        Field.avgCost,
        Field.price,
        Field.value,
        Field.ignore,
        Field.ignore,
        Field.ignore,
      ]);
      final (items, skipped) = sheetToItems(
        rows: rows,
        headerRow: header,
        mapping: mapping,
        type: AssetType.stock,
        institution: 'Zerodha',
      );
      expect(items, hasLength(2));
      expect(skipped, isEmpty);
      expect(items[0].name, 'INFY');
      expect(items[0].isin, 'INE009A01021');
      expect(items[0].avgCost, 1500);
      expect(items[0].price, 1800);
      expect(items[1].units, 5);
    });

    test('guesses common broker headers', () {
      expect(guessField('Scrip Name'), Field.name);
      expect(guessField('Quantity'), Field.units);
      expect(guessField('Avg Buy Price'), Field.avgCost);
      expect(guessField('Buy Value'), Field.invested);
      expect(guessField('CMP'), Field.price);
      expect(guessField('Market Value'), Field.value);
      expect(guessField('Unrealised P&L'), Field.ignore);
      expect(guessField('Purchase Date'), Field.date);
      expect(guessField('Folio No'), Field.folio);
    });

    test('reads .xlsx: shared strings, numbers and dates', () {
      final bytes = buildXlsx([
        ['Motilal Oswal - Demat Holdings'],
        [
          'Scrip Name',
          'ISIN',
          'Quantity',
          'Buy Value',
          'Market Rate',
          'Buy Date',
        ],
        ['RELIANCE INDUSTRIES', 'INE002A01018', 4, 10000, 2900, 45000],
      ]);
      final rows = readSpreadsheet(bytes, 'holdings.xlsx');
      expect(rows[1][0], 'Scrip Name');
      expect(rows[2][2], '4');
      final header = findHeaderRow(rows);
      final mapping = {
        for (final (i, h) in rows[header].indexed) i: guessField(h),
      };
      final (items, _) = sheetToItems(
        rows: rows,
        headerRow: header,
        mapping: mapping,
        type: AssetType.stock,
      );
      expect(items.single.avgCost, 2500);
      expect(items.single.price, 2900);
      expect(items.single.startDate, DateTime(2023, 3, 15));
    });

    test('old .xls files get a clear message', () {
      expect(
        () => readSpreadsheet(
          Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0]),
          'h.xls',
        ),
        throwsA(isA<SpreadsheetException>()),
      );
      expect(
        readSpreadsheet(Uint8List.fromList(utf8.encode('a;b\n1;2')), 'x.csv'),
        [
          ['a', 'b'],
          ['1', '2'],
        ],
      );
    });
  });

  group('Duplicate check, import and undo', () {
    test('MF CAS imported twice adds nothing the second time', () async {
      final repo = InMemoryRepository(members: const [_self]);
      final items = casToItems(
        readMfCasPdf(buildMfCasFixturePdf(), password: casPassword),
      );
      ImportPlan plan() => planImport(
        kind: ImportKind.mfCas,
        fileName: 'cas.pdf',
        memberId: 'self',
        items: items,
        accounts: const [],
        existing: repo.investments,
      );
      final first = plan();
      expect(first.count(PlanAction.add), 3);
      final rec = await applyImport(
        repo,
        first,
        existingTxnIds: const {},
        now: DateTime(2026, 11, 1),
      );
      expect(repo.investments, hasLength(3));
      expect(repo.transactions, hasLength(7)); // HDFC 5 + ICICI 1 + liquid 1
      expect(rec.txnIds, hasLength(repo.transactions.length));
      final hdfc = repo.investments.firstWhere((i) => i.isin == 'INF179K01UT0');
      expect(hdfc.importId, rec.id);
      expect(hdfc.sipDay, 10);
      expect(
        repo.investments.firstWhere((i) => i.isin == 'INF109K01VQ1').isClosed,
        isTrue,
      );

      final second = plan();
      expect(second.count(PlanAction.add), 0);
      expect(second.count(PlanAction.same), 3);
      await applyImport(
        repo,
        second,
        existingTxnIds: {for (final t in repo.transactions) t.id},
      );
      expect(repo.investments, hasLength(3));
      expect(repo.transactions, hasLength(7));
    });

    test('updates a holding typed by hand, links an existing Motilal account, undo restores', () async {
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
          Investment(
            id: 'infy',
            memberId: 'self',
            type: AssetType.stock,
            name: 'Infosys Limited',
            units: 8,
            avgCost: 1400,
            currentPrice: 1700,
            accountId: 'mo',
          ),
        ],
      );
      final (accounts, items) = dematToItems(
        readDematCasPdf(buildDematCasFixturePdf(), password: casPassword),
      );
      final plan = planImport(
        kind: ImportKind.dematCas,
        fileName: 'nsdl.pdf',
        memberId: 'self',
        items: items,
        accounts: accounts,
        existing: repo.investments,
      );
      // Motilal Oswal matched by broker name; Zerodha will be created.
      expect(plan.accountMatches.keys.single, accounts.first.key);
      expect(plan.items.first.action, PlanAction.update);
      expect(plan.items.first.existing!.id, 'infy');
      expect(plan.count(PlanAction.add), 3);

      final rec = await applyImport(repo, plan, existingTxnIds: const {});
      final infy = repo.investments.firstWhere((i) => i.id == 'infy');
      expect(infy.units, 10);
      expect(infy.currentPrice, 1800);
      expect(infy.avgCost, 1400); // kept: the CAS has no cost
      expect(infy.isin, 'INE009A01021');
      final zerodha = repo.investments.firstWhere(
        (i) => i.type == AssetType.tradingAccount && i.id != 'mo',
      );
      expect(zerodha.name, 'Zerodha demat');
      expect(zerodha.dematId, '4321');
      final sgb = repo.investments.firstWhere((i) => i.isin == 'IN0020200153');
      expect(sgb.accountId, zerodha.id);
      expect(sgb.costUnknown, isTrue);
      final hdfc = repo.investments.firstWhere((i) => i.isin == 'INE040A01034');
      expect(hdfc.accountId, 'mo');
      // Unknown cost: value counts, no made-up gain.
      final v = valuationOf(hdfc, DateTime(2026, 11, 1));
      expect(v.current, 34000);
      expect(v.gain, 0);

      await undoImport(repo, rec);
      expect(repo.investments.map((i) => i.id).toSet(), {'mo', 'infy'});
      final back = repo.investments.firstWhere((i) => i.id == 'infy');
      expect(back.units, 8);
      expect(back.isin, isNull);
      expect(repo.imports, isEmpty);
    });

    test('import record round-trips', () {
      final r = ImportRecord(
        id: 'x',
        kind: ImportKind.dematCas,
        fileName: 'a.pdf',
        memberId: 'm',
        at: DateTime(2026, 11, 1, 10),
        createdIds: const ['a'],
        previous: const {
          'b': {'name': 'B', 'units': 1.0},
        },
        txnIds: const ['t'],
      );
      expect(ImportRecord.fromMap('x', r.toMap()).toMap(), r.toMap());
    });
  });
}
