// Checks the statement readers against real statements kept OUTSIDE the repo.
//
//   REAL_STATEMENTS=~/InvestMetric-statements flutter test test/real_statements_test.dart
//
// The folder holds the PDFs / Excel files as downloaded, plus an optional
// `passwords.txt` with one `file name: password` per line (`*: password` for
// all). Nothing is copied, uploaded or committed; the test only prints counts
// and the lines that don't add up. Skipped when REAL_STATEMENTS isn't set.
//
// Each reader is checked against the statement's own totals, so no one has to
// know the right answers in advance:
// - MF CAS: opening units + transactions = closing units; units x NAV = value.
// - Demat CAS: quantity x price = value; every line has a valid ISIN.
// - AIS / 26AS: each source's lines add up to its total; tax year found.
// - Broker / Excel: every row read or skipped with a reason; units x price = value.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/logic/ais_parser.dart';
import 'package:invest_tracker/logic/ais_pdf.dart';
import 'package:invest_tracker/logic/broker_pdf.dart';
import 'package:invest_tracker/logic/demat_cas_parser.dart';
import 'package:invest_tracker/logic/form26as_parser.dart';
import 'package:invest_tracker/logic/mf_cas_parser.dart';
import 'package:invest_tracker/logic/spreadsheet.dart';
import 'package:invest_tracker/models/investment.dart';

final _dir = Platform.environment['REAL_STATEMENTS'];

Map<String, String> _passwords(Directory d) {
  final f = File('${d.path}/passwords.txt');
  if (!f.existsSync()) return {};
  final out = <String, String>{};
  for (final line in f.readAsLinesSync()) {
    if (line.trimLeft().startsWith('#')) continue;
    final i = line.indexOf(':');
    if (i <= 0) continue;
    out[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  return out;
}

bool _near(double a, double b, {double abs = 1, double rel = 0.005}) =>
    (a - b).abs() <= abs || (a - b).abs() <= b.abs() * rel;

String _u(double v) => v.toStringAsFixed(3);
String _r(double v) => v.toStringAsFixed(2);

/// What went wrong in one file; empty = all good.
typedef Report = ({String kind, List<String> facts, List<String> problems});

Report _mfCas(Uint8List bytes, String? pw) {
  final r = readMfCasPdf(bytes, password: pw);
  final problems = <String>[];
  if (!r.looksLikeCas) problems.add('not recognised as a mutual fund CAS');
  if (r.statementDate == null) problems.add('statement date not found');
  for (final s in r.schemes) {
    final label =
        '${s.name} (folio …${s.folio.length > 3 ? s.folio.substring(s.folio.length - 3) : s.folio})';
    if (s.folio.isEmpty) problems.add('$label: no folio');
    if (s.isin == null && !r.isSummary) problems.add('$label: no ISIN');
    if (s.closingUnits == null) {
      problems.add('$label: closing units not read');
      continue;
    }
    if (!r.isSummary && s.openingUnits != null) {
      final sum = s.txns.fold<double>(s.openingUnits!, (a, t) => a + t.units);
      if (!_near(sum, s.closingUnits!, abs: 0.002, rel: 0)) {
        problems.add(
          '$label: opening ${_u(s.openingUnits!)} + transactions = ${_u(sum)}, '
          'statement says ${_u(s.closingUnits!)}',
        );
      }
    }
    if (s.nav != null &&
        s.marketValue != null &&
        !_near(s.closingUnits! * s.nav!, s.marketValue!)) {
      problems.add(
        '$label: units x NAV = ${_r(s.closingUnits! * s.nav!)}, '
        'statement value ${_r(s.marketValue!)}',
      );
    }
    for (final t in s.txns) {
      if (t.units != 0 &&
          t.price > 0 &&
          !_near(t.units.abs() * t.price, t.amount.abs(), abs: 2, rel: 0.01)) {
        problems.add(
          '$label ${t.date.toIso8601String().substring(0, 10)}: '
          'units x price ≠ amount (${t.description})',
        );
      }
    }
  }
  // A summary prints totals: the funds read must add up to them.
  if (r.isSummary) {
    final totals = [
      for (final l in r.lines)
        if (RegExp(r'^Total\s+([\d,]+\.\d+)$').firstMatch(l) case final m?)
          double.parse(m[1]!.replaceAll(',', '')),
    ];
    final sum = r.schemes.fold<double>(0, (a, s) => a + (s.marketValue ?? 0));
    if (totals.isNotEmpty && !_near(sum, totals.fold(0, (a, b) => a + b))) {
      problems.add(
        'funds add up to ${_r(sum)}, totals say ${_r(totals.fold(0, (a, b) => a + b))}',
      );
    }
  }
  casToItems(r); // must not throw
  final txns = r.schemes.fold<int>(0, (a, s) => a + s.txns.length);
  return (
    kind: r.isSummary ? 'MF CAS (summary)' : 'MF CAS',
    facts: ['${r.schemes.length} funds', '$txns transactions'],
    problems: problems,
  );
}

Report _dematCas(Uint8List bytes, String? pw) {
  final r = readDematCasPdf(bytes, password: pw);
  final problems = <String>[];
  if (!r.looksLikeCas) problems.add('not recognised as a demat CAS');
  if (r.statementDate == null) problems.add('statement date not found');
  var lines = 0;
  for (final a in r.accounts) {
    if (a.dpId.isEmpty && a.clientId.isEmpty) {
      problems.add('${a.dpName}: DP / client ID not read');
    }
    for (final h in a.holdings) {
      lines++;
      if (!RegExp(r'^IN[A-Z0-9]{10}$').hasMatch(h.isin)) {
        problems.add('${h.name}: odd ISIN "${h.isin}"');
      }
      if (h.quantity <= 0) problems.add('${h.name}: quantity ${h.quantity}');
      if (h.price != null &&
          h.value != null &&
          !_near(h.quantity * h.price!, h.value!)) {
        problems.add(
          '${h.name}: qty x price = ${_r(h.quantity * h.price!)}, value ${_r(h.value!)}',
        );
      }
    }
  }
  // NSDL's CAS lists each account with its number of ISINs and value:
  // "… DP ID:IN300239 Client ID:12345678 1 10.80".
  for (final l in r.lines) {
    final m = RegExp(
      r'DP ID\s*:\s*(\S+)\s+Client ID\s*:\s*(\d+)\s+(\d+)\s+([\d,]+\.\d+)$',
    ).firstMatch(l);
    if (m == null) continue;
    final a = r.accounts
        .where((a) => a.dpId == m[1] && a.clientId == m[2])
        .firstOrNull;
    final count = int.parse(m[3]!);
    final value = double.parse(m[4]!.replaceAll(',', ''));
    final read = a?.holdings ?? const <DematHolding>[];
    final sum = read.fold<double>(0, (s, h) => s + (h.value ?? 0));
    if (read.length != count || !_near(sum, value)) {
      problems.add(
        '${a?.dpName ?? m[1]}: ${read.length} holdings worth ${_r(sum)} read, '
        'statement says $count worth ${_r(value)}',
      );
    }
  }
  return (
    kind: 'Demat CAS',
    facts: ['${r.accounts.length} demat accounts', '$lines holdings'],
    problems: problems,
  );
}

Report _ais(AisParseResult r, String kind) {
  final problems = <String>[];
  if (!r.looksLikeAis) problems.add('not recognised as $kind');
  if (r.year == null) problems.add('tax year not found');
  for (final rec in r.records) {
    final label = '${rec.code} ${rec.source}'.trim();
    final lines = rec.activeEntries;
    if (lines.isEmpty) continue;
    final sum = lines.fold<double>(0, (a, e) => a + e.amount);
    if (!_near(sum, rec.amount)) {
      problems.add(
        '$label: lines add up to ${_r(sum)}, total says ${_r(rec.amount)}',
      );
    }
    if (rec.tdsTotal > 0) {
      final tds = lines.fold<double>(0, (a, e) => a + e.tdsDeducted);
      if (!_near(tds, rec.tdsTotal)) {
        problems.add(
          '$label: TDS lines add up to ${_r(tds)}, total says ${_r(rec.tdsTotal)}',
        );
      }
    }
    if (rec.count > 0 && rec.count != lines.length) {
      problems.add(
        '$label: ${lines.length} active lines read, count says ${rec.count}',
      );
    }
  }
  // Coverage: every summary row under an "INFORMATION CODE … SOURCE" header
  // must have become a record, and every B3 challan row a payment.
  var rows = 0;
  var challans = 0;
  var inB3 = false;
  for (var i = 0; i < r.lines.length; i++) {
    final l = r.lines[i];
    if (l.startsWith('Part ')) inB3 = l.startsWith('Part B3');
    if (inB3 && RegExp(r'^\d+\s+\d{4}-\d{2}\s').hasMatch(l)) challans++;
    if (l.contains('INFORMATION CODE') &&
        l.contains('INFORMATION SOURCE') &&
        i + 1 < r.lines.length &&
        RegExp(r'^\d+\s').hasMatch(r.lines[i + 1])) {
      rows++;
    }
  }
  // Form 26AS: every deductor (TAN) in the statement must have been read.
  if (kind == 'Form 26AS') {
    final tan = RegExp(r'\b[A-Z]{4}\d{5}[A-Z]\b');
    final inText = {
      for (final l in r.lines) ...tan.allMatches(l).map((m) => m[0]!),
    };
    final read = {for (final rec in r.records) rec.tan};
    final missed = inText.difference(read);
    if (missed.isNotEmpty) {
      problems.add('${missed.length} of ${inText.length} deductors not read');
    }
  }
  if (kind == 'AIS' && r.records.length < rows) {
    problems.add('${rows - r.records.length} of $rows summary rows not read');
  }
  if (kind == 'AIS' && r.payments.length < challans) {
    problems.add(
      '${challans - r.payments.length} of $challans tax payments not read',
    );
  }
  return (
    kind: kind,
    facts: [
      'year ${r.year?.label ?? '?'}',
      '${r.records.length} sources',
      '${r.payments.length} tax payments',
      '${r.refunds.length} refunds',
    ],
    problems: problems,
  );
}

Report _sheet(Uint8List bytes, String name) =>
    _rows(readSpreadsheet(bytes, name), 'Broker / Excel');

Report _rows(Sheet rows, String kind) {
  final header = findHeaderRow(rows);
  final mapping = <int, Field>{
    for (var i = 0; i < rows[header].length; i++)
      i: guessField(rows[header][i]),
  }..removeWhere((_, f) => f == Field.ignore);
  final problems = <String>[];
  for (final need in [Field.name, Field.units]) {
    if (!mapping.containsValue(need)) {
      problems.add('no column guessed for "${need.label}"');
    }
  }
  final (items, skipped) = sheetToItems(
    rows: rows,
    headerRow: header,
    mapping: mapping,
    type: AssetType.stock,
  );
  problems.addAll(skipped.map((s) => 'skipped: $s'));
  for (final i in items) {
    if (i.units <= 0) problems.add('${i.name}: units ${i.units}');
  }
  return (
    kind: kind,
    facts: [
      '${items.length} holdings',
      'columns: ${mapping.values.map((f) => f.label).join(', ')}',
    ],
    problems: problems,
  );
}

Report _read(File f, String? pw) {
  final name = f.uri.pathSegments.last;
  final lower = name.toLowerCase();
  final bytes = f.readAsBytesSync();
  if (lower.endsWith('.xlsx') ||
      lower.endsWith('.csv') ||
      lower.endsWith('.xls')) {
    return _sheet(bytes, name);
  }
  if (lower.contains('26as') || lower.contains('form168')) {
    return _ais(readForm26as(bytes, password: pw, fileName: name), 'Form 26AS');
  }
  if (lower.contains('ais')) {
    return _ais(readAisPdf(bytes, password: pw), 'AIS');
  }
  if (lower.contains('holding') || lower.contains('portfolio')) {
    final rows = readBrokerHoldingsPdf(bytes, password: pw);
    final r = _rows(rows, 'Broker holdings PDF');
    if (rows.length < 2) r.problems.add('no holdings read');
    return r;
  }
  if (lower.contains('nsdl') ||
      lower.contains('cdsl') ||
      lower.contains('demat')) {
    return _dematCas(bytes, pw);
  }
  // Unknown name: the MF CAS first, then the demat CAS.
  final mf = _mfCas(bytes, pw);
  if (!mf.problems.contains('not recognised as a mutual fund CAS')) return mf;
  return _dematCas(bytes, pw);
}

void main() {
  final dir = _dir == null
      ? null
      : Directory(_dir!.replaceFirst('~', Platform.environment['HOME'] ?? '~'));
  test(
    'real statements add up',
    () {
      final pws = _passwords(dir!);
      final files = dir.listSync().whereType<File>().where((f) {
        final n = f.path.toLowerCase();
        return n.endsWith('.pdf') ||
            n.endsWith('.xlsx') ||
            n.endsWith('.csv') ||
            n.endsWith('.xls');
      }).toList()..sort((a, b) => a.path.compareTo(b.path));
      var bad = 0;
      for (final f in files) {
        final name = f.uri.pathSegments.last;
        Report rep;
        try {
          rep = _read(f, pws[name] ?? pws['*']);
        } catch (e) {
          rep = (kind: '?', facts: const [], problems: ['could not read: $e']);
        }
        final ok = rep.problems.isEmpty;
        if (!ok) bad++;
        // ignore: avoid_print
        print(
          '${ok ? 'OK ' : 'BAD'} $name — ${rep.kind}: ${rep.facts.join(', ')}',
        );
        for (final p in rep.problems.take(25)) {
          // ignore: avoid_print
          print('      $p');
        }
        if (rep.problems.length > 25) {
          // ignore: avoid_print
          print('      … and ${rep.problems.length - 25} more');
        }
      }
      expect(
        bad,
        0,
        reason: '$bad of ${files.length} statements did not add up',
      );
    },
    skip: dir == null || !dir.existsSync()
        ? 'Set REAL_STATEMENTS to a folder of real statements to run this'
        : false,
  );
}
