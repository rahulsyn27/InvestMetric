import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../core/tax_rules.dart';
import '../data/providers.dart';
import '../logic/capital_gains.dart';
import '../logic/exports.dart';
import '../logic/holding_actions.dart';
import '../models/ais.dart';
import '../models/app_settings.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../models/txn.dart';
import '../theme/app_theme.dart';
import 'share_file.dart';
import 'widgets/common.dart';

/// Capital gains of one member for a tax year: by tax treatment, losses
/// carried forward, the sales, export, and (for the current year) gains to
/// book tax-free and losses that could offset gains.
class CapitalGainsCard extends ConsumerWidget {
  const CapitalGainsCard({
    super.key,
    required this.member,
    required this.year,
    required this.investments,
    required this.txns,
    required this.today,
  });

  final Member member;
  final TaxYear year;
  final List<Investment> investments;
  final List<Txn> txns;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final carried = settings.carriedLosses[member.id] ?? const CarriedLoss();
    final mine = investments.where((i) => i.memberId == member.id).toList();
    final g = gainsForYear(mine, txns, year);
    final (eS, slab, eL, oL, stLeft, ltLeft) = g.afterSetOff(
      broughtForwardShort: carried.shortTerm,
      broughtForwardLong: carried.longTerm,
    );
    final isCurrent = year == TaxYear.of(today);
    final harvest = isCurrent
        ? harvestSuggestions(
            investments: mine,
            txns: txns,
            today: today,
            ltcgAlreadyBooked: g.equityLong,
          )
        : const <HarvestSuggestion>[];
    final byInv = <String, List<Txn>>{};
    for (final tx in txns) {
      byInv.putIfAbsent(tx.investmentId, () => []).add(tx);
    }
    final losers = isCurrent
        ? [
            for (final i in mine)
              if (!i.costUnknown)
                (
                  i,
                  unrealisedLots(
                    i,
                    byInv[i.id] ?? const [],
                    today,
                  ).fold(0.0, (s, l) => s + l.gain),
                ),
          ].where((e) => e.$2 < -1).toList()
        : const <(Investment, double)>[];
    if (g.items.isEmpty &&
        harvest.isEmpty &&
        losers.isEmpty &&
        carried.shortTerm == 0 &&
        carried.longTerm == 0) {
      return const SizedBox.shrink();
    }

    Color tone(double v) => v >= 0 ? c.gain : c.loss;
    return SectionCard(
      title: 'Capital gains · ${member.name} · ${year.label}',
      trailing: g.items.isEmpty
          ? null
          : IconButton(
              tooltip: 'Export capital gains (CSV)',
              icon: const Icon(Icons.ios_share, size: 20),
              onPressed: () => shareFile(
                context,
                name:
                    'capital-gains-${member.name.split(' ').first}-${year.label}.csv',
                mimeType: 'text/csv',
                text: capitalGainsCsv(g, {member.id: member}),
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatGrid([
            Stat(
              'Equity short-term (20%)',
              formatInr(g.equityShort, showSign: true),
              valueColor: tone(g.equityShort),
            ),
            Stat(
              'Equity long-term (12.5% over ₹1.25 L)',
              formatInr(g.equityLong, showSign: true),
              valueColor: tone(g.equityLong),
            ),
            if (g.otherLong != 0)
              Stat(
                'Other long-term (12.5%)',
                formatInr(g.otherLong, showSign: true),
                valueColor: tone(g.otherLong),
              ),
            if (g.slabRate != 0)
              Stat(
                'At slab rate (debt funds, short-term)',
                formatInr(g.slabRate, showSign: true),
                valueColor: tone(g.slabRate),
              ),
            if (g.vdaGains > 0 || g.vdaLosses > 0)
              Stat('Crypto (30%, losses not set off)', formatInr(g.vdaGains)),
            Stat(
              'Tax on these (before cess)',
              formatInr(
                g.specialRateTax(
                  broughtForwardShort: carried.shortTerm,
                  broughtForwardLong: carried.longTerm,
                ),
              ),
            ),
          ]),
          if (eS + slab + eL + oL !=
              g.equityShort + g.slabRate + g.equityLong + g.otherLong) ...[
            const SizedBox(height: 6),
            Text(
              'After setting off losses: equity ST ${formatInr(eS)}, equity LT ${formatInr(eL)}, '
              'other LT ${formatInr(oL)}, slab ${formatInr(slab)}.',
              style: t.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  carried.shortTerm == 0 && carried.longTerm == 0
                      ? 'No losses brought forward from earlier years.'
                      : 'Brought forward: short-term ${formatInr(carried.shortTerm)}, '
                            'long-term ${formatInr(carried.longTerm)}. '
                            'Left to carry on: ${formatInr(stLeft)} / ${formatInr(ltLeft)}.',
                  style: t.bodySmall,
                ),
              ),
              TextButton(
                onPressed: () => _editCarried(context, ref, settings, carried),
                child: const Text('Edit'),
              ),
            ],
          ),
          if (g.items.isNotEmpty) ...[
            const Divider(height: 20),
            for (final x in g.items.take(8))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${formatDayMonth(x.soldOn)} · ${x.investment.name} · '
                        '${x.longTerm ? 'LT' : 'ST'}',
                        style: t.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      formatInr(x.gain, showSign: true),
                      style: t.bodySmall?.copyWith(color: tone(x.gain)),
                    ),
                  ],
                ),
              ),
            if (g.items.length > 8)
              Text(
                '+ ${g.items.length - 8} more in the export',
                style: t.bodySmall,
              ),
          ],
          if (harvest.isNotEmpty) ...[
            const Divider(height: 20),
            Text('Book gains tax-free this year', style: t.titleSmall),
            const SizedBox(height: 4),
            Text(
              '${formatInr(TaxRules.equityLtcgExemption - g.equityLong.clamp(0, TaxRules.equityLtcgExemption))} '
              'of the yearly ₹1.25 lakh long-term exemption is unused. Selling these and '
              'buying back resets their cost higher, at no tax. Units under a year old '
              'and ELSS units in lock-in are left out.',
              style: t.bodySmall,
            ),
            for (final h in harvest)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '• ${h.investment.name}: sell ${h.units.toStringAsFixed(h.units < 10 ? 3 : 0)} units '
                  '(gain ≈ ${formatInr(h.gain)})',
                  style: t.bodyMedium,
                ),
              ),
          ],
          if (losers.isNotEmpty) ...[
            const Divider(height: 20),
            Text('Holdings at a loss', style: t.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Selling these would book a loss that can reduce taxable gains '
              '(this is information, not advice).',
              style: t.bodySmall,
            ),
            for (final (i, loss) in losers)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '• ${i.name}: ${formatInr(loss)}',
                  style: t.bodyMedium,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _editCarried(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
    CarriedLoss carried,
  ) async {
    final st = TextEditingController(
      text: carried.shortTerm == 0 ? '' : carried.shortTerm.toStringAsFixed(0),
    );
    final lt = TextEditingController(
      text: carried.longTerm == 0 ? '' : carried.longTerm.toStringAsFixed(0),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Losses brought forward'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'From your last return (schedule CFL). Losses can be carried for 8 '
              'years, only if the return was filed on time.',
            ),
            TextField(
              controller: st,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Short-term capital loss',
                prefixText: '₹ ',
              ),
            ),
            TextField(
              controller: lt,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Long-term capital loss',
                prefixText: '₹ ',
              ),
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
    );
    if (ok != true) return;
    await ref
        .read(repositoryProvider)
        ?.saveSettings(
          settings.copyWith(
            carriedLosses: {
              ...settings.carriedLosses,
              member.id: CarriedLoss(
                shortTerm: parseAmount(st.text) ?? 0,
                longTerm: parseAmount(lt.text) ?? 0,
              ),
            },
          ),
        );
  }
}

/// Dividends, interest paid out and pension, month by month.
class IncomeByMonthCard extends StatelessWidget {
  const IncomeByMonthCard({
    super.key,
    required this.investments,
    required this.txns,
    required this.year,
  });

  final List<Investment> investments;
  final List<Txn> txns;
  final TaxYear year;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final months = incomeByMonth(investments, txns, year.start, year.end);
    if (months.isEmpty) return const SizedBox.shrink();
    final max = months.fold(0.0, (m, x) => x.total > m ? x.total : m);
    final total = months.fold(0.0, (s, x) => s + x.total);
    final fmt = DateFormat('MMM yy');
    return SectionCard(
      title: 'Income received by month · ${formatInr(total)}',
      child: Column(
        children: [
          for (final m in months)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(fmt.format(m.month), style: t.bodySmall),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: max > 0 ? m.total / max : 0,
                        minHeight: 8,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .outlineVariant,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 86,
                    child: Text(
                      formatInr(m.total),
                      textAlign: TextAlign.right,
                      style: t.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Text(
            'Dividends ${formatInr(months.fold(0.0, (s, x) => s + x.dividends))} · '
            'interest paid out ${formatInr(months.fold(0.0, (s, x) => s + x.interest))} · '
            'pension ${formatInr(months.fold(0.0, (s, x) => s + x.pension))}. '
            'Cumulative FD interest is taxed yearly but paid at maturity, so it isn\'t here.',
            style: t.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// TDS per deductor in AIS vs Form 26AS: the tax department gives credit
/// from 26AS, so a deductor missing there needs following up.
class TdsCrossCheckCard extends StatelessWidget {
  const TdsCrossCheckCard({
    super.key,
    required this.ais,
    required this.form26as,
  });

  final AisStatement ais;
  final AisStatement form26as;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    Map<String, (String, double)> byTan(AisStatement s) {
      final m = <String, (String, double)>{};
      for (final r in s.records.where((r) => r.isTds || r.isTcs)) {
        final key = r.tan.isEmpty ? r.source.toUpperCase() : r.tan;
        final prev = m[key];
        m[key] = (r.source, (prev?.$2 ?? 0) + r.tdsDeducted);
      }
      return m;
    }

    final a = byTan(ais), b = byTan(form26as);
    final keys = {...a.keys, ...b.keys}.toList()..sort();
    final rows = [
      for (final k in keys)
        (a[k]?.$1 ?? b[k]!.$1, a[k]?.$2 ?? 0, b[k]?.$2 ?? 0),
    ];
    final mismatches = rows.where((r) => (r.$2 - r.$3).abs() > 1).length;
    return SectionCard(
      title: 'TDS: AIS vs ${form26as.label}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            mismatches == 0
                ? 'Every deductor matches.'
                : '$mismatches deductor${mismatches == 1 ? '' : 's'} differ. Credit is given as per '
                      '${form26as.label}: ask the deductor to correct its TDS return if one is missing.',
            style: t.bodySmall?.copyWith(
              color: mismatches == 0 ? c.gain : c.warning,
            ),
          ),
          const SizedBox(height: 6),
          for (final (name, x, y) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: t.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${formatInr(x)} / ${formatInr(y)}',
                    style: t.bodySmall?.copyWith(
                      color: (x - y).abs() > 1 ? c.warning : null,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
