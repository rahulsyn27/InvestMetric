import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../core/tax_rules.dart';
import '../data/providers.dart';
import '../logic/interest_report.dart';
import '../logic/capital_gains.dart';
import '../logic/tax_estimate.dart';
import '../models/app_settings.dart';
import '../models/txn.dart';
import 'tax_extras.dart';
import '../models/ais.dart';
import '../models/investment.dart';
import '../models/member.dart';
import 'ais_import_screen.dart';
import 'ais_section.dart';
import 'tax_estimate_card.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';

/// Interest earned per bank and the TDS each is likely to deduct.
class InterestScreen extends ConsumerStatefulWidget {
  const InterestScreen({super.key});

  @override
  ConsumerState<InterestScreen> createState() => _InterestScreenState();
}

class _InterestScreenState extends ConsumerState<InterestScreen> {
  TaxYear? _year;

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final year = _year ?? TaxYear.of(today);
    final items = ref.watch(visibleInvestmentsProvider);
    final members = ref.watch(membersProvider).value ?? const <Member>[];
    final report = buildInterestReport(
      investments: items,
      members: members,
      year: year,
    );
    final membersById = {for (final m in members) m.id: m};
    final byMember = <String, List<PayerInterest>>{};
    for (final p in report.payers) {
      byMember.putIfAbsent(p.memberId, () => []).add(p);
    }
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final selected = ref.watch(selectedMemberProvider);
    final allInvestments =
        ref.watch(investmentsProvider).value ?? const <Investment>[];
    final statements =
        (ref.watch(aisStatementsProvider).value ?? const <AisStatement>[])
            .where(
              (s) =>
                  s.year == year &&
                  (selected == null || s.memberId == selected),
            )
            .toList();

    void openImport([StatementKind kind = StatementKind.ais]) =>
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AisImportScreen(memberId: selected, kind: kind),
          ),
        );

    // Members to estimate tax for: the selected one, or everyone with income
    // or an imported statement this year.
    final txns = ref.watch(transactionsProvider).value ?? const <Txn>[];
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final soldBy = {
      for (final tx in txns)
        if (tx.kind.isSell && year.contains(tx.date)) tx.memberId,
    };
    final estimateFor = selected != null
        ? [selected]
        : [
            for (final m in members)
              if (statements.any((s) => s.memberId == m.id) ||
                  report.interestOf(m.id) > 0 ||
                  report.pensionOf(m.id) > 0 ||
                  soldBy.contains(m.id))
                m.id,
          ];
    final estimates = [
      for (final id in estimateFor)
        (
          membersById[id],
          estimateTax(
            memberId: id,
            year: year,
            report: report,
            statements: statements,
            gains: gainsForYear(
              allInvestments.where((i) => i.memberId == id),
              txns,
              year,
            ),
            carried: settings.carriedLosses[id] ?? const CarriedLoss(),
          ),
        ),
    ];
    final today0 = today;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tax & TDS'),
        actions: [
          PopupMenuButton<StatementKind>(
            tooltip: 'Import AIS or Form 26AS',
            icon: const Icon(Icons.upload_file_outlined),
            onSelected: openImport,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: StatementKind.ais,
                child: Text('Import AIS PDF'),
              ),
              PopupMenuItem(
                value: StatementKind.form26as,
                child: Text('Import Form 26AS'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const MemberFilterBar(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Previous year',
                      onPressed: () => setState(() => _year = year.previous),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Expanded(
                      child: Text(
                        'Tax year ${year.label}',
                        textAlign: TextAlign.center,
                        style: t.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next year',
                      onPressed: () => setState(() => _year = year.next),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SectionCard(
                  child: StatGrid([
                    Stat('Taxable interest', formatInr(report.taxableInterest)),
                    Stat(
                      'Expected TDS',
                      formatInr(report.expectedTds),
                      valueColor: report.expectedTds > 0 ? c.warning : null,
                    ),
                    Stat(
                      'Tax-free interest (est.)',
                      formatInr(report.taxFreeTotal),
                    ),
                    if (report.pensionTotal > 0)
                      Stat(
                        'Pension received (taxable)',
                        formatInr(report.pensionTotal),
                      ),
                    Stat(
                      'Deposits earning',
                      '${report.payers.fold(0, (s, p) => s + p.items.length)}',
                    ),
                  ]),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    'Interest is counted in the year it is earned, even for cumulative FDs '
                    'that pay at maturity. That is how it is taxed too.',
                    style: t.bodySmall,
                  ),
                ),
                if (report.payers.isEmpty &&
                    report.taxFreeInterest.isEmpty &&
                    report.pensions.isEmpty)
                  const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'No interest this year',
                    message: 'Add FDs, RDs or post office deposits with their rate to see interest and TDS here.',
                  ),
                for (final entry in byMember.entries) ...[
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      _memberHeading(membersById[entry.key], year),
                      style: t.labelSmall,
                    ),
                  ),
                  for (final p in entry.value) ...[
                    _PayerCard(payer: p),
                    const SizedBox(height: 10),
                  ],
                ],
                if (report.taxFreeInterest.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  SectionCard(
                    title: 'Tax-free interest (estimated)',
                    child: Column(
                      children: [
                        for (final (inv, amount) in report.taxFreeInterest)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(inv.name, style: t.bodyMedium),
                                ),
                                Text(formatInr(amount), style: t.titleSmall),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (report.pensions.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  SectionCard(
                    title: 'Pension / annuity received',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (inv, amount) in report.pensions)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    [
                                      inv.name,
                                      if (inv.institution.isNotEmpty)
                                        inv.institution,
                                      if (selected == null &&
                                          membersById[inv.memberId] != null)
                                        membersById[inv.memberId]!.name,
                                    ].join(' · '),
                                    style: t.bodyMedium,
                                  ),
                                ),
                                Text(formatInr(amount), style: t.titleSmall),
                              ],
                            ),
                          ),
                        const SizedBox(height: 6),
                        Text(
                          'Counted in the year each payout is received. Taxed at the slab rate; '
                          'insurers usually deduct no TDS, so plan for it in advance tax.',
                          style: t.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                IncomeByMonthCard(investments: items, txns: txns, year: year),
                for (final id in estimateFor)
                  if (membersById[id] != null) ...[
                    const SizedBox(height: 18),
                    CapitalGainsCard(
                      member: membersById[id]!,
                      year: year,
                      investments: allInvestments,
                      txns: txns,
                      today: today0,
                    ),
                  ],
                for (final m in members)
                  if (statements.any((s) => s.memberId == m.id && s.is26as) &&
                      statements.any(
                        (s) => s.memberId == m.id && !s.is26as,
                      )) ...[
                    const SizedBox(height: 18),
                    TdsCrossCheckCard(
                      ais: statements.firstWhere(
                        (s) => s.memberId == m.id && !s.is26as,
                      ),
                      form26as: statements.firstWhere(
                        (s) => s.memberId == m.id && s.is26as,
                      ),
                    ),
                  ],
                for (final (m, est) in estimates)
                  if (est.income.isNotEmpty || est.credits > 0) ...[
                    const SizedBox(height: 18),
                    TaxEstimateCard(
                      estimate: est,
                      member: estimates.length > 1 ? m : null,
                    ),
                  ],
                for (final st in statements) ...[
                  const SizedBox(height: 18),
                  AisSection(
                    statement: st,
                    member: membersById[st.memberId],
                    investments: allInvestments,
                    today: today,
                  ),
                ],
                const SizedBox(height: 18),
                SectionCard(
                  title: statements.isEmpty
                      ? 'Check against AIS / Form 26AS'
                      : 'Update AIS / Form 26AS',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        statements.isEmpty
                            ? 'Import the AIS PDF or Form 26AS from the income tax portal to see the TDS '
                                  'actually credited for ${year.label}, check it against your deposits '
                                  'and estimate the tax left to pay.'
                            : 'Both fill in every quarter. Import a fresh copy to update these numbers.',
                        style: t.bodyMedium?.copyWith(color: c.muted),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: openImport,
                        icon: const Icon(Icons.upload_file_outlined),
                        label: const Text('Import AIS PDF'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () => openImport(StatementKind.form26as),
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: const Text('Import Form 26AS'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _memberHeading(Member? m, TaxYear year) {
    if (m == null) return 'UNKNOWN MEMBER';
    final senior = m.isSeniorIn(year) ? ' · SENIOR CITIZEN' : '';
    return '${m.name.toUpperCase()}$senior';
  }
}

class _PayerCard extends StatelessWidget {
  const _PayerCard({required this.payer});

  final PayerInterest payer;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final scheme = Theme.of(context).colorScheme;
    final fill = payer.threshold > 0
        ? (payer.interest / payer.threshold).clamp(0.0, 1.0)
        : 0.0;

    final (String status, Color color) = !payer.tdsApplicable
        ? ('No TDS on this', c.muted)
        : payer.form15Submitted
        ? ('Form 15G/15H submitted · no TDS expected', c.gain)
        : payer.crossesThreshold
        ? (
            'Over the ${formatInrCompact(payer.threshold)} limit · TDS ≈ ${formatInr(payer.expectedTds)}',
            c.warning,
          )
        : payer.nearThreshold
        ? (
            'Close to the ${formatInrCompact(payer.threshold)} limit · think about 15G/15H',
            c.warning,
          )
        : (
            'Under the ${formatInrCompact(payer.threshold)} limit · no TDS expected',
            c.gain,
          );

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(payer.payer, style: t.titleMedium)),
              Text(formatInr(payer.interest), style: t.titleMedium),
            ],
          ),
          if (payer.tdsApplicable) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: fill,
                minHeight: 6,
                backgroundColor: scheme.outlineVariant,
                color: payer.crossesThreshold && !payer.form15Submitted
                    ? c.warning
                    : scheme.primary,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            status,
            style: t.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (payer.items.length > 1 ||
              payer.items.first.$1.name != payer.payer) ...[
            const SizedBox(height: 10),
            for (final (inv, amount) in payer.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${inv.name}${inv.ratePct == null ? '' : ' · ${inv.ratePct!.toStringAsFixed(2)}%'}',
                        style: t.bodySmall,
                      ),
                    ),
                    Text(formatInr(amount), style: t.bodySmall),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Exposed for the TDS limit text in tests.
String tdsLimitLabel(bool senior) => formatInrCompact(
  senior ? TaxRules.interestTdsThresholdSenior : TaxRules.interestTdsThreshold,
);
