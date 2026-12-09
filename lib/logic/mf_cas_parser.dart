import 'dart:typed_data';

import '../models/investment.dart';
import '../models/txn.dart';
import 'ais_parser.dart' show PdfWord, groupIntoLines;
import 'ais_pdf.dart';
import 'import_plan.dart';

/// One scheme in one folio of a mutual fund CAS.
class CasScheme {
  CasScheme({
    required this.amc,
    required this.folio,
    required this.name,
    this.isin,
    this.registrar = '',
  });

  final String amc;
  final String folio;
  String name;
  final String? isin;
  final String registrar;
  double? openingUnits;
  double? closingUnits;
  double? nav;
  DateTime? navDate;
  double? costValue;
  double? marketValue;
  final txns = <Txn>[];
}

class MfCasResult {
  const MfCasResult({
    required this.schemes,
    required this.lines,
    this.statementDate,
    this.isSummary = false,
  });

  final List<CasScheme> schemes;
  final List<String> lines;

  /// End of the statement period.
  final DateTime? statementDate;

  /// A summary CAS (balances only, no transactions).
  final bool isSummary;

  bool get looksLikeCas =>
      schemes.isNotEmpty ||
      lines.any((l) => l.contains('Consolidated Account Statement'));
}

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

final _dateRe = RegExp(r'^(\d{1,2})-([A-Za-z]{3})-(\d{4})$');
final _isinRe = RegExp(r'ISIN\s*:?\s*(IN[A-Z0-9]{10})', caseSensitive: false);
final _bareIsin = RegExp(r'^IN[A-Z0-9]{10}$');
final _folioRe = RegExp(
  r'Folio\s*(?:No\.?|Number)?\s*:?\s*([0-9A-Za-z/ ]+?)(?=\s+(?:PAN|KYC|UCC)|\s*$)',
  caseSensitive: false,
);
final _openRe = RegExp(
  r'Opening\s+Unit\s+Balance\s*:?\s*([\d,]+\.?\d*)',
  caseSensitive: false,
);
final _closeRe = RegExp(
  r'Closing\s+Unit\s+Balance\s*:?\s*([\d,]+\.?\d*)',
  caseSensitive: false,
);
final _navRe = RegExp(
  r'NAV\s+on\s+(\d{1,2}-[A-Za-z]{3}-\d{4})\s*:?\s*(?:INR|Rs\.?|₹)?\s*([\d,]+\.?\d*)',
  caseSensitive: false,
);
final _costRe = RegExp(
  r'(?:Total\s+)?Cost\s+Value\s*:?\s*(?:INR|Rs\.?|₹)?\s*([\d,]+\.?\d*)',
  caseSensitive: false,
);
final _valueRe = RegExp(
  r'(?:Market\s+Value|Valuation)\s+on\s+(\d{1,2}-[A-Za-z]{3}-\d{4})\s*:?\s*(?:INR|Rs\.?|₹)?\s*([\d,]+\.?\d*)',
  caseSensitive: false,
);
final _periodRe = RegExp(
  r'(\d{1,2}-[A-Za-z]{3}-\d{4})\s+(?:To|to|-)\s+(\d{1,2}-[A-Za-z]{3}-\d{4})',
);
final _numTok = RegExp(r'^\(?-?[\d,]*\d\.\d+\)?$');
final _asOnRe = RegExp(
  r'As\s+on\s+Date\s*:?\s*(\d{1,2}-[A-Za-z]{3}-\d{4})',
  caseSensitive: false,
);
// Folio number, or a demat client ID ("12081600-33299050", "IN300239-12719367").
final _folioTok = RegExp(r'^(?:\d[\d/]{4,}|\d{8}-\d{8}|IN\d{6}-\d{8})$');
// A gain or percentage the summary prints beside a row: "10,857.46",
// "(+10.90%)", "(1,490.42)" (some PDFs add a stray letter around brackets).
final _sideFigure = RegExp(r'^[a-z]?\(?[+\-]?[\d,]*\d(?:\.\d+)?%?[a-z]?\)?$');

/// Some summary PDFs come out with a stray letter before each bracket:
/// "b(Formerly known as …b)" → "(Formerly known as …)".
String _tidyBrackets(String name) => name.replaceAllMapped(
  RegExp(r'([a-z])\(([^()]*?)\1\)'),
  (m) => '(${m[2]})',
);

/// [text] without the figures printed at its end.
String _withoutSideFigures(String text) {
  final t = text.split(' ');
  while (t.isNotEmpty && _sideFigure.hasMatch(t.last)) {
    t.removeLast();
  }
  return t.join(' ');
}

DateTime? casDate(String s) {
  final m = _dateRe.firstMatch(s.trim());
  if (m == null) return null;
  final month = _months[m[2]!.toLowerCase()];
  if (month == null) return null;
  return DateTime(int.parse(m[3]!), month, int.parse(m[1]!));
}

double _num(String s) {
  final neg = s.startsWith('(') || s.startsWith('-');
  final v = double.tryParse(s.replaceAll(RegExp(r'[(),\-]'), '')) ?? 0;
  return neg ? -v : v;
}

/// The CAS has no password standard (you choose it when asking for it), but
/// MFCentral and CAMS often default to the PAN: try that first.
String? mfCasPasswordGuess(String pan) =>
    pan.isEmpty ? null : pan.toUpperCase();

/// Kind of a CAS transaction from its description.
TxnKind casTxnKind(String description, double units) {
  final d = description.toLowerCase();
  if (d.contains('stamp duty') || d.contains('stt') || d.contains('tds')) {
    return TxnKind.charge;
  }
  if (d.contains('switch')) {
    if (d.contains('out') || units < 0) return TxnKind.switchOut;
    return TxnKind.switchIn;
  }
  if (d.contains('reinvest')) return TxnKind.dividendReinvest;
  if ((d.contains('dividend') || d.contains('idcw')) && units == 0) {
    return TxnKind.dividendPayout;
  }
  if (d.contains('redemption') || d.contains('redeem') || units < 0) {
    return TxnKind.sell;
  }
  if (d.contains('systematic') || d.contains('sip')) return TxnKind.sip;
  if (units > 0) return TxnKind.buy;
  return TxnKind.other;
}

/// Opens a (password-protected) CAMS / KFintech CAS PDF and reads it.
MfCasResult readMfCasPdf(Uint8List bytes, {String? password}) {
  List<String> lines;
  try {
    lines = _lines(readPdfWords(bytes));
  } on AisPdfException catch (e) {
    if (e.error != AisPdfError.needsPassword ||
        password == null ||
        password.isEmpty) {
      rethrow;
    }
    lines = _lines(readPdfWords(bytes, password: password));
  }
  return parseMfCasLines(lines);
}

List<String> _lines(List<PdfWord> words) => [
  for (final line in groupIntoLines(words)) line.map((w) => w.text).join(' '),
];

/// Reads a CAMS / KFintech consolidated account statement from text lines.
///
/// Detailed CAS: AMC heading, "Folio No: …", the scheme line with its ISIN,
/// "Opening Unit Balance", dated transactions (amount, units, NAV, balance;
/// negatives in brackets), then "Closing Unit Balance … NAV on … Total Cost
/// Value … Market Value on …". Summary CAS: one row per scheme with folio,
/// ISIN, cost, units, NAV date, NAV and value.
MfCasResult parseMfCasLines(List<String> rawLines) {
  final texts = <String>[];
  final schemes = <CasScheme>[];
  DateTime? statementDate;
  var amc = '';
  var folio = '';
  String? pendingName;
  CasScheme? current;
  var summaryRows = 0;
  // MFCentral's summary: no ISIN, and a long name wraps around its row.
  var plainSummary = false;
  CasScheme? wrapped;
  var above = '';

  for (final raw in rawLines) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    texts.add(text);

    if (statementDate == null) {
      final p = _periodRe.firstMatch(text);
      if (p != null) statementDate = casDate(p[2]!);
    }
    if (statementDate == null) {
      final a = _asOnRe.firstMatch(text);
      if (a != null) statementDate = casDate(a[1]!);
    }

    if (text.contains('Scheme Details') &&
        (text.contains('Folio No') || text.contains('Client Id'))) {
      plainSummary = true;
    }
    if (plainSummary) {
      final previous = above;
      above = text;
      final last = wrapped;
      wrapped = null;
      final row = _plainSummaryRow(text, amc: amc);
      if (row != null) {
        if (row.name.isEmpty) row.name = _withoutSideFigures(previous);
        schemes.add(row);
        summaryRows++;
        wrapped = row;
        continue;
      }
      // The end of a wrapped name sits on the line below the row.
      final rest = _withoutSideFigures(text);
      if (last != null && rest.isNotEmpty && rest != text) {
        last.name = '${last.name} $rest'.trim();
        continue;
      }
    }

    if (RegExp(r'\bMutual\s+Fund\s*$', caseSensitive: false).hasMatch(text) &&
        !text.contains(':') &&
        text.split(' ').length <= 8) {
      amc = text;
      pendingName = null;
      continue;
    }

    final f = _folioRe.firstMatch(text);
    if (f != null && text.toLowerCase().startsWith('folio')) {
      folio = f[1]!.replaceAll(' ', '').trim();
      pendingName = null;
      continue;
    }

    final tokens = text.split(' ');

    // Summary CAS row: "<folio> INF… <name…> <cost> <units> <date> <nav> <value> [RTA]"
    final isinAt = tokens.indexWhere(_bareIsin.hasMatch);
    final dateAt = tokens.indexWhere((t) => casDate(t) != null);
    if (isinAt >= 0 &&
        dateAt > isinAt + 2 &&
        !text.contains('ISIN:') &&
        current == null) {
      final before = tokens.sublist(isinAt + 1, dateAt);
      final after = tokens.sublist(dateAt + 1);
      final beforeNums = before.reversed.takeWhile(_numTok.hasMatch).toList();
      final afterNums = after.where(_numTok.hasMatch).toList();
      if (beforeNums.length >= 2 && afterNums.length >= 2) {
        final nameWords = before.sublist(0, before.length - beforeNums.length);
        final s =
            CasScheme(
                amc: amc,
                folio: isinAt > 0 ? tokens.sublist(0, isinAt).join('') : folio,
                name: nameWords.join(' '),
                isin: tokens[isinAt],
              )
              ..costValue = _num(beforeNums[1])
              ..closingUnits = _num(beforeNums[0])
              ..navDate = casDate(tokens[dateAt])
              ..nav = _num(afterNums[0])
              ..marketValue = _num(afterNums[1]);
        schemes.add(s);
        summaryRows++;
        continue;
      }
    }

    // Scheme line: "B205-HDFC Flexi Cap Fund - Direct Growth (Advisor: X) ISIN: INF… Registrar : CAMS"
    final isin = _isinRe.firstMatch(text);
    if (isin != null) {
      var name = text.substring(0, isin.start);
      name = name.replaceAll(
        RegExp(r'\(Advisor\s*:[^)]*\)?', caseSensitive: false),
        '',
      );
      name = name.replaceFirst(RegExp(r'^[A-Z0-9]{1,10}\s*-\s*'), '').trim();
      name = name.replaceAll(RegExp(r'\s*-\s*$'), '').trim();
      // The first part of a long name can sit on the line above (only
      // trust it if it reads like a fund name, not an address).
      final above = pendingName;
      if (above != null &&
          RegExp(
            r'\b(Fund|Plan|ETF|Scheme|FoF|Index)\b',
            caseSensitive: false,
          ).hasMatch(above)) {
        name = name.isEmpty ? above : '$above - $name';
      }
      final rta = RegExp(
        r'Registrar\s*:\s*(\w+)',
        caseSensitive: false,
      ).firstMatch(text);
      current = CasScheme(
        amc: amc,
        folio: folio,
        name: name,
        isin: isin[1],
        registrar: rta?[1] ?? '',
      );
      schemes.add(current);
      pendingName = null;
      continue;
    }

    final open = _openRe.firstMatch(text);
    if (open != null && current != null) {
      current.openingUnits = _num(open[1]!);
      continue;
    }

    final close = _closeRe.firstMatch(text);
    if (close != null && current != null) {
      current.closingUnits = _num(close[1]!);
      final nav = _navRe.firstMatch(text);
      if (nav != null) {
        current.navDate = casDate(nav[1]!);
        current.nav = _num(nav[2]!);
      }
      final cost = _costRe.firstMatch(text);
      if (cost != null) current.costValue = _num(cost[1]!);
      final value = _valueRe.firstMatch(text);
      if (value != null) {
        current.marketValue = _num(value[2]!);
        current.navDate ??= casDate(value[1]!);
      }
      current = null;
      continue;
    }

    // Transaction: "10-Jan-2024 Systematic Investment (1) 4,999.75 3.512 1,423.597 3.512"
    final date = casDate(tokens.first);
    if (date != null && current != null && tokens.length >= 3) {
      final nums = tokens.reversed
          .takeWhile(_numTok.hasMatch)
          .toList()
          .reversed
          .toList();
      if (nums.isEmpty) continue;
      final desc = tokens
          .sublist(1, tokens.length - nums.length)
          .join(' ')
          .replaceAll('*', '')
          .trim();
      final amount = _num(nums[0]);
      final units = nums.length >= 3 ? _num(nums[1]) : 0.0;
      final price = nums.length >= 3 ? _num(nums[2]) : 0.0;
      current.txns.add(
        Txn(
          investmentId: '',
          memberId: '',
          date: date,
          kind: casTxnKind(desc, units),
          description: desc,
          amount: amount,
          units: units,
          price: price,
        ),
      );
      continue;
    }

    // A long scheme name can wrap: remember it for the ISIN line below.
    if (current == null && !text.contains(':') && tokens.length >= 3) {
      pendingName = text;
    }
  }

  if (plainSummary) {
    for (final s in schemes) {
      s.name = _tidyBrackets(s.name);
    }
  }
  return MfCasResult(
    schemes: schemes,
    lines: texts,
    statementDate: statementDate,
    isSummary: summaryRows > 0 && summaryRows == schemes.length,
  );
}

/// A row of MFCentral's summary: folio, name, cost, units, NAV date, NAV
/// and value; for funds held in demat, the client ID and no NAV date. The
/// name can be empty when it wraps around the row.
CasScheme? _plainSummaryRow(String text, {required String amc}) {
  final t = text.split(' ');
  if (t.length < 5 || !_folioTok.hasMatch(t.first)) return null;
  final n = t.length;
  bool num(int i) => i > 0 && _numTok.hasMatch(t[i]);
  if (n >= 6 &&
      casDate(t[n - 3]) != null &&
      num(n - 1) &&
      num(n - 2) &&
      num(n - 4) &&
      num(n - 5)) {
    return CasScheme(
        amc: amc,
        folio: t.first,
        name: t.sublist(1, n - 5).join(' '),
      )
      ..costValue = _num(t[n - 5])
      ..closingUnits = _num(t[n - 4])
      ..navDate = casDate(t[n - 3])
      ..nav = _num(t[n - 2])
      ..marketValue = _num(t[n - 1]);
  }
  if (num(n - 1) && num(n - 2) && num(n - 3) && num(n - 4)) {
    return CasScheme(
        amc: amc,
        folio: t.first,
        name: t.sublist(1, n - 4).join(' '),
      )
      ..costValue = _num(t[n - 4])
      ..closingUnits = _num(t[n - 3])
      ..nav = _num(t[n - 2])
      ..marketValue = _num(t[n - 1]);
  }
  return null;
}

/// Turns CAS schemes into holdings to import. Fully redeemed schemes are
/// included (so an existing holding gets closed) but marked with 0 units.
List<ImportItem> casToItems(MfCasResult r, {DateTime? today}) {
  final out = <ImportItem>[];
  for (final s in r.schemes) {
    final units =
        s.closingUnits ??
        s.txns.fold<double>(s.openingUnits ?? 0, (a, t) => a + t.units);
    final buys = s.txns.where(
      (t) =>
          t.units > 0 &&
          t.kind != TxnKind.charge &&
          t.kind != TxnKind.dividendReinvest,
    );
    final first = buys.isEmpty
        ? null
        : buys.map((t) => t.date).reduce((a, b) => a.isBefore(b) ? a : b);
    double? avg;
    if (units > 0 && (s.costValue ?? 0) > 0) avg = s.costValue! / units;
    // A running SIP: an instalment in the last ~45 days of the statement.
    final end = r.statementDate ?? today ?? DateTime.now();
    final sips = s.txns.where((t) => t.kind == TxnKind.sip).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final lastSip = sips.isEmpty ? null : sips.last;
    final sipActive =
        lastSip != null && end.difference(lastSip.date).inDays <= 45;
    out.add(
      ImportItem(
        type:
            s.name.toLowerCase().contains('gold') &&
                s.name.toLowerCase().contains('etf')
            ? AssetType.gold
            : AssetType.mutualFund,
        name: s.name,
        isin: s.isin,
        reference: s.folio,
        units: units < 0.0005 ? 0 : units,
        avgCost: avg,
        price: s.nav,
        priceDate: s.navDate,
        startDate: first,
        institution: s.amc,
        sipAmount: sipActive ? lastSip.amount.abs().roundToDouble() : null,
        sipDay: sipActive ? lastSip.date.day.clamp(1, 28) : null,
        txns: s.txns,
      ),
    );
  }
  return out;
}
