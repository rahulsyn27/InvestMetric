import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../models/investment.dart';
import 'import_plan.dart';

/// Rows of a CSV or .xlsx file, every cell as text.
typedef Sheet = List<List<String>>;

class SpreadsheetException implements Exception {
  const SpreadsheetException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads a .csv, .tsv / .txt or .xlsx file. Old .xls files aren't supported:
/// save them as .xlsx or .csv first.
Sheet readSpreadsheet(Uint8List bytes, String fileName) {
  final lower = fileName.toLowerCase();
  final isZip = bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  if (lower.endsWith('.xlsx') || isZip) return readXlsx(bytes);
  if (lower.endsWith('.xls') ||
      (bytes.length > 4 && bytes[0] == 0xD0 && bytes[1] == 0xCF)) {
    throw const SpreadsheetException(
      'Old .xls files can\'t be read. Open it and save it as .xlsx or .csv.',
    );
  }
  return parseCsv(utf8.decode(bytes, allowMalformed: true));
}

/// CSV with quotes; the delimiter (comma, semicolon or tab) is detected.
Sheet parseCsv(String text) {
  if (text.startsWith('﻿')) text = text.substring(1);
  final firstLines = text.split(RegExp(r'\r?\n')).take(10).join('\n');
  final delim = [',', ';', '\t'].reduce(
    (a, b) => a.allMatches(firstLines).length >= b.allMatches(firstLines).length
        ? a
        : b,
  );
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == delim) {
      row.add(cell.toString().trim());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString().trim());
      cell.clear();
      if (row.any((c) => c.isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  row.add(cell.toString().trim());
  if (row.any((c) => c.isNotEmpty)) rows.add(row);
  return rows;
}

int _colIndex(String ref) {
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c < 65 || c > 90) break;
    n = n * 26 + (c - 64);
  }
  return n - 1;
}

/// Reads the first sheet of an .xlsx workbook (text and numbers; dates come
/// out as Excel serial numbers, see [excelSerialDate]).
Sheet readXlsx(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const SpreadsheetException('Couldn\'t open this Excel file.');
  }
  String? read(String path) {
    final f = zip.findFile(path);
    if (f == null) return null;
    return utf8.decode(f.content, allowMalformed: true);
  }

  final shared = <String>[];
  final ss = read('xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in XmlDocument.parse(ss).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  // First sheet in workbook order.
  var sheetPath = 'xl/worksheets/sheet1.xml';
  final wb = read('xl/workbook.xml');
  final rels = read('xl/_rels/workbook.xml.rels');
  if (wb != null && rels != null) {
    final first = XmlDocument.parse(wb).findAllElements('sheet').firstOrNull;
    final rid =
        first?.getAttribute('r:id') ??
        first?.attributes.where((a) => a.name.local == 'id').firstOrNull?.value;
    final target = XmlDocument.parse(rels)
        .findAllElements('Relationship')
        .where((r) => r.getAttribute('Id') == rid)
        .firstOrNull
        ?.getAttribute('Target');
    if (target != null) {
      sheetPath = target.startsWith('/')
          ? target.substring(1)
          : 'xl/${target.replaceFirst(RegExp(r'^\./'), '')}';
    }
  }
  final sheet = read(sheetPath);
  if (sheet == null) {
    throw const SpreadsheetException('This Excel file has no sheet to read.');
  }

  final rows = <List<String>>[];
  for (final r in XmlDocument.parse(sheet).findAllElements('row')) {
    final cells = <int, String>{};
    var next = 0;
    for (final c in r.findElements('c')) {
      final ref = c.getAttribute('r');
      final idx = ref == null ? next : _colIndex(ref);
      next = idx + 1;
      final t = c.getAttribute('t');
      String value;
      if (t == 'inlineStr') {
        value = c.findAllElements('t').map((e) => e.innerText).join();
      } else {
        final v = c.findElements('v').firstOrNull?.innerText ?? '';
        value = t == 's'
            ? (shared.elementAtOrNull(int.tryParse(v) ?? -1) ?? '')
            : v;
      }
      cells[idx] = value.trim();
    }
    if (cells.isEmpty) continue;
    final width = cells.keys.reduce((a, b) => a > b ? a : b) + 1;
    final row = [for (var i = 0; i < width; i++) cells[i] ?? ''];
    if (row.any((c) => c.isNotEmpty)) rows.add(row);
  }
  return rows;
}

/// Excel stores dates as days since 30 Dec 1899.
DateTime? excelSerialDate(String s) {
  final n = double.tryParse(s);
  if (n == null || n < 20000 || n > 80000) return null;
  return DateTime(1899, 12, 30).add(Duration(days: n.floor()));
}

/// What a column holds.
enum Field {
  ignore('Ignore'),
  name('Name / symbol'),
  isin('ISIN'),
  units('Quantity / units'),
  avgCost('Average buy price'),
  invested('Amount invested'),
  price('Current price / NAV'),
  value('Current value'),
  date('Buy date'),
  folio('Folio / account');

  const Field(this.label);
  final String label;

  static Field fromName(String? n) =>
      Field.values.firstWhere((f) => f.name == n, orElse: () => Field.ignore);
}

/// Guesses a column from its header, e.g. "Avg. Buy Price" → average price.
/// Order matters: "Avg price" is a cost, not today's price.
Field guessField(String header) {
  final h = header
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  bool has(List<String> words) => words.any(h.contains);
  if (h.isEmpty) return Field.ignore;
  if (has(['isin'])) return Field.isin;
  if (has(['folio'])) return Field.folio;
  if (has([
    'avg',
    'average',
    'buy price',
    'cost price',
    'purchase price',
    'buy rate',
    'cost per',
  ])) {
    return Field.avgCost;
  }
  if (has([
    'invested',
    'buy value',
    'cost value',
    'purchase value',
    'investment value',
    'total cost',
    'buy amount',
    'invested amount',
  ])) {
    return Field.invested;
  }
  if (has(['p l', 'pnl', 'gain', 'loss', 'change', 'return', 'day'])) {
    return Field.ignore;
  }
  if (has([
    'market value',
    'current value',
    'present value',
    'value at',
    'holding value',
    'cur val',
    'curr val',
  ])) {
    return Field.value;
  }
  if (has([
    'qty',
    'quantity',
    'units',
    'shares',
    'balance',
    'no of',
    'holding qty',
  ])) {
    return Field.units;
  }
  if (has([
    'ltp',
    'cmp',
    'current price',
    'market price',
    'close',
    'last price',
    'nav',
    'rate',
    'price',
  ])) {
    return Field.price;
  }
  if (has(['value'])) return Field.value;
  if (has(['date'])) return Field.date;
  if (has([
    'name',
    'scheme',
    'security',
    'scrip',
    'stock',
    'instrument',
    'company',
    'symbol',
    'fund',
    'trading symbol',
  ])) {
    return Field.name;
  }
  return Field.ignore;
}

/// The row that holds the column titles: the first of the top rows where at
/// least two cells look like known headers (broker files often start with a
/// few title lines).
int findHeaderRow(Sheet rows) {
  for (var i = 0; i < rows.length && i < 20; i++) {
    final known = rows[i].map(guessField).where((f) => f != Field.ignore);
    final fields = known.toSet();
    if (fields.length >= 2 &&
        (fields.contains(Field.units) ||
            fields.contains(Field.name) ||
            fields.contains(Field.isin))) {
      return i;
    }
  }
  return 0;
}

/// Same layout of headers = same file type, so a mapping can be reused.
String headerSignature(List<String> headers) =>
    headers.map((h) => h.toLowerCase().trim()).join('|');

double? _amount(String s) {
  var t = s.replaceAll(RegExp(r'[₹,\s]|INR|Rs\.?'), '');
  final neg = t.startsWith('(') && t.endsWith(')');
  t = t.replaceAll(RegExp(r'[()]'), '');
  final v = double.tryParse(t);
  if (v == null) return null;
  return neg ? -v : v;
}

DateTime? _rowDate(String s) {
  final serial = excelSerialDate(s);
  if (serial != null) return serial;
  final iso = DateTime.tryParse(s);
  if (iso != null) return iso;
  final m = RegExp(r'^(\d{1,2})[-/. ]([A-Za-z]{3}|\d{1,2})[-/. ](\d{2,4})')
      .firstMatch(s);
  if (m == null) return null;
  const months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };
  final mm = int.tryParse(m[2]!) ?? months[m[2]!.toLowerCase()];
  if (mm == null) return null;
  var y = int.parse(m[3]!);
  if (y < 100) y += 2000;
  return DateTime(y, mm, int.parse(m[1]!));
}

/// Turns spreadsheet rows into holdings using the column [mapping]
/// (column index → field). Returns the items and the rows skipped, with why.
(List<ImportItem>, List<String>) sheetToItems({
  required Sheet rows,
  required int headerRow,
  required Map<int, Field> mapping,
  required AssetType type,
  String institution = '',
  String? accountKey,
}) {
  int? col(Field f) =>
      mapping.entries.where((e) => e.value == f).firstOrNull?.key;
  String cell(List<String> r, int? c) =>
      c == null || c >= r.length ? '' : r[c].trim();

  final items = <ImportItem>[];
  final skipped = <String>[];
  for (var i = headerRow + 1; i < rows.length; i++) {
    final r = rows[i];
    final name = cell(r, col(Field.name));
    final isinRaw = cell(r, col(Field.isin)).toUpperCase();
    final isin = RegExp(r'^IN[A-Z0-9]{10}$').hasMatch(isinRaw) ? isinRaw : null;
    final label = name.isNotEmpty ? name : (isin ?? 'Row ${i + 1}');
    if (RegExp(r'^(grand\s*)?total\b', caseSensitive: false).hasMatch(name) ||
        r.every((c) => c.isEmpty)) {
      continue;
    }
    final units = _amount(cell(r, col(Field.units)));
    if (name.isEmpty && isin == null) continue;
    if (units == null || units <= 0) {
      skipped.add('$label: no quantity');
      continue;
    }
    final avg = _amount(cell(r, col(Field.avgCost)));
    final invested = _amount(cell(r, col(Field.invested)));
    final price = _amount(cell(r, col(Field.price)));
    final value = _amount(cell(r, col(Field.value)));
    final avgCost = (avg != null && avg > 0)
        ? avg
        : (invested != null && invested > 0 ? invested / units : null);
    final current = (price != null && price > 0)
        ? price
        : (value != null && value > 0 ? value / units : null);
    items.add(
      ImportItem(
        type: type,
        name: name.isNotEmpty ? name : isin!,
        isin: isin,
        reference: cell(r, col(Field.folio)),
        units: units,
        avgCost: avgCost,
        price: current,
        startDate: _rowDate(cell(r, col(Field.date))),
        institution: institution,
        accountKey: accountKey,
      ),
    );
  }
  return (items, skipped);
}
