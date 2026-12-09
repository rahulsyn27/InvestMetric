import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/providers.dart';
import '../logic/ais_pdf.dart';
import '../logic/broker_pdf.dart';
import '../logic/import_plan.dart';
import '../logic/spreadsheet.dart';
import '../models/import_record.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../models/txn.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';
import 'widgets/import_preview.dart';

/// Imports holdings from a broker's holdings file (Motilal Oswal, Zerodha,
/// Groww…) or your own spreadsheet: pick the file, check which column is
/// which (remembered for next time), choose the account, import. A
/// broker's holdings report PDF (Motilal Oswal) is read into the same rows.
class SpreadsheetImportScreen extends ConsumerStatefulWidget {
  const SpreadsheetImportScreen({
    super.key,
    this.memberId,
    this.accountId,
    this.pickFile,
  });

  final String? memberId;

  /// Pre-selects the trading account the holdings sit in.
  final String? accountId;

  /// Tests replace the system file picker.
  final Future<(String, Uint8List)?> Function()? pickFile;

  @override
  ConsumerState<SpreadsheetImportScreen> createState() =>
      _SpreadsheetImportScreenState();
}

const _prefsPrefix = 'sheetMapping:';

class _SpreadsheetImportScreenState
    extends ConsumerState<SpreadsheetImportScreen> {
  String? _memberId;
  String? _accountId;
  String? _fileName;
  Sheet _rows = const [];
  int _headerRow = 0;
  Map<int, Field> _mapping = {};
  AssetType _type = AssetType.stock;
  String? _error;
  bool _busy = false;
  bool _rememberedMapping = false;
  ImportPlan? _plan;

  /// A picked PDF that needs its password before it can be read.
  (String, Uint8List)? _lockedPdf;
  final _password = TextEditingController();
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _memberId = widget.memberId;
    _accountId = widget.accountId;
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  List<String> get _headers => _rows.isEmpty ? const [] : _rows[_headerRow];

  List<Investment> _accounts() =>
      (ref.read(investmentsProvider).value ?? const <Investment>[])
          .where(
            (i) =>
                i.type == AssetType.tradingAccount &&
                i.memberId == _memberId &&
                !i.isClosed,
          )
          .toList();

  Future<void> _pick() async {
    setState(() => _error = null);
    final picked = widget.pickFile != null
        ? await widget.pickFile!()
        : await _systemPick();
    if (picked == null) return;
    final bytes = picked.$2;
    final isPdf =
        bytes.length >= 4 &&
        bytes[0] == 0x25 && // %PDF
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46;
    if (isPdf) {
      _lockedPdf = null;
      _password.clear();
      return _openPdf(picked);
    }
    await _useRows(picked.$1, () => readSpreadsheet(bytes, picked.$1));
  }

  /// Reads a broker's holdings report PDF, asking for its password if it
  /// has one (Motilal Oswal uses the PAN in capitals).
  Future<void> _openPdf((String, Uint8List) picked) async {
    setState(() => _error = null);
    final pw = _password.text.trim();
    try {
      final rows = readBrokerHoldingsPdf(
        picked.$2,
        password: pw.isEmpty ? null : pw,
      );
      if (rows.length < 2) {
        throw const SpreadsheetException(
          'No holdings found in this PDF. Is it the broker\'s holdings report?',
        );
      }
      setState(() => _lockedPdf = null);
      await _useRows(picked.$1, () => rows);
    } on AisPdfException catch (e) {
      if (e.error == AisPdfError.unreadable) {
        setState(() => _error = 'Couldn\'t read this PDF.');
        return;
      }
      final members = ref.read(membersProvider).value ?? const <Member>[];
      final pan = members.where((m) => m.id == _memberId).firstOrNull?.pan;
      if (_password.text.isEmpty && pan != null && pan.isNotEmpty) {
        _password.text = pan.toUpperCase();
      }
      setState(() {
        _lockedPdf = picked;
        _fileName = picked.$1;
        _error = e.error == AisPdfError.needsPassword
            ? 'This PDF is password protected. Enter its password below.'
            : 'Wrong password. Motilal Oswal uses your PAN in capitals, '
                  'e.g. ABCDE1234F.';
      });
    } on SpreadsheetException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _useRows(String fileName, Sheet Function() read) async {
    try {
      final rows = read();
      if (rows.isEmpty) throw const SpreadsheetException('The file is empty.');
      final header = findHeaderRow(rows);
      final headers = rows[header];
      var mapping = {for (final (i, h) in headers.indexed) i: guessField(h)};
      var remembered = false;
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('$_prefsPrefix${headerSignature(headers)}');
      if (saved != null) {
        final m = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        mapping = {
          for (final e in m.entries)
            if (int.tryParse(e.key) != null)
              int.parse(e.key): Field.fromName(e.value as String?),
        };
        remembered = true;
        _type = AssetType.fromName(m['_type'] as String?);
        if (!const [
          AssetType.stock,
          AssetType.mutualFund,
          AssetType.gold,
        ].contains(_type)) {
          _type = AssetType.stock;
        }
      }
      setState(() {
        _fileName = fileName;
        _rows = rows;
        _headerRow = header;
        _mapping = mapping;
        _rememberedMapping = remembered;
      });
      _replan();
    } on SpreadsheetException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Couldn\'t read this file: $e');
    }
  }

  Future<(String, Uint8List)?> _systemPick() async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'xlsx', 'xls', 'txt', 'tsv', 'pdf'],
    );
    if (f == null) return null;
    return (f.name, await f.readAsBytes());
  }

  void _replan() {
    final memberId = _memberId;
    if (_rows.isEmpty || memberId == null) {
      setState(() => _plan = null);
      return;
    }
    final account = _accounts().where((a) => a.id == _accountId).firstOrNull;
    final (items, skipped) = sheetToItems(
      rows: _rows,
      headerRow: _headerRow,
      mapping: _mapping,
      type: _type,
      institution: account?.institution ?? '',
      accountKey: account == null ? null : 'chosen',
    );
    setState(() {
      _plan = planImport(
        kind: ImportKind.spreadsheet,
        fileName: _fileName ?? '',
        memberId: memberId,
        items: items,
        accounts: [
          if (account != null)
            ImportAccount(
              key: 'chosen',
              broker: account.institution,
              existingId: account.id,
            ),
        ],
        existing: ref.read(investmentsProvider).value ?? const [],
        skipped: skipped,
      );
    });
  }

  Future<void> _import() async {
    final plan = _plan;
    final repo = ref.read(repositoryProvider);
    if (plan == null || repo == null) return;
    setState(() => _busy = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_prefsPrefix${headerSignature(_headers)}',
      jsonEncode({
        for (final e in _mapping.entries) '${e.key}': e.value.name,
        '_type': _type.name,
      }),
    );
    final existingTxns = <String>{
      for (final t in ref.read(transactionsProvider).value ?? const <Txn>[])
        t.id,
    };
    final record = await applyImport(repo, plan, existingTxnIds: existingTxns);
    if (!mounted) return;
    showSnack(
      context,
      'Imported: ${record.added} new, ${record.updated} updated. Undo from Import history.',
    );
    Navigator.of(context).pop(record);
  }

  @override
  Widget build(BuildContext context) {
    final members = ref.watch(membersProvider).value ?? const <Member>[];
    ref.watch(investmentsProvider);
    ref.watch(transactionsProvider);
    _memberId ??=
        members.where((m) => m.isSelf).firstOrNull?.id ??
        members.firstOrNull?.id;
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final accounts = _accounts();
    final plan = _plan;
    final mapped = _mapping.values.toSet();
    final missing = [
      if (!mapped.contains(Field.name) && !mapped.contains(Field.isin))
        'a name or ISIN column',
      if (!mapped.contains(Field.units)) 'a quantity column',
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Import broker / Excel file')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            'Download your holdings from the broker (Motilal Oswal: Reports → '
            'Demat Holdings, as Excel or the Holding Report PDF; Zerodha Console: '
            'Portfolio → Holdings → Download) or use your own spreadsheet. '
            'CSV, .xlsx and Motilal Oswal\'s PDF work.',
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: members.any((m) => m.id == _memberId)
                ? _memberId
                : null,
            decoration: const InputDecoration(labelText: 'Whose holdings'),
            items: [
              for (final m in members)
                DropdownMenuItem(value: m.id, child: Text(m.name)),
            ],
            onChanged: (v) {
              _memberId = v;
              _accountId = null;
              _replan();
            },
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: accounts.any((a) => a.id == _accountId)
                ? _accountId
                : '',
            decoration: const InputDecoration(labelText: 'Held in'),
            items: [
              const DropdownMenuItem(
                value: '',
                child: Text('Not in a trading account'),
              ),
              for (final a in accounts)
                DropdownMenuItem(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) {
              _accountId = (v == null || v.isEmpty) ? null : v;
              _replan();
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final (type, label) in const [
                (AssetType.stock, 'Shares / ETFs'),
                (AssetType.mutualFund, 'Mutual funds'),
                (AssetType.gold, 'Gold / SGB'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _type == type,
                  onSelected: (_) {
                    _type = type;
                    _replan();
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.table_chart_outlined),
            label: Text(_fileName ?? 'Choose Excel, CSV or PDF file'),
          ),
          if (_lockedPdf != null) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'PDF password',
                helperText: 'Motilal Oswal: your PAN in capitals',
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
              onSubmitted: (_) => _openPdf(_lockedPdf!),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: _busy ? null : () => _openPdf(_lockedPdf!),
              child: const Text('Open PDF'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: t.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          if (_rows.isNotEmpty) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Columns',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _rememberedMapping
                        ? 'Using the columns you chose last time for this file type.'
                        : 'Check what each column holds. This is remembered for files '
                              'with the same columns.',
                    style: t.bodySmall,
                  ),
                  for (final (i, h) in _headers.indexed)
                    if (h.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                h,
                                style: t.bodyMedium,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 170,
                              child: DropdownButton<Field>(
                                isExpanded: true,
                                value: _mapping[i] ?? Field.ignore,
                                items: [
                                  for (final f in Field.values)
                                    DropdownMenuItem(
                                      value: f,
                                      child: Text(f.label),
                                    ),
                                ],
                                onChanged: (f) {
                                  _mapping = {
                                    ..._mapping,
                                    i: f ?? Field.ignore,
                                  };
                                  _replan();
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                  if (missing.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Still needed: ${missing.join(' and ')}.',
                      style: t.bodySmall?.copyWith(color: c.warning),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (plan != null && _rows.isNotEmpty && missing.isEmpty) ...[
            const SizedBox(height: 16),
            ImportPreview(plan: plan, onChanged: () => setState(() {})),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed:
                  _busy ||
                      plan.count(PlanAction.add) +
                              plan.count(PlanAction.update) ==
                          0
                  ? null
                  : _import,
              icon: const Icon(Icons.check),
              label: Text(
                'Import ${plan.count(PlanAction.add) + plan.count(PlanAction.update)} holdings',
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'The file stays on this phone. Only the holdings are saved.',
            style: t.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
