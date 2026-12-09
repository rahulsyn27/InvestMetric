import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../data/providers.dart';
import '../logic/capital_gains.dart';
import '../logic/holding_actions.dart';
import '../logic/xirr.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';

/// Transactions of one holding (newest first).
List<Txn> txnsOf(WidgetRef ref, String investmentId) =>
    (ref.watch(transactionsProvider).value ?? const <Txn>[])
        .where((t) => t.investmentId == investmentId)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

/// The "Transactions" card on a market holding: XIRR, latest entries and
/// buttons to record a buy, sale, dividend, bonus or split.
class HoldingActivityCard extends ConsumerWidget {
  const HoldingActivityCard({super.key, required this.inv});

  final Investment inv;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final today = ref.watch(todayProvider);
    final txns = txnsOf(ref, inv.id);
    final (realised, _) = replayLots(inv, txns);
    final booked = realised.fold(0.0, (s, g) => s + g.gain);
    final x = holdingXirr(inv, txns, today);
    return SectionCard(
      title: 'Transactions',
      trailing: TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TransactionsScreen(investmentId: inv.id),
          ),
        ),
        child: Text(txns.isEmpty ? 'Details' : 'All ${txns.length}'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatGrid([
            Stat('XIRR', x == null ? '–' : formatPct(x * 100, showSign: true)),
            if (realised.isNotEmpty)
              Stat(
                'Gains booked',
                formatInr(booked, showSign: true),
                valueColor: booked >= 0
                    ? context.colors.gain
                    : context.colors.loss,
              ),
          ]),
          const SizedBox(height: 8),
          for (final tx in txns.take(4)) TxnTile(txn: tx),
          if (txns.isEmpty)
            Text(
              'No transactions yet. Record buys and sales here (or import a CAS) '
              'for exact XIRR and capital gains.',
              style: t.bodySmall,
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (kind, label) in const [
                (TxnKind.buy, 'Buy'),
                (TxnKind.sell, 'Sell'),
                (TxnKind.dividendPayout, 'Dividend'),
                (TxnKind.bonus, 'Bonus / split'),
              ])
                ActionChip(
                  label: Text(label),
                  onPressed: () => showTxnSheet(context, ref, inv, kind),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class TxnTile extends StatelessWidget {
  const TxnTile({super.key, required this.txn, this.onDelete});

  final Txn txn;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final u = txn.units;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 74,
            child: Text(formatDate(txn.date), style: t.bodySmall),
          ),
          Expanded(
            child: Text(
              [
                txn.description.isEmpty ? txn.kind.label : txn.description,
                if (u != 0) '${u > 0 ? '+' : ''}${_fmtUnits(u)} units',
              ].join(' · '),
              style: t.bodyMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (txn.amount != 0)
            Text(
              formatInr(txn.amount.abs()),
              style: t.bodyMedium?.copyWith(
                color: txn.kind.isSell || txn.kind == TxnKind.dividendPayout
                    ? c.gain
                    : null,
              ),
            ),
          if (onDelete != null)
            IconButton(
              tooltip: 'Delete',
              visualDensity: VisualDensity.compact,
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline, size: 18),
            ),
        ],
      ),
    );
  }
}

String _fmtUnits(double u) {
  final a = u.abs();
  return a == a.roundToDouble() ? u.toStringAsFixed(0) : u.toStringAsFixed(3);
}

/// Bottom sheet to record a buy, sale, dividend or bonus / split.
Future<void> showTxnSheet(
  BuildContext context,
  WidgetRef ref,
  Investment inv,
  TxnKind kind,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _TxnSheet(inv: inv, initialKind: kind),
);

class _TxnSheet extends ConsumerStatefulWidget {
  const _TxnSheet({required this.inv, required this.initialKind});

  final Investment inv;
  final TxnKind initialKind;

  @override
  ConsumerState<_TxnSheet> createState() => _TxnSheetState();
}

class _TxnSheetState extends ConsumerState<_TxnSheet> {
  late TxnKind _kind = widget.initialKind;
  final _units = TextEditingController();
  final _price = TextEditingController();
  final _amount = TextEditingController();
  final _ratioA = TextEditingController(text: '1');
  final _ratioB = TextEditingController(text: '1');
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() {
    for (final c in [_units, _price, _amount, _ratioA, _ratioB]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final repo = ref.read(repositoryProvider);
    if (repo == null) return;
    final units = parseAmount(_units.text) ?? 0;
    final price = parseAmount(_price.text) ?? 0;
    final amount = parseAmount(_amount.text);
    final a = parseAmount(_ratioA.text) ?? 0;
    final b = parseAmount(_ratioB.text) ?? 0;
    String? error;
    switch (_kind) {
      case TxnKind.buy || TxnKind.sell:
        if (units <= 0) error = 'Enter the units';
        if (price <= 0 && (amount ?? 0) <= 0) error ??= 'Enter the price';
        if (_kind == TxnKind.sell && units > (widget.inv.units ?? 0) + 1e-6) {
          error ??= 'Only ${_fmtUnits(widget.inv.units ?? 0)} units are held';
        }
      case TxnKind.dividendPayout:
        if ((amount ?? 0) <= 0) error = 'Enter the amount received';
      case TxnKind.bonus || TxnKind.split:
        if (a <= 0 || b <= 0) error = 'Enter the ratio';
      default:
        break;
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final existing = (ref.read(transactionsProvider).value ?? const <Txn>[])
        .where((t) => t.investmentId == widget.inv.id)
        .toList();
    await recordTransaction(
      repo,
      widget.inv,
      existing,
      kind: _kind,
      date: _date,
      units: units,
      price: price > 0 ? price : (amount ?? 0) / (units > 0 ? units : 1),
      amount: amount,
      // Bonus a:b → a new units for every b held; split a:b → each old unit
      // becomes a / b units (e.g. 10:1 for a ₹10 → ₹1 face value split).
      ratio: a / b,
      description: switch (_kind) {
        TxnKind.bonus => 'Bonus ${_ratioA.text}:${_ratioB.text}',
        TxnKind.split => 'Split ${_ratioA.text}:${_ratioB.text}',
        _ => '',
      },
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final isRatio = _kind == TxnKind.bonus || _kind == TxnKind.split;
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
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (k, label) in const [
                (TxnKind.buy, 'Buy'),
                (TxnKind.sell, 'Sell'),
                (TxnKind.dividendPayout, 'Dividend'),
                (TxnKind.bonus, 'Bonus'),
                (TxnKind.split, 'Split'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _kind == k,
                  onSelected: (_) => setState(() {
                    _kind = k;
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(1980),
                lastDate: DateTime.now(),
              );
              if (d != null) setState(() => _date = d);
            },
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Date'),
              child: Text(formatDate(_date)),
            ),
          ),
          const SizedBox(height: 12),
          if (isRatio) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ratioA,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: _kind == TxnKind.bonus
                          ? 'New shares'
                          : 'New units per',
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text(':'),
                ),
                Expanded(
                  child: TextField(
                    controller: _ratioB,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: _kind == TxnKind.bonus
                          ? 'for every held'
                          : 'old unit(s)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _kind == TxnKind.bonus
                  ? 'Bonus 1:1 doubles the shares at no cost. Bonus shares count from '
                        'their allotment date for capital gains.'
                  : 'A ₹10 → ₹1 face value split is 10:1. Purchase dates stay the same.',
              style: t.bodySmall,
            ),
          ] else if (_kind == TxnKind.dividendPayout)
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Amount received',
                prefixText: '₹ ',
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _units,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Units'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: widget.inv.isForeign
                          ? 'Price per unit (₹)'
                          : 'Price per unit',
                      prefixText: '₹ ',
                    ),
                  ),
                ),
              ],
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
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

/// Every transaction of a holding, its booked gains and open lots.
class TransactionsScreen extends ConsumerWidget {
  const TransactionsScreen({super.key, required this.investmentId});

  final String investmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(investmentsProvider).value ?? const <Investment>[];
    final inv = all.where((i) => i.id == investmentId).firstOrNull;
    if (inv == null) return Scaffold(appBar: AppBar());
    final today = ref.watch(todayProvider);
    final t = Theme.of(context).textTheme;
    final txns = txnsOf(ref, inv.id);
    final (realised, _) = replayLots(inv, txns);
    final open = unrealisedLots(inv, txns, today);
    final repo = ref.read(repositoryProvider);
    return Scaffold(
      appBar: AppBar(title: Text(inv.name)),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add transaction',
        onPressed: () => showTxnSheet(context, ref, inv, TxnKind.buy),
        child: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Text('Taxed as: ${gainClassOf(inv).label}', style: t.bodySmall),
          if (open.isNotEmpty) ...[
            const SizedBox(height: 12),
            SectionCard(
              title: 'Open lots (first in, first out)',
              child: Column(
                children: [
                  for (final l in open)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${formatDate(l.boughtOn)} · ${_fmtUnits(l.units)} units · '
                              '${l.longTerm ? 'long-term' : 'short-term'}',
                              style: t.bodySmall,
                            ),
                          ),
                          Text(
                            formatInr(l.gain, showSign: true),
                            style: t.bodySmall?.copyWith(
                              color: l.gain >= 0
                                  ? context.colors.gain
                                  : context.colors.loss,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (realised.isNotEmpty) ...[
            const SizedBox(height: 12),
            SectionCard(
              title: 'Gains booked',
              child: Column(
                children: [
                  for (final g in realised.reversed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Sold ${formatDate(g.soldOn)} · bought ${formatDate(g.boughtOn)} · '
                              '${_fmtUnits(g.units)} units · ${g.longTerm ? 'LT' : 'ST'}',
                              style: t.bodySmall,
                            ),
                          ),
                          Text(
                            formatInr(g.gain, showSign: true),
                            style: t.bodySmall?.copyWith(
                              color: g.gain >= 0
                                  ? context.colors.gain
                                  : context.colors.loss,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          SectionCard(
            title: 'All transactions',
            child: txns.isEmpty
                ? Text('None yet.', style: t.bodyMedium)
                : Column(
                    children: [
                      for (final tx in txns)
                        TxnTile(
                          txn: tx,
                          onDelete: () async {
                            final complete = historyComplete(inv, txns);
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Delete this transaction?'),
                                content: Text(
                                  complete
                                      ? 'Units and average cost will be worked out again from '
                                            'the remaining transactions.'
                                      : 'This holding\'s transactions don\'t cover every unit '
                                            '(e.g. a statement that starts mid-way), so its units '
                                            'and cost won\'t change. Check them after deleting.',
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
                            if (ok != true || repo == null) return;
                            await repo.deleteTransactions([tx.id]);
                            if (complete) {
                              await recomputeFromTransactions(
                                repo,
                                inv,
                                txns.where((x) => x.id != tx.id).toList(),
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
