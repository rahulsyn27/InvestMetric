import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../core/dates.dart';
import '../models/ais.dart';
import '../models/app_settings.dart';
import '../models/goal.dart';
import '../models/import_record.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../models/snapshot.dart';
import '../models/txn.dart';

/// Storage for one signed-in account. Everything lives under
/// `users/{uid}/members` and `users/{uid}/investments`.
abstract class Repository {
  Stream<List<Member>> watchMembers();
  Stream<List<Investment>> watchInvestments();

  /// Creates (empty id) or updates a member; returns its id.
  Future<String> saveMember(Member member);
  Future<void> deleteMember(String id);

  /// Creates (empty id) or updates an investment; returns its id.
  Future<String> saveInvestment(Investment investment);
  Future<void> deleteInvestment(String id);

  /// Writes many price updates at once; [source] says where they came from
  /// ("AMFI", "CoinGecko", "Typed"…) and is shown next to the price.
  Future<void> updatePrices(
    Map<String, (double price, DateTime date)> byId, {
    String source = '',
  });

  /// Imported AIS statements (one per member per tax year).
  Stream<List<AisStatement>> watchAisStatements();

  /// Saves an AIS statement, replacing an earlier import for the same
  /// member and year.
  Future<void> saveAisStatement(AisStatement statement);
  Future<void> deleteAisStatement(String docId);

  /// Saves the day's value snapshot, replacing an earlier one that day.
  Future<void> saveSnapshot(ValueSnapshot snapshot);

  /// The latest snapshot on or before [date], or null if there is none.
  Future<ValueSnapshot?> snapshotOnOrBefore(DateTime date);

  /// Imports, newest first, for the import history and undo.
  Stream<List<ImportRecord>> watchImports();

  /// Saves an import record; returns its id.
  Future<String> saveImport(ImportRecord record);
  Future<void> deleteImport(String id);

  /// The transaction ledger (from CAS and broker files).
  Stream<List<Txn>> watchTransactions();

  /// Writes transactions, using each one's [Txn.id] as its document id.
  Future<void> saveTransactions(List<Txn> txns);
  Future<void> deleteTransactions(List<String> ids);

  /// Planning settings (one document).
  Stream<AppSettings> watchSettings();
  Future<void> saveSettings(AppSettings settings);

  /// Daily snapshots between two dates (inclusive), oldest first.
  Future<List<ValueSnapshot>> snapshotsBetween(DateTime from, DateTime to);

  /// Deletes everything stored for this account (DPDP "erase my data").
  Future<void> deleteAllData();

  Stream<List<Goal>> watchGoals();
  Future<String> saveGoal(Goal goal);
  Future<void> deleteGoal(String id);
}

/// Firestore writes finish when the server confirms them, which can take a
/// long time offline. The local cache updates straight away, so don't wait;
/// just log failures (e.g. permission errors).
void _fire(Future<void> write) {
  write.catchError((Object e) => debugPrint('Firestore write failed: $e'));
}

class FirestoreRepository implements Repository {
  FirestoreRepository(this._db, this.uid);

  final FirebaseFirestore _db;
  final String uid;

  CollectionReference<Map<String, dynamic>> get _members =>
      _db.collection('users').doc(uid).collection('members');
  CollectionReference<Map<String, dynamic>> get _investments =>
      _db.collection('users').doc(uid).collection('investments');
  CollectionReference<Map<String, dynamic>> get _ais =>
      _db.collection('users').doc(uid).collection('ais');
  CollectionReference<Map<String, dynamic>> get _snapshots =>
      _db.collection('users').doc(uid).collection('snapshots');
  CollectionReference<Map<String, dynamic>> get _imports =>
      _db.collection('users').doc(uid).collection('imports');
  CollectionReference<Map<String, dynamic>> get _txns =>
      _db.collection('users').doc(uid).collection('transactions');

  CollectionReference<Map<String, dynamic>> get _goals =>
      _db.collection('users').doc(uid).collection('goals');

  @override
  Stream<List<Goal>> watchGoals() => _goals.snapshots().map(
    (s) =>
        s.docs.map((d) => Goal.fromMap(d.id, d.data())).toList()
          ..sort((a, b) => a.targetDate.compareTo(b.targetDate)),
  );

  @override
  Future<String> saveGoal(Goal goal) async {
    final ref = goal.id.isEmpty ? _goals.doc() : _goals.doc(goal.id);
    _fire(ref.set(goal.toMap()));
    return ref.id;
  }

  @override
  Future<void> deleteGoal(String id) async {
    _fire(_goals.doc(id).delete());
  }

  DocumentReference<Map<String, dynamic>> get _settings =>
      _db.collection('users').doc(uid).collection('settings').doc('app');

  @override
  Stream<AppSettings> watchSettings() => _settings.snapshots().map(
    (d) => AppSettings.fromMap(d.data() ?? const {}),
  );

  @override
  Future<void> saveSettings(AppSettings settings) async {
    _fire(_settings.set(settings.toMap()));
  }

  @override
  Future<List<ValueSnapshot>> snapshotsBetween(
    DateTime from,
    DateTime to,
  ) async {
    final q = _snapshots
        .where('date', isGreaterThanOrEqualTo: toIsoDate(from))
        .where('date', isLessThanOrEqualTo: toIsoDate(to))
        .orderBy('date');
    QuerySnapshot<Map<String, dynamic>> res;
    try {
      res = await q.get();
    } catch (_) {
      res = await q.get(const GetOptions(source: Source.cache));
    }
    return [for (final d in res.docs) ValueSnapshot.fromMap(d.data())];
  }

  @override
  Future<void> deleteAllData() async {
    for (final c in [
      _members,
      _investments,
      _ais,
      _snapshots,
      _imports,
      _txns,
      _db.collection('users').doc(uid).collection('settings'),
      _db.collection('users').doc(uid).collection('goals'),
    ]) {
      final docs = await c.get();
      for (var i = 0; i < docs.docs.length; i += 400) {
        final batch = _db.batch();
        for (final d in docs.docs.skip(i).take(400)) {
          batch.delete(d.reference);
        }
        await batch.commit();
      }
    }
  }

  @override
  Stream<List<ImportRecord>> watchImports() => _imports.snapshots().map(
    (s) =>
        s.docs.map((d) => ImportRecord.fromMap(d.id, d.data())).toList()
          ..sort((a, b) => b.at.compareTo(a.at)),
  );

  @override
  Future<String> saveImport(ImportRecord record) async {
    final ref = record.id.isEmpty ? _imports.doc() : _imports.doc(record.id);
    _fire(ref.set(record.toMap()));
    return ref.id;
  }

  @override
  Future<void> deleteImport(String id) async {
    _fire(_imports.doc(id).delete());
  }

  @override
  Stream<List<Txn>> watchTransactions() => _txns.snapshots().map(
    (s) => s.docs.map((d) => Txn.fromMap(d.id, d.data())).toList(),
  );

  @override
  Future<void> saveTransactions(List<Txn> txns) async {
    for (var i = 0; i < txns.length; i += 400) {
      final batch = _db.batch();
      for (final t in txns.skip(i).take(400)) {
        batch.set(_txns.doc(t.id), t.toMap());
      }
      _fire(batch.commit());
    }
  }

  @override
  Future<void> deleteTransactions(List<String> ids) async {
    for (var i = 0; i < ids.length; i += 400) {
      final batch = _db.batch();
      for (final id in ids.skip(i).take(400)) {
        batch.delete(_txns.doc(id));
      }
      _fire(batch.commit());
    }
  }

  @override
  Future<void> saveSnapshot(ValueSnapshot snapshot) async {
    _fire(_snapshots.doc(snapshot.docId).set(snapshot.toMap()));
  }

  @override
  Future<ValueSnapshot?> snapshotOnOrBefore(DateTime date) async {
    // `date` is stored as yyyy-MM-dd, so string order is date order.
    final q = _snapshots
        .where('date', isLessThanOrEqualTo: toIsoDate(date))
        .orderBy('date', descending: true)
        .limit(1);
    QuerySnapshot<Map<String, dynamic>> res;
    try {
      res = await q.get();
    } catch (_) {
      // Offline with nothing cached from the server yet.
      res = await q.get(const GetOptions(source: Source.cache));
    }
    if (res.docs.isEmpty) return null;
    return ValueSnapshot.fromMap(res.docs.first.data());
  }

  @override
  Stream<List<AisStatement>> watchAisStatements() => _ais.snapshots().map(
    (s) => s.docs.map((d) => AisStatement.fromMap(d.data())).toList(),
  );

  @override
  Future<void> saveAisStatement(AisStatement statement) async {
    _fire(_ais.doc(statement.docId).set(statement.toMap()));
  }

  @override
  Future<void> deleteAisStatement(String docId) async {
    _fire(_ais.doc(docId).delete());
  }

  @override
  Stream<List<Member>> watchMembers() => _members.snapshots().map((s) {
    final list = s.docs.map((d) => Member.fromMap(d.id, d.data())).toList()
      ..sort((a, b) {
        if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return list;
  });

  @override
  Stream<List<Investment>> watchInvestments() => _investments.snapshots().map(
    (s) => s.docs.map((d) => Investment.fromMap(d.id, d.data())).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );

  @override
  Future<String> saveMember(Member member) async {
    final data = {...member.toMap(), 'updatedAt': FieldValue.serverTimestamp()};
    if (member.id.isEmpty) {
      final ref = _members.doc();
      _fire(ref.set(data));
      return ref.id;
    }
    _fire(_members.doc(member.id).set(data, SetOptions(merge: true)));
    return member.id;
  }

  @override
  Future<void> deleteMember(String id) async {
    final batch = _db.batch();
    final owned = await _investments.where('memberId', isEqualTo: id).get();
    for (final d in owned.docs) {
      batch.delete(d.reference);
    }
    final ais = await _ais.where('memberId', isEqualTo: id).get();
    for (final d in ais.docs) {
      batch.delete(d.reference);
    }
    final txns = await _txns.where('memberId', isEqualTo: id).get();
    for (final d in txns.docs) {
      batch.delete(d.reference);
    }
    final imports = await _imports.where('memberId', isEqualTo: id).get();
    for (final d in imports.docs) {
      batch.delete(d.reference);
    }
    batch.delete(_members.doc(id));
    _fire(batch.commit());
  }

  @override
  Future<String> saveInvestment(Investment investment) async {
    final data = {
      ...investment.toMap(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (investment.id.isEmpty) {
      final ref = _investments.doc();
      _fire(ref.set(data));
      return ref.id;
    }
    _fire(_investments.doc(investment.id).set(data));
    return investment.id;
  }

  @override
  Future<void> deleteInvestment(String id) async {
    _fire(_investments.doc(id).delete());
    final txns = await _txns.where('investmentId', isEqualTo: id).get();
    if (txns.docs.isNotEmpty) {
      await deleteTransactions([for (final d in txns.docs) d.id]);
    }
  }

  @override
  Future<void> updatePrices(
    Map<String, (double price, DateTime date)> byId, {
    String source = '',
  }) async {
    final entries = byId.entries.toList();
    // Firestore batches hold at most 500 writes.
    for (var i = 0; i < entries.length; i += 400) {
      final batch = _db.batch();
      for (final e in entries.skip(i).take(400)) {
        batch.update(_investments.doc(e.key), {
          'currentPrice': e.value.$1,
          'priceDate': toIsoDateOrNull(e.value.$2),
          'priceSource': source,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      _fire(batch.commit());
    }
  }
}

/// Keeps data in memory. Used by tests and the offline demo.
class InMemoryRepository implements Repository {
  InMemoryRepository({
    List<Member>? members,
    List<Investment>? investments,
    List<ValueSnapshot>? snapshots,
  }) {
    for (final s in snapshots ?? const <ValueSnapshot>[]) {
      _snapshots[s.docId] = s;
    }
    for (final m in members ?? const <Member>[]) {
      _members[m.id] = m;
    }
    for (final i in investments ?? const <Investment>[]) {
      _investments[i.id] = i;
    }
  }

  final _members = <String, Member>{};
  final _investments = <String, Investment>{};
  final _ais = <String, AisStatement>{};
  final _snapshots = <String, ValueSnapshot>{};
  final _imports = <String, ImportRecord>{};
  final _txns = <String, Txn>{};
  final _importCtrl = StreamController<List<ImportRecord>>.broadcast();
  var _settings = const AppSettings();
  final _goals = <String, Goal>{};
  final _goalCtrl = StreamController<List<Goal>>.broadcast();

  List<Goal> get goals => _goals.values.toList();

  @override
  Stream<List<Goal>> watchGoals() async* {
    yield goals;
    yield* _goalCtrl.stream;
  }

  @override
  Future<String> saveGoal(Goal goal) async {
    final id = goal.id.isEmpty ? _id() : goal.id;
    _goals[id] = goal.copyWith(id: id);
    _goalCtrl.add(goals);
    return id;
  }

  @override
  Future<void> deleteGoal(String id) async {
    _goals.remove(id);
    _goalCtrl.add(goals);
  }

  final _settingsCtrl = StreamController<AppSettings>.broadcast();

  AppSettings get settings => _settings;

  @override
  Stream<AppSettings> watchSettings() async* {
    yield _settings;
    yield* _settingsCtrl.stream;
  }

  @override
  Future<void> saveSettings(AppSettings settings) async {
    _settings = settings;
    _settingsCtrl.add(settings);
  }

  @override
  Future<List<ValueSnapshot>> snapshotsBetween(
    DateTime from,
    DateTime to,
  ) async {
    final a = toIsoDate(from), b = toIsoDate(to);
    final keys =
        _snapshots.keys
            .where((k) => k.compareTo(a) >= 0 && k.compareTo(b) <= 0)
            .toList()
          ..sort();
    return [for (final k in keys) _snapshots[k]!];
  }

  @override
  Future<void> deleteAllData() async {
    _members.clear();
    _investments.clear();
    _ais.clear();
    _snapshots.clear();
    _imports.clear();
    _txns.clear();
    _goals.clear();
    _goalCtrl.add(goals);
    _settings = const AppSettings();
    _aisCtrl.add(aisStatements);
    _importCtrl.add(imports);
    _txnCtrl.add(transactions);
    _settingsCtrl.add(_settings);
    _emit();
  }

  final _txnCtrl = StreamController<List<Txn>>.broadcast();
  final _aisCtrl = StreamController<List<AisStatement>>.broadcast();
  final _memberCtrl = StreamController<List<Member>>.broadcast();
  final _invCtrl = StreamController<List<Investment>>.broadcast();
  var _next = 0;

  String _id() => 'local-${_next++}';

  List<Member> get members => _members.values.toList();
  List<Investment> get investments => _investments.values.toList();
  List<AisStatement> get aisStatements => _ais.values.toList();
  List<ValueSnapshot> get snapshots => _snapshots.values.toList();
  List<ImportRecord> get imports =>
      _imports.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  List<Txn> get transactions => _txns.values.toList();

  @override
  Stream<List<ImportRecord>> watchImports() async* {
    yield imports;
    yield* _importCtrl.stream;
  }

  @override
  Future<String> saveImport(ImportRecord record) async {
    final id = record.id.isEmpty ? _id() : record.id;
    _imports[id] = record.copyWith(id: id);
    _importCtrl.add(imports);
    return id;
  }

  @override
  Future<void> deleteImport(String id) async {
    _imports.remove(id);
    _importCtrl.add(imports);
  }

  @override
  Stream<List<Txn>> watchTransactions() async* {
    yield transactions;
    yield* _txnCtrl.stream;
  }

  @override
  Future<void> saveTransactions(List<Txn> txns) async {
    for (final t in txns) {
      _txns[t.id] = t;
    }
    _txnCtrl.add(transactions);
  }

  @override
  Future<void> deleteTransactions(List<String> ids) async {
    ids.forEach(_txns.remove);
    _txnCtrl.add(transactions);
  }

  @override
  Future<void> saveSnapshot(ValueSnapshot snapshot) async {
    _snapshots[snapshot.docId] = snapshot;
  }

  @override
  Future<ValueSnapshot?> snapshotOnOrBefore(DateTime date) async {
    final key = toIsoDate(date);
    final ids = _snapshots.keys.where((k) => k.compareTo(key) <= 0).toList()
      ..sort();
    return ids.isEmpty ? null : _snapshots[ids.last];
  }

  @override
  Stream<List<AisStatement>> watchAisStatements() async* {
    yield aisStatements;
    yield* _aisCtrl.stream;
  }

  @override
  Future<void> saveAisStatement(AisStatement statement) async {
    _ais[statement.docId] = statement;
    _aisCtrl.add(aisStatements);
  }

  @override
  Future<void> deleteAisStatement(String docId) async {
    _ais.remove(docId);
    _aisCtrl.add(aisStatements);
  }

  void _emit() {
    _memberCtrl.add(members);
    _invCtrl.add(investments);
  }

  @override
  Stream<List<Member>> watchMembers() async* {
    yield members;
    yield* _memberCtrl.stream;
  }

  @override
  Stream<List<Investment>> watchInvestments() async* {
    yield investments;
    yield* _invCtrl.stream;
  }

  @override
  Future<String> saveMember(Member member) async {
    final id = member.id.isEmpty ? _id() : member.id;
    _members[id] = member.copyWith(id: id);
    _emit();
    return id;
  }

  @override
  Future<void> deleteMember(String id) async {
    _members.remove(id);
    _investments.removeWhere((_, i) => i.memberId == id);
    _ais.removeWhere((_, a) => a.memberId == id);
    _txns.removeWhere((_, t) => t.memberId == id);
    _imports.removeWhere((_, r) => r.memberId == id);
    _aisCtrl.add(aisStatements);
    _txnCtrl.add(transactions);
    _importCtrl.add(imports);
    _emit();
  }

  @override
  Future<String> saveInvestment(Investment investment) async {
    final id = investment.id.isEmpty ? _id() : investment.id;
    _investments[id] = Investment.fromMap(id, investment.toMap());
    _emit();
    return id;
  }

  @override
  Future<void> deleteInvestment(String id) async {
    _investments.remove(id);
    final before = _txns.length;
    _txns.removeWhere((_, t) => t.investmentId == id);
    if (_txns.length != before) _txnCtrl.add(transactions);
    _emit();
  }

  @override
  Future<void> updatePrices(
    Map<String, (double price, DateTime date)> byId, {
    String source = '',
  }) async {
    for (final e in byId.entries) {
      final inv = _investments[e.key];
      if (inv == null) continue;
      _investments[e.key] = Investment.fromMap(e.key, {
        ...inv.toMap(),
        'currentPrice': e.value.$1,
        'priceDate': toIsoDate(e.value.$2),
        'priceSource': source,
      });
    }
    _emit();
  }
}
