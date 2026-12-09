# InvestMetric roadmap: every feature from the "What It Needs" doc

This maps each feature in the planning doc
([Investment Tracker App: What It Needs](https://claude.ai/artifact/StcxqVe24TCSNpzKG9Gzd1)) onto
InvestMetric, and gives the order to build them in.

The app's ground rules still apply (see `HANDOFF.md` §2):
- free to run, with no paid APIs and no server
- Android first, with Firebase
- one login manages the whole family

So every feature gets the **free, on-phone version** where one exists. For example, a file import
stands in for a live broker connection. The features that can't be done free are listed at the
end, with what each would take.

**Status key**

| Status | Meaning |
|---|---|
| ✅ | Done |
| 🟡 | Partly done |
| 1–6 | Build batch |
| ⛔ | Needs money, a server or a licence |
| ❓ | Needs a sample file from you |

---

## Done so far

| Feature | Status |
|---|---|
| Family profiles, all-family and per-member views | ✅ |
| FDs, RDs, post office schemes and bonds, with interest maths | ✅ |
| Mutual funds with free AMFI NAV refresh; stocks and gold with manual prices | ✅ |
| PPF, EPF, NPS, property, insurance balances | ✅ |
| Interest and TDS per bank, 15G/15H tracking | ✅ |
| AIS PDF import, and app-vs-AIS interest check | ✅ |
| **Form 26AS / Form 168 import** (PDF or TRACES text), with the same checks | ✅ |
| **Tax estimate**: new regime, rebate, cess, TDS/TCS/tax paid, refund or tax due | ✅ (not counted yet: capital gains, deductions, surcharge) |
| **Pension / annuity** (LIC, SBI Life, ICICI Pru…): rate typed in, 4 payout frequencies, returns by frequency | ✅ |
| **Trading accounts** (Motilal Oswal first), with holdings linked to them | ✅ (entered by hand) |
| Returns by period (1M … all time), snapshots | ✅ |
| **Batch 1 imports**: MF CAS, demat CAS, broker / Excel files, duplicate check, undo, "cost unknown" | ✅ |
| Calendar: maturities, SIPs, RD instalments, payouts, tax dates | ✅ |
| Dark/light themes, offline use | ✅ |

---

## Batch 1: get holdings in with less typing (✅ done, Dec 2026)

| Feature (doc section) | Status | Notes |
|---|---|---|
| Mutual fund CAS import (CAMS + KFintech PDF): every folio and transaction | ✅ | Transactions stored for batch 2 |
| Depository CAS (NSDL / CDSL): demat holdings, SGBs, bonds, REITs | ✅ | Bonds and REITs come in as shares for now |
| "Cost unknown" holdings: badge, left out of gains until filled in | ✅ | |
| Motilal Oswal holdings file import | ✅ | Generic column mapping, remembered per layout. A real MO file is still worth testing |
| Broker tradebook (every trade, for exact cost and F&O) | 2 | Needs a sample file |
| Excel/CSV import of the old spreadsheet | ✅ | CSV and .xlsx (not old .xls) |
| One-tap undo of any import | ✅ | Import history on the import screen |
| Duplicate check across sources | ✅ | ISIN + folio/account, AMFI code, name |

## Batch 2: a real transaction ledger (✅ built, Dec 2026)

| Feature | Status | Notes |
|---|---|---|
| Store transactions and work holdings out from them (buy, sell, SIP, switch, dividend, bonus, split…) | 2 | Today a holding is one record; this is the big model change |
| FIFO tax lots, average cost | 2 | |
| XIRR per holding, per member, whole family | 2 | Needs dated transactions |
| Gifts, inheritance, transfers between demats (not sales) | 2 | |
| Corporate actions: bonus, split, merger, demerger, buyback (with the 2026 rule), rights | 2 | Entered or confirmed by the user; no free clean feed |
| MF scheme mergers and side pockets | 2 | |
| Dividend and interest income report by month | 2 | |
| Benchmark comparison (Nifty 50 TRI) | 2 | Free index files from Nifty Indices |

## Batch 3: capital gains and tax depth (✅ built, Dec 2026)

| Feature | Status | Notes |
|---|---|---|
| Realised gains per tax year: STCG/LTCG by asset, grandfathering (31 Jan 2018) | 3 | |
| Debt funds bought after April 2023 at slab rate; MLDs always short-term | 3 | |
| SGB tax-free only for original subscribers held to maturity | 3 | Purchase channel on each lot |
| ₹1.25 lakh LTCG harvesting, avoiding exit loads and ELSS lock-ins | 3 | |
| Tax-loss harvesting suggestions | 3 | |
| Losses carried forward (8 years), crypto losses not set off | 3 | |
| Capital gains added to the tax estimate | 3 | Extends the estimate built now |
| Advance tax planner: amount due by 15 Jun / Sep / Dec / Mar | 🟡3 | The estimate already warns when it's needed |
| AIS vs 26AS TDS check, per deductor | 3 | Both are imported already |
| ITR Schedule CG / 112A export; Schedule FA for foreign assets | 3 | CSV/Excel to hand to a CA |
| Old regime option in the estimate | 3 | |

## Batch 4: more asset types (✅ built, Dec 2026)

| Feature | Status | Notes |
|---|---|---|
| Loans (home, car, personal) for net worth | 4 | |
| SIF (Specialised Investment Funds) | 4 | ₹10 lakh PAN-level minimum, notice period |
| US / foreign stocks, RSUs and ESOPs, with USD/INR | 4 | Free FX via ECB/Frankfurter; prices typed or a free API key you add |
| Indian unlisted ESOPs (vesting, strike, FMV at exercise) | 4 | |
| GIFT City and overseas funds; LRS TCS tracking | 4 | |
| Crypto (prices from CoinGecko's free API) | 4 | |
| REIT / InvIT (with capital-return payouts) | 4 | Prices typed, or from the depository CAS |
| F&O and intraday P&L (business income) | 4 | From the broker tradebook import |
| Gratuity estimate, superannuation, NPS Vatsalya, UPS | 4 | |
| P2P, chit funds, jeweller gold schemes, co-op deposits | 4 | |
| Term life and health insurance (cover, not value) | 4 | |
| Physical gold by weight and purity | 4 | Rate typed (IBJA has no free API) |
| Pledged / lien-marked units, separate from free units | 4 | |

## Batch 5: planning and insight (✅ built, Dec 2026)

| Feature | Status | Notes |
|---|---|---|
| Goals linked to holdings, on-track check | 5 | |
| Target allocation and rebalancing alerts | 5 | Shown as information, not advice (SEBI rules) |
| Net worth history chart | 🟡5 | Snapshots already saved |
| Breakdown by person, broker, goal and "money I can get in 7 days" | 🟡5 | By person: done. By broker: trading accounts now make it possible |
| After-tax net worth; inflation-adjusted returns | 5 | |
| Cash-flow calendar: money in vs out by month | 🟡5 | Payouts and SIPs are already in the calendar |
| Risk: drawdown, volatility, concentration by stock/issuer/AMC | 5 | |
| What-if tools: market fall, prepay loan vs SIP, retirement projection | 5 | |
| Direct vs regular plan check and the commission lost | 5 | AMFI file has both plans |
| Fund overlap and look-through | ⛔/5 | Needs each AMC's monthly Excel; possible later, heavy on the phone |

## Batch 6: family, safety and everyday polish (✅ built, Dec 2026)

| Feature | Status | Notes |
|---|---|---|
| Phone notifications (maturities, SIPs, premiums, tax dates) | 6 | `flutter_local_notifications` |
| Nominees with % split and a nominee health check | 6 | |
| "In case of emergency" asset map (printable PDF) | 6 | |
| Read-only sharing with spouse or CA | 6 | Firestore rules change |
| Privacy mode (hide ₹ amounts) | 6 | |
| Notes journal per holding | 6 | |
| PDF statement and Excel export of everything | 6 | |
| Full data export and account deletion (DPDP Act) | 6 | |
| App lock with fingerprint | 6 | |
| Stale-data warnings ("EPF last updated 7 months ago") | 6 | |
| iPhone build | 6 | |

---

## Needs money, a server or a licence (⛔)

These conflict with "free, no server". Each says what it would take, so you can decide later.

| Feature | What it needs |
|---|---|
| Live broker sync (Motilal Oswal, Zerodha Kite, Upstox, Dhan APIs) | A server for the login redirect, a daily re-login, and ₹500/month for Kite. **Free alternative:** batch 1 file import. |
| Account Aggregator (bank FDs, demat, NPS by consent) | A regulated licence (RBI/SEBI/IRDAI/PFRDA), or a paid partner. **Free alternative:** the CAS and 26AS/AIS imports. |
| MFCentral in-app CAS fetch | An agreement with CAMS/KFintech. Third-party access was tightened in 2025. |
| Reading Gmail for statements | Google's paid yearly security assessment. **Free alternative:** share the PDF to the app. |
| Live intraday prices; showing exchange prices commercially | An exchange data licence or a paid vendor. |
| Automatic daily price job for all users | A server or Cloud Functions (Firebase Blaze plan, paid). Today prices refresh on the phone when asked. |
| Advice ("buy this", "switch fund A to B") | SEBI RA/RIA registration. The app stays with information only. |

---

## Status after batches 2–6 (Dec 2026)

Built: everything in batches 2–6 above, except these, which are **not done**:

| Not done | Why |
|---|---|
| Holdings fully derived from transactions | Holdings still store units and cost; transactions are kept alongside them and update them. Fine for tracking, but editing an old transaction doesn't recompute the holding |
| Benchmark comparison (Nifty TRI) | Nifty Indices has no simple free file to fetch from the phone |
| Old tax regime in the estimate | Only the new (default) regime |
| Fund overlap / look-through | Needs each AMC's monthly portfolio Excel |
| Read-only sharing with spouse / CA | Needs multi-user Firestore rules and invites |
| iPhone build | Needs an iOS app added in the Firebase console first |
| Release build for the Play Store | Needs your own release key (see HANDOFF §5) |
