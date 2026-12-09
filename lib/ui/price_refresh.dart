import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../data/providers.dart';
import '../models/investment.dart';
import 'widgets/common.dart';

/// Refreshes every price that has a free source, when the user taps refresh
/// (no server needed):
/// - mutual funds and SIFs linked to AMFI: today's NAV
/// - crypto with a CoinGecko id: price in rupees
/// - foreign stocks: today's exchange rate (the share price stays as typed)
Future<void> refreshMutualFundPrices(
  BuildContext context,
  WidgetRef ref,
) async {
  final repo = ref.read(repositoryProvider);
  if (repo == null) return;
  final all = (ref.read(investmentsProvider).value ?? const <Investment>[])
      .where((i) => !i.isClosed)
      .toList();
  final funds = all
      .where((i) => i.type.usesAmfi && (i.schemeCode?.isNotEmpty ?? false))
      .toList();
  final coins = all
      .where(
        (i) =>
            i.type == AssetType.crypto && (i.schemeCode?.isNotEmpty ?? false),
      )
      .toList();
  final foreign = all.where((i) => i.isForeign).toList();
  if (funds.isEmpty && coins.isEmpty && foreign.isEmpty) {
    showSnack(
      context,
      'Nothing to refresh yet. Pick funds from the AMFI list, add a CoinGecko id '
      'to crypto, or add a foreign stock.',
    );
    return;
  }
  showSnack(context, 'Fetching latest prices…');
  final parts = <String>[];
  var failed = false;
  final updates = <String, (double, DateTime)>{};
  final coinUpdates = <String, (double, DateTime)>{};
  if (funds.isNotEmpty) {
    try {
      final navs = await ref.read(amfiNavsProvider.notifier).load(force: true);
      final byCode = {for (final s in navs) s.code: s};
      DateTime? latest;
      var n = 0;
      for (final f in funds) {
        final s = byCode[f.schemeCode];
        if (s == null) continue;
        updates[f.id] = (s.nav, s.date);
        n++;
        if (latest == null || s.date.isAfter(latest)) latest = s.date;
      }
      parts.add(
        'Updated $n fund${n == 1 ? '' : 's'}'
        '${latest != null ? ' · NAV of ${formatDate(latest)}' : ''}'
        '${funds.length - n > 0 ? ' · ${funds.length - n} not found' : ''}',
      );
    } catch (_) {
      failed = true;
    }
  }
  final md = ref.read(marketDataProvider);
  final today = dateOnly(DateTime.now());
  if (coins.isNotEmpty) {
    try {
      final prices = await md.cryptoInr(coins.map((c) => c.schemeCode!));
      for (final c in coins) {
        final p = prices[c.schemeCode!.toLowerCase()];
        if (p != null) coinUpdates[c.id] = (p, today);
      }
      parts.add('${prices.length} crypto');
    } catch (_) {
      failed = true;
    }
  }
  if (updates.isNotEmpty) await repo.updatePrices(updates, source: 'AMFI');
  if (coinUpdates.isNotEmpty) {
    await repo.updatePrices(coinUpdates, source: 'CoinGecko');
  }
  if (foreign.isNotEmpty) {
    try {
      final rates = <String, double>{};
      for (final cur in foreign.map((f) => f.currency).toSet()) {
        rates[cur] = await md.inrPer(cur);
      }
      for (final f in foreign) {
        await repo.saveInvestment(
          Investment.fromMap(f.id, {...f.toMap(), 'fxRate': rates[f.currency]}),
        );
      }
      parts.add(
        'FX ${rates.entries.map((e) => '${e.key} ₹${e.value.toStringAsFixed(2)}').join(', ')}',
      );
    } catch (_) {
      failed = true;
    }
  }
  if (!context.mounted) return;
  showSnack(
    context,
    [
      ...parts,
      if (failed) 'some prices couldn\'t be fetched (check the internet)',
    ].join(' · '),
  );
}
