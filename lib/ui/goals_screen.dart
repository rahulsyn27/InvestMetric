import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../data/providers.dart';
import '../logic/planning.dart';
import '../logic/valuation.dart';
import '../models/app_settings.dart';
import '../models/goal.dart';
import '../models/investment.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';

class GoalsScreen extends ConsumerWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final goals = ref.watch(goalsProvider).value ?? const <Goal>[];
    final items = ref.watch(investmentsProvider).value ?? const <Investment>[];
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final today = ref.watch(todayProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Goals')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, ref, null),
        icon: const Icon(Icons.add),
        label: const Text('Goal'),
      ),
      body: goals.isEmpty
          ? const EmptyState(
              icon: Icons.flag_outlined,
              title: 'No goals yet',
              message:
                  'Add what you are saving for, link the holdings meant for it, and see '
                  'if you are on track (with inflation).',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                for (final g in goals) ...[
                  Builder(
                    builder: (context) {
                      final p = goalProgress(g, items, settings, today);
                      return SectionCard(
                        title: g.name,
                        trailing: IconButton(
                          tooltip: 'Edit goal',
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          onPressed: () => _edit(context, ref, g),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: p.fractionSaved.toDouble(),
                                minHeight: 8,
                                backgroundColor: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            StatGrid([
                              Stat('Saved', formatInr(p.saved)),
                              Stat(
                                'Needed by ${formatDate(g.targetDate)}',
                                formatInr(p.targetThen),
                              ),
                              Stat('On course for', formatInr(p.projected)),
                              Stat(
                                p.onTrack ? 'Status' : 'Extra SIP needed',
                                p.onTrack
                                    ? 'On track'
                                    : '${formatInr(p.sipNeeded)} / month',
                                valueColor: p.onTrack ? c.gain : c.warning,
                              ),
                            ]),
                            const SizedBox(height: 6),
                            Text(
                              '${formatInr(g.targetAmount)} in today\'s money, grown at '
                              '${settings.inflationPct.toStringAsFixed(0)}% inflation. '
                              '${g.linkedIds.length} holding${g.linkedIds.length == 1 ? '' : 's'} linked'
                              '${g.monthlySip > 0 ? ' · SIP ${formatInr(g.monthlySip)}/month' : ''}.',
                              style: t.bodySmall,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Goal? g) async {
    final items = (ref.read(visibleInvestmentsProvider))
        .where((i) => !i.isClosed && i.type.isAsset)
        .toList();
    final name = TextEditingController(text: g?.name ?? '');
    final amount = TextEditingController(
      text: g == null ? '' : g.targetAmount.toStringAsFixed(0),
    );
    final sip = TextEditingController(
      text: g == null || g.monthlySip == 0
          ? ''
          : g.monthlySip.toStringAsFixed(0),
    );
    var date = g?.targetDate ?? DateTime(DateTime.now().year + 10, 4, 1);
    final linked = {...?g?.linkedIds};
    final today = ref.read(todayProvider);
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Text(
                g == null ? 'New goal' : 'Edit goal',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Goal',
                  hintText: 'e.g. Retirement, House, Child\'s education',
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Amount needed, in today\'s money',
                  prefixText: '₹ ',
                ),
              ),
              TextField(
                controller: sip,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Monthly SIP towards it (optional)',
                  prefixText: '₹ ',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Target date'),
                subtitle: Text(formatDate(date)),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: date,
                    firstDate: DateTime.now(),
                    lastDate: DateTime(DateTime.now().year + 60),
                  );
                  if (d != null) setState(() => date = d);
                },
              ),
              const Text('Holdings for this goal'),
              for (final i in items)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: linked.contains(i.id),
                  title: Text(i.name),
                  subtitle: Text(formatInr(valuationOf(i, today).current)),
                  onChanged: (v) => setState(
                    () => v == true ? linked.add(i.id) : linked.remove(i.id),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (g != null)
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, 'delete'),
                      child: const Text('Delete'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, 'save'),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    final repo = ref.read(repositoryProvider);
    if (repo == null) return;
    if (result == 'delete' && g != null) {
      await repo.deleteGoal(g.id);
    } else if (result == 'save' && name.text.trim().isNotEmpty) {
      await repo.saveGoal(
        Goal(
          id: g?.id ?? '',
          name: name.text.trim(),
          targetAmount: parseAmount(amount.text) ?? 0,
          targetDate: date,
          linkedIds: linked.toList(),
          monthlySip: parseAmount(sip.text) ?? 0,
        ),
      );
    }
  }
}
