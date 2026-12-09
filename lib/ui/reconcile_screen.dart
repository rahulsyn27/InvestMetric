import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../logic/checks.dart';
import '../models/ais.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import '../theme/app_theme.dart';
import 'investment_detail_screen.dart';
import 'widgets/common.dart';

/// All checks for the visible holdings.
List<Check> checksFor(WidgetRef ref) {
  final today = ref.watch(todayProvider);
  final items = ref.watch(visibleInvestmentsProvider);
  final ids = {for (final i in items) i.memberId};
  return runChecks(
    investments: items,
    txns: ref.watch(transactionsProvider).value ?? const <Txn>[],
    statements:
        (ref.watch(aisStatementsProvider).value ?? const <AisStatement>[])
            .where((s) => ids.contains(s.memberId))
            .toList(),
    today: today,
  );
}

/// Every number that doesn't add up, or may be out of date, in one place.
class ReconcileScreen extends ConsumerWidget {
  const ReconcileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final checks = checksFor(ref);
    final problems = checks.where((x) => x.level == CheckLevel.problem).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Checks')),
      body: Column(
        children: [
          const MemberFilterBar(),
          Expanded(
            child: checks.isEmpty
                ? const EmptyState(
                    icon: Icons.task_alt,
                    title: 'Everything adds up',
                    message:
                        'Transactions match the holdings, passbooks match your entries, '
                        'and prices are up to date.',
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      Text(
                        problems > 0
                            ? '$problems number${problems == 1 ? '' : 's'} may be wrong, '
                                  '${checks.length - problems} to review.'
                            : '${checks.length} to review.',
                        style: t.bodyMedium?.copyWith(
                          color: problems > 0 ? c.warning : c.muted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (final x in checks)
                        Card(
                          child: ListTile(
                            leading: Icon(
                              x.level == CheckLevel.problem
                                  ? Icons.error_outline
                                  : Icons.info_outline,
                              color: x.level == CheckLevel.problem
                                  ? c.warning
                                  : c.muted,
                            ),
                            title: Text(x.title),
                            subtitle: Text(x.detail),
                            trailing: x.investment == null
                                ? null
                                : const Icon(Icons.chevron_right),
                            onTap: x.investment == null
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => InvestmentDetailScreen(
                                        investmentId: x.investment!.id,
                                      ),
                                    ),
                                  ),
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

/// Small card on Home when something needs a look.
class ChecksCard extends ConsumerWidget {
  const ChecksCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checks = checksFor(ref);
    if (checks.isEmpty) return const SizedBox.shrink();
    final problems = checks.where((x) => x.level == CheckLevel.problem).length;
    final c = context.colors;
    return Card(
      child: ListTile(
        leading: Icon(
          problems > 0 ? Icons.error_outline : Icons.fact_check_outlined,
          color: problems > 0
              ? c.warning
              : Theme.of(context).colorScheme.primary,
        ),
        title: Text(
          problems > 0
              ? '$problems number${problems == 1 ? '' : 's'} may be wrong'
              : 'Checks: ${checks.length} to review',
        ),
        subtitle: Text(
          problems > 0
              ? 'Tap to see what doesn\'t add up'
              : 'Old prices or missing details',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const ReconcileScreen())),
      ),
    );
  }
}

/// "Price from AMFI · 31 Oct" under a holding's value.
class ValueSourceText extends StatelessWidget {
  const ValueSourceText(this.inv, {super.key});

  final Investment inv;

  @override
  Widget build(BuildContext context) => Text(
    valueSource(inv),
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.colors.muted),
  );
}
