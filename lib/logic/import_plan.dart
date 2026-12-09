import '../data/repository.dart';
import '../models/import_record.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import 'ais_match.dart' show sameInstitution;

/// A demat / trading account an import belongs to (from a demat CAS, or the
/// account chosen for a broker file).
class ImportAccount {
  const ImportAccount({
    required this.key,
    required this.broker,
    this.dematId = '',
    this.existingId,
  });

  /// Identifies the account within one import ("IN300123-12345678").
  final String key;

  /// DP / broker name as in the statement.
  final String broker;

  /// BO ID / client ID (full, as read); only the last 4 digits are stored.
  final String dematId;

  /// Set when the user picked an existing trading account.
  final String? existingId;

  String get last4 =>
      dematId.length <= 4 ? dematId : dematId.substring(dematId.length - 4);
}

/// One holding read from a statement or file, before it is saved.
class ImportItem {
  const ImportItem({
    required this.type,
    required this.name,
    this.isin,
    this.schemeCode,
    this.reference = '',
    required this.units,
    this.avgCost,
    this.price,
    this.priceDate,
    this.startDate,
    this.institution = '',
    this.accountKey,
    this.sipAmount,
    this.sipDay,
    this.txns = const [],
  });

  final AssetType type;
  final String name;
  final String? isin;
  final String? schemeCode;

  /// Folio number (mutual funds).
  final String reference;
  final double units;

  /// Cost per unit; null when the file doesn't say (demat CAS).
  final double? avgCost;
  final double? price;
  final DateTime? priceDate;
  final DateTime? startDate;
  final String institution;

  /// [ImportAccount.key] of the account it sits in, if any.
  final String? accountKey;
  final double? sipAmount;
  final int? sipDay;

  /// Transactions (investment and member ids are filled in on save).
  final List<Txn> txns;

  double get value => units * (price ?? avgCost ?? 0);

  ImportItem withSchemeCode(String? code) => ImportItem(
    type: type,
    name: name,
    isin: isin,
    schemeCode: code ?? schemeCode,
    reference: reference,
    units: units,
    avgCost: avgCost,
    price: price,
    priceDate: priceDate,
    startDate: startDate,
    institution: institution,
    accountKey: accountKey,
    sipAmount: sipAmount,
    sipDay: sipDay,
    txns: txns,
  );
}

enum PlanAction {
  /// Not in the app: will be added.
  add,

  /// Already in the app: units / price / cost will be updated.
  update,

  /// Already in the app with the same numbers.
  same,
}

class PlannedItem {
  PlannedItem(this.item, this.action, {this.existing, this.include = true});

  final ImportItem item;
  final PlanAction action;
  final Investment? existing;

  /// The user can untick rows in the preview.
  bool include;
}

/// Accounts to create or reuse, and what happens to each holding.
class ImportPlan {
  ImportPlan({
    required this.kind,
    required this.fileName,
    required this.memberId,
    required this.items,
    required this.accounts,
    required this.accountMatches,
    this.skipped = const [],
  });

  final ImportKind kind;
  final String fileName;
  final String memberId;
  final List<PlannedItem> items;
  final List<ImportAccount> accounts;

  /// Account key → existing trading account it matched (missing = create).
  final Map<String, Investment> accountMatches;

  /// Rows that couldn't be used, with the reason (shown to the user).
  final List<String> skipped;

  int count(PlanAction a) =>
      items.where((p) => p.include && p.action == a).length;
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The existing trading account that is the same as [a], if any.
Investment? matchAccount(ImportAccount a, Iterable<Investment> accounts) {
  if (a.existingId != null) {
    return accounts.where((i) => i.id == a.existingId).firstOrNull;
  }
  final byDemat = a.last4.isEmpty
      ? null
      : accounts
            .where((i) => i.dematId.isNotEmpty && i.dematId.endsWith(a.last4))
            .firstOrNull;
  if (byDemat != null) return byDemat;
  final sameBroker = accounts
      .where((i) => sameInstitution(i.institution, a.broker))
      .toList();
  // Only trust a broker-name match if it's the only account at that broker.
  return sameBroker.length == 1 ? sameBroker.single : null;
}

/// Finds the holding an imported row is the same as (the duplicate check):
/// same ISIN (+ folio / account), else same AMFI code + folio, else same type
/// and name in the same account.
Investment? matchHolding(
  ImportItem item,
  Iterable<Investment> holdings, {
  String? accountId,
}) {
  bool sameAccount(Investment i) =>
      accountId == null || i.accountId == null || i.accountId == accountId;
  bool sameFolio(Investment i) =>
      item.reference.isEmpty ||
      i.reference.isEmpty ||
      _norm(i.reference) == _norm(item.reference);

  final candidates = holdings.where((i) => i.type.kind == ValuationKind.market);
  if (item.isin != null && item.isin!.isNotEmpty) {
    final m = candidates
        .where((i) => i.isin == item.isin && sameAccount(i) && sameFolio(i))
        .firstOrNull;
    if (m != null) return m;
  }
  if (item.schemeCode != null && item.schemeCode!.isNotEmpty) {
    final m = candidates
        .where(
          (i) =>
              i.schemeCode == item.schemeCode && sameFolio(i) && sameAccount(i),
        )
        .firstOrNull;
    if (m != null) return m;
  }
  final name = _norm(item.name);
  if (name.isEmpty) return null;
  return candidates
      .where(
        (i) =>
            i.type == item.type &&
            _norm(i.name) == name &&
            sameAccount(i) &&
            sameFolio(i),
      )
      .firstOrNull;
}

/// Compares imported rows with what is already in the app for [memberId].
ImportPlan planImport({
  required ImportKind kind,
  required String fileName,
  required String memberId,
  required List<ImportItem> items,
  required List<ImportAccount> accounts,
  required Iterable<Investment> existing,
  List<String> skipped = const [],
}) {
  final mine = existing.where((i) => i.memberId == memberId).toList();
  final tradingAccounts = mine
      .where((i) => i.type == AssetType.tradingAccount)
      .toList();
  final accountMatches = <String, Investment>{};
  for (final a in accounts) {
    final m = matchAccount(a, tradingAccounts);
    if (m != null) accountMatches[a.key] = m;
  }

  final planned = <PlannedItem>[];
  final used = <String>{};
  for (final item in items) {
    final accountId = item.accountKey == null
        ? null
        : accountMatches[item.accountKey]?.id;
    final match = matchHolding(
      item,
      mine.where((i) => !used.contains(i.id)),
      accountId: accountId,
    );
    if (match == null) {
      planned.add(PlannedItem(item, PlanAction.add));
      continue;
    }
    used.add(match.id);
    final sameUnits = ((match.units ?? 0) - item.units).abs() < 0.0005;
    final samePrice =
        item.price == null ||
        ((match.currentPrice ?? 0) - item.price!).abs() < 0.00005;
    final sameCost =
        item.avgCost == null ||
        ((match.avgCost ?? 0) - item.avgCost!).abs() < 0.00005;
    final action =
        sameUnits &&
            samePrice &&
            sameCost &&
            match.isClosed == (item.units <= 0)
        ? PlanAction.same
        : PlanAction.update;
    planned.add(PlannedItem(item, action, existing: match));
  }
  return ImportPlan(
    kind: kind,
    fileName: fileName,
    memberId: memberId,
    items: planned,
    accounts: accounts,
    accountMatches: accountMatches,
    skipped: skipped,
  );
}

DateTime? _earlier(DateTime? a, DateTime? b) {
  if (a == null) return b;
  if (b == null) return a;
  return a.isBefore(b) ? a : b;
}

/// Saves [plan] (the rows still ticked) and records what changed so it can be
/// undone. [existingTxnIds] are transactions already stored: they are not
/// written again or claimed by this import.
Future<ImportRecord> applyImport(
  Repository repo,
  ImportPlan plan, {
  required Set<String> existingTxnIds,
  DateTime? now,
}) async {
  final created = <String>[];
  final previous = <String, Map<String, Object?>>{};
  final txns = <Txn>[];
  final at = now ?? DateTime.now();
  // Reserve the import's id first so new holdings can point to it.
  final importId = await repo.saveImport(
    ImportRecord(
      kind: plan.kind,
      fileName: plan.fileName,
      memberId: plan.memberId,
      at: at,
    ),
  );

  final included = plan.items.where((p) => p.include).toList();
  final neededAccounts = included.map((p) => p.item.accountKey).toSet();
  final accountIds = <String, String>{
    for (final e in plan.accountMatches.entries) e.key: e.value.id,
  };
  for (final a in plan.accounts) {
    if (accountIds.containsKey(a.key) || !neededAccounts.contains(a.key)) {
      continue;
    }
    final id = await repo.saveInvestment(
      Investment(
        id: '',
        memberId: plan.memberId,
        type: AssetType.tradingAccount,
        name: '${_shortBroker(a.broker)} demat',
        institution: _shortBroker(a.broker),
        dematId: a.last4,
        importId: importId,
      ),
    );
    accountIds[a.key] = id;
    created.add(id);
  }

  for (final p in included) {
    final item = p.item;
    final accountId = item.accountKey == null
        ? null
        : accountIds[item.accountKey];
    String id;
    final ex = p.existing;
    if (ex == null) {
      id = await repo.saveInvestment(
        Investment(
          id: '',
          memberId: plan.memberId,
          type: item.type,
          name: item.name,
          institution: item.institution,
          reference: item.reference,
          startDate: item.startDate,
          units: item.units,
          avgCost: item.avgCost,
          currentPrice: item.price,
          priceDate: item.priceDate,
          priceSource: _sourceLabel(plan.kind),
          schemeCode: item.schemeCode,
          sipAmount: item.sipAmount,
          sipDay: item.sipDay,
          accountId: accountId,
          isin: item.isin,
          importId: importId,
          isClosed: item.units <= 0,
        ),
      );
      created.add(id);
    } else {
      id = ex.id;
      if (p.action == PlanAction.update) {
        previous[id] = ex.toMap();
        await repo.saveInvestment(
          Investment.fromMap(id, {
            ...ex.toMap(),
            'units': item.units,
            if (item.avgCost != null) 'avgCost': item.avgCost,
            if (item.price != null) 'currentPrice': item.price,
            if (item.price != null) 'priceSource': _sourceLabel(plan.kind),
            if (item.priceDate != null)
              'priceDate': toIsoDateOrNull(item.priceDate),
            'startDate': toIsoDateOrNull(
              _earlier(ex.startDate, item.startDate),
            ),
            'schemeCode': ex.schemeCode ?? item.schemeCode,
            'isin': ex.isin ?? item.isin,
            'accountId': accountId ?? ex.accountId,
            if (ex.reference.isEmpty) 'reference': item.reference,
            if (ex.institution.isEmpty) 'institution': item.institution,
            if (item.sipAmount != null) 'sipAmount': item.sipAmount,
            if (item.sipDay != null) 'sipDay': item.sipDay,
            'isClosed': item.units <= 0,
          }),
        );
      }
    }
    for (final t in item.txns) {
      final full = t.copyWith(investmentId: id, importId: importId);
      final withId = Txn(
        id: full.naturalId,
        investmentId: id,
        memberId: plan.memberId,
        date: full.date,
        kind: full.kind,
        description: full.description,
        amount: full.amount,
        units: full.units,
        price: full.price,
        importId: importId,
      );
      if (!existingTxnIds.contains(withId.id)) txns.add(withId);
    }
  }

  // The same transaction can appear twice in one file (e.g. a reversal pair
  // with equal numbers): keep one.
  final unique = {for (final t in txns) t.id: t}.values.toList();
  if (unique.isNotEmpty) await repo.saveTransactions(unique);
  final record = ImportRecord(
    id: importId,
    kind: plan.kind,
    fileName: plan.fileName,
    memberId: plan.memberId,
    at: at,
    createdIds: created,
    previous: previous,
    txnIds: [for (final t in unique) t.id],
  );
  await repo.saveImport(record);
  return record;
}

/// Undoes [record]: removes what it added and puts changed holdings back as
/// they were. Edits made to those holdings after the import are lost.
Future<void> undoImport(Repository repo, ImportRecord record) async {
  if (record.txnIds.isNotEmpty) {
    await repo.deleteTransactions(record.txnIds);
  }
  for (final id in record.createdIds) {
    await repo.deleteInvestment(id);
  }
  for (final e in record.previous.entries) {
    await repo.saveInvestment(Investment.fromMap(e.key, e.value));
  }
  await repo.deleteImport(record.id);
}

/// "MOTILAL OSWAL FINANCIAL SERVICES LIMITED" → "Motilal Oswal".
String _shortBroker(String dp) {
  const drop = {
    'limited',
    'ltd',
    'ltd.',
    'pvt',
    'private',
    'financial',
    'services',
    'securities',
    'broking',
    'stock',
    'capital',
    'investments',
    'and',
    '&',
    'the',
  };
  final words = dp
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty && !drop.contains(w.toLowerCase()))
      .take(3)
      .map(
        (w) => w.length <= 3 && w == w.toUpperCase()
            ? w
            : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}',
      )
      .toList();
  return words.isEmpty ? dp.trim() : words.join(' ');
}

/// Exposed for tests.
String shortBrokerName(String dp) => _shortBroker(dp);

String _sourceLabel(ImportKind k) => switch (k) {
  ImportKind.mfCas => 'CAS',
  ImportKind.dematCas => 'Demat CAS',
  ImportKind.spreadsheet => 'Broker file',
};
