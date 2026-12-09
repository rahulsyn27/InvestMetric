import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../logic/tax_estimate.dart';
import '../models/member.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';

/// A member's rough tax for the year: income, tax, credits (TDS / TCS / tax
/// paid from Form 26AS or AIS) and what is left to pay or comes back.
class TaxEstimateCard extends StatelessWidget {
  const TaxEstimateCard({super.key, required this.estimate, this.member});

  final TaxEstimate estimate;
  final Member? member;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final e = estimate;
    final due = e.balance;

    Widget line(String label, String value, {TextStyle? style, String? note}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: label,
                    children: [
                      if (note != null && note.isNotEmpty)
                        TextSpan(text: ' · $note', style: t.bodySmall),
                    ],
                  ),
                  style: style ?? t.bodyMedium,
                ),
              ),
              Text(value, style: style ?? t.bodyMedium),
            ],
          ),
        );

    final bold = t.bodyMedium?.copyWith(fontWeight: FontWeight.w700);
    return SectionCard(
      title:
          'Tax estimate${member == null ? '' : ' · ${member!.name}'} · ${e.year.label}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!e.slabsKnown) ...[
            Text(
              'Uses the new-regime slabs from 2025-26, so older years are only a rough guide.',
              style: t.bodySmall?.copyWith(color: c.warning),
            ),
            const SizedBox(height: 8),
          ],
          for (final l in e.income)
            line(l.label, formatInr(l.amount), note: l.source),
          if (e.income.isEmpty)
            Text(
              'No income found yet. Import Form 26AS or AIS, or add deposits and pensions.',
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
          if (e.standardDeduction > 0)
            line('Standard deduction', '− ${formatInr(e.standardDeduction)}'),
          const Divider(height: 18),
          line('Taxable income', formatInr(e.taxableIncome), style: bold),
          line('Tax at slab rates', formatInr(e.taxBeforeRebate)),
          if (e.rebate > 0) line('Rebate (87A)', '− ${formatInr(e.rebate)}'),
          if (e.capitalGainsTax > 0)
            line(
              'Tax on capital gains',
              formatInr(e.capitalGainsTax),
              note: 'equity, long-term, crypto',
            ),
          if (e.cess > 0) line('Cess 4%', formatInr(e.cess)),
          line('Total tax', formatInr(e.totalTax), style: bold),
          const Divider(height: 18),
          if (e.tdsCredit > 0)
            line(
              'TDS credited',
              '− ${formatInr(e.tdsCredit)}',
              note: e.creditSource,
            ),
          if (e.tcsCredit > 0)
            line(
              'TCS credited',
              '− ${formatInr(e.tcsCredit)}',
              note: e.creditSource,
            ),
          if (e.taxPaid > 0)
            line('Advance / self-assessment tax', '− ${formatInr(e.taxPaid)}'),
          line(
            due >= 0 ? 'Still to pay' : 'Refund due',
            formatInr(due.abs()),
            style: bold?.copyWith(color: due > 0 ? c.warning : c.gain),
          ),
          if (e.advanceTaxNeeded) ...[
            const SizedBox(height: 6),
            Text(
              'Over ₹10,000 is left after TDS, so advance tax applies '
              '(15 Jun, 15 Sep, 15 Dec, 15 Mar).',
              style: t.bodySmall?.copyWith(color: c.warning),
            ),
          ],
          if (e.notCounted.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Reported but not counted as income:', style: t.bodySmall),
            for (final l in e.notCounted)
              Text(
                '• ${l.label} ${formatInr(l.amount)}${l.source.isEmpty ? '' : ' (${l.source})'}',
                style: t.bodySmall,
              ),
          ],
          const SizedBox(height: 10),
          Text(
            'New tax regime. Capital gains come from sales recorded in the app (CAS '
            'imports and the Sell button). Leaves out business income, deductions other '
            'than the standard deduction${e.surchargeLeftOut ? ' and surcharge (income is over ₹50 lakh)' : ' and surcharge'}. '
            'A planning aid, not a tax return: check with a CA before filing.',
            style: t.bodySmall,
          ),
        ],
      ),
    );
  }
}
