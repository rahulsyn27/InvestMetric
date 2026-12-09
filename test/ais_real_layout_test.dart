// Layouts found in real AIS PDFs from the e-filing portal (Phase 2), rebuilt
// here with made-up names and amounts so the fixes stay fixed.
import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/logic/ais_parser.dart';
import 'package:invest_tracker/logic/pdf_cmap_fix.dart';

/// One line of words: each cell is split into words placed left to right.
List<PdfWord> _line(double y, List<(double, String)> cells) => [
  for (final (x, text) in cells)
    for (final (i, w) in text.split(' ').indexed) PdfWord(w, x + i * 0.1, y),
];

const _infoHeader = [
  (0.0, 'SR. NO.'),
  (24.0, 'INFORMATION CODE'),
  (148.0, 'INFORMATION DESCRIPTION'),
  (279.0, 'INFORMATION SOURCE'),
  (440.0, 'COUNT'),
  (490.0, 'AMOUNT'),
];

AisParseResult _parse(List<List<PdfWord>> lines) => parseAis(lines);

void main() {
  test('codes split after a hyphen, or with lower-case parts, are read', () {
    final r = _parse([
      _line(0, [(0, 'Part B2- Information relating to SFT')]),
      _line(10, _infoHeader),
      _line(20, [
        (2, '1'),
        (24, 'SFT-17-'),
        (60, 'LES(M)'),
        (148, 'Sale of listed equity share'),
        (279, 'Some Depository Ltd (AAAAA1111A.AA111)'),
        (450, '30'),
        (490, '2,00,000.00'),
      ]),
      _line(30, _infoHeader),
      _line(40, [
        (2, '2'),
        (24, 'SFT-18(Pur)'),
        (148, 'Purchase of mutual funds'),
        (279, 'Some Registrar - Some Fund'),
        (450, '4'),
        (490, '1,00,000'),
      ]),
    ]);
    expect(r.records.map((x) => x.code), ['SFT-17-LES(M)', 'SFT-18(Pur)']);
    expect(r.records.first.amount, 200000);
    expect(r.records.first.count, 30);
  });

  test('Inactive (replaced) TDS lines are left out of the totals', () {
    final r = _parse([
      _line(0, [(0, 'Part B1- Information relating to TDS')]),
      _line(10, _infoHeader),
      _line(20, [
        (2, '1'),
        (24, 'TDS-194'),
        (148, 'Dividend received (Section 194)'),
        (279, 'SOME COMPANY LIMITED (MUMS12345A)'),
        (450, '1'),
        (490, '15'),
      ]),
      _line(30, [(0, 'SR. NO. QUARTER DATE OF PAYMENT/ CREDIT AMOUNT')]),
      _line(40, [(2, '1 Q2(Jul- Sep) 30/09/2022 15 2 2 Active')]),
      _line(50, [(2, '2 Q2(Jul- Sep) 30/09/2022 15 2 2 Inactive')]),
    ]);
    final rec = r.records.single;
    expect(rec.entries, hasLength(2));
    expect(rec.activeEntries, hasLength(1));
    expect(rec.tdsDeducted, 2);
    expect(rec.lastDate, DateTime(2022, 9, 30));
  });

  test('the salary annexure is read but not counted as TDS again', () {
    final r = _parse([
      _line(0, [(0, 'Part B7- Any other information')]),
      _line(10, [(0, 'Salary')]),
      _line(20, _infoHeader),
      _line(30, [
        (2, '1'),
        (24, 'TDS-'),
        (50, 'Ann.II-'),
        (80, 'SAL'),
        (148, 'Salary (TDS Annexure II)'),
        (279, 'ACME STEEL LIMITED (BLRA12345A)'),
        (450, '1'),
        (490, '12,00,000'),
      ]),
      _line(40, [
        (0, 'SR. NO. EMPLOYMENT START DATE EMPLOYMENT END DATE GROSS SALARY'),
      ]),
      // The header's second line, which used to stick to the source name.
      _line(50, [(300, '17(2) U/ S 17(3)')]),
      _line(60, [(2, '1 01/04/2025 31/03/2026 12,00,000 0 0 12,00,000 Active')]),
    ]);
    final rec = r.records.single;
    expect(rec.code, 'TDS-Ann.II-SAL');
    expect(rec.part, 'B7');
    expect(rec.source, 'ACME STEEL LIMITED');
    expect(rec.isSalary, isTrue);
    expect(rec.isTds, isFalse);
  });

  test('a tax payment with the heads in words is read; a demand is not this year\'s tax', () {
    final r = _parse([
      _line(0, [(0, 'Part B3- Information relating to payment of taxes')]),
      _line(10, [(0, 'SR. NO. FINANCIAL YEAR MAJOR HEAD MINOR HEAD TAX (A)')]),
      _line(20, [
        (2, '1 2017-18 Income Tax Outstanding 2 0 0 0 2 0001234 28/08/2023 7111 1234'),
      ]),
      _line(30, [
        (2, '2 2026-27 Income Tax Advance Tax 5,000 0 0 0 5,000 0001234 15/09/2026 7112 1235'),
      ]),
    ]);
    expect(r.payments.map((p) => (p.amount, p.minorHead)), [(2.0, '400'), (5000.0, '100')]);
    expect(r.payments.map((p) => p.countsAsPaidForYear), [false, true]);
  });

  group('font map repair', () {
    test('removes spaces inside hex strings only', () {
      const cmap =
          '/CIDSystemInfo << /Registry (Adobe) >> def\n'
          '1 beginbfrange\n<0003> <0004> [<0066 0069> <0020>]\nendbfrange';
      expect(
        fixCmapText(cmap),
        '/CIDSystemInfo << /Registry (Adobe) >> def\n'
        '1 beginbfrange\n<0003> <0004> [<00660069> <0020>]\nendbfrange',
      );
    });

    test('leaves a well-formed map alone', () {
      const cmap = '1 beginbfchar\n<0003> <0020>\nendbfchar';
      expect(fixCmapText(cmap), cmap);
    });
  });
}
