import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../data/providers.dart';
import '../logic/capital_gains.dart';
import '../logic/planning.dart';
import '../logic/valuation.dart';
import '../logic/xirr.dart';
import '../models/app_settings.dart';
import '../models/snapshot.dart';
import '../models/txn.dart';
import '../theme/app_theme.dart';
import 'goals_screen.dart';
import 'widgets/common.dart';

/// Net worth trend, allocation vs targets, liquidity, concentration, costs
/// and planning tools. Information only, not advice.
class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  double _fall = 30;
  Future<List<ValueSnapshot>>? _history;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final today = ref.watch(todayProvider);
    final items = ref.watch(visibleInvestmentsProvider);
    final txns = ref.watch(transactionsProvider).value ?? const <Txn>[];
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final repo = ref.watch(repositoryProvider);
    _history ??= repo?.snapshotsBetween(
      today.subtract(const Duration(days: 365)),
      today,
    );
    final assets = totalValuation(items, today).current;
    final loans = liabilitiesTotal(items, today);
    final nw = assets - loans;
    final taxNow = taxIfSoldToday(items, txns, today);
    final x = portfolioXirr(items.where((i) => i.type.isAsset), txns, today);
    final real = x == null
        ? null
        : (1 + x) / (1 + settings.inflationPct / 100) - 1;
    final drift = allocationDrift(items, settings.targetAllocation, today);
    final liquid = liquidityBuckets(items, today);
    final (topHoldings, topInst) = concentration(items, today);
    final regular = regularPlans(items, today);
    final byId = {for (final i in items) i.id: i};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Insights & planning'),
        actions: [
          IconButton(
            tooltip: 'Assumptions',
            onPressed: () => _editAssumptions(settings),
            icon: const Icon(Icons.tune),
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
                SectionCard(
                  title: 'Net worth',
                  child: StatGrid([
                    Stat('Assets', formatInr(assets)),
                    if (loans > 0) Stat('Loans', '− ${formatInr(loans)}'),
                    Stat('Net worth', formatInr(nw)),
                    Stat('After tax if all sold today', formatInr(nw - taxNow)),
                    if (x != null)
                      Stat(
                        'XIRR (all holdings)',
                        formatPct(x * 100, showSign: true),
                      ),
                    if (real != null)
                      Stat(
                        'Real return (after ${settings.inflationPct.toStringAsFixed(0)}% inflation)',
                        formatPct(real * 100, showSign: true),
                        valueColor: real >= 0 ? c.gain : c.loss,
                      ),
                  ]),
                ),
                const SizedBox(height: 14),
                SectionCard(
                  title: 'Net worth over the last year',
                  child: FutureBuilder<List<ValueSnapshot>>(
                    future: _history,
                    builder: (context, snap) {
                      final points = netWorthHistory(
                        snap.data ?? const [],
                        byId,
                      );
                      if (points.length < 2) {
                        return Text(
                          'The app saves a snapshot each day it is opened; the chart fills '
                          'in over time.',
                          style: t.bodySmall,
                        );
                      }
                      return SizedBox(
                        height: 140,
                        child: CustomPaint(
                          painter: _LinePainter(
                            points,
                            Theme.of(context).colorScheme.primary,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.flag_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: const Text('Goals'),
                    subtitle: const Text(
                      'Retirement, house, education: are you on track?',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const GoalsScreen()),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SectionCard(
                  title: 'Asset allocation',
                  trailing: TextButton(
                    onPressed: () => _editTargets(settings),
                    child: Text(
                      settings.targetAllocation.isEmpty
                          ? 'Set targets'
                          : 'Targets',
                    ),
                  ),
                  child: Column(
                    children: [
                      for (final (cls, actual, target, move) in drift)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(cls.label, style: t.bodyMedium),
                              ),
                              Text(
                                settings.targetAllocation.isEmpty
                                    ? formatPct(actual)
                                    : '${formatPct(actual)} / ${formatPct(target)}',
                                style: t.titleSmall,
                              ),
                              if (settings.targetAllocation.isNotEmpty)
                                SizedBox(
                                  width: 100,
                                  child: Text(
                                    (actual - target).abs() < 5
                                        ? 'on target'
                                        : '${move > 0 ? 'add' : 'reduce'} ${formatInrCompact(move.abs())}',
                                    textAlign: TextAlign.right,
                                    style: t.bodySmall?.copyWith(
                                      color: (actual - target).abs() < 5
                                          ? c.gain
                                          : c.warning,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (settings.targetAllocation.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Flagged when more than 5 points off target. Rebalance with new money '
                          'first: selling can trigger tax.',
                          style: t.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SectionCard(
                  title: 'How quickly you can get money',
                  child: StatGrid([
                    for (final l in Liquidity.values)
                      Stat(l.label, formatInr(liquid[l] ?? 0)),
                  ]),
                ),
                const SizedBox(height: 14),
                SectionCard(
                  title: 'Concentration',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Biggest holdings', style: t.titleSmall),
                      for (final (name, pct) in topHoldings)
                        _pctRow(context, name, pct, warnAbove: 20),
                      const SizedBox(height: 8),
                      Text('Biggest institutions', style: t.titleSmall),
                      for (final (name, pct) in topInst)
                        _pctRow(context, name, pct, warnAbove: 35),
                      const SizedBox(height: 6),
                      Text(
                        'More than ~20% in one holding (or a third with one bank or AMC) '
                        'is worth a second look. Bank deposits are insured up to ₹5 lakh per bank.',
                        style: t.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (regular.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  SectionCard(
                    title: 'Regular plans: commission you pay',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (inv, cost) in regular)
                          _pctRow(context, inv.name, null, amount: cost),
                        const SizedBox(height: 6),
                        Text(
                          'About ${formatInr(regular.fold(0.0, (s, e) => s + e.$2))} a year more than the '
                          'direct plans of the same funds (≈0.75% of value). Switching is a sale, so '
                          'check exit loads and tax first.',
                          style: t.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SectionCard(
                  title: 'What if equity falls?',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Slider(
                        value: _fall,
                        min: 0,
                        max: 60,
                        divisions: 12,
                        label: '${_fall.round()}%',
                        onChanged: (v) => setState(() => _fall = v),
                      ),
                      Text(
                        'A ${_fall.round()}% fall in shares and equity funds would take net worth from '
                        '${formatInr(nw)} to ${formatInr(afterEquityFall(items, today, _fall))}.',
                        style: t.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const _PrepayCalculator(),
                const SizedBox(height: 14),
                _RetirementCalculator(settings: settings, savedToday: assets),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pctRow(
    BuildContext context,
    String name,
    double? pct, {
    double warnAbove = 100,
    double? amount,
  }) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              style: t.bodyMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            amount != null ? formatInr(amount) : formatPct(pct!),
            style: t.titleSmall?.copyWith(
              color: pct != null && pct > warnAbove
                  ? context.colors.warning
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editTargets(AppSettings s) async {
    final ctrls = {
      for (final c in AssetClass.values)
        c: TextEditingController(
          text: s.targetAllocation[c]?.toStringAsFixed(0) ?? '',
        ),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Target allocation (%)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in AssetClass.values)
                TextField(
                  controller: ctrls[c],
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: c.label,
                    suffixText: '%',
                  ),
                ),
            ],
          ),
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
    final target = <AssetClass, double>{
      for (final e in ctrls.entries)
        if ((parseAmount(e.value.text) ?? 0) > 0)
          e.key: parseAmount(e.value.text)!,
    };
    await ref
        .read(repositoryProvider)
        ?.saveSettings(s.copyWith(targetAllocation: target));
  }

  Future<void> _editAssumptions(AppSettings s) async {
    final infl = TextEditingController(text: s.inflationPct.toString());
    final eq = TextEditingController(text: s.equityReturnPct.toString());
    final debt = TextEditingController(text: s.debtReturnPct.toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Assumptions'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (c, l) in [
              (infl, 'Inflation'),
              (eq, 'Equity return'),
              (debt, 'Debt return'),
            ])
              TextField(
                controller: c,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: l,
                  suffixText: '% a year',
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
          s.copyWith(
            inflationPct: parseAmount(infl.text) ?? s.inflationPct,
            equityReturnPct: parseAmount(eq.text) ?? s.equityReturnPct,
            debtReturnPct: parseAmount(debt.text) ?? s.debtReturnPct,
          ),
        );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.points, this.color);

  final List<(DateTime, double)> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final values = points.map((p) => p.$2);
    final lo = values.reduce((a, b) => a < b ? a : b);
    final hi = values.reduce((a, b) => a > b ? a : b);
    final span = hi - lo == 0 ? 1 : hi - lo;
    final t0 = points.first.$1, t1 = points.last.$1;
    final days = daysBetween(t0, t1) == 0 ? 1 : daysBetween(t0, t1);
    final path = Path();
    for (final (i, (d, v)) in points.indexed) {
      final x = daysBetween(t0, d) / days * size.width;
      final y = size.height - (v - lo) / span * (size.height - 8) - 4;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.points != points;
}

class _PrepayCalculator extends StatefulWidget {
  const _PrepayCalculator();

  @override
  State<_PrepayCalculator> createState() => _PrepayCalculatorState();
}

class _PrepayCalculatorState extends State<_PrepayCalculator> {
  final _amount = TextEditingController(text: '500000');
  final _loan = TextEditingController(text: '8.5');
  final _ret = TextEditingController(text: '11');
  final _years = TextEditingController(text: '10');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final (saved, gained) = prepayVsInvest(
      amount: parseAmount(_amount.text) ?? 0,
      loanRatePct: parseAmount(_loan.text) ?? 0,
      investReturnPct: parseAmount(_ret.text) ?? 0,
      years: parseAmount(_years.text) ?? 0,
    );
    Widget field(
      TextEditingController c,
      String l, {
      String? suffix,
      String? prefix,
    }) => Expanded(
      child: TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: l,
          suffixText: suffix,
          prefixText: prefix,
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
    return SectionCard(
      title: 'Prepay a loan or invest?',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              field(_amount, 'Amount', prefix: '₹ '),
              const SizedBox(width: 10),
              field(_years, 'Years'),
            ],
          ),
          Row(
            children: [
              field(_loan, 'Loan rate', suffix: '%'),
              const SizedBox(width: 10),
              field(_ret, 'Expected return', suffix: '%'),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Prepaying saves about ${formatInr(saved)} of interest; investing could earn about '
            '${formatInr(gained)} after tax. Prepaying is certain; investing is not. '
            'Home-loan interest deductions (old regime only) would tilt it towards investing.',
            style: t.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _RetirementCalculator extends StatefulWidget {
  const _RetirementCalculator({
    required this.settings,
    required this.savedToday,
  });

  final AppSettings settings;
  final double savedToday;

  @override
  State<_RetirementCalculator> createState() => _RetirementCalculatorState();
}

class _RetirementCalculatorState extends State<_RetirementCalculator> {
  final _age = TextEditingController(text: '35');
  final _retire = TextEditingController(text: '60');
  final _life = TextEditingController(text: '85');
  final _expense = TextEditingController(text: '50000');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final s = widget.settings;
    final (corpus, sip) = retirementPlan(
      age: int.tryParse(_age.text) ?? 35,
      retireAge: int.tryParse(_retire.text) ?? 60,
      lifeAge: int.tryParse(_life.text) ?? 85,
      monthlyExpenseToday: parseAmount(_expense.text) ?? 0,
      savedToday: widget.savedToday,
      inflationPct: s.inflationPct,
      preReturnPct: s.equityReturnPct,
      postReturnPct: s.debtReturnPct,
    );
    Widget field(TextEditingController c, String l, {String? prefix}) =>
        Expanded(
          child: TextField(
            controller: c,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l, prefixText: prefix),
            onChanged: (_) => setState(() {}),
          ),
        );
    return SectionCard(
      title: 'Retirement / FIRE',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              field(_age, 'Age now'),
              const SizedBox(width: 10),
              field(_retire, 'Retire at'),
              const SizedBox(width: 10),
              field(_life, 'Plan till'),
            ],
          ),
          Row(
            children: [field(_expense, 'Monthly expenses today', prefix: '₹ ')],
          ),
          const SizedBox(height: 10),
          Text(
            'You would need about ${formatInrCompact(corpus)} at retirement. Counting today\'s '
            '${formatInrCompact(widget.savedToday)}, that takes a monthly SIP of about ${formatInr(sip)}.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Assumes ${s.inflationPct.toStringAsFixed(0)}% inflation, ${s.equityReturnPct.toStringAsFixed(0)}% before '
            'and ${s.debtReturnPct.toStringAsFixed(0)}% after retirement (change under Assumptions).',
            style: t.bodySmall,
          ),
        ],
      ),
    );
  }
}
