import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../logic/ais_pdf.dart';
import '../logic/amfi.dart';
import '../logic/demat_cas_parser.dart';
import '../logic/import_plan.dart';
import '../logic/mf_cas_parser.dart';
import '../models/import_record.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../models/txn.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';
import 'widgets/import_preview.dart';

/// Imports a mutual fund CAS (CAMS + KFintech) or a demat CAS (NSDL / CDSL):
/// pick the PDF, unlock it, check what will change, import. The PDF and
/// password stay on the phone.
class StatementImportScreen extends ConsumerStatefulWidget {
  const StatementImportScreen({
    super.key,
    required this.kind,
    this.memberId,
    this.pickFile,
    this.loadNavs,
  });

  /// [ImportKind.mfCas] or [ImportKind.dematCas].
  final ImportKind kind;
  final String? memberId;

  /// Tests replace the system file picker and the AMFI download.
  final Future<(String, Uint8List)?> Function()? pickFile;
  final Future<List<AmfiScheme>> Function()? loadNavs;

  @override
  ConsumerState<StatementImportScreen> createState() =>
      _StatementImportScreenState();
}

class _StatementImportScreenState extends ConsumerState<StatementImportScreen> {
  String? _memberId;
  String? _fileName;
  Uint8List? _bytes;
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;
  String? _note;
  List<String> _lines = const [];
  ImportPlan? _plan;
  String? _prefilledFor;

  bool get _isMf => widget.kind == ImportKind.mfCas;

  @override
  void initState() {
    super.initState();
    _memberId = widget.memberId;
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _prefill(List<Member> members) {
    if (_prefilledFor == _memberId) return;
    final m = members.where((m) => m.id == _memberId).firstOrNull;
    if (m == null) return;
    _prefilledFor = _memberId;
    final p = _isMf ? mfCasPasswordGuess(m.pan) : dematCasPasswordFor(m.pan);
    if (p != null) _password.text = p;
  }

  Future<void> _pick() async {
    setState(() => _error = null);
    final picked = widget.pickFile != null
        ? await widget.pickFile!()
        : await _systemPick();
    if (picked == null) return;
    setState(() {
      _fileName = picked.$1;
      _bytes = picked.$2;
      _plan = null;
    });
  }

  Future<(String, Uint8List)?> _systemPick() async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (f == null) return null;
    return (f.name, await f.readAsBytes());
  }

  String _errorText(AisPdfException e) => switch (e.error) {
    AisPdfError.needsPassword =>
      'This PDF is password protected. Enter its password.',
    AisPdfError.wrongPassword =>
      _isMf
          ? 'Wrong password. It is the one you chose when you asked for the CAS '
                '(MFCentral and CAMS often use your PAN in capitals).'
          : 'Wrong password. NSDL and CDSL use your PAN in capitals, e.g. ABCDE1234F.',
    AisPdfError.unreadable => 'Couldn\'t read this file. Is it the CAS PDF?',
  };

  Future<void> _read() async {
    final bytes = _bytes;
    final memberId = _memberId;
    if (bytes == null || memberId == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _note = null;
      _plan = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      final existing =
          ref.read(investmentsProvider).value ?? const <Investment>[];
      List<ImportItem> items;
      var accounts = const <ImportAccount>[];
      if (_isMf) {
        final r = readMfCasPdf(bytes, password: _password.text.trim());
        _lines = r.lines;
        if (!r.looksLikeCas) {
          setState(() => _error = 'This doesn\'t look like a mutual fund CAS.');
          return;
        }
        items = casToItems(r);
        items = await _linkAmfiCodes(items);
        if (r.isSummary) {
          _note =
              'This is a summary CAS: it has balances but no transactions. '
              'Ask for the detailed CAS to get purchase history for XIRR.';
        }
      } else {
        final r = readDematCasPdf(bytes, password: _password.text.trim());
        _lines = r.lines;
        if (!r.looksLikeCas) {
          setState(
            () => _error = 'This doesn\'t look like an NSDL / CDSL CAS.',
          );
          return;
        }
        (accounts, items) = dematToItems(r);
        _note =
            'A demat CAS shows what you hold, not what you paid. New holdings are '
            'marked "cost unknown" until you add the amount invested (or import '
            'your broker\'s file).';
      }
      setState(() {
        _plan = planImport(
          kind: widget.kind,
          fileName: _fileName ?? '',
          memberId: memberId,
          items: items,
          accounts: accounts,
          existing: existing,
        );
      });
    } on AisPdfException catch (e) {
      setState(() => _error = _errorText(e));
    } catch (e) {
      setState(() => _error = 'Couldn\'t read the PDF: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Links funds to AMFI scheme codes (by ISIN, else by exact name) so their
  /// NAVs refresh. Works
  /// without internet too (then the codes are just left empty).
  Future<List<ImportItem>> _linkAmfiCodes(List<ImportItem> items) async {
    try {
      final navs = widget.loadNavs != null
          ? await widget.loadNavs!()
          : await ref.read(amfiNavsProvider.notifier).load();
      final find = schemeFinder(navs);
      return [
        for (final i in items)
          i.type == AssetType.mutualFund || i.isin != null
              ? i.withSchemeCode(find(i.isin, i.name)?.code)
              : i,
      ];
    } catch (_) {
      return items;
    }
  }

  Future<void> _import() async {
    final plan = _plan;
    final repo = ref.read(repositoryProvider);
    if (plan == null || repo == null) return;
    setState(() => _busy = true);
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
    // Keep holdings and transactions loaded for the duplicate check.
    ref.watch(investmentsProvider);
    ref.watch(transactionsProvider);
    _memberId ??=
        members.where((m) => m.isSelf).firstOrNull?.id ??
        members.firstOrNull?.id;
    if (_prefilledFor != _memberId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _prefill(members));
      });
    }
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final plan = _plan;
    final title = _isMf ? 'Mutual fund CAS' : 'Demat CAS';
    // Short enough for the app bar on a phone.

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            _isMf
                ? 'Get the detailed CAS (with transactions) from camsonline.com or '
                      'mfcentral.com: it covers every fund at every AMC. It arrives by '
                      'email as a password-protected PDF.'
                : 'NSDL or CDSL emails a CAS every month with the shares, ETFs, bonds '
                      'and SGBs in all your demat accounts (Motilal Oswal, Zerodha…). '
                      'You can also download it from their websites.',
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: members.any((m) => m.id == _memberId)
                ? _memberId
                : null,
            decoration: const InputDecoration(labelText: 'Whose statement'),
            items: [
              for (final m in members)
                DropdownMenuItem(value: m.id, child: Text(m.name)),
            ],
            onChanged: (v) => setState(() {
              _memberId = v;
              _password.clear();
              _prefilledFor = null;
              _plan = null;
            }),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(_fileName ?? 'Choose CAS PDF'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _password,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'PDF password',
              helperMaxLines: 2,
              helperText: _isMf
                  ? 'The password you chose when asking for the CAS (often your PAN in capitals)'
                  : 'Your PAN in capitals',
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
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _bytes == null || _busy ? null : _read,
            child: _busy && plan == null
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Read CAS'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: t.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          if (plan != null) ...[
            if (_note != null) ...[
              const SizedBox(height: 14),
              Text(_note!, style: t.bodySmall?.copyWith(color: c.warning)),
            ],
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
          if ((plan != null && plan.items.isEmpty) ||
              (_error != null && _lines.isNotEmpty)) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Nothing found?',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'If the statement has holdings but none were read, copy the text the '
                    'app found and share it (hide PAN, names and folio numbers) so the '
                    'reader can be fixed.',
                    style: t.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _lines.join('\n')));
                      showSnack(context, 'Copied ${_lines.length} lines');
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy text read from PDF'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'The PDF and password stay on this phone. Only the holdings and '
            'transactions are saved.',
            style: t.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
