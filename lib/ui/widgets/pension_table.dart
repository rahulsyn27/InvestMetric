import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../logic/pension_math.dart';
import '../../models/investment.dart';

/// The same pension at every payout frequency: each payout, the yearly total,
/// and the yearly return if payouts are reinvested. The chosen one is bold.
class PensionFrequencyTable extends StatelessWidget {
  const PensionFrequencyTable({
    super.key,
    required this.options,
    required this.selected,
  });

  final List<PensionOption> options;
  final Payout selected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = t.bodySmall;
    TextStyle? cell(bool chosen) => chosen
        ? t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)
        : t.bodyMedium;

    Widget row(List<String> cells, TextStyle? style) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(flex: 3, child: Text(cells[0], style: style)),
          Expanded(
            flex: 3,
            child: Text(cells[1], style: style, textAlign: TextAlign.right),
          ),
          Expanded(
            flex: 3,
            child: Text(cells[2], style: style, textAlign: TextAlign.right),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(const ['Paid', 'Each payout', 'Return*'], muted),
        for (final o in options)
          row([
            o.frequency.frequency,
            formatInr(o.perPayout),
            formatPct(o.effectiveYearlyPct, decimals: 2),
          ], cell(o.frequency == selected)),
        const SizedBox(height: 4),
        Text(
          '*Yearly return if each payout is reinvested at the same rate. '
          'Insurers may quote a slightly lower rate for monthly payouts: '
          'use the rate on your policy for the frequency you chose.',
          style: muted,
        ),
      ],
    );
  }
}
