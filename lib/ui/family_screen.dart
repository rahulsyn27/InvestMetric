import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../data/providers.dart';
import '../logic/valuation.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../core/money.dart';
import '../theme/app_theme.dart';
import '../data/device_prefs.dart';
import '../data/reminders.dart';
import '../logic/emergency_pdf.dart';
import '../logic/exports.dart';
import '../models/app_settings.dart';
import '../models/txn.dart';
import 'safety.dart';
import 'share_file.dart';
import 'widgets/common.dart';

/// Family profiles and app settings.
class FamilyScreen extends ConsumerWidget {
  const FamilyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(membersProvider).value ?? const <Member>[];
    final investments =
        ref.watch(investmentsProvider).value ?? const <Investment>[];
    final today = ref.watch(todayProvider);
    final user = ref.watch(currentUserProvider);
    final mode = ref.watch(themeModeProvider);
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Family')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Text(
            'Add a profile for everyone whose investments you look after. '
            'They don\'t need the app or a login: you manage it all from here.',
            style: t.bodyMedium?.copyWith(color: context.colors.muted),
          ),
          const SizedBox(height: 14),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final m in members) ...[
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .primaryContainer,
                      foregroundColor: Theme.of(context)
                          .colorScheme
                          .onPrimaryContainer,
                      child: Text(m.initials),
                    ),
                    title: Text(m.name),
                    subtitle: Text(
                      [
                        if (m.relation.isNotEmpty) m.relation,
                        formatInrCompact(
                          totalValuation(
                            investments.where((i) => i.memberId == m.id),
                            today,
                          ).current,
                        ),
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MemberFormScreen(existing: m),
                      ),
                    ),
                  ),
                  const Divider(),
                ],
                ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.person_add_alt_1_outlined),
                  ),
                  title: const Text('Add family member'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const MemberFormScreen()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('APPEARANCE', style: t.labelSmall),
          ),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                value: ThemeMode.dark,
                label: Text('Dark'),
                icon: Icon(Icons.dark_mode_outlined),
              ),
              ButtonSegment(
                value: ThemeMode.light,
                label: Text('Light'),
                icon: Icon(Icons.light_mode_outlined),
              ),
              ButtonSegment(value: ThemeMode.system, label: Text('Auto')),
            ],
            selected: {mode},
            onSelectionChanged: (s) =>
                ref.read(themeModeProvider.notifier).set(s.first),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('SAFETY & PRIVACY', style: t.labelSmall),
          ),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_outlined),
                  title: const Text('Reminders'),
                  subtitle: const Text(
                    'Maturities, SIPs, EMIs, premiums and tax dates, at 9 am on the day',
                  ),
                  value: settings.remindersOn,
                  onChanged: (v) async {
                    if (v && !await Reminders.instance.requestPermission()) {
                      if (context.mounted) {
                        showSnack(
                          context,
                          'Allow notifications for InvestMetric in Settings.',
                        );
                      }
                      return;
                    }
                    if (!v) await Reminders.instance.cancelAll();
                    await ref
                        .read(repositoryProvider)
                        ?.saveSettings(settings.copyWith(remindersOn: v));
                  },
                ),
                const Divider(),
                SwitchListTile(
                  secondary: const Icon(Icons.visibility_off_outlined),
                  title: const Text('Privacy mode'),
                  subtitle: const Text('Hide rupee amounts (percentages stay)'),
                  value: ref.watch(privacyModeProvider),
                  onChanged: (v) => setPrivacyMode(context, ref, v),
                ),
                const Divider(),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint),
                  title: const Text('App lock'),
                  subtitle: const Text(
                    'Fingerprint, face or screen lock to open',
                  ),
                  value: ref.watch(appLockProvider),
                  onChanged: (v) => ref.read(appLockProvider.notifier).set(v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('FAMILY RECORDS', style: t.labelSmall),
          ),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.verified_user_outlined),
                  title: const Text('Nominee check'),
                  subtitle: const Text(
                    'Holdings without a nominee, or splits not adding to 100%',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const NomineeCheckScreen(),
                    ),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf_outlined),
                  title: const Text('Emergency asset map (PDF)'),
                  subtitle: const Text(
                    'Every account, policy and loan with nominees, for the family',
                  ),
                  onTap: () =>
                      _emergencyPdf(context, members, investments, today),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.ios_share),
                  title: const Text('Export all data (CSV)'),
                  subtitle: const Text(
                    'Holdings and transactions, for Excel or a CA',
                  ),
                  onTap: () {
                    final txns =
                        ref.read(transactionsProvider).value ?? const <Txn>[];
                    final byMember = {for (final m in members) m.id: m};
                    shareTextFiles(context, [
                      (
                        'investmetric-holdings.csv',
                        'text/csv',
                        holdingsCsv(investments, byMember, today),
                      ),
                      (
                        'investmetric-transactions.csv',
                        'text/csv',
                        transactionsCsv(txns, {
                          for (final i in investments) i.id: i,
                        }, byMember),
                      ),
                    ]);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('ACCOUNT', style: t.labelSmall),
          ),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: Text(user?.displayName ?? 'Signed in'),
                  subtitle: Text(user?.email ?? ''),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Sign out'),
                  onTap: () => ref.read(authServiceProvider).signOut(),
                ),
                const Divider(),
                ListTile(
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: const Text('Delete all my data'),
                  subtitle: const Text(
                    'Every profile, holding, import and setting',
                  ),
                  onTap: () => _deleteAll(context, ref),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _emergencyPdf(
  BuildContext context,
  List<Member> members,
  List<Investment> investments,
  DateTime today,
) async {
  final pw = TextEditingController();
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Emergency asset map'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'A PDF listing every account, policy and loan, where it is held and '
            'who the nominees are. Add a password your family knows.',
          ),
          TextField(
            controller: pw,
            decoration: const InputDecoration(
              labelText: 'PDF password (optional)',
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
          child: const Text('Create'),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final bytes = buildEmergencyPdf(
    members: members,
    investments: investments,
    today: today,
    password: pw.text.trim(),
  );
  await shareFile(
    context,
    name: 'family-asset-map.pdf',
    mimeType: 'application/pdf',
    bytes: bytes,
  );
}

Future<void> _deleteAll(BuildContext context, WidgetRef ref) async {
  final confirm = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete all your data?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Every family profile, holding, transaction, import, goal and setting is '
            'erased from your account and this phone. This can\'t be undone. '
            'Export your data first if you may want it.',
          ),
          TextField(
            controller: confirm,
            decoration: const InputDecoration(
              labelText: 'Type DELETE to confirm',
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
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(ctx, confirm.text.trim() == 'DELETE'),
          child: const Text('Delete everything'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await Reminders.instance.cancelAll();
  await ref.read(repositoryProvider)?.deleteAllData();
  if (context.mounted) showSnack(context, 'All your data has been deleted');
  await ref.read(authServiceProvider).signOut();
}

class MemberFormScreen extends ConsumerStatefulWidget {
  const MemberFormScreen({super.key, this.existing});

  final Member? existing;

  @override
  ConsumerState<MemberFormScreen> createState() => _MemberFormScreenState();
}

class _MemberFormScreenState extends ConsumerState<MemberFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _relation = TextEditingController(
    text: widget.existing?.relation ?? '',
  );
  late final _email = TextEditingController(text: widget.existing?.email ?? '');
  late final _pan = TextEditingController(text: widget.existing?.pan ?? '');
  late DateTime? _dob = widget.existing?.dateOfBirth;

  @override
  void dispose() {
    for (final c in [_name, _relation, _email, _pan]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final m = Member(
      id: widget.existing?.id ?? '',
      name: _name.text.trim(),
      relation: _relation.text.trim(),
      email: _email.text.trim(),
      pan: _pan.text.trim().toUpperCase(),
      dateOfBirth: _dob,
      isSelf: widget.existing?.isSelf ?? false,
    );
    await ref.read(repositoryProvider)?.saveMember(m);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final m = widget.existing!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${m.name}?'),
        content: const Text(
          'Their profile and all their investments will be deleted.',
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
    if (ok != true || !mounted) return;
    if (ref.read(selectedMemberProvider) == m.id) {
      ref.read(selectedMemberProvider.notifier).select(null);
    }
    await ref.read(repositoryProvider)?.deleteMember(m.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final age = _dob == null
        ? null
        : Member(id: '', name: '', dateOfBirth: _dob).ageOn(DateTime.now());
    return Scaffold(
      appBar: AppBar(
        title: Text(existing == null ? 'Add member' : 'Edit member'),
        actions: [
          if (existing != null && !existing.isSelf)
            IconButton(
              tooltip: 'Delete',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
              textCapitalization: TextCapitalization.words,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _relation,
              decoration: const InputDecoration(
                labelText: 'Relation',
                hintText: 'Mother, Sister, Self…',
              ),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _email,
              decoration: const InputDecoration(
                labelText: 'Email on their investments (optional)',
                helperText:
                    'Where their CAS and bank statements arrive. Not a login.',
              ),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _pan,
              decoration: const InputDecoration(
                labelText: 'PAN (optional)',
                helperText: 'Used later to match AIS and CAS statements',
              ),
              textCapitalization: TextCapitalization.characters,
              validator: (v) {
                final s = (v ?? '').trim().toUpperCase();
                if (s.isEmpty) return null;
                return RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(s)
                    ? null
                    : 'PAN looks like ABCDE1234F';
              },
            ),
            const SizedBox(height: 14),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _dob ?? DateTime(1970),
                  firstDate: DateTime(1920),
                  lastDate: DateTime.now(),
                );
                if (d != null) setState(() => _dob = d);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Date of birth (optional)',
                  helperText: age != null && age >= 60
                      ? 'Senior citizen: higher TDS limit (₹1 lakh) and Form 15H'
                      : 'Needed for senior citizen TDS limits',
                  suffixIcon: const Icon(
                    Icons.calendar_today_outlined,
                    size: 20,
                  ),
                ),
                isEmpty: _dob == null,
                child: Text(_dob == null ? '' : formatDate(_dob!)),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _save,
              child: Text(existing == null ? 'Add member' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }
}
