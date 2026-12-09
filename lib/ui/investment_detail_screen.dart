import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../data/providers.dart';
import '../logic/deposit_math.dart';
import '../logic/ledger.dart';
import '../logic/pension_math.dart';
import '../logic/valuation.dart';
import '../logic/xirr.dart';
import '../models/investment.dart';
import '../theme/app_theme.dart';
import 'investment_form_screen.dart';
import 'passbook.dart';
import 'reconcile_screen.dart';
import 'spreadsheet_import_screen.dart';
import 'transactions_screen.dart';
import 'widgets/common.dart';
import 'widgets/pension_table.dart';
import 'widgets/returns_card.dart';

class InvestmentDetailScreen extends ConsumerWidget {
  const InvestmentDetailScreen({super.key, required this.investmentId});

  final String investmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(investmentsProvider).value ?? const <Investment>[];
    final inv = all.where((i) => i.id == investmentId).firstOrNull;
    if (inv == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This investment was deleted.')),
      );
    }
    final today = ref.watch(todayProvider);
    final members = ref.watch(membersProvider).value ?? const [];
    final owner = members.where((m) => m.id == inv.memberId).firstOrNull;
    final isAccount = inv.type == AssetType.tradingAccount;
    // Holdings that sit in this trading account.
    final linked = isAccount
        ? all.where((i) => i.accountId == inv.id && !i.isClosed).toList()
        : const <Investment>[];
    final cashValue = valuationOf(inv, today);
    final v = isAccount ? cashValue + totalValuation(linked, today) : cashValue;
    final t = Theme.of(context).textTheme;
    final repo = ref.read(repositoryProvider);

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    InvestmentFormScreen(type: inv.type, existing: inv),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) async {
              if (v == 'close') {
                await repo?.saveInvestment(
                  inv.copyWith(isClosed: !inv.isClosed),
                );
              } else if (v == 'delete') {
                final ok = await _confirmDelete(context, inv);
                if (ok && context.mounted) {
                  Navigator.of(context).pop();
                  await repo?.deleteInvestment(inv.id);
                }
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'close',
                child: Text(
                  inv.isClosed
                      ? 'Mark as active again'
                      : inv.type.kind == ValuationKind.market
                      ? 'Mark as sold'
                      : 'Mark as closed / withdrawn',
                ),
              ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          Row(
            children: [
              AssetBadge(inv.type, size: 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(inv.name, style: t.headlineSmall),
                    const SizedBox(height: 2),
                    Text(
                      [
                        inv.type.label,
                        if (inv.institution.isNotEmpty) inv.institution,
                        if (owner != null) owner.name,
                      ].join(' · '),
                      style: t.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (inv.isClosed) ...[
            const SizedBox(height: 12),
            Text(
              'Closed: not counted in totals',
              style: t.bodyMedium?.copyWith(color: context.colors.warning),
            ),
          ],
          const SizedBox(height: 18),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isAccount
                      ? 'Account value (cash + holdings)'
                      : inv.type.isLiability
                      ? 'Still owed'
                      : inv.type.isProtection
                      ? 'Cover'
                      : inv.type == AssetType.gratuity
                      ? 'Gratuity earned so far (estimate)'
                      : 'Current value',
                  style: t.bodySmall,
                ),
                const SizedBox(height: 2),
                Text(
                  formatInr(
                    inv.type.isProtection ? (inv.sumAssured ?? 0) : v.current,
                  ),
                  style: t.headlineMedium,
                ),
                const SizedBox(height: 4),
                if (inv.type.isAsset) GainText(v, style: t.bodyMedium),
                const SizedBox(height: 4),
                ValueSourceText(inv),
                if (inv.type.isAsset && !isAccount)
                  Builder(
                    builder: (context) {
                      final x = holdingXirr(inv, txnsOf(ref, inv.id), today);
                      if (x == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'XIRR ${formatPct(x * 100, showSign: true)} a year',
                          style: t.bodySmall,
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
          if (inv.costUnknown) ...[
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: Icon(
                  Icons.help_outline,
                  color: context.colors.warning,
                ),
                title: const Text('Purchase cost unknown'),
                subtitle: const Text(
                  'It came from a statement that shows balances, not what you paid. '
                  'Gains and returns leave it out until you add the amount invested.',
                ),
                trailing: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          InvestmentFormScreen(type: inv.type, existing: inv),
                    ),
                  ),
                  child: const Text('Add cost'),
                ),
              ),
            ),
          ],
          if (!inv.isClosed && !isAccount && inv.type.isAsset) ...[
            const SizedBox(height: 14),
            ReturnsCard(items: [inv], single: true),
          ],
          if (!inv.isClosed && isAccount && linked.isNotEmpty) ...[
            const SizedBox(height: 14),
            ReturnsCard(items: linked),
          ],
          const SizedBox(height: 14),
          if (inv.type == AssetType.pension)
            _PensionDetails(inv: inv, today: today)
          else if (inv.type.isLiability)
            _LoanDetails(inv: inv, today: today)
          else if (inv.type.isProtection || inv.type == AssetType.gratuity)
            _SimpleDetails(inv: inv, today: today)
          else if (isAccount)
            _TradingAccountDetails(
              account: inv,
              cash: cashValue.current,
              holdings: linked,
              today: today,
            )
          else
            switch (inv.type.kind) {
              ValuationKind.market => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _MarketDetails(inv: inv, v: v, today: today),
                  const SizedBox(height: 14),
                  HoldingActivityCard(inv: inv),
                ],
              ),
              ValuationKind.deposit => _DepositDetails(inv: inv, today: today),
              ValuationKind.balance => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (inv.type == AssetType.realEstate)
                    _PropertyDetails(inv: inv, v: v)
                  else if (!usesLedger(inv) && inv.type != AssetType.other)
                    _BalanceDetails(inv: inv, v: v, today: today),
                  if (supportsLedger(inv.type)) ...[
                    if (!usesLedger(inv) && inv.type != AssetType.other)
                      const SizedBox(height: 14),
                    PassbookCard(inv: inv),
                  ],
                ],
              ),
            },
          if (inv.nominees.isNotEmpty || inv.type.isAsset) ...[
            const SizedBox(height: 14),
            SectionCard(
              title: 'Nominees',
              child: inv.nominees.isEmpty
                  ? Text(
                      'No nominee recorded. Add one when you edit this holding '
                      '(and check the bank / AMC has it too).',
                      style: t.bodySmall?.copyWith(
                        color: context.colors.warning,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final n in inv.nominees)
                          Text(
                            '${n.name}${n.relation.isEmpty ? '' : ' (${n.relation})'} · '
                            '${n.sharePct.toStringAsFixed(0)}%',
                            style: t.bodyMedium,
                          ),
                      ],
                    ),
            ),
          ],
          if (inv.reference.isNotEmpty || inv.notes.isNotEmpty) ...[
            const SizedBox(height: 14),
            SectionCard(
              title: 'Notes',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (inv.reference.isNotEmpty)
                    Text('Reference: ${inv.reference}', style: t.bodyMedium),
                  if (inv.notes.isNotEmpty) ...[
                    if (inv.reference.isNotEmpty) const SizedBox(height: 6),
                    Text(inv.notes, style: t.bodyMedium),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<bool> _confirmDelete(BuildContext context, Investment inv) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this investment?'),
        content: Text(
          '"${inv.name}" will be removed for good. To keep its history, mark it as closed instead.',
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
    return res ?? false;
  }
}

class _MarketDetails extends ConsumerWidget {
  const _MarketDetails({
    required this.inv,
    required this.v,
    required this.today,
  });

  final Investment inv;
  final Valuation v;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cagr = annualisedReturnPct(inv, today);
    final price = inv.currentPrice;
    return SectionCard(
      title: 'Details',
      trailing: TextButton.icon(
        onPressed: () => _updatePrice(context, ref),
        icon: const Icon(Icons.price_change_outlined, size: 18),
        label: const Text('Update price'),
      ),
      child: StatGrid([
        Stat(
          inv.type == AssetType.gold ? 'Grams / units' : 'Units',
          _units(inv.units),
        ),
        Stat('Invested', formatInr(v.invested)),
        Stat(
          inv.type == AssetType.gold
              ? 'Average purchase price'
              : 'Average price per unit',
          inv.avgCost == null ? '–' : formatInr(inv.avgCost!, decimals: 2),
        ),
        Stat(
          inv.priceDate == null
              ? (inv.type == AssetType.gold
                    ? 'Current market price'
                    : 'Current price')
              : '${inv.type == AssetType.gold ? 'Market price' : 'Price'} on ${formatDayMonth(inv.priceDate!)}'
                    '${inv.priceSource.isEmpty ? '' : ' (${inv.priceSource})'}',
          price == null
              ? 'Not set'
              : inv.isForeign
              ? '${inv.currency} ${price.toStringAsFixed(2)}'
              : formatInr(price, decimals: 2),
        ),
        Stat("Today's total value", formatInr(v.current)),
        if (!inv.costUnknown && v.invested > 0)
          Stat(
            'Profit / loss',
            '${formatInr(v.gain, showSign: true)} (${formatPct(v.gainPct ?? 0, showSign: true)})',
            valueColor: v.gain >= 0 ? context.colors.gain : context.colors.loss,
          ),
        if (inv.isForeign)
          Stat(
            '₹ per ${inv.currency}',
            inv.fxRate == null ? 'Not set' : inv.fxRate!.toStringAsFixed(2),
          ),
        if ((inv.pledgedUnits ?? 0) > 0)
          Stat('Pledged', _units(inv.pledgedUnits)),
        if ((inv.lockedUnits ?? 0) > 0)
          Stat('Unvested (not counted)', _units(inv.lockedUnits)),
        if (inv.type == AssetType.crypto &&
            (inv.schemeCode?.isNotEmpty ?? false))
          Stat('CoinGecko id', inv.schemeCode!),
        if (inv.startDate != null)
          Stat('Bought on', formatDate(inv.startDate!)),
        if (cagr != null) Stat('Yearly growth (CAGR)', formatPct(cagr)),
        if (inv.sipAmount != null && inv.sipDay != null)
          Stat('SIP', '${formatInr(inv.sipAmount!)} on day ${inv.sipDay}'),
        if (inv.type.usesAmfi && (inv.schemeCode?.isNotEmpty ?? false))
          Stat('AMFI code', inv.schemeCode!),
      ]),
    );
  }

  String _units(double? u) {
    if (u == null) return '–';
    final s = u.toStringAsFixed(3);
    final dot = s.indexOf('.');
    return '${formatInr(double.parse(s.substring(0, dot))).substring(1)}${s.substring(dot)}';
  }

  Future<void> _updatePrice(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController(
      text: inv.currentPrice?.toString() ?? '',
    );
    final price = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Price per unit today'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(prefixText: '₹ '),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, parseAmount(ctrl.text)),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (price == null || price <= 0) return;
    await ref.read(repositoryProvider)?.updatePrices({
      inv.id: (price, dateOnly(DateTime.now())),
    }, source: 'Typed');
  }
}

class _DepositDetails extends ConsumerWidget {
  const _DepositDetails({required this.inv, required this.today});

  final Investment inv;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final year = TaxYear.of(today);
    final maturity = inv.maturityDate;
    final maturityValue = DepositMath.maturityValue(inv);
    final earned = DepositMath.interestEarnedUntil(inv, today);
    final thisYear = DepositMath.interestBetween(inv, year.start, year.end);
    final daysLeft = maturity == null ? null : daysBetween(today, maturity);
    final payout = DepositMath.nextPayout(inv, today);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Deposit',
          child: StatGrid([
            if (inv.isRecurring)
              Stat('Monthly instalment', formatInr(inv.monthlyInstalment ?? 0))
            else
              Stat('Principal', formatInr(inv.principal ?? 0)),
            Stat(
              'Interest rate',
              inv.ratePct == null
                  ? '–'
                  : '${inv.ratePct!.toStringAsFixed(2)}% a year',
            ),
            if (inv.startDate != null)
              Stat('Started', formatDate(inv.startDate!)),
            if (maturity != null)
              Stat(
                'Matures',
                formatDate(maturity),
                valueColor: daysLeft != null && daysLeft <= 30
                    ? context.colors.warning
                    : null,
              ),
            Stat('Compounding', inv.compounding.label),
            if (!inv.isRecurring) Stat('Interest', inv.payout.label),
          ]),
        ),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Interest',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatGrid([
                Stat('Earned so far', formatInr(earned)),
                Stat('In tax year ${year.label}', formatInr(thisYear)),
                if (maturityValue != null)
                  Stat(
                    (inv.isRecurring || inv.payout == Payout.cumulative)
                        ? 'Maturity amount'
                        : 'Principal back at maturity',
                    formatInr(maturityValue),
                  ),
                if (daysLeft != null)
                  Stat(
                    'Time left',
                    daysLeft < 0 ? 'Matured' : _timeLeft(daysLeft),
                  ),
                if (payout != null)
                  Stat(
                    'Next payout',
                    '${formatInr(payout.$2)} on ${formatDayMonth(payout.$1)}',
                  ),
              ]),
              const SizedBox(height: 12),
              Text(
                'Estimated from the rate. Bank figures can differ by a few rupees.',
                style: t.bodySmall,
              ),
            ],
          ),
        ),
        if (inv.tdsApplicable) ...[
          const SizedBox(height: 14),
          Card(
            child: SwitchListTile(
              value: inv.form15Submitted,
              onChanged: (v) => ref
                  .read(repositoryProvider)
                  ?.saveInvestment(inv.copyWith(form15Submitted: v)),
              title: const Text('Form 15G / 15H submitted'),
              subtitle: Text(
                'For tax year ${year.label}. The bank then won\'t deduct TDS.',
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _timeLeft(int days) {
    if (days < 60) return '$days days';
    final months = (days / 30.44).round();
    if (months < 24) return '$months months';
    final years = months ~/ 12;
    final rem = months % 12;
    return rem == 0 ? '$years years' : '$years yr $rem mo';
  }
}

class _BalanceDetails extends StatelessWidget {
  const _BalanceDetails({
    required this.inv,
    required this.v,
    required this.today,
  });

  final Investment inv;
  final Valuation v;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final rate = inv.ratePct;
    final est = rate == null ? null : v.current * rate / 100;
    return SectionCard(
      title: 'Details',
      child: StatGrid([
        Stat('Total put in', formatInr(v.invested)),
        Stat(
          inv.priceDate == null
              ? 'Balance'
              : 'Balance on ${formatDayMonth(inv.priceDate!)}',
          formatInr(v.current),
        ),
        if (rate != null)
          Stat('Interest rate', '${rate.toStringAsFixed(2)}% a year'),
        if (est != null)
          Stat(
            inv.type.interestTaxFree
                ? 'Interest this year (tax-free, est.)'
                : 'Growth this year (est.)',
            formatInr(est),
          ),
        if (inv.startDate != null) Stat('Opened', formatDate(inv.startDate!)),
        if (inv.maturityDate != null)
          Stat('Matures', formatDate(inv.maturityDate!)),
      ]),
    );
  }
}

/// Pension / annuity: what each payout is, what has come in, what is next,
/// and how the other payout frequencies compare.
class _PensionDetails extends StatelessWidget {
  const _PensionDetails({required this.inv, required this.today});

  final Investment inv;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final year = TaxYear.of(today);
    final price = inv.principal ?? 0;
    final rate = inv.ratePct ?? 0;
    final perPayout = PensionMath.payoutOf(inv);
    final received = PensionMath.receivedUntil(inv, today);
    final count = PensionMath.payoutsUntil(inv, today);
    final thisYear = PensionMath.receivedBetween(inv, year.start, year.end);
    final next = DepositMath.nextPayout(inv, today);
    final payback = PensionMath.paybackYears(inv);
    final options = price > 0 && rate > 0
        ? PensionMath.compare(price, rate)
        : const <PensionOption>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Pension',
          child: StatGrid([
            Stat('${inv.payout.frequency} payout', formatInr(perPayout)),
            Stat('A year', formatInr(price * rate / 100)),
            Stat('Purchase price', formatInr(price)),
            Stat('Annuity rate', '${rate.toStringAsFixed(2)}% a year'),
            Stat(
              'Return if reinvested',
              formatPct(
                PensionMath.effectiveYearlyPct(rate, inv.payout),
                decimals: 2,
              ),
            ),
            if (inv.startDate != null)
              Stat('Annuity started', formatDate(inv.startDate!)),
            Stat(
              'Payouts end',
              inv.maturityDate == null
                  ? 'For life'
                  : formatDate(inv.maturityDate!),
            ),
            if (payback != null)
              Stat(
                'Pays back the price in',
                '${payback.toStringAsFixed(1)} years',
              ),
          ]),
        ),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Received',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatGrid([
                Stat('So far', formatInr(received)),
                Stat('Payouts so far', '$count'),
                Stat('In tax year ${year.label}', formatInr(thisYear)),
                if (next != null)
                  Stat(
                    'Next payout',
                    '${formatInr(next.$2)} on ${formatDayMonth(next.$1)}',
                  ),
              ]),
              const SizedBox(height: 12),
              Text(
                'Pension is taxed at your slab rate in the year it is received. '
                'Insurers usually don\'t deduct TDS on it.',
                style: t.bodySmall,
              ),
            ],
          ),
        ),
        if (options.isNotEmpty) ...[
          const SizedBox(height: 14),
          SectionCard(
            title: 'Other payout frequencies',
            child: PensionFrequencyTable(
              options: options,
              selected: inv.payout,
            ),
          ),
        ],
      ],
    );
  }
}

/// A trading / demat account (Motilal Oswal, Zerodha…): cash plus the
/// holdings marked as held in it.
class _TradingAccountDetails extends StatelessWidget {
  const _TradingAccountDetails({
    required this.account,
    required this.cash,
    required this.holdings,
    required this.today,
  });

  final Investment account;
  final double cash;
  final List<Investment> holdings;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final hv = totalValuation(holdings, today);
    final sorted = [...holdings]
      ..sort(
        (a, b) => valuationOf(
          b,
          today,
        ).current.compareTo(valuationOf(a, today).current),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Account',
          child: StatGrid([
            Stat(
              'Broker',
              account.institution.isEmpty ? '–' : account.institution,
            ),
            if (account.reference.isNotEmpty)
              Stat('Client code', account.reference),
            if (account.dematId.isNotEmpty)
              Stat('Demat BO / DP ID', account.dematId),
            Stat(
              account.priceDate == null
                  ? 'Cash balance'
                  : 'Cash on ${formatDayMonth(account.priceDate!)}',
              formatInr(cash),
            ),
            Stat('Holdings value', formatInr(hv.current)),
            Stat('Invested in holdings', formatInr(hv.invested)),
          ]),
        ),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Holdings in this account',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Import holdings file',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SpreadsheetImportScreen(
                      memberId: account.memberId,
                      accountId: account.id,
                    ),
                  ),
                ),
                icon: const Icon(Icons.file_download_outlined, size: 20),
              ),
              TextButton.icon(
                onPressed: () => _addHolding(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add'),
              ),
            ],
          ),
          child: sorted.isEmpty
              ? Text(
                  'No holdings yet. Add shares, funds or gold ETFs here, or edit an '
                  'existing holding and choose this account under "Held in".',
                  style: t.bodyMedium,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, h) in sorted.indexed) ...[
                      if (i > 0) const Divider(height: 20),
                      InkWell(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                InvestmentDetailScreen(investmentId: h.id),
                          ),
                        ),
                        child: Row(
                          children: [
                            AssetBadge(h.type, size: 32),
                            const SizedBox(width: 10),
                            Expanded(child: Text(h.name, style: t.bodyMedium)),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatInr(valuationOf(h, today).current),
                                  style: t.titleSmall,
                                ),
                                GainText(
                                  valuationOf(h, today),
                                  style: t.bodySmall,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _addHolding(BuildContext context) async {
    final type = await showModalBottomSheet<AssetType>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final type in AssetType.values.where(
              (t) => t.canBeInTradingAccount,
            ))
              ListTile(
                leading: AssetBadge(type, size: 32),
                title: Text(type.label),
                onTap: () => Navigator.pop(ctx, type),
              ),
          ],
        ),
      ),
    );
    if (type == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InvestmentFormScreen(
          type: type,
          initialAccountId: account.id,
          initialMemberId: account.memberId,
        ),
      ),
    );
  }
}

/// A loan: what is still owed, the EMI and roughly how long is left.
class _LoanDetails extends StatelessWidget {
  const _LoanDetails({required this.inv, required this.today});

  final Investment inv;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final owed = inv.currentValue ?? inv.principal ?? 0;
    final emi = inv.monthlyInstalment ?? 0;
    final rate = inv.ratePct ?? 0;
    final months = loanMonthsLeft(owed, rate, emi);
    final interestYear = owed * rate / 100;
    return SectionCard(
      title: 'Loan',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatGrid([
            if (inv.principal != null)
              Stat('Borrowed', formatInr(inv.principal!)),
            Stat('Still owed', formatInr(owed)),
            if (emi > 0)
              Stat(
                'EMI',
                '${formatInr(emi)}${inv.sipDay == null ? '' : ' on day ${inv.sipDay}'}',
              ),
            if (rate > 0) Stat('Rate', '${rate.toStringAsFixed(2)}% a year'),
            if (months != null)
              Stat(
                'EMIs left (approx.)',
                '$months (${(months / 12).toStringAsFixed(1)} yrs)',
              ),
            if (rate > 0)
              Stat('Interest this year (approx.)', formatInr(interestYear)),
            if (inv.maturityDate != null)
              Stat('Last EMI', formatDate(inv.maturityDate!)),
          ]),
          const SizedBox(height: 10),
          Text(
            'Subtracted from net worth. Prepaying a loan at ${rate.toStringAsFixed(1)}% '
            'is a guaranteed ${rate.toStringAsFixed(1)}% return: compare it in Insights.',
            style: t.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Months to repay [owed] at [ratePct] with [emi], or null if it never
/// gets repaid (EMI doesn't cover the interest) or isn't known.
int? loanMonthsLeft(double owed, double ratePct, double emi) {
  if (owed <= 0) return 0;
  if (emi <= 0) return null;
  final r = ratePct / 1200;
  if (r == 0) return (owed / emi).ceil();
  if (emi <= owed * r) return null;
  final n = -math.log(1 - owed * r / emi) / math.log(1 + r);
  return n.ceil();
}

/// Term / health cover and gratuity.
class _SimpleDetails extends StatelessWidget {
  const _SimpleDetails({required this.inv, required this.today});

  final Investment inv;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (inv.type == AssetType.gratuity) {
      final start = inv.startDate;
      final years = start == null ? 0 : monthsBetween(start, today) / 12;
      return SectionCard(
        title: 'Gratuity',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StatGrid([
              Stat('Monthly basic + DA', formatInr(inv.monthlyInstalment ?? 0)),
              if (start != null) Stat('Joined', formatDate(start)),
              Stat('Service', '${years.toStringAsFixed(1)} years'),
              Stat('Estimate', formatInr(gratuityEstimate(inv, today))),
            ]),
            const SizedBox(height: 10),
            Text(
              years < 5 ? 'Becomes payable after 5 years of service.' : 'Payable when you leave. Tax-free up to the limit for your employer type.',
              style: t.bodySmall,
            ),
          ],
        ),
      );
    }
    return SectionCard(
      title: 'Cover',
      child: StatGrid([
        Stat('Sum assured', formatInr(inv.sumAssured ?? 0)),
        if ((inv.investedAmount ?? 0) > 0)
          Stat('Yearly premium', formatInr(inv.investedAmount!)),
        if (inv.maturityDate != null)
          Stat('Next premium', formatDate(inv.maturityDate!)),
      ]),
    );
  }
}

/// A property: where it is, when it was bought, what it is worth; for plots,
/// the area and the rate per sq ft then and now.
class _PropertyDetails extends StatelessWidget {
  const _PropertyDetails({required this.inv, required this.v});

  final Investment inv;
  final Valuation v;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final area = inv.area;
    return SectionCard(
      title: inv.propertyKind.isEmpty ? 'Property' : inv.propertyKind,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatGrid([
            Stat('Location', inv.location.isEmpty ? '–' : inv.location),
            Stat(
              'Purchase date',
              inv.startDate == null ? '–' : formatDate(inv.startDate!),
            ),
            Stat('Property value today', formatInr(v.current)),
            Stat('Bought for', formatInr(v.invested)),
            if (v.invested > 0)
              Stat(
                'Gain',
                '${formatInr(v.gain, showSign: true)} (${formatPct(v.gainPct ?? 0, showSign: true)})',
                valueColor: v.gain >= 0
                    ? context.colors.gain
                    : context.colors.loss,
              ),
            if (area != null && area > 0)
              Stat('Area', '${area.toStringAsFixed(0)} sq ft'),
            if ((inv.purchaseRate ?? 0) > 0)
              Stat('Purchased rate', '${formatInr(inv.purchaseRate!)} / sq ft'),
            if ((inv.currentRate ?? 0) > 0)
              Stat('Current rate', '${formatInr(inv.currentRate!)} / sq ft'),
          ]),
          if (inv.priceDate != null) ...[
            const SizedBox(height: 8),
            Text(
              'Value last updated ${formatDate(inv.priceDate!)}. Edit it when you get a new '
              'rate (guidance value, a recent sale nearby, or a valuer).',
              style: t.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
