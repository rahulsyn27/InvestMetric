import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../data/device_prefs.dart';
import '../data/providers.dart';
import '../data/reminders.dart';
import '../logic/upcoming_events.dart';
import '../logic/valuation.dart';
import '../models/app_settings.dart';
import '../models/investment.dart';
import '../models/member.dart';
import '../theme/app_theme.dart';
import 'investment_detail_screen.dart';
import 'widgets/common.dart';

/// Rebuilds every widget (after privacy mode changes how amounts look),
/// keeping navigation and screen state.
void rebuildAll(BuildContext context) {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(mark);
}

/// Keeps phone reminders in step with the data while they are switched on.
final reminderSyncProvider = Provider<void>((ref) {
  final on =
      (ref.watch(settingsProvider).value ?? const AppSettings()).remindersOn;
  final items = ref.watch(investmentsProvider).value;
  if (!on || items == null) return;
  final now = DateTime.now();
  Reminders.instance.schedule(upcomingEvents(items, now, days: 30), now);
});

/// Asks for the fingerprint / face / screen lock when the app opens, and
/// again after it has been in the background for a minute.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  bool _unlocked = false;
  bool _busy = false;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _pausedAt = DateTime.now();
    if (state == AppLifecycleState.resumed &&
        _pausedAt != null &&
        DateTime.now().difference(_pausedAt!).inSeconds > 60) {
      setState(() => _unlocked = false);
    }
  }

  Future<void> _unlock() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await LocalAuthentication().authenticate(
        localizedReason: 'Unlock InvestMetric',
        persistAcrossBackgrounding: true,
      );
      if (ok && mounted) setState(() => _unlocked = true);
    } catch (_) {
      // No lock set up on the phone: don't lock the user out.
      if (mounted) setState(() => _unlocked = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = ref.watch(appLockProvider) && !_unlocked;
    if (!locked) return widget.child;
    if (!_busy) WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'InvestMetric is locked',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _unlock,
              icon: const Icon(Icons.fingerprint),
              label: const Text('Unlock'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Holdings with no nominee, or nominee shares that don't add up to 100%.
class NomineeCheckScreen extends ConsumerWidget {
  const NomineeCheckScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = context.colors;
    final today = ref.watch(todayProvider);
    final members = {
      for (final m in ref.watch(membersProvider).value ?? const <Member>[])
        m.id: m,
    };
    final items = (ref.watch(investmentsProvider).value ?? const <Investment>[])
        .where(
          (i) =>
              !i.isClosed &&
              !i.type.isLiability &&
              i.type != AssetType.tradingAccount,
        )
        .toList();
    final missing = items.where((i) => i.nominees.isEmpty).toList();
    final wrongSplit = items.where((i) {
      if (i.nominees.isEmpty) return false;
      final s = i.nominees.fold(0.0, (a, n) => a + n.sharePct);
      return (s - 100).abs() > 0.01;
    }).toList();
    final atRisk = missing.fold(
      0.0,
      (s, i) => s + valuationOf(i, today).current,
    );

    Widget tile(Investment i, String why) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(i.name),
      subtitle: Text(
        [
          members[i.memberId]?.name ?? '',
          i.institution,
          why,
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InvestmentDetailScreen(investmentId: i.id),
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Nominee check')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SectionCard(
            child: StatGrid([
              Stat('Holdings checked', '${items.length}'),
              Stat(
                'Without a nominee',
                '${missing.length}',
                valueColor: missing.isEmpty ? c.gain : c.warning,
              ),
              if (missing.isNotEmpty)
                Stat('Value without a nominee', formatInr(atRisk)),
              Stat(
                'Shares not adding to 100%',
                '${wrongSplit.length}',
                valueColor: wrongSplit.isEmpty ? c.gain : c.warning,
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Text(
            'Recording a nominee here is for your family\'s reference. The nominee must '
            'also be registered with the bank, AMC, depository or insurer (most allow it online).',
            style: t.bodySmall,
          ),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('No nominee', style: t.titleSmall),
            for (final i in missing) tile(i, 'add a nominee'),
          ],
          if (wrongSplit.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Shares don\'t add up', style: t.titleSmall),
            for (final i in wrongSplit)
              tile(
                i,
                '${i.nominees.fold(0.0, (a, n) => a + n.sharePct).toStringAsFixed(0)}%',
              ),
          ],
          if (items.isEmpty)
            const EmptyState(
              icon: Icons.inventory_2_outlined,
              title: 'No holdings yet',
              message:
                  'Add or import holdings, then record their nominees here.',
            )
          else if (missing.isEmpty && wrongSplit.isEmpty)
            const EmptyState(
              icon: Icons.verified_user_outlined,
              title: 'All set',
              message: 'Every holding has nominees adding up to 100%.',
            ),
        ],
      ),
    );
  }
}

/// Turns privacy mode on or off and redraws every amount.
Future<void> setPrivacyMode(
  BuildContext context,
  WidgetRef ref,
  bool on,
) async {
  await ref.read(privacyModeProvider.notifier).set(on);
  MoneyMask.hidden = on;
  if (context.mounted) rebuildAll(context);
}
