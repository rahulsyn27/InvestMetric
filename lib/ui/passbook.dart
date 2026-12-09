import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../data/providers.dart';
import '../logic/ledger.dart';
import '../models/investment.dart';
import '../models/ledger_entry.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';

/// Entry kinds offered for a holding type.
List<EntryKind> entryKindsFor(AssetType t) => switch (t) {
  AssetType.ppf || AssetType.epf => const [
    EntryKind.deposit,
    EntryKind.withdrawal,
    EntryKind.interest,
    EntryKind.balanceCheck,
  ],
  AssetType.insurance => const [EntryKind.premium],
  AssetType.other => const [
    EntryKind.deposit,
    EntryKind.withdrawal,
    EntryKind.lent,
    EntryKind.repaid,
  ],
  _ => const [],
};

/// Words used for "Others" (cash and money lent).
String entryLabel(AssetType t, EntryKind k) => t == AssetType.other
    ? switch (k) {
        EntryKind.deposit => 'Cash added',
        EntryKind.withdrawal => 'Cash taken out',
        _ => k.label,
      }
    : k.label;

Future<void> _save(
  WidgetRef ref,
  Investment inv, {
  List<LedgerEntry>? entries,
  List<RatePeriod>? rates,
}) async {
  await ref
      .read(repositoryProvider)
      ?.saveInvestment(
        Investment.fromMap(inv.id, {
          ...inv.toMap(),
          if (entries != null) 'entries': [for (final e in entries) e.toMap()],
          if (rates != null) 'rateHistory': [for (final r in rates) r.toMap()],
        }),
      );
}

String _newId() => 'e${DateTime.now().microsecondsSinceEpoch}';

/// The passbook card on a PPF / EPF / insurance / "Others" holding: dated
/// entries, the balance they add up to (on any date), and checks against
/// the real passbook.
class PassbookCard extends ConsumerWidget {
  const PassbookCard({super.key, required this.inv});

  final Investment inv;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final today = ref.watch(todayProvider);
    final entries = sortedEntries(inv);

    if (entries.isEmpty) {
      return SectionCard(
        title: inv.type == AssetType.insurance ? 'Premiums paid' : 'Passbook',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(switch (inv.type) {
              AssetType.insurance =>
                'Record each premium with its date. The app then knows the total paid '
                    'and when the next one is due.',
              AssetType.other =>
                'Record cash you keep aside and money given or lent to people, with dates. '
                    'The app keeps the balance and who still owes you.',
              _ =>
                'Record deposits and withdrawals with dates (or just today\'s passbook '
                    'balance to start). The app works out the interest and the balance on '
                    'any date, and checks it against your passbook.',
            }, style: t.bodyMedium),
            const SizedBox(height: 10),
            if (inv.currentValue != null &&
                inv.currentValue! > 0 &&
                earnsLedgerInterest(inv.type))
              OutlinedButton.icon(
                onPressed: () => _save(
                  ref,
                  inv,
                  entries: [
                    LedgerEntry(
                      id: _newId(),
                      date: inv.priceDate ?? dateOnly(today),
                      kind: EntryKind.deposit,
                      amount: inv.currentValue!,
                      note: 'Opening balance',
                    ),
                  ],
                ),
                icon: const Icon(Icons.play_arrow_outlined),
                label: Text(
                  'Start from today\'s balance ${formatInr(inv.currentValue!)}',
                ),
              ),
            FilledButton.icon(
              onPressed: () => showEntrySheet(context, ref, inv),
              icon: const Icon(Icons.add),
              label: const Text('Add entry'),
            ),
          ],
        ),
      );
    }

    final stats = <Stat>[];
    final checks = <(LedgerEntry, double, double)>[];
    List<StatementLine> lines;
    switch (inv.type) {
      case AssetType.ppf || AssetType.epf:
        final l = savingsLedger(inv, today);
        checks.addAll(l.checks);
        lines = l.lines;
        stats.addAll([
          Stat('Balance today', formatInr(l.balance)),
          Stat('Interest earned, not yet credited', formatInr(l.accrued)),
          Stat('Deposited', formatInr(l.deposited)),
          if (l.withdrawn > 0) Stat('Withdrawn', formatInr(l.withdrawn)),
          Stat('Interest so far', formatInr(l.interestCredited)),
          Stat(
            'Interest',
            '${rateOn(inv, today).toStringAsFixed(2)}% · credited ${switch (creditMonths(inv)) {
              1 => 'monthly',
              3 => 'quarterly',
              6 => 'half-yearly',
              _ => 'yearly (31 Mar)',
            }}',
          ),
        ]);
      case AssetType.other:
        final cl = cashLedger(inv, today);
        lines = cl.lines;
        stats.addAll([
          Stat('Cash', formatInr(cl.cash)),
          Stat('Lent out', formatInr(cl.lentOut)),
          for (final e in cl.outstanding.entries)
            Stat(
              '${e.key} owes',
              formatInr(e.value),
              valueColor: e.value > 0 ? c.warning : null,
            ),
        ]);
      default:
        final p = premiumLog(inv);
        final year = TaxYear.of(today);
        final next = nextPremiumDue(inv, today);
        var running = 0.0;
        lines = [
          for (final e in p.payments)
            StatementLine(
              e.date,
              e.note.isEmpty ? 'Premium paid' : e.note,
              e.amount,
              running += e.amount,
            ),
        ];
        stats.addAll([
          Stat('Premiums paid', formatInr(p.total)),
          Stat(
            'In tax year ${year.label}',
            formatInr(p.paidBetween(year.start, year.end)),
          ),
          if (p.last != null) Stat('Last paid', formatDate(p.last!)),
          if (next != null) Stat('Next due', formatDate(next)),
        ]);
    }

    return SectionCard(
      title: inv.type == AssetType.insurance ? 'Premiums paid' : 'Passbook',
      trailing: TextButton.icon(
        onPressed: () => showEntrySheet(context, ref, inv),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatGrid(stats),
          if (checks.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final (e, app, diff) in checks)
              Text(
                diff.abs() < 1
                    ? '✓ ${formatDate(e.date)}: matches your passbook (${formatInr(e.amount)})'
                    : '⚠ ${formatDate(e.date)}: passbook ${formatInr(e.amount)}, app ${formatInr(app)} '
                          '(differs by ${formatInr(diff.abs())}). Add the missing entry or the '
                          'interest printed in the passbook.',
                style: t.bodySmall?.copyWith(
                  color: diff.abs() < 1 ? c.gain : c.warning,
                ),
              ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (earnsLedgerInterest(inv.type) || inv.type == AssetType.other)
                ActionChip(
                  avatar: const Icon(Icons.event_outlined, size: 18),
                  label: const Text('Balance on a date'),
                  onPressed: () => _balanceOn(context, inv, today),
                ),
              if (earnsLedgerInterest(inv.type)) ...[
                ActionChip(
                  avatar: const Icon(Icons.repeat, size: 18),
                  label: const Text('Monthly deposits'),
                  onPressed: () => _addMonthly(context, ref, inv),
                ),
                ActionChip(
                  avatar: const Icon(Icons.percent, size: 18),
                  label: const Text('Rate change'),
                  onPressed: () => _addRate(context, ref, inv),
                ),
              ],
            ],
          ),
          const Divider(height: 24),
          for (final l in lines.reversed.take(8)) _LineTile(line: l),
          if (lines.length > 8 || entries.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => EntriesScreen(investmentId: inv.id),
                  ),
                ),
                child: Text('All ${entries.length} entries'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _balanceOn(
    BuildContext context,
    Investment inv,
    DateTime today,
  ) async {
    final d = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: DateTime(1980),
      lastDate: DateTime(today.year + 30),
      helpText: 'Balance as on',
    );
    if (d == null || !context.mounted) return;
    String text;
    if (inv.type == AssetType.other) {
      final c = cashLedger(inv, d);
      text =
          'Cash ${formatInr(c.cash)} + lent ${formatInr(c.lentOut)} = ${formatInr(c.total)}';
    } else {
      final l = savingsLedger(inv, d);
      text =
          'Passbook balance ${formatInr(l.balance)}\n'
          'Interest earned but not yet credited ${formatInr(l.accrued)}\n'
          'Value ${formatInr(l.value)}'
          '${d.isAfter(today) ? '\n\n(A future date: assumes no more deposits and today\'s rate.)' : ''}';
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('As on ${formatDate(d)}'),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _addMonthly(
    BuildContext context,
    WidgetRef ref,
    Investment inv,
  ) async {
    final amount = TextEditingController();
    final day = TextEditingController(text: '15');
    var from = DateTime(DateTime.now().year, 4, 1);
    var to = dateOnly(DateTime.now());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Monthly deposits'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                inv.type == AssetType.epf
                    ? 'Your share + the employer\'s share that goes to EPF (from the payslip).'
                    : 'The same amount every month.',
              ),
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Amount each month',
                  prefixText: '₹ ',
                ),
              ),
              TextField(
                controller: day,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Day of the month',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('From'),
                subtitle: Text(formatDate(from)),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: from,
                    firstDate: DateTime(1980),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setState(() => from = d);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('To'),
                subtitle: Text(formatDate(to)),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: to,
                    firstDate: DateTime(1980),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setState(() => to = d);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    final a = parseAmount(amount.text);
    final dd = int.tryParse(day.text) ?? 15;
    if (ok != true || a == null || a <= 0) return;
    final existing = {for (final e in inv.entries) e.id};
    final added = monthlyEntries(
      amount: a,
      day: dd.clamp(1, 31),
      from: from,
      to: to,
    ).where((e) => !existing.contains(e.id)).toList();
    await _save(ref, inv, entries: [...inv.entries, ...added]);
    if (context.mounted) {
      showSnack(context, 'Added ${added.length} monthly deposits');
    }
  }

  Future<void> _addRate(
    BuildContext context,
    WidgetRef ref,
    Investment inv,
  ) async {
    final rate = TextEditingController();
    var from = dateOnly(DateTime.now());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('New interest rate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: rate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Rate',
                  suffixText: '% a year',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('From'),
                subtitle: Text(formatDate(from)),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: from,
                    firstDate: DateTime(1980),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setState(() => from = d);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final r = parseAmount(rate.text);
    if (ok != true || r == null) return;
    await _save(ref, inv, rates: [...inv.rateHistory, RatePeriod(from, r)]);
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.line});

  final StatementLine line;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(formatDate(line.date), style: t.bodySmall),
          ),
          Expanded(
            child: Text(
              line.label,
              style: t.bodySmall?.copyWith(
                fontStyle: line.estimated ? FontStyle.italic : null,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (line.amount != 0)
            Text(
              formatInr(line.amount, showSign: true),
              style: t.bodySmall?.copyWith(
                color: line.amount > 0 ? c.gain : c.loss,
              ),
            ),
          SizedBox(
            width: 88,
            child: Text(
              formatInr(line.balance),
              textAlign: TextAlign.right,
              style: t.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Sheet to add one dated entry.
Future<void> showEntrySheet(
  BuildContext context,
  WidgetRef ref,
  Investment inv, {
  EntryKind? kind,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _EntrySheet(inv: inv, initial: kind),
);

class _EntrySheet extends ConsumerStatefulWidget {
  const _EntrySheet({required this.inv, this.initial});

  final Investment inv;
  final EntryKind? initial;

  @override
  ConsumerState<_EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends ConsumerState<_EntrySheet> {
  late EntryKind _kind = widget.initial ?? entryKindsFor(widget.inv.type).first;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _party = TextEditingController();
  late DateTime _date = dateOnly(ref.read(todayProvider));
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _party.dispose();
    super.dispose();
  }

  Future<void> _saveEntry() async {
    final a = parseAmount(_amount.text);
    if (a == null || a <= 0) {
      setState(() => _error = 'Enter the amount');
      return;
    }
    if ((_kind == EntryKind.lent || _kind == EntryKind.repaid) &&
        _party.text.trim().isEmpty) {
      setState(() => _error = 'Who was it given to / received from?');
      return;
    }
    await _save(
      ref,
      widget.inv,
      entries: [
        ...widget.inv.entries,
        LedgerEntry(
          id: _newId(),
          date: _date,
          kind: _kind,
          amount: a,
          note: _note.text.trim(),
          party: _party.text.trim(),
        ),
      ],
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final kinds = entryKindsFor(widget.inv.type);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.inv.name, style: t.titleMedium),
          const SizedBox(height: 10),
          if (kinds.length > 1)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final k in kinds)
                  ChoiceChip(
                    label: Text(entryLabel(widget.inv.type, k)),
                    selected: _kind == k,
                    onSelected: (_) => setState(() {
                      _kind = k;
                      _error = null;
                    }),
                  ),
              ],
            ),
          if (_kind == EntryKind.balanceCheck)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'The balance printed in the passbook on this date. It doesn\'t change the '
                'balance: the app compares its own figure with it.',
                style: t.bodySmall,
              ),
            ),
          if (_kind == EntryKind.interest)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'The interest printed in the passbook (usually dated 31 March). It replaces the '
                'app\'s estimate for that tax year.',
                style: t.bodySmall,
              ),
            ),
          const SizedBox(height: 10),
          InkWell(
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(1980),
                lastDate: DateTime(DateTime.now().year + 1),
              );
              if (d != null) setState(() => _date = d);
            },
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Date'),
              child: Text(formatDate(_date)),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _kind == EntryKind.balanceCheck
                  ? 'Balance in passbook'
                  : 'Amount',
              prefixText: '₹ ',
            ),
          ),
          if (_kind == EntryKind.lent || _kind == EntryKind.repaid) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _party,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: _kind == EntryKind.lent
                    ? 'Given / lent to'
                    : 'Received back from',
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: t.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton(onPressed: _saveEntry, child: const Text('Save entry')),
        ],
      ),
    );
  }
}

/// Every entry of a holding, newest first, with delete.
class EntriesScreen extends ConsumerWidget {
  const EntriesScreen({super.key, required this.investmentId});

  final String investmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inv = (ref.watch(investmentsProvider).value ?? const <Investment>[])
        .where((i) => i.id == investmentId)
        .firstOrNull;
    if (inv == null) return Scaffold(appBar: AppBar());
    final t = Theme.of(context).textTheme;
    final entries = sortedEntries(inv).reversed.toList();
    return Scaffold(
      appBar: AppBar(title: Text(inv.name)),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add entry',
        onPressed: () => showEntrySheet(context, ref, inv),
        child: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (inv.rateHistory.isNotEmpty) ...[
            Text('Interest rates', style: t.titleSmall),
            for (final r in [
              ...inv.rateHistory,
            ]..sort((a, b) => a.from.compareTo(b.from)))
              Text(
                'From ${formatDate(r.from)}: ${r.ratePct.toStringAsFixed(2)}%',
                style: t.bodySmall,
              ),
            const Divider(height: 24),
          ],
          for (final e in entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                [
                  entryLabel(inv.type, e.kind),
                  if (e.party.isNotEmpty) e.party,
                ].join(' · '),
              ),
              subtitle: Text(
                [formatDate(e.date), if (e.note.isNotEmpty) e.note].join(' · '),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(formatInr(e.amount), style: t.titleSmall),
                  IconButton(
                    tooltip: 'Delete entry',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete this entry?'),
                          content: Text(
                            '${entryLabel(inv.type, e.kind)} of ${formatInr(e.amount)} on '
                            '${formatDate(e.date)}. Balances are worked out again.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await _save(
                          ref,
                          inv,
                          entries: inv.entries
                              .where((x) => x.id != e.id)
                              .toList(),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
