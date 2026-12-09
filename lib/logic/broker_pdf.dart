import 'dart:typed_data';

import 'ais_parser.dart' show PdfWord, groupIntoLines;
import 'ais_pdf.dart';
import 'spreadsheet.dart';

/// Reads a broker's holdings report PDF (Motilal Oswal's "Holding Report")
/// into rows for the broker-file import, as if it were a spreadsheet:
/// Security, ISIN, Quantity, Avg Price, Invested Amount, Market Price,
/// Market Value.
///
/// Rows are found by their ISIN and figures, not by column positions: on
/// the ISIN's line, the five figures where quantity × average price ≈
/// invested amount and quantity × market price ≈ market value. A long
/// security name wraps over several lines; each row starts at the line
/// where its sector (the first column) is printed.
Sheet readBrokerHoldingsPdf(Uint8List bytes, {String? password}) {
  List<PdfWord> words;
  try {
    words = readPdfWords(bytes);
  } on AisPdfException catch (e) {
    if (e.error != AisPdfError.needsPassword ||
        password == null ||
        password.isEmpty) {
      rethrow;
    }
    words = readPdfWords(bytes, password: password);
  }
  return brokerHoldingsRows(groupIntoLines(words).map(joinLetters).toList());
}

const brokerPdfHeader = [
  'Security',
  'ISIN',
  'Quantity',
  'Avg Price',
  'Invested Amount',
  'Market Price',
  'Market Value',
];

/// Some PDFs give every letter as its own word: joins letters that touch
/// into words. A line already made of words is left as it is.
List<PdfWord> joinLetters(List<PdfWord> line) {
  final out = <PdfWord>[];
  for (final w in line) {
    final last = out.isEmpty ? null : out.last;
    if (last != null &&
        last.page == w.page &&
        w.x - (last.x + last.width) < 0.1 * w.height &&
        w.x >= last.x) {
      out[out.length - 1] = PdfWord(
        last.text + w.text,
        last.x,
        last.y,
        width: w.x + w.width - last.x,
        height: last.height,
        page: last.page,
      );
    } else {
      out.add(w);
    }
  }
  return out;
}

final _isin = RegExp(r'^IN[A-Z0-9]{10}$');

double? _figure(String s) {
  final neg = s.startsWith('(') && s.endsWith(')');
  final v = double.tryParse(s.replaceAll(RegExp(r'[(),]'), ''));
  if (v == null) return null;
  return neg ? -v : v;
}

/// "HERO MOTORS LTD- (FORMERLY HERO AUTO LTD-…)" → "HERO MOTORS LTD".
String _tidyName(String name) => name
    .replaceAll(
      RegExp(r'\s*\((?:FORMERLY|ERSTWHILE|EARLIER)\b.*$', caseSensitive: false),
      '',
    )
    .replaceAll(RegExp(r'\s*-\s*$'), '')
    .trim();

bool _close(double a, double b) => (a - b).abs() <= 1 + b.abs() * 0.01;

/// Rows of the holdings table, from lines of words (see
/// [readBrokerHoldingsPdf]). Returns the header row first.
Sheet brokerHoldingsRows(List<List<PdfWord>> lines) {
  final rows = <List<String>>[brokerPdfHeader];
  double? securityX; // where the security name column starts
  double? isinX; // and where it ends
  var inTable = false;
  var name = <String>[];
  List<String>? figures; // the open row, waiting for the rest of its name
  String? isin;

  void close() {
    final f = figures;
    if (f != null && isin != null) {
      rows.add([_tidyName(name.join(' ')), isin!, ...f]);
    }
    figures = null;
    isin = null;
    name = [];
  }

  for (final line in lines) {
    final text = line.map((w) => w.text).join(' ');
    final lower = text.toLowerCase();
    final isinAt = line.indexWhere((w) => _isin.hasMatch(w.text));

    // Table header: "Sector Security ISIN … Qty Avg Price …"
    if (isinAt < 0 &&
        line.any((w) => w.text == 'ISIN') &&
        line.any((w) => w.text.toLowerCase() == 'security')) {
      close();
      // Headings sit over the middle of their columns: the edges between
      // columns are halfway between neighbouring headings.
      final sec = line.firstWhere((w) => w.text.toLowerCase() == 'security').x;
      final isinHead = line.firstWhere((w) => w.text == 'ISIN').x;
      final sector = line
          .where((w) => w.text.toLowerCase() == 'sector')
          .firstOrNull
          ?.x;
      securityX = sector == null ? sec - 2 : (sector + sec) / 2;
      isinX = (sec + isinHead) / 2;
      inTable = true;
      continue;
    }
    if (!inTable) continue;
    final pageLine = RegExp(r'\bpage \d+ of \d+').hasMatch(lower);
    if (pageLine ||
        RegExp(r'\btotal\b').hasMatch(lower) ||
        lower.contains('this document') ||
        lower.contains('no record found')) {
      close();
      if (!pageLine) inTable = false;
      continue;
    }

    final sx = securityX ?? 0;
    final ix = isinX ?? double.infinity;
    // A sector printed in the first column starts the next row.
    final hasSector = line.any((w) => w.x < sx);
    if (hasSector && figures != null) close();
    final nameWords = [
      for (final w in line)
        if (w.x >= sx && w.x < ix && !_isin.hasMatch(w.text)) w.text,
    ];

    if (isinAt >= 0) {
      final after = line.sublist(isinAt + 1).map((w) => w.text).toList();
      List<String>? found;
      for (var i = 0; i + 4 < after.length && found == null; i++) {
        final v = [for (var j = i; j < i + 5; j++) _figure(after[j])];
        if (v.any((x) => x == null)) continue;
        final [q!, avg!, invested!, price!, value!] = v;
        if (q > 0 && _close(q * avg, invested) && _close(q * price, value)) {
          found = after.sublist(i, i + 5);
        }
      }
      if (figures != null) close();
      name.addAll(nameWords);
      isin = line[isinAt].text;
      // Kept even without figures, so the import lists it as skipped.
      figures = found ?? ['', '', '', '', ''];
      continue;
    }
    name.addAll(nameWords);
  }
  close();
  return rows;
}
