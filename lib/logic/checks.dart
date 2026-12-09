import '../core/dates.dart';
import '../core/money.dart';
import '../models/ais.dart';
import '../models/investment.dart';
import '../models/txn.dart';
import 'ais_match.dart';
import 'holding_actions.dart';
import 'ledger.dart';

enum CheckLevel {
  /// A number is probably wrong.
  problem,

  /// Worth a look (old prices, missing information).
  review,
}

/// One thing that doesn't add up, or may be out of date.
class Check {
  const Check(this.level, this.title, this.detail, {this.investment});

  final CheckLevel level;
  final String title;
  final String detail;
  final Investment? investment;
}

/// Where a holding's main number comes from, in a few words
/// ("Price from AMFI · 31 Oct", "From 24 passbook entries"…).
String valueSource(Investment inv) {
  if (usesLedger(inv)) {
    final n = inv.entries.where((e) => e.kind.sign != 0).length;
    return 'Worked out from $n dated ${n == 1 ? 'entry' : 'entries'}';
  }
  switch (inv.type.kind) {
    case ValuationKind.deposit:
      return 'Worked out from the amount, rate and dates';
    case ValuationKind.market:
      final d = inv.priceDate;
      final src = inv.priceSource.isEmpty
          ? 'Price'
          : 'Price from ${inv.priceSource}';
      if (inv.currentPrice == null) return 'No current price yet';
      return d == null ? src : '$src · ${formatDate(d)}';
    case ValuationKind.balance:
      if (inv.type == AssetType.gratuity) {
        return 'Worked out from salary and service';
      }
      if (inv.type.isProtection) return 'Cover amount you entered';
      final d = inv.priceDate;
      return d == null
          ? 'Typed by you'
          : 'Typed by you · updated ${formatDate(d)}';
  }
}

/// Everything that doesn't add up or may be out of date.
List<Check> runChecks({
  required List<Investment> investments,
  required List<Txn> txns,
  required List<AisStatement> statements,
  required DateTime today,
}) {
  final out = <Check>[];
  final byInv = <String, List<Txn>>{};
  for (final t in txns) {
    byInv.putIfAbsent(t.investmentId, () => []).add(t);
  }

  for (final inv in investments.where((i) => !i.isClosed)) {
    final mine = byInv[inv.id] ?? const <Txn>[];

    if (inv.type.kind == ValuationKind.market) {
      // Transactions vs the holding's units.
      final p = positionFromTransactions(inv, mine);
      final held = inv.units ?? 0;
      if (p != null && (p.$1 - held).abs() >= 0.001) {
        out.add(
          Check(
            p.$1 > held ? CheckLevel.problem : CheckLevel.review,
            '${inv.name}: units don\'t match the transactions',
            'The transactions add up to ${_u(p.$1)} units but the holding has ${_u(held)}. '
                '${p.$1 < held ? 'Some purchases may be missing (e.g. the statement starts mid-way).' : 'A sale may be missing, or a purchase was entered twice.'}',
            investment: inv,
          ),
        );
      }
      if (inv.costUnknown) {
        out.add(
          Check(
            CheckLevel.review,
            '${inv.name}: purchase cost unknown',
            'Gains and returns leave it out until the amount invested is added.',
            investment: inv,
          ),
        );
      }
      if (inv.currentPrice == null && held > 0) {
        out.add(
          Check(
            CheckLevel.problem,
            '${inv.name}: no current price',
            'Its value is shown at cost. Add today\'s price.',
            investment: inv,
          ),
        );
      } else if (inv.priceDate != null) {
        final age = daysBetween(inv.priceDate!, today);
        final limit = inv.type.usesAmfi ? 7 : 30;
        if (age > limit) {
          out.add(
            Check(
              CheckLevel.review,
              '${inv.name}: price is $age days old',
              inv.type.usesAmfi || inv.type == AssetType.crypto
                  ? 'Tap refresh on Holdings for today\'s price.'
                  : 'Update the price on the holding\'s page.',
              investment: inv,
            ),
          );
        }
      }
      if (inv.isForeign && (inv.fxRate ?? 0) <= 0) {
        out.add(
          Check(
            CheckLevel.problem,
            '${inv.name}: no exchange rate',
            'Its rupee value can\'t be worked out. Edit it and fetch today\'s rate.',
            investment: inv,
          ),
        );
      }
    }

    // Passbook balances the user entered vs the app's working.
    if (earnsLedgerInterest(inv.type) && inv.entries.isNotEmpty) {
      for (final (e, app, diff) in savingsLedger(inv, today).checks) {
        if (diff.abs() >= 1) {
          out.add(
            Check(
              CheckLevel.problem,
              '${inv.name}: differs from the passbook on ${formatDate(e.date)}',
              'Passbook ${formatInr(e.amount)}, app ${formatInr(app)}. Add any missing deposit '
                  'or withdrawal, or the interest printed in the passbook.',
              investment: inv,
            ),
          );
        }
      }
    }
    if (inv.type == AssetType.other && inv.entries.isNotEmpty) {
      final c = cashLedger(inv, today);
      for (final e in c.outstanding.entries.where((e) => e.value < 0)) {
        out.add(
          Check(
            CheckLevel.problem,
            '${inv.name}: more received back from ${e.key} than lent',
            '${formatInr(-e.value)} more came back than was recorded as lent. An entry may be missing.',
            investment: inv,
          ),
        );
      }
      if (c.cash < 0) {
        out.add(
          Check(
            CheckLevel.problem,
            '${inv.name}: cash below zero',
            'More was taken out than was added. An entry may be missing.',
            investment: inv,
          ),
        );
      }
    }

    // Balances typed by hand go stale.
    if (inv.type.kind == ValuationKind.balance &&
        inv.type.isAsset &&
        !usesLedger(inv) &&
        inv.type != AssetType.gratuity &&
        inv.type != AssetType.tradingAccount) {
      final d = inv.priceDate;
      if (d != null && daysBetween(d, today) > 180) {
        out.add(
          Check(
            CheckLevel.review,
            '${inv.name}: balance last updated ${formatDate(d)}',
            earnsLedgerInterest(inv.type)
                ? 'Start its passbook so the balance updates itself.'
                : 'Update the balance on the holding\'s page.',
            investment: inv,
          ),
        );
      }
    }
  }

  // Interest the tax department has on record vs the app.
  for (final st in statements) {
    for (final c in compareInterest(
      statement: st,
      investments: investments,
      today: today,
    )) {
      if (c.check == InterestCheck.aisHigher ||
          c.check == InterestCheck.notInApp) {
        out.add(
          Check(
            CheckLevel.problem,
            '${c.payer}: ${st.label} shows more interest (${st.year.label})',
            '${st.label} ${formatInr(c.aisInterest)}, app ${formatInr(c.appInterest)}. '
                'A deposit may be missing in the app.',
          ),
        );
      } else if (c.check == InterestCheck.aisLower) {
        out.add(
          Check(
            CheckLevel.review,
            '${c.payer}: ${st.label} shows less interest (${st.year.label})',
            '${st.label} ${formatInr(c.aisInterest)}, app ${formatInr(c.appInterest)}. Check the '
                'rate, or the bank may not have reported yet.',
          ),
        );
      }
    }
  }
  out.sort((a, b) => a.level.index.compareTo(b.level.index));
  return out;
}

String _u(double u) =>
    u == u.roundToDouble() ? u.toStringAsFixed(0) : u.toStringAsFixed(3);
