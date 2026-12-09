import 'dart:typed_data';

import '../models/investment.dart';
import 'ais_parser.dart' show PdfWord, groupIntoLines;
import 'ais_pdf.dart';
import 'import_plan.dart';

/// One security in one demat account.
class DematHolding {
  DematHolding({
    required this.isin,
    required this.name,
    required this.quantity,
    this.price,
    this.value,
  });

  final String isin;
  String name;
  final double quantity;
  final double? price;
  final double? value;
}

class DematAccount {
  DematAccount({required this.dpName, this.dpId = '', this.clientId = ''});

  final String dpName;
  String dpId;
  String clientId;
  final holdings = <DematHolding>[];

  /// BO ID (CDSL, 16 digits) or DP ID + client ID (NSDL).
  String get key => '$dpId-$clientId';
}

class DematCasResult {
  const DematCasResult({
    required this.accounts,
    required this.lines,
    this.statementDate,
  });

  final List<DematAccount> accounts;
  final List<String> lines;
  final DateTime? statementDate;

  bool get looksLikeCas =>
      accounts.any((a) => a.holdings.isNotEmpty) ||
      lines.any(
        (l) =>
            l.contains('NSDL') ||
            l.contains('CDSL') ||
            l.contains('Consolidated Account Statement'),
      );
}

final _isinRe = RegExp(r'^IN[A-Z0-9]{10}$');
final _numRe = RegExp(r'^-?[\d,]*\d(?:\.\d+)?$');
final _dpNameRe = RegExp(
  r'DP\s*Name\s*:?\s*(.+?)(?=\s+(?:DP\s*ID|Client\s*ID|BO\s*ID)|\s*$)',
  caseSensitive: false,
);
final _clientRe = RegExp(
  r'(?:Client\s*ID|BO\s*ID)\s*:?\s*(\d{8,16})',
  caseSensitive: false,
);
final _dpIdRe = RegExp(r'DP\s*ID\s*:?\s*(IN\d{6}|\d{8})', caseSensitive: false);
final _dmy = RegExp(r'(\d{1,2})[-/]([A-Za-z]{3}|\d{2})[-/](\d{4})');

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

DateTime? _date(RegExpMatch m) {
  final mm = int.tryParse(m[2]!) ?? _months[m[2]!.toLowerCase()];
  if (mm == null) return null;
  return DateTime(int.parse(m[3]!), mm, int.parse(m[1]!));
}

double _num(String s) => double.tryParse(s.replaceAll(',', '')) ?? 0;

/// NSDL and CDSL protect the CAS with the PAN in capitals.
String? dematCasPasswordFor(String pan) =>
    pan.isEmpty ? null : pan.toUpperCase();

/// Opens a (password-protected) NSDL / CDSL CAS PDF and reads it.
DematCasResult readDematCasPdf(Uint8List bytes, {String? password}) {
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
  return parseDematCasLines([
    for (final line in groupIntoLines(words)) line.map((w) => w.text).join(' '),
  ]);
}

/// Reads demat holdings from an NSDL / CDSL consolidated account statement.
///
/// Each account starts with "DP Name: …" and its DP ID / client ID (NSDL) or
/// BO ID (CDSL); in NSDL's own CAS the DP name sits alone on the line above
/// "DP ID: … Client ID: …". Holding rows start with the ISIN, then the
/// security name, then numbers: balances (current, free, pledged…), market
/// price and value. The quantity is the balance for which quantity × price ≈
/// value, so the exact column layout doesn't matter. A long name can wrap
/// above and below its row, and NSDL puts the ISIN alone on its line with
/// the name and figures on the next. Mutual fund folios in the statement are
/// left to the mutual fund CAS.
DematCasResult parseDematCasLines(List<String> rawLines) {
  final texts = <String>[];
  final accounts = <DematAccount>[];
  DateTime? statementDate;
  var periodFound = false;
  DematAccount? current;
  DematHolding? last; // its name may go on in the lines below
  String? loneIsin; // ISIN alone on its line: name and figures come next
  var skipSymbol = false; // NSDL prints the stock symbol under the name
  var above = ''; // start of a name, on the lines above its ISIN row
  var previous = '';
  var holdingsOver = false;

  for (final raw in rawLines) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    texts.add(text);
    final before = previous;
    previous = text;

    if (!periodFound && texts.length <= 80) {
      // "Statement for the period from 01-Oct-2026 to 31-Oct-2026" / "as on …"
      final dates = _dmy.allMatches(text).toList();
      if (dates.isNotEmpty) {
        if (RegExp(r'period', caseSensitive: false).hasMatch(text)) {
          statementDate = _date(dates.last) ?? statementDate;
          periodFound = statementDate != null;
        } else if (statementDate == null &&
            RegExp(r'as on|statement', caseSensitive: false).hasMatch(text)) {
          statementDate = _date(dates.last);
        }
      }
    }

    final dp = _dpNameRe.firstMatch(text);
    if (dp != null) {
      final acc = DematAccount(dpName: dp[1]!.trim());
      accounts.add(acc);
      current = acc;
      final c = _clientRe.firstMatch(text);
      if (c != null) acc.clientId = c[1]!;
      final d = _dpIdRe.firstMatch(text);
      if (d != null) acc.dpId = d[1]!;
      last = null;
      loneIsin = null;
      above = '';
      continue;
    }
    final c = _clientRe.firstMatch(text);
    final d = _dpIdRe.firstMatch(text);
    if (c != null || d != null) {
      if (current != null && current.clientId.isEmpty && c != null) {
        // "BO ID: …" under "DP Name: …"
        current.clientId = c[1]!;
        if (d != null && current.dpId.isEmpty) current.dpId = d[1]!;
      } else if (current != null && current.dpId.isEmpty && c == null) {
        current.dpId = d![1]!;
      } else if (c != null) {
        // NSDL's CAS: "DP ID: IN300239 Client ID: 12719367", DP name above.
        // The summary and the holdings both list the account: keep one.
        final dpId = d?[1] ?? '';
        final clientId = c[1]!;
        current = accounts
            .where((a) => a.dpId == dpId && a.clientId == clientId)
            .firstOrNull;
        if (current == null) {
          current = DematAccount(
            dpName: _dpNameFrom(before),
            dpId: dpId,
            clientId: clientId,
          );
          accounts.add(current);
        }
      }
      last = null;
      loneIsin = null;
      above = '';
      continue;
    }
    // Transactions come after the holdings: their rows aren't holdings.
    if (RegExp(
      r'^Transactions\b|Summary\b.*\bof\b.*\bTransactions\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      holdingsOver = true;
    }
    // Mutual fund folios follow the demat accounts: not demat holdings.
    if (RegExp(
      r'\bMutual\b.*\bFunds?\b.*\bFolios\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      current = null;
      last = null;
      loneIsin = null;
      above = '';
      continue;
    }

    final tokens = text.split(' ');
    final acc = current;
    if (acc == null || holdingsOver) continue;

    if (_isinRe.hasMatch(tokens.first)) {
      if (tokens.length == 1) {
        loneIsin = tokens.first;
        last = null;
        continue;
      }
      final h = _holding(tokens.first, tokens.sublist(1), above);
      above = '';
      loneIsin = null;
      if (h == null) {
        last = null;
        continue;
      }
      acc.holdings.add(h);
      last = h;
      continue;
    }

    final isin = loneIsin;
    if (isin != null) {
      loneIsin = null;
      final h = _holding(isin, tokens, above);
      above = '';
      if (h != null && h.name.isNotEmpty) {
        acc.holdings.add(h);
        last = null;
        skipSymbol = true;
        continue;
      }
    }
    if (skipSymbol) {
      skipSymbol = false;
      continue;
    }

    final firstNum = tokens.indexWhere(_numRe.hasMatch);
    final words = (firstNum < 0 ? tokens : tokens.sublist(0, firstNum)).join(
      ' ',
    );
    final onlyNumbersAfter =
        firstNum < 0 || tokens.sublist(firstNum).every(_numRe.hasMatch);
    final nameLike = onlyNumbersAfter && _looksLikeNamePart(words);

    // Name wrapped below its row; a line with figures ends the row.
    if (last != null) {
      if (nameLike && words.isNotEmpty) last.name = '${last.name} $words';
      if (firstNum >= 0 || !nameLike) last = null;
      if (nameLike || firstNum >= 0) continue;
    }
    // Start of the next name, above its row.
    above = nameLike ? '$above $words'.trim() : '';
  }

  return DematCasResult(
    accounts: accounts,
    lines: texts,
    statementDate: statementDate,
  );
}

/// A holding from the words after its ISIN: name, then the figures.
DematHolding? _holding(String isin, List<String> rest, String above) {
  final firstNum = rest.indexWhere(_numRe.hasMatch);
  if (firstNum < 0) return null;
  var name = rest.sublist(0, firstNum).join(' ');
  if (above.isNotEmpty) name = name.isEmpty ? above : '$above $name';
  final nums = rest.sublist(firstNum).where(_numRe.hasMatch).map(_num).toList();
  if (name.isEmpty && nums.length < 3) return null;
  double quantity;
  double? price;
  double? value;
  if (nums.length >= 3) {
    value = nums.last;
    price = nums[nums.length - 2];
    final balances = nums.sublist(0, nums.length - 2);
    quantity = balances.firstWhere(
      (q) =>
          q > 0 &&
          price! > 0 &&
          (q * price - value!).abs() <= (value * 0.01).clamp(1, 1e12),
      orElse: () => balances.first,
    );
  } else {
    quantity = nums.first;
    if (nums.length == 2) value = nums.last;
  }
  return DematHolding(
    isin: isin,
    name: name,
    quantity: quantity,
    price: price,
    value: value,
  );
}

/// Part of a security name (not a table heading, a total or another
/// language's text).
bool _looksLikeNamePart(String words) =>
    RegExp(r'^[\x20-\x7E]*$').hasMatch(words) &&
    !words.contains(':') &&
    !RegExp(
      r'\b(?:ISIN|Bal\.?|Balance|Market|Price|Quantity|Security|Symbol|Total|Value\s+in|Page)\b',
      caseSensitive: false,
    ).hasMatch(words);

/// "GEOJIT INVESTMENTS LIMITED RAMESH T (PAN: …)" → "GEOJIT INVESTMENTS LIMITED".
String _dpNameFrom(String line) {
  final s = line.replaceAll(RegExp(r'\s*\(PAN.*$'), '').trim();
  final m = RegExp(
    r'^(.*?\b(?:LIMITED|LTD\.?|LLP))(?:\s|$)',
    caseSensitive: false,
  ).firstMatch(s);
  return (m?[1] ?? s).trim();
}

/// "INFOSYS LIMITED#EQUITY SHARES" → "INFOSYS LIMITED".
String cleanSecurityName(String s) => s
    .replaceAll('#', ' ')
    .replaceAll(
      RegExp(r'\s*-?\s*(?:NEW\s+)?EQUITY\s+SHARES?.*$', caseSensitive: false),
      '',
    )
    .replaceAll(RegExp(r'\s+EQ$'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// What kind of holding an ISIN is: SGBs (IN0020…) are gold, INF… are funds
/// and ETFs (gold ETFs count as gold), everything else is treated as shares.
AssetType assetTypeForIsin(String isin, String name) {
  final n = name.toUpperCase();
  if (isin.startsWith('IN0020') ||
      n.contains('SGB') ||
      n.contains('SOVEREIGN GOLD')) {
    return AssetType.gold;
  }
  if (isin.startsWith('INF')) {
    return n.contains('GOLD') ? AssetType.gold : AssetType.mutualFund;
  }
  return AssetType.stock;
}

/// Accounts and holdings to import. Prices come from the statement; costs
/// aren't in it, so the holdings are marked "cost unknown" until filled in.
(List<ImportAccount>, List<ImportItem>) dematToItems(DematCasResult r) {
  final accounts = <ImportAccount>[];
  final items = <ImportItem>[];
  for (final a in r.accounts) {
    if (a.holdings.isEmpty) continue;
    accounts.add(
      ImportAccount(key: a.key, broker: a.dpName, dematId: a.clientId),
    );
    for (final h in a.holdings) {
      final name = cleanSecurityName(h.name);
      final price =
          h.price ??
          (h.value != null && h.quantity > 0 ? h.value! / h.quantity : null);
      items.add(
        ImportItem(
          type: assetTypeForIsin(h.isin, name),
          name: name,
          isin: h.isin,
          units: h.quantity,
          price: price,
          priceDate: r.statementDate,
          accountKey: a.key,
        ),
      );
    }
  }
  return (accounts, items);
}
