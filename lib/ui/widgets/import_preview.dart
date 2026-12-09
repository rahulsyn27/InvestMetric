import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../logic/import_plan.dart';
import '../../theme/app_theme.dart';
import 'common.dart';

/// What an import will do: new holdings, updates, unchanged ones and rows
/// that couldn't be read. Rows can be unticked.
class ImportPreview extends StatelessWidget {
  const ImportPreview({super.key, required this.plan, required this.onChanged});

  final ImportPlan plan;

  /// Called after a row is ticked / unticked.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final newAccounts = plan.accounts
        .where((a) => !plan.accountMatches.containsKey(a.key))
        .toList();
    return SectionCard(
      title: 'What will be imported',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatGrid([
            Stat('New', '${plan.count(PlanAction.add)}'),
            Stat('Updated', '${plan.count(PlanAction.update)}'),
            Stat('Already up to date', '${plan.count(PlanAction.same)}'),
            if (plan.skipped.isNotEmpty)
              Stat('Skipped', '${plan.skipped.length}'),
          ]),
          for (final a in plan.accounts) ...[
            const SizedBox(height: 8),
            Text(
              plan.accountMatches.containsKey(a.key)
                  ? 'Demat ${a.broker}${a.last4.isEmpty ? '' : ' ••${a.last4}'} → your '
                        '"${plan.accountMatches[a.key]!.name}"'
                  : 'New trading account: ${a.broker}${a.last4.isEmpty ? '' : ' ••${a.last4}'}',
              style: t.bodySmall,
            ),
          ],
          if (newAccounts.isEmpty && plan.accounts.isEmpty)
            const SizedBox.shrink(),
          const SizedBox(height: 8),
          for (final p in plan.items) ...[
            const Divider(height: 16),
            _Row(p: p, onChanged: onChanged),
          ],
          if (plan.skipped.isNotEmpty) ...[
            const Divider(height: 20),
            Text('Skipped', style: t.titleSmall),
            for (final s in plan.skipped)
              Text('• $s', style: t.bodySmall?.copyWith(color: c.muted)),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.p, required this.onChanged});

  final PlannedItem p;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final i = p.item;
    final (String tag, Color color) = switch (p.action) {
      PlanAction.add => ('New', c.gain),
      PlanAction.update => ('Update', c.warning),
      PlanAction.same => ('Same', c.muted),
    };
    final details = [
      if (i.units > 0) '${_units(i.units)} units' else 'Fully sold / redeemed',
      if (i.reference.isNotEmpty) 'Folio ${i.reference}',
      if (i.avgCost == null && i.units > 0) 'cost unknown',
      if (i.txns.isNotEmpty) '${i.txns.length} transactions',
    ].join(' · ');
    return Row(
      children: [
        Checkbox(
          value: p.include,
          onChanged: p.action == PlanAction.same
              ? null
              : (v) {
                  p.include = v ?? false;
                  onChanged();
                },
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                i.name,
                style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(details, style: t.bodySmall),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(formatInr(i.value), style: t.titleSmall),
            Text(
              tag,
              style: t.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _units(double u) =>
      u == u.roundToDouble() ? u.toStringAsFixed(0) : u.toStringAsFixed(3);
}
