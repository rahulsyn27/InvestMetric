// Layouts found in real statements (Phase 2): an older TRACES Form 26AS, the
// MFCentral CAS summary and NSDL's own CAS. Rebuilt here with made-up names
// and amounts so the fixes stay fixed.
import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/logic/ais_parser.dart';
import 'package:invest_tracker/logic/amfi.dart';
import 'package:invest_tracker/logic/broker_pdf.dart';
import 'package:invest_tracker/logic/demat_cas_parser.dart';
import 'package:invest_tracker/logic/form26as_parser.dart';
import 'package:invest_tracker/logic/mf_cas_parser.dart';

void main() {
  test('Form 26AS read in drawing order: cells one by one, dates wrapped', () {
    // What the PDF library gives as plain text: a piece per cell, dates
    // split over two pieces, and an amount split at the decimal point.
    const text = '''
Form 26AS
Permanent Account Number (PAN) ABCDE1234F Financial Year 2019-20 Assessment Year 2020-21
PART A - Details of Tax Deducted at Source
Sr. No. Name of Deductor TAN of Deductor Total Amount Paid/ Credited Total Tax Deducted # Total TDS Deposited
1
SOME ENGINEERING
LIMITED
ABCD12345E
300000.00
30000.00
30000.00
Sr. No. Section 1 Transaction Date Status of Booking* Date of Booking Remarks** Amount Paid / Credited
1
192
31-
Mar-2020
F
24-
Jun-2020
-
100000.00
12000.00
12000.
00
2
192
29-
Feb-2020
F
24-
Jun-2020
-
200000.00
18000.00
18000.00
PART A1 - Details of Tax Deducted at Source for 15G / 15H
No Transactions Present
PART C - Details of Tax Paid (other than TDS or TCS)
1
0021
300
5000.00
0.00
0.00
0.00
5000.00
0510308
14-Jul-2020
12345
''';
    final r = parseForm26asLines(form26asLinesFromText(text));
    expect(r.year?.label, '2019-20');
    final rec = r.records.single;
    expect(rec.code, 'TDS-192');
    expect(rec.source, 'SOME ENGINEERING LIMITED');
    expect(rec.tan, 'ABCD12345E');
    expect(rec.entries, hasLength(2));
    expect(rec.entries.first.date, DateTime(2020, 3, 31));
    expect(rec.entries.first.tdsDeposited, 12000);
    expect(rec.tdsDeducted, 30000);
    // The deductor's own total is kept to check the lines against.
    expect(rec.tdsTotal, 30000);
    final paid = r.payments.single;
    expect(paid.amount, 5000);
    expect(paid.minorHead, '300');
    expect(paid.date, DateTime(2020, 7, 14));
  });

  test('MFCentral CAS summary: no ISIN, names wrapped around the row', () {
    final r = parseMfCasLines([
      'Consolidated Account Summary',
      '( As on Date: 05-Dec-2026110 )',
      'Invested Value Balance Market Value Gain/Loss',
      'Folio No. Scheme Details NAV Date NAV',
      'f(INRf) Units f(INRf) f(Absolutef)',
      '2,000.00',
      '12345678 Some Contra Fund - Regular Plan - Growth 10,000.00 100.000 04-Dec-2026 120.0000 12,000.00',
      'b(+20.00%b)',
      'Another Multi Asset Fund of Fund - Regular Plan b(500.00b)',
      '98765432101 5,000.00 450.000 04-Dec-2026 10.0000 4,500.00',
      'Growth b(-10.00%b)',
      'Third Mid Cap Fund-Regular Plan-Growth b(Formerly known 0.00',
      '55555 0.00 0.000 04-Dec-2026 19.4460 0.00',
      'as Third Midcap Fund-Regular Plan-Growthb) b(+0.00%b)',
      'Total 16,500.00',
      'Client Id Scheme Details NAV Date NAV',
      '12081600-33299050 SOME INDEX FUND-DIRECT-GROWTH 0.00 0.0000 0.0000 0.00',
      'b(+0.00%b)',
    ]);
    expect(r.isSummary, isTrue);
    expect(r.statementDate, DateTime(2026, 12, 5));
    expect(r.schemes.map((s) => s.name), [
      'Some Contra Fund - Regular Plan - Growth',
      'Another Multi Asset Fund of Fund - Regular Plan Growth',
      'Third Mid Cap Fund-Regular Plan-Growth (Formerly known as Third '
          'Midcap Fund-Regular Plan-Growth)',
      'SOME INDEX FUND-DIRECT-GROWTH',
    ]);
    final first = r.schemes.first;
    expect(first.folio, '12345678');
    expect(first.costValue, 10000);
    expect(first.closingUnits, 100);
    expect(first.navDate, DateTime(2026, 12, 4));
    expect(first.nav, 120);
    expect(first.marketValue, 12000);
    expect(r.schemes[1].folio, '98765432101');
    expect(r.schemes[1].closingUnits, 450);
    expect(r.schemes.last.folio, '12081600-33299050');
    expect(r.schemes.last.navDate, isNull);
    final items = casToItems(r);
    expect(items[0].avgCost, 100);
    expect(items[2].units, 0);
  });

  test('funds without ISIN link to AMFI by exact name, if unique', () {
    final d = DateTime(2026, 12, 4);
    final find = schemeFinder([
      AmfiScheme(
        code: '1',
        name: 'Some Contra Fund - Regular Plan - Growth',
        nav: 1,
        date: d,
        isins: ['INF000A01AA1'],
      ),
      AmfiScheme(
        code: '2',
        name: 'Some Contra Fund - Direct Plan - Growth',
        nav: 1,
        date: d,
      ),
      AmfiScheme(code: '3', name: 'Twin Fund - Growth', nav: 1, date: d),
      AmfiScheme(code: '4', name: 'TWIN FUND – GROWTH', nav: 1, date: d),
    ]);
    expect(find('INF000A01AA1', 'anything')?.code, '1');
    expect(find(null, 'SOME CONTRA FUND - REGULAR PLAN - GROWTH')?.code, '1');
    expect(find(null, 'Some Contra Fund Direct Plan Growth')?.code, '2');
    expect(find(null, 'Twin Fund - Growth'), isNull); // two schemes share it
    expect(find(null, 'Some Contra Fund - Growth'), isNull);
  });

  test('NSDL CAS: DP name above the IDs, names wrapped above and below', () {
    final r = parseDematCasLines([
      'NSDL ID: 100000001',
      'Statement 01-Oct-2026 for the period 31-Oct-2026 from 01-Oct-2026 to 31-Oct-2026',
      'SOME SECURITIES LIMITED',
      'NSDL NSDL Demat Account DP ID:IN300111 Client ID:12345678 1 10.80',
      'BIG BROKING SERVICES LIMITED',
      'CDSL CDSL Demat Account DP ID:12010000 Client ID:41500000 3 51,000.00',
      'Mutual Fund Folios 2 Folios 2 1,00,000.00',
      'NSDL Demat Account ACCOUNT HOLDER',
      'SOME SECURITIES LIMITED RAVI K (PAN: [ABXXXXXX4F])',
      'DP ID : IN300111 Client ID: 12345678',
      'Equities (E)',
      'ISIN Company Name Face Value No. of Shares Market Price Value',
      'INE000A01011',
      'TINY POWER LIMITED 1.00 120 0.09 10.80',
      'NOT LISTED',
      'Sub Total 10.80',
      'CDSL Demat Account ACCOUNT HOLDER',
      'BIG BROKING SERVICES LIMITED RAVI K (PAN: [ABXXXXXX4F])',
      'DP ID : 12010000 Client ID: 41500000',
      'ISIN SECURITY Free Bal. Locked Bal. Market Price / Value in',
      '100.000 0.000 0.000',
      'MOTOR PARTS LIMITED - NEW EQUITY SHARES OF',
      'INE000B01022 100.000 0.000 0.000 120.00 12,000.00',
      'RS. 10/- AFTER CAPITAL REDUCTION',
      '0.000 0.000 0.000',
      '20.000 0.000 0.000',
      'INE000C01033 GLASSES LIMITED # EQUITY SHARES 20.000 0.000 0.000 900.00 18,000.00',
      '0.000 0.000 0.000',
      'NATIONAL TRADING HOUSE OF INDIA 10.000 0.000 0.000',
      'INE000D01044 LIMITED#EQUITY SHARES WITH FACE VALUE RE. 1/- 10.000 0.000 0.000 2,100.00 21,000.00',
      'AFTER SUBDIVISION 0.000 0.000 0.000',
      'Sub Total 51,000.00',
      'Mutual Fund Folios (F)',
      'ISIN UCC ISIN Description Folio No. No. of Units',
      'INF000K01AA1 Some Flexi Cap Fund - Regular',
      '1234567 1,000.000 50.0000 50,000.00 55.0000 55,000.00 5,000.00',
      'NOT AVAILABLE Plan Growth',
      'Transactions',
      'DP ID : 12010000 Client ID: 41500000',
      'INE000B01022 Sold 10.000 120.00 1,200.00',
    ]);
    expect(r.statementDate, DateTime(2026, 10, 31));
    expect(r.accounts.map((a) => (a.dpName, a.dpId, a.clientId)), [
      ('SOME SECURITIES LIMITED', 'IN300111', '12345678'),
      ('BIG BROKING SERVICES LIMITED', '12010000', '41500000'),
    ]);
    final tiny = r.accounts.first.holdings.single;
    expect(tiny.name, 'TINY POWER LIMITED');
    expect(tiny.quantity, 120);
    expect(tiny.value, 10.8);
    final cdsl = r.accounts.last.holdings;
    expect(cdsl.map((h) => cleanSecurityName(h.name)), [
      'MOTOR PARTS LIMITED',
      'GLASSES LIMITED',
      'NATIONAL TRADING HOUSE OF INDIA LIMITED',
    ]);
    expect(cdsl.map((h) => h.quantity), [100, 20, 10]);
    expect(cdsl.every((h) => h.quantity * h.price! == h.value), isTrue);
  });

  test(
    'broker holdings PDF: letters joined, names wrapped, figures checked',
    () {
      // Every letter is its own word, as in Motilal Oswal's PDF.
      List<PdfWord> line(double y, List<(double, String)> cells) => [
        for (final (x, text) in cells)
          for (final (i, ch) in text.split('').indexed)
            if (ch != ' ') PdfWord(ch, x + i * 4, y, width: 4, height: 8),
      ];
      final lines = [
        line(0, [
          (10, 'Sector'),
          (80, 'Security'),
          (150, 'ISIN'),
          (200, 'Qty'),
        ]),
        line(10, [(0, 'Banks'), (55, 'SOME BANK')]),
        line(20, [
          (125, 'INE000A01011'),
          (
            200,
            '- - - 750 20.11 15,083.80 750 20.11 15,083.80 17.73 13,297.50',
          ),
        ]),
        line(30, [(55, 'LIMITED')]),
        line(40, [(0, 'Auto'), (55, 'WHEEL MOTORS LTD-')]),
        line(50, [(55, '(FORMERLY WHEEL')]),
        line(60, [
          (125, 'INE000B01022'),
          (
            200,
            '100 84.00 10,000.00 - - - 100 84.00 8,400.00 100.00 10,000.00',
          ),
        ]),
        line(70, [(55, 'AUTO LTD)')]),
        line(80, [(0, 'Equity Total 23,483.80')]),
      ].map(joinLetters).toList();
      expect(lines[1].map((w) => w.text), ['Banks', 'SOME', 'BANK']);
      final rows = brokerHoldingsRows(lines);
      expect(rows.first, brokerPdfHeader);
      expect(rows.sublist(1), [
        [
          'SOME BANK LIMITED',
          'INE000A01011',
          '750',
          '20.11',
          '15,083.80',
          '17.73',
          '13,297.50',
        ],
        [
          'WHEEL MOTORS LTD',
          'INE000B01022',
          '100',
          '84.00',
          '8,400.00',
          '100.00',
          '10,000.00',
        ],
      ]);
    },
  );
}
