import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// PAN used as the password of both CAS fixtures.
const casPassword = 'ABCDE1234F';

Uint8List _pdf(List<(double, List<(double, String)>)> rows, String password) {
  final doc = PdfDocument();
  final page = doc.pages.add();
  final g = page.graphics;
  final f = PdfStandardFont(PdfFontFamily.helvetica, 7);
  for (final (y, cells) in rows) {
    for (final (x, text) in cells) {
      g.drawString(text, f, bounds: Rect.fromLTWH(x, y, 400, 12));
    }
  }
  if (password.isNotEmpty) {
    doc.security.userPassword = password;
    doc.security.algorithm = PdfEncryptionAlgorithm.aesx256Bit;
  }
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}

/// A detailed CAMS / KFintech CAS (made-up data): two AMCs, a SIP fund with
/// stamp duty and a redemption, a fund whose name wraps above its ISIN, and
/// a fully redeemed fund.
Uint8List buildMfCasFixturePdf({String password = casPassword}) {
  List<(double, String)> txn(
    String date,
    String desc,
    String amount, [
    String? units,
    String? nav,
    String? bal,
  ]) => [
    (0, date),
    (60, desc),
    (250, amount),
    if (units != null) (320, units),
    if (nav != null) (380, nav),
    if (bal != null) (440, bal),
  ];
  var y = 0.0;
  final rows = <(double, List<(double, String)>)>[];
  void add(List<(double, String)> cells) {
    rows.add((y, cells));
    y += 13;
  }

  add([(0, 'Consolidated Account Statement')]);
  add([(0, '01-Apr-2024 To 31-Oct-2026')]);
  add([(0, 'HDFC Mutual Fund')]);
  add([
    (0, 'Folio No: 1234567 / 89'),
    (120, 'PAN: ABCDE1234F'),
    (220, 'KYC: OK'),
    (280, 'PAN: OK'),
  ]);
  add([(0, 'RAVI KUMAR')]);
  add([
    (
      0,
      'B205-HDFC Flexi Cap Fund - Direct Plan - Growth Option (Advisor: DIRECT) ISIN: INF179K01UT0 Registrar : CAMS',
    ),
  ]);
  add([(0, 'Opening Unit Balance: 0.000')]);
  add(
    txn(
      '10-Sep-2026',
      'Systematic Investment (1)',
      '4,999.75',
      '3.512',
      '1,423.597',
      '3.512',
    ),
  );
  add(txn('10-Sep-2026', '*** Stamp Duty ***', '0.25'));
  add(
    txn(
      '10-Oct-2026',
      'Systematic Investment (2)',
      '4,999.75',
      '3.440',
      '1,453.300',
      '6.952',
    ),
  );
  add(txn('10-Oct-2026', '*** Stamp Duty ***', '0.25'));
  add(
    txn(
      '15-Oct-2026',
      'Redemption',
      '(2,906.60)',
      '(2.000)',
      '1,453.300',
      '4.952',
    ),
  );
  add([
    (0, 'Closing Unit Balance: 4.952'),
    (130, 'NAV on 31-Oct-2026: INR 1,500.000'),
    (260, 'Total Cost Value: 7,092.50'),
    (360, 'Market Value on 31-Oct-2026: INR 7,428.00'),
  ]);
  add([(0, 'ICICI Prudential Mutual Fund')]);
  add([(0, 'Folio No: 99887766'), (120, 'PAN: ABCDE1234F'), (220, 'KYC: OK')]);
  add([(0, 'ICICI Prudential Nifty 50 Index Fund - Direct Plan')]);
  add([(0, '8042 - Growth ISIN: INF109K012R6 Registrar : CAMS')]);
  add([(0, 'Opening Unit Balance: 100.000')]);
  add(
    txn('05-May-2025', 'Purchase', '10,000.00', '50.000', '200.000', '150.000'),
  );
  add([
    (0, 'Closing Unit Balance: 150.000'),
    (130, 'NAV on 31-Oct-2026: INR 250.0000'),
    (260, 'Total Cost Value: 28,000.00'),
    (360, 'Valuation on 31-Oct-2026: INR 37,500.00'),
  ]);
  add([
    (
      0,
      'P8030-ICICI Prudential Liquid Fund - Direct Growth ISIN: INF109K01VQ1 Registrar : CAMS',
    ),
  ]);
  add([(0, 'Opening Unit Balance: 10.000')]);
  add(
    txn(
      '01-Jun-2025',
      'Redemption',
      '(3,500.00)',
      '(10.000)',
      '350.000',
      '0.000',
    ),
  );
  add([
    (0, 'Closing Unit Balance: 0.000'),
    (130, 'NAV on 31-Oct-2026: INR 380.0000'),
    (260, 'Total Cost Value: 0.00'),
    (360, 'Market Value on 31-Oct-2026: INR 0.00'),
  ]);
  return _pdf(rows, password);
}

/// A demat CAS (made-up data) with a CDSL account at Motilal Oswal and an
/// NSDL account at Zerodha: shares, a gold ETF, an SGB and a wrapped name.
Uint8List buildDematCasFixturePdf({String password = casPassword}) {
  List<(double, String)> holding(String isin, String name, List<String> nums) =>
      [
        (0, isin),
        (70, name),
        for (final (i, n) in nums.indexed) (230.0 + i * 45, n),
      ];
  var y = 0.0;
  final rows = <(double, List<(double, String)>)>[];
  void add(List<(double, String)> cells) {
    rows.add((y, cells));
    y += 13;
  }

  add([(0, 'NSDL Consolidated Account Statement')]);
  add([(0, 'Statement for the period from 01-Oct-2026 to 31-Oct-2026')]);
  add([(0, 'DP Name : MOTILAL OSWAL FINANCIAL SERVICES LIMITED')]);
  add([(0, 'BO ID : 1208160012345678')]);
  add([
    (0, 'ISIN'),
    (70, 'Security'),
    (230, 'Current Bal'),
    (275, 'Free Bal'),
    (320, 'Pledged'),
    (365, 'Price'),
    (410, 'Value'),
  ]);
  add(
    holding('INE009A01021', 'INFOSYS LIMITED#EQUITY SHARES', [
      '10.000',
      '10.000',
      '0.000',
      '1,800.00',
      '18,000.00',
    ]),
  );
  add(
    holding('INE040A01034', 'HDFC BANK LIMITED - NEW', [
      '20.000',
      '15.000',
      '5.000',
      '1,700.00',
      '34,000.00',
    ]),
  );
  add([(70, 'EQUITY SHARES')]);
  add(
    holding('INF204KB17I5', 'NIPPON INDIA ETF GOLD BEES', [
      '100.000',
      '100.000',
      '0.000',
      '80.00',
      '8,000.00',
    ]),
  );
  add([
    (0, 'DP Name : ZERODHA BROKING LIMITED'),
    (200, 'DP ID : IN303028'),
    (290, 'Client ID : 87654321'),
  ]);
  add(
    holding('IN0020200153', 'SGB 2020-21 SERIES V', [
      '8.000',
      '8.000',
      '0.000',
      '7,500.00',
      '60,000.00',
    ]),
  );
  return _pdf(rows, password);
}

/// A Motilal Oswal style "Holding Report" PDF (made-up data): sector in the
/// first column, names wrapped over several lines, figures on the ISIN's
/// line with "-" for empty short / long term columns.
Uint8List buildBrokerHoldingsFixturePdf({String password = casPassword}) {
  var y = 0.0;
  final rows = <(double, List<(double, String)>)>[];
  void add(List<(double, String)> cells) {
    rows.add((y, cells));
    y += 13;
  }

  add([(0, 'Holding Report All Products')]);
  add([(0, 'DIRECT EQUITY')]);
  add([
    (10, 'Sector'),
    (80, 'Security'),
    (150, 'ISIN'),
    (200, 'ST Qty'),
    (330, 'Qty'),
    (360, 'Avg Price'),
    (420, 'Market Value'),
  ]);
  add([(0, 'Banks'), (55, 'SOME BANK')]);
  add([
    (125, 'INE000A01011'),
    (
      200,
      '- - - 750 20.11 15,083.80 750 20.11 15,083.80 17.73 13,297.50 - (1786.30)',
    ),
  ]);
  add([(55, 'LIMITED')]);
  add([(0, 'Auto Parts'), (55, 'WHEEL MOTORS LTD-')]);
  add([(55, '(FORMERLY WHEEL')]);
  add([
    (125, 'INE000B01022'),
    (
      200,
      '100 84.00 10,000.00 - - - 100 84.00 8,400.00 100.00 10,000.00 - 1,600.00',
    ),
  ]);
  add([(55, 'AUTO LTD)')]);
  add([(0, 'Equity Total - - - 23,483.80 - 23,297.50')]);
  return _pdf(rows, password);
}

/// A Zerodha-style holdings CSV with a title line above the headers.
const zerodhaCsv = '''
Holdings as on 31-Oct-2026
Instrument,ISIN,Qty.,Avg. cost,LTP,Cur. val,P&L,Net chg.,Day chg.
INFY,INE009A01021,10,"1,500.00",1800,18000,3000,20.00%,1.2%
TCS,INE467B01029,5,3200,4000,20000,4000,25.00%,-0.5%
Total,,,,,38000,7000,,
''';

/// A minimal .xlsx with one sheet (shared strings + inline numbers).
Uint8List buildXlsx(List<List<Object>> rows) {
  final strings = <String>[];
  int sIndex(String s) {
    final i = strings.indexOf(s);
    if (i >= 0) return i;
    strings.add(s);
    return strings.length - 1;
  }

  String col(int i) => String.fromCharCode(65 + i);
  final sheetRows = StringBuffer();
  for (final (r, row) in rows.indexed) {
    sheetRows.write('<row r="${r + 1}">');
    for (final (c, v) in row.indexed) {
      final ref = '${col(c)}${r + 1}';
      if (v is num) {
        sheetRows.write('<c r="$ref"><v>$v</v></c>');
      } else {
        sheetRows.write('<c r="$ref" t="s"><v>${sIndex(v as String)}</v></c>');
      }
    }
    sheetRows.write('</row>');
  }
  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  final files = {
    'xl/workbook.xml':
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="Holdings" sheetId="1" r:id="rId1"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="worksheet" Target="worksheets/holdings.xml"/>'
        '</Relationships>',
    'xl/sharedStrings.xml':
        '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '${strings.map((s) => '<si><t>${esc(s)}</t></si>').join()}</sst>',
    'xl/worksheets/holdings.xml':
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData>$sheetRows</sheetData></worksheet>',
  };
  final archive = Archive();
  for (final e in files.entries) {
    final data = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
