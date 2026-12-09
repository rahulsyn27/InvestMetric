import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../data/providers.dart';
import '../logic/import_plan.dart';
import '../models/import_record.dart';
import '../models/member.dart';
import '../theme/app_theme.dart';
import 'spreadsheet_import_screen.dart';
import 'statement_import_screen.dart';
import 'widgets/common.dart';

/// Every way to bring holdings in, and the history of imports with undo.
class ImportHubScreen extends ConsumerWidget {
  const ImportHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final imports = ref.watch(importsProvider).value ?? const <ImportRecord>[];
    final members = {
      for (final m in ref.watch(membersProvider).value ?? const <Member>[])
        m.id: m,
    };
    final selected = ref.watch(selectedMemberProvider);

    void open(Widget screen) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

    Widget option({
      required IconData icon,
      required String title,
      required String text,
      required VoidCallback onTap,
    }) => Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title, style: t.titleMedium),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(text, style: t.bodySmall),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Import holdings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          option(
            icon: Icons.account_balance_outlined,
            title: 'Mutual fund CAS',
            text:
                'CAMS + KFintech statement: every fund, folio and transaction. '
                'The quickest way to add all mutual funds.',
            onTap: () => open(
              StatementImportScreen(kind: ImportKind.mfCas, memberId: selected),
            ),
          ),
          const SizedBox(height: 8),
          option(
            icon: Icons.inventory_2_outlined,
            title: 'Demat CAS (NSDL / CDSL)',
            text:
                'Shares, ETFs, bonds and SGBs in every demat account, grouped by '
                'broker. Has today\'s values but not what you paid.',
            onTap: () => open(
              StatementImportScreen(
                kind: ImportKind.dematCas,
                memberId: selected,
              ),
            ),
          ),
          const SizedBox(height: 8),
          option(
            icon: Icons.table_chart_outlined,
            title: 'Broker or Excel file',
            text:
                'Holdings file (Excel, CSV or Motilal Oswal\'s PDF) from your '
                'broker, or your own spreadsheet. Includes what you paid.',
            onTap: () => open(SpreadsheetImportScreen(memberId: selected)),
          ),
          const SizedBox(height: 10),
          Text(
            'Importing again is safe: holdings already in the app are updated, '
            'not added twice.',
            style: t.bodySmall?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('IMPORT HISTORY', style: t.labelSmall),
          ),
          if (imports.isEmpty)
            Text(
              'Nothing imported yet.',
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
          for (final r in imports)
            Card(
              child: ListTile(
                title: Text(
                  r.fileName.isEmpty ? r.kind.label : r.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    r.kind.label,
                    if (members[r.memberId] != null) members[r.memberId]!.name,
                    formatDate(r.at),
                    '${r.added} new, ${r.updated} updated',
                  ].join(' · '),
                  style: t.bodySmall,
                ),
                trailing: TextButton(
                  onPressed: () => _undo(context, ref, r),
                  child: const Text('Undo'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _undo(
    BuildContext context,
    WidgetRef ref,
    ImportRecord r,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undo this import?'),
        content: Text(
          '${r.added} holding${r.added == 1 ? '' : 's'} it added will be removed and '
          '${r.updated} it changed will go back to how they were. Edits you made '
          'to those holdings since then will be lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Undo import'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final repo = ref.read(repositoryProvider);
    if (repo == null) return;
    await undoImport(repo, r);
    if (context.mounted) showSnack(context, 'Import undone');
  }
}
