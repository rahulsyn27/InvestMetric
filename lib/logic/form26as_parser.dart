import 'dart:convert';
import 'dart:typed_data';

import '../core/dates.dart';
import '../models/ais.dart';
import '../models/member.dart';
import 'ais_parser.dart';
import 'ais_pdf.dart';

/// Reads Form 26AS (the TRACES tax credit statement, called Form 168 from
/// tax year 2026-27).
///
/// Layout understood (the same in the PDF and in TRACES' text export):
/// - a deductor summary row per payer:
///   `Sr  Name of deductor  TAN  Amount paid  Tax deducted  TDS deposited`
/// - the credit rows under it:
///   `Sr  Section  Transaction date  Status  Date of booking  [Remarks]
///    Amount paid  Tax deducted  TDS deposited`
/// - Part II (15G/15H), Part VI (TCS) with the same shapes
/// - tax paid rows (advance / self-assessment) and refunds, when present.
///
/// The reader works on words, not column positions, so small layout changes
/// don't break it. Lines it can't place are kept for troubleshooting.

/// The Form 26AS PDF password TRACES uses: date of birth as DDMMYYYY.
String? form26asPasswordFor(Member m) {
  final dob = m.dateOfBirth;
  if (dob == null) return null;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(dob.day)}${two(dob.month)}${dob.year}';
}

/// Plain-language message for a PDF problem with Form 26AS.
String form26asErrorMessage(AisPdfException e) => switch (e.error) {
  AisPdfError.needsPassword =>
    'This PDF is password protected. The password is the date of birth as '
        'DDMMYYYY, e.g. 01011970.',
  AisPdfError.wrongPassword =>
    'Wrong password. Form 26AS PDFs use the date of birth (as on the PAN) '
        'as DDMMYYYY, e.g. 01011970.',
  AisPdfError.unreadable =>
    'Couldn\'t read this file. Is it the Form 26AS PDF or text file?',
};

/// Opens a Form 26AS PDF (with or without a password) or the TRACES text
/// export, and reads it.
AisParseResult readForm26as(
  Uint8List bytes, {
  String? password,
  String fileName = '',
}) {
  final isPdf =
      bytes.length >= 4 &&
      bytes[0] == 0x25 && // %PDF
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46;
  if (!isPdf) {
    final text = utf8.decode(bytes, allowMalformed: true);
    return parseForm26asText(text);
  }
  List<PdfWord> words;
  try {
    // Some TRACES downloads have no password: try without one first.
    words = readPdfWords(bytes);
  } on AisPdfException catch (e) {
    if (e.error != AisPdfError.needsPassword) rethrow;
    if (password == null || password.isEmpty) rethrow;
    words = readPdfWords(bytes, password: password);
  }
  return parseForm26asLines([
    for (final line in groupIntoLines(words)) line.map((w) => w.text).join(' '),
  ]);
}

/// Reads TRACES' text export (fields separated by `^`).
AisParseResult parseForm26asText(String text) => parseForm26asLines([
  for (final raw in const LineSplitter().convert(text))
    raw.split('^').map((f) => f.trim()).where((f) => f.isNotEmpty).join(' '),
]);

final _tanRe = RegExp(r'^[A-Z]{4}\d{5}[A-Z]$');
final _amountRe = RegExp(r'^-?[\d,]+(?:\.\d+)?$');
final _dateRe = RegExp(r'^(\d{1,2})-([A-Za-z]{3})-(\d{4})$');
final _sectionRe = RegExp(r'^(?:19\d|20\d|39\d)[A-Z0-9()]*$');
final _yearRe = RegExp(r'^(\d{4})-(\d{2})$');
final _partRe = RegExp(
  r'^PART[\s\-–]*([IVX]+|[A-H]\d?)\b',
  caseSensitive: false,
);
final _fyRe = RegExp(
  r'(?:Financial\s+Year|Tax\s+Year|F\.\s?Y\.?)[^0-9]{0,12}(\d{4})\s*-\s*(\d{2,4})',
  caseSensitive: false,
);
final _ayRe = RegExp(
  r'Assessment\s+Year[^0-9]{0,12}(\d{4})\s*-\s*(\d{2,4})',
  caseSensitive: false,
);

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

DateTime? _date(String s) {
  final m = _dateRe.firstMatch(s);
  if (m == null) return null;
  final month = _months[m[2]!.toLowerCase()];
  if (month == null) return null;
  return DateTime(int.parse(m[3]!), month, int.parse(m[1]!));
}

double _num(String s) => double.tryParse(s.replaceAll(',', '')) ?? 0;

bool _isAmount(String s) => _amountRe.hasMatch(s);

/// Old letter parts (before 2023) → today's roman numbers.
String _normalisePart(String p) => switch (p.toUpperCase()) {
  'A' => 'I',
  'A1' => 'II',
  'A2' => 'IV',
  'B' => 'VI',
  'C' => 'TAX',
  'D' => 'VII',
  final other => other,
};

String _quarter(DateTime d) => switch (d.month) {
  4 || 5 || 6 => 'Q1(Apr-Jun)',
  7 || 8 || 9 => 'Q2(Jul-Sep)',
  10 || 11 || 12 => 'Q3(Oct-Dec)',
  _ => 'Q4(Jan-Mar)',
};

String _status(String s) => switch (s) {
  'F' => 'Final',
  'U' => 'Unmatched',
  'P' => 'Provisional',
  'O' => 'Overbooked',
  'M' => 'Matched',
  'Z' => 'Mismatch',
  _ => s,
};

/// What a TDS / TCS section is for, in words. The Income-tax Act, 2025 uses
/// 392 (salary), 393 (other TDS) and 394 (TCS); older years use 192–206C.
String describeSection(String section, {String payer = ''}) {
  final s = section.toUpperCase();
  final base = s.replaceAll(RegExp(r'\(.*$'), '');
  final p = payer.toLowerCase();
  final looksLikeBank =
      p.contains('bank') || p.contains('post') || p.contains('finance');
  return switch (base) {
    '192' || '392' => 'Salary (Section $section)',
    '192A' => 'EPF withdrawal (Section $section)',
    '193' => 'Interest on securities (Section $section)',
    '194' => 'Dividend (Section $section)',
    '194A' => 'Interest other than interest on securities (Section $section)',
    '194B' || '194BB' => 'Winnings (Section $section)',
    '194C' => 'Payment to contractor (Section $section)',
    '194D' => 'Insurance commission (Section $section)',
    '194DA' => 'Life insurance payout (Section $section)',
    '194G' || '194H' => 'Commission (Section $section)',
    '194I' || '194IB' => 'Rent (Section $section)',
    '194IA' => 'Sale of property (Section $section)',
    '194J' => 'Professional / technical fees (Section $section)',
    '194K' => 'Mutual fund income (Section $section)',
    '194LBA' ||
    '194LBB' ||
    '194LBC' => 'Income from business trust / fund (Section $section)',
    '194N' => 'Cash withdrawal (Section $section)',
    '194O' => 'E-commerce sales (Section $section)',
    '194P' => 'Pension and interest of a senior citizen (Section $section)',
    '194Q' => 'Purchase of goods (Section $section)',
    '194R' => 'Business perquisite (Section $section)',
    '194S' => 'Crypto / VDA transfer (Section $section)',
    '393' when looksLikeBank => 'Interest (Section $section)',
    '393' => 'TDS (Section $section)',
    '394' => 'TCS (Section $section)',
    _ when base.startsWith('206C') => 'TCS (Section $section)',
    _ => 'Section $section',
  };
}

class _Deductor {
  _Deductor(
    this.part,
    this.name,
    this.tan,
    this.paid,
    this.tds,
    this.deposited,
  );

  final String part;
  String name;
  final String tan;
  final double paid;
  final double tds;
  final double deposited;
  final credits = <(String, AisEntry)>[];
}

/// Reads Form 26AS from its text lines (PDF lines or text-export lines).
AisParseResult parseForm26asLines(List<String> rawLines) {
  final texts = <String>[];
  TaxYear? year;
  TaxYear? fromAy;
  var part = 'I';
  final deductors = <_Deductor>[];
  final payments = <AisTaxPayment>[];
  final refunds = <AisRefund>[];
  var justAddedDeductor = false;

  for (final raw in rawLines) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    texts.add(text);

    if (year == null) {
      final fy = _fyRe.firstMatch(text);
      if (fy != null) year = TaxYear(int.parse(fy[1]!));
    }
    if (fromAy == null) {
      final ay = _ayRe.firstMatch(text);
      if (ay != null) fromAy = TaxYear(int.parse(ay[1]!) - 1);
    }

    final heading = _partRe.firstMatch(text);
    if (heading != null) {
      part = _normalisePart(heading[1]!);
      justAddedDeductor = false;
      continue;
    }

    final tokens = text.split(' ');
    final first = int.tryParse(tokens.first);

    // Credit row: "1 194A 31-Mar-2026 F 15-May-2026 - 12,345.00 1,234.00 1,234.00"
    if (first != null &&
        tokens.length >= 6 &&
        _sectionRe.hasMatch(tokens[1]) &&
        _date(tokens[2]) != null &&
        tokens.reversed.take(3).every(_isAmount) &&
        deductors.isNotEmpty) {
      final n = tokens.length;
      final middle = tokens.sublist(3, n - 3);
      final status =
          middle.where((t) => RegExp(r'^[A-Z]$').hasMatch(t)).firstOrNull ?? '';
      final date = _date(tokens[2])!;
      deductors.last.credits.add((
        tokens[1],
        AisEntry(
          quarter: _quarter(date),
          date: date,
          amount: _num(tokens[n - 3]),
          tdsDeducted: _num(tokens[n - 2]),
          tdsDeposited: _num(tokens[n - 1]),
          status: _status(status),
        ),
      ));
      justAddedDeductor = false;
      continue;
    }

    // Deductor summary row: "1 STATE BANK OF INDIA BLRS12345C 17,750.00 1,775.00 1,775.00"
    final tanAt = tokens.indexWhere((t) => _tanRe.hasMatch(t));
    if (first != null &&
        tanAt >= 2 &&
        tokens.length - tanAt - 1 >= 3 &&
        tokens.sublist(tanAt + 1).take(3).every(_isAmount)) {
      final nums = tokens.sublist(tanAt + 1);
      deductors.add(
        _Deductor(
          part,
          tokens.sublist(1, tanAt).join(' '),
          tokens[tanAt],
          _num(nums[0]),
          _num(nums[1]),
          _num(nums[2]),
        ),
      );
      justAddedDeductor = true;
      continue;
    }

    // Tax paid: "1 0021 100 15,000 0 0 0 15,000 0510308 14-Sep-2026 12345"
    if (first != null &&
        tokens.length >= 6 &&
        RegExp(r'^00\d{2}$').hasMatch(tokens[1]) &&
        RegExp(r'^\d{3}$').hasMatch(tokens[2])) {
      final bsrAt = tokens.indexWhere((t) => RegExp(r'^\d{7}$').hasMatch(t), 3);
      if (bsrAt > 3 && bsrAt + 1 < tokens.length) {
        final date = _date(tokens[bsrAt + 1]);
        final amounts = tokens.sublist(3, bsrAt).where(_isAmount).toList();
        if (date != null && amounts.isNotEmpty) {
          payments.add(
            AisTaxPayment(
              date: date,
              amount: _num(amounts.last),
              minorHead: tokens[2],
            ),
          );
          justAddedDeductor = false;
          continue;
        }
      }
    }

    // Refund: "1 2025-26 ECS ... 61,480.00 1,200.00 30-Oct-2026"
    if (part == 'VII' &&
        first != null &&
        tokens.length >= 4 &&
        _yearRe.hasMatch(tokens[1])) {
      final dateAt = tokens.lastIndexWhere((t) => _date(t) != null);
      final amounts = tokens
          .sublist(2, dateAt < 0 ? tokens.length : dateAt)
          .where((t) => _isAmount(t) && t.contains(RegExp(r'[.,]')))
          .toList();
      if (amounts.isNotEmpty) {
        refunds.add(
          AisRefund(
            forYear: tokens[1],
            mode: tokens[2],
            amount: _num(amounts.first),
            date: dateAt < 0 ? null : _date(tokens[dateAt]),
          ),
        );
        justAddedDeductor = false;
        continue;
      }
    }

    // Deductor name wrapped onto the next line.
    if (justAddedDeductor &&
        first == null &&
        !tokens.any(_isAmount) &&
        !RegExp(
          r'Sr\.?\s*No|Section|Transaction|Deductor|Collector|TAN',
          caseSensitive: false,
        ).hasMatch(text)) {
      deductors.last.name = '${deductors.last.name} $text';
      continue;
    }
    justAddedDeductor = false;
  }

  final records = <AisRecord>[];
  for (final d in deductors) {
    final isTcs = d.part == 'VI';
    final prefix = isTcs ? 'TCS' : 'TDS';
    final note = d.part == 'II' ? ' · Form 15G/15H' : '';
    if (d.credits.isEmpty) {
      records.add(
        AisRecord(
          part: d.part,
          code: prefix,
          description:
              '${isTcs ? 'Tax collected at source' : 'Tax deducted at source'}$note',
          source: d.name,
          tan: d.tan,
          amount: d.paid,
          tdsTotal: d.tds,
          depositedTotal: d.deposited,
        ),
      );
      continue;
    }
    final bySection = <String, List<AisEntry>>{};
    for (final (section, entry) in d.credits) {
      bySection.putIfAbsent(section, () => []).add(entry);
    }
    for (final MapEntry(key: section, value: entries) in bySection.entries) {
      final code = section.startsWith('206C') || section.startsWith('394')
          ? 'TCS-$section'
          : '$prefix-$section';
      records.add(
        AisRecord(
          part: d.part,
          code: code,
          description: '${describeSection(section, payer: d.name)}$note',
          source: d.name,
          tan: d.tan,
          count: entries.length,
          amount: entries.fold(0.0, (s, e) => s + e.amount),
          entries: entries,
        ),
      );
    }
  }

  return AisParseResult(
    year: year ?? fromAy,
    records: records,
    payments: payments,
    refunds: refunds,
    lines: texts,
    kind: StatementKind.form26as,
  );
}
