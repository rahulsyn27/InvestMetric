import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Password of the fixture: date of birth 01/01/1960 as DDMMYYYY.
const form26asFixturePassword = '01011960';

/// Builds a PDF laid out like Form 26AS from TRACES (made-up data): two
/// deductors (salary and bank interest, one name wrapping onto a second
/// line), a 15G/15H entry, a TCS entry, a tax payment and a refund.
/// Pass an empty [password] for an unprotected file.
Uint8List buildForm26asFixturePdf({String password = form26asFixturePassword}) {
  final doc = PdfDocument();
  final page = doc.pages.add();
  final g = page.graphics;
  final f = PdfStandardFont(PdfFontFamily.helvetica, 7);

  void row(double y, List<(double, String)> cells) {
    for (final (x, text) in cells) {
      g.drawString(text, f, bounds: Rect.fromLTWH(x, y, 300, 12));
    }
  }

  List<(double, String)> summary(
    String n,
    String name,
    String tan,
    String paid,
    String tds,
  ) => [(2, n), (24, name), (250, tan), (330, paid), (400, tds), (460, tds)];

  List<(double, String)> credit(
    String n,
    String section,
    String date,
    String status,
    String booked,
    String paid,
    String tds,
  ) => [
    (30, n),
    (50, section),
    (90, date),
    (150, status),
    (170, booked),
    (230, '-'),
    (330, paid),
    (400, tds),
    (460, tds),
  ];

  row(0, [(0, 'Annual Tax Statement (Form 26AS)')]);
  row(14, [
    (0, 'Permanent Account Number (PAN)'),
    (160, 'ABCDE1234F'),
    (260, 'Current Status of PAN'),
    (360, 'Active'),
  ]);
  row(28, [
    (0, 'Financial Year'),
    (80, '2025-26'),
    (200, 'Assessment Year'),
    (290, '2026-27'),
  ]);
  row(50, [(0, 'PART-I - Details of Tax Deducted at Source')]);
  row(64, [
    (0, 'Sr. No.'),
    (24, 'Name of Deductor'),
    (250, 'TAN of Deductor'),
    (330, 'Total Amount Paid / Credited'),
    (400, 'Total Tax Deducted'),
    (460, 'Total TDS Deposited'),
  ]);
  row(
    78,
    summary(
      '1',
      'ACME STEEL LIMITED',
      'MUMA12345B',
      '14,40,000.00',
      '96,000.00',
    ),
  );
  row(92, [
    (30, 'Sr. No.'),
    (50, 'Section'),
    (90, 'Transaction Date'),
    (150, 'Status of Booking'),
    (170, 'Date of Booking'),
    (230, 'Remarks'),
    (330, 'Amount Paid / Credited'),
    (400, 'Tax Deducted'),
    (460, 'TDS Deposited'),
  ]);
  row(
    106,
    credit(
      '1',
      '192',
      '31-Mar-2026',
      'F',
      '15-May-2026',
      '7,20,000.00',
      '48,000.00',
    ),
  );
  row(
    120,
    credit(
      '2',
      '192',
      '30-Sep-2025',
      'F',
      '15-Nov-2025',
      '7,20,000.00',
      '48,000.00',
    ),
  );
  row(
    140,
    summary('2', 'STATE BANK OF', 'BLRS12345C', '60,000.00', '6,000.00'),
  );
  row(152, [(24, 'INDIA')]);
  row(
    166,
    credit(
      '1',
      '194A',
      '31-Mar-2026',
      'F',
      '15-May-2026',
      '30,000.00',
      '3,000.00',
    ),
  );
  row(
    180,
    credit(
      '2',
      '194N',
      '30-Sep-2025',
      'F',
      '15-Nov-2025',
      '30,000.00',
      '3,000.00',
    ),
  );
  row(204, [(0, 'PART-II - Details of Tax Deducted at Source for 15G / 15H')]);
  row(218, summary('1', 'CANARA BANK', 'BLRC00001A', '20,000.00', '0.00'));
  row(
    232,
    credit('1', '194A', '31-Dec-2025', 'F', '15-Feb-2026', '20,000.00', '0.00'),
  );
  row(256, [(0, 'PART-VI - Details of Tax Collected at Source')]);
  row(
    270,
    summary(
      '1',
      'GLOBE TRAVELS PVT LTD',
      'DELG11111G',
      '5,00,000.00',
      '25,000.00',
    ),
  );
  row(
    284,
    credit(
      '1',
      '206CO',
      '10-Jan-2026',
      'F',
      '15-Feb-2026',
      '5,00,000.00',
      '25,000.00',
    ),
  );
  row(308, [(0, 'PART-III - Details of Tax Paid (other than TDS or TCS)')]);
  row(322, [
    (2, '1'),
    (24, '0021'),
    (70, '100'),
    (110, '15,000.00'),
    (160, '0.00'),
    (200, '0.00'),
    (240, '0.00'),
    (280, '15,000.00'),
    (340, '0510308'),
    (390, '14-Sep-2025'),
    (450, '12345'),
  ]);
  row(346, [(0, 'PART-VII - Details of Paid Refund')]);
  row(360, [
    (2, '1'),
    (24, '2025-26'),
    (80, 'ECS'),
    (130, 'Refund'),
    (230, '61,480.00'),
    (300, '1,200.00'),
    (380, '30-Oct-2025'),
  ]);

  if (password.isNotEmpty) {
    doc.security.userPassword = password;
    doc.security.algorithm = PdfEncryptionAlgorithm.aesx256Bit;
  }
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}

/// The same statement as TRACES' text export (fields separated by `^`).
const form26asFixtureText = '''
Annual Tax Statement^Form 26AS
Financial Year^2025-26^Assessment Year^2026-27
PART-I - Details of Tax Deducted at Source
Sr. No.^Name of Deductor^TAN of Deductor^^^Total Amount Paid / Credited^Total Tax Deducted^Total TDS Deposited
1^ACME STEEL LIMITED^MUMA12345B^^^1440000.00^96000.00^96000.00
^Sr. No.^Section^Transaction Date^Status of Booking^Date of Booking^Remarks^Amount Paid / Credited^Tax Deducted^TDS Deposited
^1^192^31-Mar-2026^F^15-May-2026^^720000.00^48000.00^48000.00
^2^192^30-Sep-2025^F^15-Nov-2025^^720000.00^48000.00^48000.00
2^STATE BANK OF INDIA^BLRS12345C^^^60000.00^6000.00^6000.00
^1^194A^31-Mar-2026^F^15-May-2026^^30000.00^3000.00^3000.00
^2^194N^30-Sep-2025^F^15-Nov-2025^^30000.00^3000.00^3000.00
''';
