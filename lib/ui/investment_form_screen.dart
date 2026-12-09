import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/institutions.dart';
import '../core/money.dart';
import '../data/providers.dart';
import '../logic/deposit_math.dart';
import '../logic/ledger.dart';
import '../models/ledger_entry.dart';
import '../logic/pension_math.dart';
import '../models/investment.dart';
import '../models/member.dart';
import 'scheme_search_sheet.dart';
import 'widgets/common.dart';
import 'widgets/pension_table.dart';

/// Asks what kind of investment to add, then opens the form.
Future<void> startAddInvestment(BuildContext context, WidgetRef ref) async {
  final type = await showModalBottomSheet<AssetType>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final t = Theme.of(ctx).textTheme;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('What are you adding?', style: t.titleLarge),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.92,
              children: [
                for (final type in AssetType.values)
                  Material(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => Navigator.pop(ctx, type),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AssetBadge(type, size: 38),
                            const SizedBox(height: 8),
                            Text(
                              type.label,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: t.bodySmall?.copyWith(
                                color: Theme.of(ctx).colorScheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
  if (type == null || !context.mounted) return;
  await Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => InvestmentFormScreen(type: type)));
}

class InvestmentFormScreen extends ConsumerStatefulWidget {
  const InvestmentFormScreen({
    super.key,
    required this.type,
    this.existing,
    this.initialAccountId,
    this.initialMemberId,
  });

  final AssetType type;
  final Investment? existing;

  /// Pre-selects the trading account a new holding sits in.
  final String? initialAccountId;

  /// Pre-selects whose investment it is.
  final String? initialMemberId;

  @override
  ConsumerState<InvestmentFormScreen> createState() =>
      _InvestmentFormScreenState();
}

class _InvestmentFormScreenState extends ConsumerState<InvestmentFormScreen> {
  final _form = GlobalKey<FormState>();

  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _institution = TextEditingController(
    text: widget.existing?.institution ?? '',
  );
  late final _reference = TextEditingController(
    text: widget.existing?.reference ?? '',
  );
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late final _principal = TextEditingController(
    text: _num(widget.existing?.principal),
  );
  late final _instalment = TextEditingController(
    text: _num(widget.existing?.monthlyInstalment),
  );
  late final _rate = TextEditingController(
    text: _num(widget.existing?.ratePct),
  );
  late final _units = TextEditingController(text: _num(widget.existing?.units));
  late final _amountInvested = TextEditingController(
    text: _num(
      widget.existing == null
          ? null
          : (widget.existing!.units ?? 0) * (widget.existing!.avgCost ?? 0),
    ),
  );
  late final _price = TextEditingController(
    text: _num(widget.existing?.currentPrice),
  );
  late final _sipAmount = TextEditingController(
    text: _num(widget.existing?.sipAmount),
  );
  late final _sipDay = TextEditingController(
    text: widget.existing?.sipDay?.toString() ?? '',
  );
  late final _investedTotal = TextEditingController(
    text: _num(widget.existing?.investedAmount),
  );
  late final _balance = TextEditingController(
    text: _num(widget.existing?.currentValue),
  );
  late final _dematId = TextEditingController(
    text: widget.existing?.dematId ?? '',
  );
  late final _fx = TextEditingController(text: _num(widget.existing?.fxRate));
  late final _coinId = TextEditingController(
    text: widget.type == AssetType.crypto
        ? (widget.existing?.schemeCode ?? '')
        : '',
  );
  late final _locked = TextEditingController(
    text: _num(widget.existing?.lockedUnits),
  );
  late final _pledged = TextEditingController(
    text: _num(widget.existing?.pledgedUnits),
  );
  late final _fmv2018 = TextEditingController(
    text: _num(widget.existing?.fmv2018),
  );
  late final _sumAssured = TextEditingController(
    text: _num(widget.existing?.sumAssured),
  );
  late String _currency =
      widget.existing?.currency ??
      (widget.type == AssetType.foreignStock ? 'USD' : 'INR');
  late List<Nominee> _nominees = [...?widget.existing?.nominees];
  bool _fetching = false;
  DateTime _openingDate = dateOnly(DateTime.now());
  late final _location = TextEditingController(
    text: widget.existing?.location ?? '',
  );
  late final _area = TextEditingController(text: _num(widget.existing?.area));
  late final _purchaseRate = TextEditingController(
    text: _num(widget.existing?.purchaseRate),
  );
  late final _currentRate = TextEditingController(
    text: _num(widget.existing?.currentRate),
  );
  late String _propertyKind = widget.existing?.propertyKind.isNotEmpty ?? false
      ? widget.existing!.propertyKind
      : 'Flat';

  String? _memberId;
  DateTime? _startDate;
  DateTime? _maturityDate;
  DateTime? _priceDate;
  String? _schemeCode;
  String? _accountId;
  late Compounding _compounding;
  late Payout _payout;
  late bool _tds;
  late bool _form15;

  AssetType get type => widget.type;
  bool get _isEdit => widget.existing != null;

  static String _num(double? v) {
    if (v == null || v == 0) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _memberId = e?.memberId ?? widget.initialMemberId;
    _openingDate = dateOnly(ref.read(todayProvider));
    _accountId = e?.accountId ?? widget.initialAccountId;
    _startDate = e?.startDate;
    _maturityDate = e?.maturityDate;
    _priceDate = e?.priceDate;
    _schemeCode = e?.schemeCode;
    _compounding =
        e?.compounding ??
        (type == AssetType.bond ? Compounding.yearly : Compounding.quarterly);
    _payout =
        e?.payout ??
        (type == AssetType.pension ? Payout.monthly : Payout.cumulative);
    if (type == AssetType.pension && _payout == Payout.cumulative) {
      _payout = Payout.monthly;
    }
    // Insurance: premium frequency, yearly unless set.
    if (type == AssetType.insurance && _payout == Payout.cumulative) {
      _payout = Payout.yearly;
    }
    // PPF / EPF credit interest once a year (31 March) unless chosen otherwise.
    if ((type == AssetType.ppf || type == AssetType.epf) &&
        (e == null || e.entries.isEmpty)) {
      _compounding = Compounding.yearly;
    }
    if (type == AssetType.insurance && e?.monthlyInstalment != null) {
      _instalment.text = _num(e!.monthlyInstalment);
    }
    _tds = e?.tdsApplicable ?? type.tdsByDefault;
    _form15 = e?.form15Submitted ?? false;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _institution,
      _reference,
      _notes,
      _principal,
      _instalment,
      _rate,
      _units,
      _amountInvested,
      _price,
      _sipAmount,
      _sipDay,
      _investedTotal,
      _balance,
      _dematId,
      _fx,
      _coinId,
      _locked,
      _pledged,
      _fmv2018,
      _sumAssured,
      _location,
      _area,
      _purchaseRate,
      _currentRate,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Required' : null;

  String? _amount(String? v, {bool required = true}) {
    if (v == null || v.trim().isEmpty) return required ? 'Required' : null;
    final n = parseAmount(v);
    if (n == null) return 'Enter a number';
    if (n < 0) return 'Can\'t be negative';
    return null;
  }

  Future<void> _pickDate({
    required DateTime? initial,
    required ValueChanged<DateTime> onPicked,
    DateTime? first,
  }) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial ?? now,
      firstDate: first ?? DateTime(1980),
      lastDate: DateTime(now.year + 40),
    );
    if (d != null) setState(() => onPicked(d));
  }

  Future<void> _findFund() async {
    final s = await pickScheme(context);
    if (s == null) return;
    setState(() {
      _name.text = s.name;
      if (_institution.text.trim().isEmpty) _institution.text = s.fundHouse;
      _schemeCode = s.code;
      _price.text = s.nav.toString();
      _priceDate = s.date;
    });
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final members = ref.read(membersProvider).value ?? const <Member>[];
    final memberId = _memberId ?? _defaultMember(members)?.id;
    if (memberId == null) {
      showSnack(context, 'Add a family member first (Family tab).');
      return;
    }
    final units = parseAmount(_units.text);
    final invested = parseAmount(_amountInvested.text);
    final price = parseAmount(_price.text);
    final priceChanged = price != widget.existing?.currentPrice;
    final balance = parseAmount(_balance.text);
    final balanceChanged = balance != widget.existing?.currentValue;
    final isPension = type == AssetType.pension;
    final isAccount = type == AssetType.tradingAccount;
    final accountId = type.canBeInTradingAccount
        ? _accountsFor(memberId).any((a) => a.id == _accountId)
              ? _accountId
              : null
        : null;
    var name = _name.text.trim();
    if (isAccount && name.isEmpty) {
      name = '${_institution.text.trim()} trading account'.trim();
    }

    final inv = Investment(
      id: widget.existing?.id ?? '',
      memberId: memberId,
      type: type,
      name: name,
      institution: _institution.text.trim(),
      reference: _reference.text.trim(),
      notes: _notes.text.trim(),
      startDate: _startDate,
      isClosed: widget.existing?.isClosed ?? false,
      principal: type.kind == ValuationKind.deposit && !type.isRecurringType
          ? parseAmount(_principal.text)
          : null,
      monthlyInstalment: type.isRecurringType
          ? parseAmount(_instalment.text)
          : null,
      ratePct: parseAmount(_rate.text),
      maturityDate: _maturityDate,
      compounding: isPension ? Compounding.simple : _compounding,
      payout: type.isRecurringType ? Payout.cumulative : _payout,
      tdsApplicable: type.kind == ValuationKind.deposit && !isPension && _tds,
      form15Submitted:
          type.kind == ValuationKind.deposit && !isPension && _tds && _form15,
      units: type.kind == ValuationKind.market ? units : null,
      avgCost:
          type.kind == ValuationKind.market &&
              units != null &&
              units > 0 &&
              invested != null
          ? invested / units
          : null,
      currentPrice: type.kind == ValuationKind.market ? price : null,
      priceDate: type.kind == ValuationKind.market
          ? (priceChanged && _schemeCode == widget.existing?.schemeCode
                ? dateOnly(DateTime.now())
                : _priceDate)
          : (balanceChanged ? dateOnly(DateTime.now()) : _priceDate),
      schemeCode: type.usesAmfi
          ? _schemeCode
          : (type == AssetType.crypto
                ? _coinId.text.trim().toLowerCase()
                : null),
      sipAmount: type.usesAmfi ? parseAmount(_sipAmount.text) : null,
      sipDay: type.usesAmfi ? int.tryParse(_sipDay.text.trim()) : null,
      accountId: accountId,
      // A trading account's "balance" is its cash; there is no gain on cash.
      investedAmount: isAccount
          ? balance
          : type.kind == ValuationKind.balance
          ? parseAmount(_investedTotal.text)
          : null,
      currentValue: type.kind == ValuationKind.balance ? balance : null,
      dematId: isAccount ? _dematId.text.trim() : '',
      priceSource: type.kind == ValuationKind.market && priceChanged
          ? (_schemeCode != null && _schemeCode != widget.existing?.schemeCode
                ? 'AMFI'
                : 'Typed')
          : (widget.existing?.priceSource ?? ''),
      isin: widget.existing?.isin,
      importId: widget.existing?.importId,
    );
    final market = type.kind == ValuationKind.market;
    final extra = <String, Object?>{
      if (type == AssetType.foreignStock) ...{
        'currency': _currency,
        'fxRate': parseAmount(_fx.text),
      },
      if (type == AssetType.esop) 'lockedUnits': parseAmount(_locked.text),
      if (market) 'pledgedUnits': parseAmount(_pledged.text),
      if (market) 'fmv2018': parseAmount(_fmv2018.text),
      'nominees': [for (final n in _nominees) n.toMap()],
      if (type == AssetType.loan) ...{
        'principal': parseAmount(_principal.text),
        'currentValue': balance,
        'investedAmount': balance,
        'monthlyInstalment': parseAmount(_instalment.text),
        'sipDay': int.tryParse(_sipDay.text.trim()),
      },
      if (type == AssetType.gratuity) ...{
        'monthlyInstalment': parseAmount(_instalment.text),
        'investedAmount': null,
        'currentValue': null,
      },
      if (type == AssetType.protection) ...{
        'sumAssured': parseAmount(_sumAssured.text),
        'currentValue': 0.0,
      },
      if (type == AssetType.insurance) ...{
        'monthlyInstalment': parseAmount(_instalment.text),
        'sumAssured': parseAmount(_sumAssured.text),
      },
      if (type == AssetType.realEstate) ..._propertyValues(),
      if (supportsLedger(type))
        'entries': [for (final e in _entriesWithOpening()) e.toMap()],
    };
    await ref
        .read(repositoryProvider)
        ?.saveInvestment(
          Investment.fromMap(inv.id, {...inv.toMap(), ...extra}),
        );
    if (mounted) Navigator.of(context).pop();
  }

  /// Today's rate for a foreign currency, or a crypto price, from free APIs.
  Future<void> _fetchMarketPrice() async {
    setState(() => _fetching = true);
    final md = ref.read(marketDataProvider);
    try {
      if (type == AssetType.foreignStock) {
        final r = await md.inrPer(_currency);
        _fx.text = r.toStringAsFixed(4);
      } else if (type == AssetType.crypto) {
        final id = _coinId.text.trim().toLowerCase();
        final p = (await md.cryptoInr([id]))[id];
        if (p == null) throw Exception('Coin "$id" not found');
        _price.text = p.toString();
        _priceDate = dateOnly(DateTime.now());
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Couldn\'t fetch it: $e');
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  /// Trading accounts of [memberId] (open ones).
  List<Investment> _accountsFor(String? memberId) =>
      (ref.read(investmentsProvider).value ?? const <Investment>[])
          .where(
            (i) =>
                i.type == AssetType.tradingAccount &&
                i.memberId == memberId &&
                !i.isClosed,
          )
          .toList();

  Member? _defaultMember(List<Member> members) {
    final selected = ref.read(selectedMemberProvider);
    return members.where((m) => m.id == selected).firstOrNull ??
        members.where((m) => m.isSelf).firstOrNull ??
        members.firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final members = ref.watch(membersProvider).value ?? const <Member>[];
    // Rebuild when trading accounts change ("Held in" choices).
    ref.watch(investmentsProvider);
    _memberId ??= _defaultMember(members)?.id;
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit ${type.label}' : 'Add ${type.label}'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (members.length > 1) ...[
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: members.any((m) => m.id == _memberId)
                    ? _memberId
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Whose investment',
                ),
                items: [
                  for (final m in members)
                    DropdownMenuItem(
                      value: m.id,
                      child: Text(
                        m.relation.isEmpty
                            ? m.name
                            : '${m.name} (${m.relation})',
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _memberId = v),
                validator: (v) => v == null ? 'Choose a member' : null,
              ),
              const _Gap(),
            ],
            if (type.usesAmfi) ...[
              OutlinedButton.icon(
                onPressed: _findFund,
                icon: const Icon(Icons.search),
                label: Text(
                  _schemeCode == null
                      ? 'Find fund in AMFI list'
                      : 'Change fund',
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _schemeCode == null
                    ? 'Picking the fund lets the app refresh its NAV for free.'
                    : 'Linked to AMFI code $_schemeCode. Prices refresh from the Holdings tab.',
                style: t.bodySmall,
              ),
              const _Gap(),
            ],
            TextFormField(
              controller: _name,
              decoration: InputDecoration(
                labelText: _nameLabel,
                hintText: _nameHint,
              ),
              textCapitalization: TextCapitalization.words,
              validator: type == AssetType.tradingAccount ? null : _required,
            ),
            const _Gap(),
            // "Held with" means nothing for a property.
            if (type != AssetType.realEstate) ...[
              TextFormField(
                controller: _institution,
                decoration: InputDecoration(labelText: _institutionLabel),
                textCapitalization: TextCapitalization.words,
                validator:
                    type == AssetType.pension ||
                        type == AssetType.tradingAccount
                    ? _required
                    : null,
                onChanged: (_) => setState(() {}),
              ),
              ..._institutionChoices(),
              const _Gap(),
            ],
            ...switch (type) {
              AssetType.pension => _pensionFields(),
              AssetType.loan => _loanFields(),
              AssetType.gratuity => _gratuityFields(),
              AssetType.protection => _protectionFields(),
              AssetType.ppf ||
              AssetType.epf ||
              AssetType.insurance ||
              AssetType.other => _passbookFields(),
              AssetType.realEstate => _propertyFields(),
              AssetType.tradingAccount => _accountFields(),
              _ => switch (type.kind) {
                ValuationKind.market => _marketFields(),
                ValuationKind.deposit => _depositFields(),
                ValuationKind.balance => _balanceFields(),
              },
            },
            if (type != AssetType.loan && type != AssetType.tradingAccount)
              ..._nomineeFields(),
            TextFormField(
              controller: _reference,
              decoration: InputDecoration(
                labelText: switch (type) {
                  AssetType.pension => 'Policy number (optional)',
                  AssetType.tradingAccount => 'Client code (optional)',
                  _ => 'Reference (optional)',
                },
                hintText: switch (type) {
                  AssetType.tradingAccount ||
                  AssetType.pension => 'Last 4 digits are enough',
                  _ => 'Last 4 digits of FD no. / folio',
                },
              ),
            ),
            const _Gap(),
            TextFormField(
              controller: _notes,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
              maxLines: 3,
              minLines: 1,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _save,
              child: Text(_isEdit ? 'Save changes' : 'Add'),
            ),
          ],
        ),
      ),
    );
  }

  String get _nameLabel => switch (type) {
    AssetType.mutualFund => 'Fund name',
    AssetType.stock => 'Company',
    AssetType.fixedDeposit || AssetType.recurringDeposit => 'Name',
    AssetType.postOffice => 'Scheme',
    AssetType.pension => 'Plan name',
    AssetType.crypto => 'Coin',
    AssetType.foreignStock => 'Company / ETF',
    AssetType.esop || AssetType.gratuity => 'Company',
    AssetType.loan => 'Loan',
    AssetType.protection => 'Policy',
    AssetType.tradingAccount => 'Account name (optional)',
    _ => 'Name',
  };

  String? get _nameHint => switch (type) {
    AssetType.fixedDeposit => 'e.g. SBI FD 2 years',
    AssetType.recurringDeposit => 'e.g. HDFC RD',
    AssetType.postOffice => 'e.g. SCSS, MIS, NSC, KVP, Time Deposit',
    AssetType.stock => 'e.g. Infosys',
    AssetType.gold => 'e.g. SGB 2020-21 Series V',
    AssetType.ppf => 'e.g. PPF – SBI',
    AssetType.pension => 'e.g. Jeevan Akshay VII',
    AssetType.tradingAccount => 'e.g. Motilal Oswal – Ravi',
    AssetType.crypto => 'e.g. Bitcoin',
    AssetType.foreignStock => 'e.g. Apple (AAPL)',
    AssetType.loan => 'e.g. Home loan – SBI',
    AssetType.protection => 'e.g. Term plan – HDFC Life',
    _ => null,
  };

  String get _institutionLabel => switch (type) {
    AssetType.pension => 'Insurer',
    AssetType.tradingAccount => 'Broker',
    AssetType.crypto => 'Exchange / wallet (optional)',
    AssetType.foreignStock => 'Broker (optional)',
    AssetType.loan => 'Lender',
    AssetType.protection => 'Insurer',
    AssetType.gratuity => 'Employer (optional)',
    _ => _kindInstitutionLabel,
  };

  String get _kindInstitutionLabel => switch (type.kind) {
    ValuationKind.deposit => 'Bank / post office',
    ValuationKind.market =>
      type == AssetType.mutualFund
          ? 'Fund house (optional)'
          : 'Broker (optional)',
    ValuationKind.balance => 'Held with (optional)',
  };

  /// One-tap insurer / broker names under the institution field.
  List<Widget> _institutionChoices() {
    final options = switch (type) {
      AssetType.pension => Institutions.insurers,
      AssetType.tradingAccount => Institutions.brokers,
      _ => const <String>[],
    };
    if (options.isEmpty) return const [];
    final current = _institution.text.trim();
    final plans = type == AssetType.pension
        ? Institutions.pensionPlans[current] ?? const <String>[]
        : const <String>[];
    return [
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final o in options)
            ChoiceChip(
              label: Text(o),
              selected: current.toLowerCase() == o.toLowerCase(),
              onSelected: (_) => setState(() => _institution.text = o),
            ),
        ],
      ),
      if (plans.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          'Common $current plans',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final p in plans)
              ActionChip(
                label: Text(p),
                onPressed: () => setState(() => _name.text = p),
              ),
          ],
        ),
      ],
    ];
  }

  /// "Held in" picker: which trading account a share / fund / gold ETF is in.
  List<Widget> _heldInField() {
    // Foreign shares, crypto and ESOPs don't sit in an Indian demat account.
    if (!type.canBeInTradingAccount) return const [];
    final accounts = _accountsFor(_memberId);
    if (accounts.isEmpty) {
      return [
        Text(
          'Tip: add a trading account (e.g. Motilal Oswal) to see shares grouped by broker.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const _Gap(),
      ];
    }
    return [
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: accounts.any((a) => a.id == _accountId) ? _accountId : '',
        decoration: const InputDecoration(labelText: 'Held in'),
        items: [
          const DropdownMenuItem(
            value: '',
            child: Text('Not in a trading account'),
          ),
          for (final a in accounts)
            DropdownMenuItem(
              value: a.id,
              child: Text(
                a.reference.isEmpty ? a.name : '${a.name} · ${a.reference}',
              ),
            ),
        ],
        onChanged: (v) => setState(() {
          final previous = accounts
              .where((a) => a.id == _accountId)
              .firstOrNull;
          _accountId = (v == null || v.isEmpty) ? null : v;
          final chosen = accounts.where((a) => a.id == _accountId).firstOrNull;
          final inst = _institution.text.trim();
          if (chosen != null &&
              (inst.isEmpty || inst == previous?.institution)) {
            _institution.text = chosen.institution;
          }
        }),
      ),
      const _Gap(),
    ];
  }

  List<Widget> _pensionFields() {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final price = parseAmount(_principal.text);
    final rate = parseAmount(_rate.text);
    final options = (price != null && price > 0 && rate != null && rate > 0)
        ? PensionMath.compare(price, rate)
        : const <PensionOption>[];
    final chosen = options.where((o) => o.frequency == _payout).firstOrNull;
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: _principal,
              decoration: const InputDecoration(
                labelText: 'Purchase price',
                prefixText: '₹ ',
                helperText: 'Single premium / corpus used',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amount,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 140,
            child: TextFormField(
              controller: _rate,
              decoration: const InputDecoration(
                labelText: 'Annuity rate',
                suffixText: '% a year',
                helperText: 'From your policy',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) {
                final e = _amount(v);
                if (e != null) return e;
                final n = parseAmount(v!)!;
                return n == 0 || n > 30 ? 'Check the rate' : null;
              },
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
      const _Gap(),
      Text('Pension paid', style: t.bodySmall),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final f in Payout.pensionChoices)
            ChoiceChip(
              label: Text(f.frequency),
              selected: _payout == f,
              onSelected: (_) => setState(() => _payout = f),
            ),
        ],
      ),
      const _Gap(),
      _DateField(
        label: 'Annuity start date',
        value: _startDate,
        required: true,
        onTap: () =>
            _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
      ),
      const SizedBox(height: 4),
      Text(
        'Purchase date for an immediate annuity, or the vesting date for a deferred plan. '
        'The first payout comes one period later.',
        style: t.bodySmall,
      ),
      const _Gap(),
      _DateField(
        label: 'Payouts end (optional)',
        value: _maturityDate,
        onTap: () => _pickDate(
          initial: _maturityDate,
          first: _startDate,
          onPicked: (d) => _maturityDate = d,
        ),
      ),
      Row(
        children: [
          Expanded(
            child: Text(
              'Leave empty for a pension for life.',
              style: t.bodySmall,
            ),
          ),
          if (_maturityDate != null)
            TextButton(
              onPressed: () => setState(() => _maturityDate = null),
              child: const Text('Clear'),
            ),
        ],
      ),
      if (chosen != null) ...[
        const _Gap(),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${formatInr(chosen.perPayout)} every ${_payout.periodWord}',
                style: t.titleMedium?.copyWith(
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${formatInr(chosen.perYear)} a year · '
                '${formatPct(chosen.effectiveYearlyPct)} a year if each payout is reinvested',
                style: t.bodySmall?.copyWith(color: scheme.onPrimaryContainer),
              ),
              const SizedBox(height: 12),
              PensionFrequencyTable(options: options, selected: _payout),
            ],
          ),
        ),
      ],
      const _Gap(),
    ];
  }

  List<Widget> _accountFields() {
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: _balance,
              decoration: const InputDecoration(
                labelText: 'Cash balance (optional)',
                prefixText: '₹ ',
                helperText: 'Ledger / funds available',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) => _amount(v, required: false),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: _dematId,
              decoration: const InputDecoration(
                labelText: 'Demat BO / DP ID (optional)',
                helperText: 'Last 4 digits are enough',
              ),
            ),
          ),
        ],
      ),
      const _Gap(),
      _DateField(
        label: 'Opened on (optional)',
        value: _startDate,
        onTap: () =>
            _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
      ),
      const SizedBox(height: 4),
      Text(
        'Shares, funds and gold ETFs you add can then be marked as held in this account. '
        'Never enter your trading password or PIN here.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const _Gap(),
    ];
  }

  Widget _moneyField(
    TextEditingController c,
    String label, {
    bool required = true,
    String? helper,
  }) => TextFormField(
    controller: c,
    decoration: InputDecoration(
      labelText: label,
      prefixText: '₹ ',
      helperText: helper,
      helperMaxLines: 3,
    ),
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    validator: (v) => _amount(v, required: required),
  );

  List<Widget> _loanFields() => [
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _moneyField(_principal, 'Loan amount', required: false),
        ),
        const SizedBox(width: 12),
        Expanded(child: _moneyField(_balance, 'Still owed')),
      ],
    ),
    const _Gap(),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _moneyField(_instalment, 'EMI', required: false)),
        const SizedBox(width: 12),
        Expanded(
          child: TextFormField(
            controller: _sipDay,
            decoration: const InputDecoration(labelText: 'EMI day (1–28)'),
            keyboardType: TextInputType.number,
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 100,
          child: TextFormField(
            controller: _rate,
            decoration: const InputDecoration(
              labelText: 'Rate',
              suffixText: '%',
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) => _amount(v, required: false),
          ),
        ),
      ],
    ),
    const _Gap(),
    _DateField(
      label: 'Last EMI (optional)',
      value: _maturityDate,
      onTap: () =>
          _pickDate(initial: _maturityDate, onPicked: (d) => _maturityDate = d),
    ),
    const SizedBox(height: 4),
    Text(
      'Loans are subtracted from net worth. Update "still owed" now and then.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    const _Gap(),
  ];

  List<Widget> _gratuityFields() => [
    _moneyField(
      _instalment,
      'Monthly basic + DA',
      helper:
          '15 days\' pay for each year of service (6+ months counts as a year)',
    ),
    const _Gap(),
    _DateField(
      label: 'Joined on',
      value: _startDate,
      required: true,
      onTap: () =>
          _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
    ),
    const SizedBox(height: 4),
    Text(
      'Paid after 5 years of service. The estimate updates every year.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    const _Gap(),
  ];

  List<Widget> _protectionFields() => [
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _moneyField(_sumAssured, 'Cover (sum assured)')),
        const SizedBox(width: 12),
        Expanded(
          child: _moneyField(_investedTotal, 'Yearly premium', required: false),
        ),
      ],
    ),
    const _Gap(),
    _DateField(
      label: 'Next premium due (optional)',
      value: _maturityDate,
      onTap: () =>
          _pickDate(initial: _maturityDate, onPicked: (d) => _maturityDate = d),
    ),
    const SizedBox(height: 4),
    Text(
      'Cover is not part of net worth. Add who is covered and riders in the notes.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    const _Gap(),
  ];

  /// Nominees with their % share.
  List<Widget> _nomineeFields() {
    final t = Theme.of(context).textTheme;
    final total = _nominees.fold(0.0, (s, n) => s + n.sharePct);
    return [
      Text('Nominees', style: t.titleSmall),
      const SizedBox(height: 4),
      for (final (i, n) in _nominees.indexed)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(n.name),
          subtitle: Text(
            [
              if (n.relation.isNotEmpty) n.relation,
              '${n.sharePct.toStringAsFixed(0)}%',
            ].join(' · '),
          ),
          trailing: IconButton(
            tooltip: 'Remove nominee',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => setState(() => _nominees.removeAt(i)),
          ),
        ),
      if (_nominees.isNotEmpty && (total - 100).abs() > 0.01)
        Text(
          'Shares add up to ${total.toStringAsFixed(0)}%, not 100%.',
          style: t.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _addNominee,
          icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
          label: Text(
            _nominees.isEmpty ? 'Add nominee' : 'Add another nominee',
          ),
        ),
      ),
      const _Gap(),
    ];
  }

  Future<void> _addNominee() async {
    final name = TextEditingController();
    final relation = TextEditingController();
    final left = 100 - _nominees.fold(0.0, (s, n) => s + n.sharePct);
    final share = TextEditingController(
      text: (left > 0 ? left : 100).toStringAsFixed(0),
    );
    final n = await showDialog<Nominee>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nominee'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Name'),
              textCapitalization: TextCapitalization.words,
            ),
            TextField(
              controller: relation,
              decoration: const InputDecoration(labelText: 'Relation'),
              textCapitalization: TextCapitalization.words,
            ),
            TextField(
              controller: share,
              decoration: const InputDecoration(
                labelText: 'Share',
                suffixText: '%',
              ),
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isEmpty) return;
              Navigator.pop(
                ctx,
                Nominee(
                  name: name.text.trim(),
                  relation: relation.text.trim(),
                  sharePct: parseAmount(share.text) ?? 100,
                ),
              );
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (n != null) setState(() => _nominees = [..._nominees, n]);
  }

  List<Widget> _marketFields() {
    final unitWord = type == AssetType.gold ? 'Units / grams' : 'Units';
    return [
      ..._heldInField(),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: _units,
              decoration: InputDecoration(
                labelText: type == AssetType.stock ? 'Shares' : unitWord,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amount,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: _amountInvested,
              decoration: const InputDecoration(
                labelText: 'Amount invested',
                prefixText: '₹ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amount,
            ),
          ),
        ],
      ),
      if (type == AssetType.foreignStock) ...[
        const SizedBox(height: 4),
        Text(
          'Amount invested is what you paid in rupees (including the remittance).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const _Gap(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: DropdownButtonFormField<String>(
                initialValue: _currency,
                decoration: const InputDecoration(labelText: 'Currency'),
                items: [
                  for (final c in const ['USD', 'EUR', 'GBP', 'SGD', 'AED'])
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => _currency = v ?? 'USD'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _fx,
                decoration: InputDecoration(
                  labelText: '₹ per 1 $_currency',
                  suffixIcon: IconButton(
                    tooltip: 'Fetch today\'s rate',
                    onPressed: _fetching ? null : _fetchMarketPrice,
                    icon: const Icon(Icons.sync),
                  ),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) => _amount(v),
              ),
            ),
          ],
        ),
      ],
      if (type == AssetType.crypto) ...[
        const _Gap(),
        TextFormField(
          controller: _coinId,
          decoration: InputDecoration(
            labelText: 'CoinGecko id (for prices)',
            hintText: 'e.g. bitcoin, ethereum, solana',
            suffixIcon: IconButton(
              tooltip: 'Fetch today\'s price',
              onPressed: _fetching ? null : _fetchMarketPrice,
              icon: const Icon(Icons.sync),
            ),
          ),
        ),
      ],
      const _Gap(),
      TextFormField(
        controller: _price,
        decoration: InputDecoration(
          labelText: type == AssetType.foreignStock
              ? 'Current price per unit in $_currency (optional)'
              : type == AssetType.esop
              ? 'Latest fair value per share (optional)'
              : 'Current price per unit (optional)',
          prefixText: type == AssetType.foreignStock ? null : '₹ ',
          helperText: _priceDate == null
              ? null
              : 'Price of ${formatDate(_priceDate!)}',
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (v) => _amount(v, required: false),
      ),
      const _Gap(),
      _DateField(
        label: type == AssetType.esop
            ? 'Exercised / vested on'
            : 'Bought on (first purchase)',
        value: _startDate,
        onTap: () =>
            _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
      ),
      const _Gap(),
      if (type == AssetType.esop) ...[
        TextFormField(
          controller: _locked,
          decoration: const InputDecoration(
            labelText: 'Unvested units (optional)',
            helperText: 'Not counted in value until they vest. Cost of vested shares = FMV on exercise.',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (v) => _amount(v, required: false),
        ),
        const _Gap(),
      ],
      if (type.canBeInTradingAccount || type == AssetType.stock) ...[
        TextFormField(
          controller: _pledged,
          decoration: const InputDecoration(
            labelText: 'Pledged units (optional)',
            helperText: 'For F&O margin or a loan against securities',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (v) => _amount(v, required: false),
        ),
        const _Gap(),
      ],
      if ((type == AssetType.stock || type.usesAmfi) &&
          _startDate != null &&
          _startDate!.isBefore(DateTime(2018, 2, 1))) ...[
        TextFormField(
          controller: _fmv2018,
          decoration: const InputDecoration(
            labelText: 'Price on 31 Jan 2018 (optional)',
            prefixText: '₹ ',
            helperText: 'Bought before Feb 2018: gains up to this price are not taxed (grandfathering)',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (v) => _amount(v, required: false),
        ),
        const _Gap(),
      ],
      if (type.usesAmfi) ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: _sipAmount,
                decoration: const InputDecoration(
                  labelText: 'SIP amount (optional)',
                  prefixText: '₹ ',
                ),
                keyboardType: TextInputType.number,
                validator: (v) => _amount(v, required: false),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _sipDay,
                decoration: const InputDecoration(labelText: 'SIP day (1–28)'),
                keyboardType: TextInputType.number,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  final d = int.tryParse(v.trim());
                  return (d == null || d < 1 || d > 31) ? '1 to 31' : null;
                },
              ),
            ),
          ],
        ),
        const _Gap(),
      ],
    ];
  }

  List<Widget> _depositFields() {
    final recurring = type.isRecurringType;
    final preview = _previewDeposit();
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: recurring ? _instalment : _principal,
              decoration: InputDecoration(
                labelText: recurring
                    ? 'Monthly instalment'
                    : 'Amount deposited',
                prefixText: '₹ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amount,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 130,
            child: TextFormField(
              controller: _rate,
              decoration: const InputDecoration(
                labelText: 'Interest rate',
                suffixText: '%',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amount,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
      const _Gap(),
      _DateField(
        label: 'Start date',
        value: _startDate,
        required: true,
        onTap: () =>
            _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
      ),
      const _Gap(),
      _DateField(
        label: 'Maturity date',
        value: _maturityDate,
        required: true,
        onTap: () => _pickDate(
          initial:
              _maturityDate ??
              (_startDate == null ? null : addMonths(_startDate!, 12)),
          first: _startDate,
          onPicked: (d) => _maturityDate = d,
        ),
      ),
      if (_startDate != null) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final (label, months) in const [
              ('1 yr', 12),
              ('2 yr', 24),
              ('3 yr', 36),
              ('5 yr', 60),
              ('10 yr', 120),
            ])
              ActionChip(
                label: Text(label),
                onPressed: () => setState(
                  () => _maturityDate = addMonths(_startDate!, months),
                ),
              ),
          ],
        ),
      ],
      const _Gap(),
      DropdownButtonFormField<Compounding>(
        isExpanded: true,
        initialValue: _compounding,
        decoration: const InputDecoration(labelText: 'Interest compounded'),
        items: [
          for (final c in Compounding.values)
            DropdownMenuItem(value: c, child: Text(c.label)),
        ],
        onChanged: (v) => setState(() => _compounding = v ?? _compounding),
      ),
      if (!recurring) ...[
        const _Gap(),
        DropdownButtonFormField<Payout>(
          isExpanded: true,
          initialValue: _payout,
          decoration: const InputDecoration(labelText: 'Interest'),
          items: [
            for (final p in Payout.values)
              DropdownMenuItem(value: p, child: Text(p.label)),
          ],
          onChanged: (v) => setState(() => _payout = v ?? _payout),
        ),
      ],
      const _Gap(),
      Card(
        child: Column(
          children: [
            SwitchListTile(
              value: _tds,
              onChanged: (v) => setState(() => _tds = v),
              title: const Text('Bank deducts TDS on this'),
              subtitle: const Text(
                'Usually yes for bank FDs, RDs and post office deposits',
              ),
            ),
            if (_tds)
              SwitchListTile(
                value: _form15,
                onChanged: (v) => setState(() => _form15 = v),
                title: const Text('Form 15G / 15H submitted this year'),
              ),
          ],
        ),
      ),
      if (preview != null) ...[
        const _Gap(),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer
                .withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            preview,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onPrimaryContainer,
            ),
          ),
        ),
      ],
      const _Gap(),
    ];
  }

  /// Live "you'll get ₹X at maturity" line while filling the form.
  String? _previewDeposit() {
    final rate = parseAmount(_rate.text);
    final amount = parseAmount(
      type.isRecurringType ? _instalment.text : _principal.text,
    );
    if (rate == null ||
        amount == null ||
        _startDate == null ||
        _maturityDate == null) {
      return null;
    }
    final draft = Investment(
      id: '',
      memberId: '',
      type: type,
      name: '',
      startDate: _startDate,
      maturityDate: _maturityDate,
      ratePct: rate,
      principal: type.isRecurringType ? null : amount,
      monthlyInstalment: type.isRecurringType ? amount : null,
      compounding: _compounding,
      payout: type.isRecurringType ? Payout.cumulative : _payout,
    );
    final value = DepositMath.maturityValue(draft) ?? 0;
    final invested = DepositMath.investedOn(draft, _maturityDate!);
    final interest = DepositMath.interestEarnedUntil(draft, _maturityDate!);
    if (!type.isRecurringType && _payout != Payout.cumulative) {
      return 'About ${formatInr(interest)} interest in total, paid out '
          '${_payout.label.replaceFirst('Paid out ', '')}. ${formatInr(value)} back at maturity.';
    }
    return 'About ${formatInr(value)} at maturity: ${formatInr(invested)} put in + '
        '${formatInr(interest)} interest.';
  }

  bool get _isPlot =>
      _propertyKind == 'Plot' || _propertyKind == 'Agricultural land';

  Map<String, Object?> _propertyValues() {
    final area = parseAmount(_area.text);
    final pr = parseAmount(_purchaseRate.text);
    final cr = parseAmount(_currentRate.text);
    final paid = parseAmount(_investedTotal.text);
    final value = parseAmount(_balance.text);
    return {
      'location': _location.text.trim(),
      'propertyKind': _propertyKind,
      'area': area,
      'purchaseRate': _isPlot ? pr : null,
      'currentRate': _isPlot ? cr : null,
      // A plot's price and value follow from its area and rates unless typed.
      'investedAmount':
          paid ?? (_isPlot && area != null && pr != null ? area * pr : null),
      'currentValue': _isPlot && area != null && cr != null ? area * cr : value,
    };
  }

  List<Widget> _propertyFields() {
    final t = Theme.of(context).textTheme;
    final area = parseAmount(_area.text);
    final pr = parseAmount(_purchaseRate.text);
    final cr = parseAmount(_currentRate.text);
    return [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final k in const [
            'Flat',
            'House',
            'Plot',
            'Commercial',
            'Agricultural land',
          ])
            ChoiceChip(
              label: Text(k),
              selected: _propertyKind == k,
              onSelected: (_) => setState(() => _propertyKind = k),
            ),
        ],
      ),
      const _Gap(),
      TextFormField(
        controller: _location,
        decoration: const InputDecoration(
          labelText: 'Location / place',
          hintText: 'e.g. Vijayanagar, Mysuru',
        ),
        textCapitalization: TextCapitalization.words,
      ),
      const _Gap(),
      _DateField(
        label: 'Purchase date',
        value: _startDate,
        onTap: () =>
            _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
      ),
      const _Gap(),
      TextFormField(
        controller: _area,
        decoration: InputDecoration(
          labelText: _isPlot ? 'Area' : 'Area (optional)',
          suffixText: 'sq ft',
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (v) => _amount(v, required: _isPlot),
        onChanged: (_) => setState(() {}),
      ),
      const _Gap(),
      if (_isPlot) ...[
        TextFormField(
          controller: _purchaseRate,
          decoration: const InputDecoration(
            labelText: 'Purchased rate per sq ft',
            prefixText: '₹ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: _amount,
          onChanged: (_) => setState(() {}),
        ),
        const _Gap(),
        TextFormField(
          controller: _currentRate,
          decoration: const InputDecoration(
            labelText: 'Current rate per sq ft',
            prefixText: '₹ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: _amount,
          onChanged: (_) => setState(() {}),
        ),
        if (area != null && pr != null && cr != null) ...[
          const SizedBox(height: 6),
          Text(
            'Bought for ${formatInr(area * pr)} · worth ${formatInr(area * cr)} today',
            style: t.bodyMedium,
          ),
        ],
        const _Gap(),
        _moneyField(
          _investedTotal,
          'Total paid (optional)',
          required: false,
          helper:
              'Include registration and stamp duty if you want them counted',
        ),
      ] else
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _moneyField(_investedTotal, 'Bought for')),
            const SizedBox(width: 12),
            Expanded(child: _moneyField(_balance, 'Value today')),
          ],
        ),
      const _Gap(),
    ];
  }

  /// Existing entries, plus an opening entry when this is the first time
  /// and an opening amount was given.
  List<LedgerEntry> _entriesWithOpening() {
    final existing = widget.existing?.entries ?? const <LedgerEntry>[];
    if (existing.isNotEmpty) return existing;
    final opening = parseAmount(
      type == AssetType.insurance ? _investedTotal.text : _balance.text,
    );
    if (opening == null || opening <= 0) return const [];
    return [
      LedgerEntry(
        id: 'e${DateTime.now().microsecondsSinceEpoch}',
        date: type == AssetType.insurance
            ? (_startDate ?? _openingDate)
            : _openingDate,
        kind: type == AssetType.insurance
            ? EntryKind.premium
            : EntryKind.deposit,
        amount: opening,
        note: switch (type) {
          AssetType.insurance => 'Premiums paid before',
          AssetType.other => 'Cash in hand',
          _ => 'Opening balance',
        },
      ),
    ];
  }

  /// PPF, EPF, insurance and "Others" keep dated entries (the Passbook on
  /// the holding's page); the form only sets them up.
  List<Widget> _passbookFields() {
    final t = Theme.of(context).textTheme;
    final hasEntries = widget.existing?.entries.isNotEmpty ?? false;
    final interest = type == AssetType.ppf || type == AssetType.epf;
    return [
      if (interest) ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: _rate,
                decoration: const InputDecoration(
                  labelText: 'Interest rate',
                  suffixText: '% a year',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _amount,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<Compounding>(
                isExpanded: true,
                initialValue: _compounding == Compounding.simple
                    ? Compounding.yearly
                    : _compounding,
                decoration: const InputDecoration(
                  labelText: 'Interest credited',
                ),
                items: [
                  for (final c in const [
                    Compounding.monthly,
                    Compounding.quarterly,
                    Compounding.halfYearly,
                    Compounding.yearly,
                  ])
                    DropdownMenuItem(value: c, child: Text(c.label)),
                ],
                onChanged: (v) =>
                    setState(() => _compounding = v ?? _compounding),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          type == AssetType.ppf
              ? 'PPF: interest on the lowest balance from the 5th of each month, credited '
                    'yearly on 31 March (pick another frequency to compare). Rate changes can '
                    'be added in the Passbook.'
              : 'EPF: interest on each month\'s opening balance, credited yearly. Rate changes '
                    'can be added in the Passbook.',
          style: t.bodySmall,
        ),
        const _Gap(),
      ],
      if (type == AssetType.insurance) ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _moneyField(_instalment, 'Premium', required: false),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _moneyField(_sumAssured, 'Sum assured', required: false),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final f in Payout.pensionChoices)
              ChoiceChip(
                label: Text(f.frequency),
                selected: _payout == f,
                onSelected: (_) => setState(() => _payout = f),
              ),
          ],
        ),
        const _Gap(),
        _moneyField(
          _balance,
          'Value today (optional)',
          required: false,
          helper: 'Surrender / fund value from the insurer',
        ),
        const _Gap(),
      ],
      if (!hasEntries) ...[
        _moneyField(
          type == AssetType.insurance ? _investedTotal : _balance,
          switch (type) {
            AssetType.insurance => 'Premiums paid so far (optional)',
            AssetType.other => 'Cash in hand now (optional)',
            _ => 'Balance today (optional)',
          },
          required: false,
        ),
        if (type != AssetType.insurance) ...[
          const _Gap(),
          _DateField(
            label: 'Balance as on',
            value: _openingDate,
            onTap: () => _pickDate(
              initial: _openingDate,
              onPicked: (d) => _openingDate = d,
            ),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          'This starts the Passbook. Then add each deposit, withdrawal, premium or sum '
          'lent with its date on the holding\'s page.',
          style: t.bodySmall,
        ),
      ] else
        Text(
          'Entries and balances are kept in the Passbook on the holding\'s page.',
          style: t.bodySmall,
        ),
      const _Gap(),
      if (type != AssetType.other)
        _DateField(
          label: type == AssetType.insurance
              ? 'Policy start (optional)'
              : 'Opened on (optional)',
          value: _startDate,
          onTap: () =>
              _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
        ),
      if (type == AssetType.ppf || type == AssetType.insurance) ...[
        const _Gap(),
        _DateField(
          label: 'Matures on (optional)',
          value: _maturityDate,
          onTap: () => _pickDate(
            initial: _maturityDate,
            onPicked: (d) => _maturityDate = d,
          ),
        ),
      ],
      const _Gap(),
    ];
  }

  List<Widget> _balanceFields() {
    final showRate =
        type == AssetType.ppf || type == AssetType.epf || type == AssetType.nps;
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: _investedTotal,
              decoration: InputDecoration(
                labelText: type == AssetType.insurance
                    ? 'Premiums paid'
                    : 'Total put in',
                prefixText: '₹ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amount,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: _balance,
              decoration: InputDecoration(
                labelText: type == AssetType.insurance
                    ? 'Value today'
                    : 'Balance today',
                prefixText: '₹ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) => _amount(v, required: false),
            ),
          ),
        ],
      ),
      if (showRate) ...[
        const _Gap(),
        TextFormField(
          controller: _rate,
          decoration: InputDecoration(
            labelText: type == AssetType.nps
                ? 'Expected growth (optional)'
                : 'Interest rate',
            suffixText: '%',
            helperText: type == AssetType.ppf
                ? 'PPF rate is set by the government each quarter'
                : null,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (v) => _amount(v, required: false),
        ),
      ],
      const _Gap(),
      _DateField(
        label: 'Opened on (optional)',
        value: _startDate,
        onTap: () =>
            _pickDate(initial: _startDate, onPicked: (d) => _startDate = d),
      ),
      if (type == AssetType.ppf || type == AssetType.insurance) ...[
        const _Gap(),
        _DateField(
          label: 'Matures on (optional)',
          value: _maturityDate,
          onTap: () => _pickDate(
            initial: _maturityDate,
            onPicked: (d) => _maturityDate = d,
          ),
        ),
      ],
      const _Gap(),
    ];
  }
}

extension on AssetType {
  bool get isRecurringType => this == AssetType.recurringDeposit;
}

class _Gap extends StatelessWidget {
  const _Gap();

  @override
  Widget build(BuildContext context) => const SizedBox(height: 14);
}

/// A tappable read-only field that opens a date picker.
class _DateField extends FormField<DateTime> {
  _DateField({
    required String label,
    required DateTime? value,
    required VoidCallback onTap,
    bool required = false,
  }) : super(
         initialValue: value,
         validator: (_) => required && value == null ? 'Required' : null,
         builder: (state) {
           final context = state.context;
           return InkWell(
             onTap: onTap,
             borderRadius: BorderRadius.circular(14),
             child: InputDecorator(
               decoration: InputDecoration(
                 labelText: label,
                 errorText: state.errorText,
                 suffixIcon: const Icon(
                   Icons.calendar_today_outlined,
                   size: 20,
                 ),
               ),
               isEmpty: value == null,
               child: Text(
                 value == null ? '' : formatDate(value),
                 style: Theme.of(context).textTheme.bodyLarge
                     ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
               ),
             ),
           );
         },
       );
}
