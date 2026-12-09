import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../models/investment.dart';
import '../models/member.dart';
import 'valuation.dart';

/// "In case of emergency" asset map: for each family member, every
/// account, policy, loan and holding with where it is held, a reference and
/// the nominees, so the family knows what exists and whom to contact.
/// Optionally password-protected.
Uint8List buildEmergencyPdf({
  required List<Member> members,
  required List<Investment> investments,
  required DateTime today,
  String password = '',
}) {
  final doc = PdfDocument();
  final title = PdfStandardFont(
    PdfFontFamily.helvetica,
    16,
    style: PdfFontStyle.bold,
  );
  final head = PdfStandardFont(
    PdfFontFamily.helvetica,
    12,
    style: PdfFontStyle.bold,
  );
  final body = PdfStandardFont(PdfFontFamily.helvetica, 8);
  // The standard PDF fonts have no ₹ sign.
  // Privacy mode hides amounts on screen, not in this document.
  String money(double v) {
    final hidden = MoneyMask.hidden;
    MoneyMask.hidden = false;
    final s = formatInr(v).replaceAll('₹', 'Rs ');
    MoneyMask.hidden = hidden;
    return s;
  }

  var page = doc.pages.add();
  var y = 0.0;
  page.graphics.drawString(
    'Family asset map',
    title,
    bounds: const Rect.fromLTWH(0, 0, 500, 22),
  );
  y += 24;
  page.graphics.drawString(
    'Made with InvestMetric on ${formatDate(today)}. Keep it somewhere safe and tell '
    'your family where it is. Amounts are approximate; contact each institution to claim.',
    body,
    bounds: Rect.fromLTWH(0, y, page.getClientSize().width, 24),
  );
  y += 30;

  for (final m in members) {
    final mine =
        investments.where((i) => i.memberId == m.id && !i.isClosed).toList()
          ..sort((a, b) => a.type.index.compareTo(b.type.index));
    if (mine.isEmpty) continue;
    if (y > page.getClientSize().height - 80) {
      page = doc.pages.add();
      y = 0;
    }
    page.graphics.drawString(
      '${m.name}${m.relation.isEmpty ? '' : ' (${m.relation})'}',
      head,
      bounds: Rect.fromLTWH(0, y, 500, 16),
    );
    y += 18;
    final grid = PdfGrid();
    grid.columns.add(count: 6);
    grid.headers.add(1);
    final h = grid.headers[0];
    for (final (i, label) in [
      'Type',
      'Name',
      'Held with',
      'Reference',
      'Nominees',
      'Approx. value',
    ].indexed) {
      h.cells[i].value = label;
    }
    for (final inv in mine) {
      final r = grid.rows.add();
      r.cells[0].value = inv.type.label;
      r.cells[1].value = inv.name;
      r.cells[2].value = inv.institution;
      r.cells[3].value = [
        if (inv.reference.isNotEmpty) inv.reference,
        if (inv.dematId.isNotEmpty) 'Demat ••${inv.dematId}',
        if (inv.maturityDate != null) 'till ${formatDate(inv.maturityDate!)}',
      ].join(' · ');
      r.cells[4].value = inv.nominees.isEmpty
          ? 'NONE'
          : inv.nominees
                .map((n) => '${n.name} ${n.sharePct.toStringAsFixed(0)}%')
                .join(', ');
      r.cells[5].value = inv.type.isProtection
          ? 'Cover ${money(inv.sumAssured ?? 0)}'
          : inv.type.isLiability
          ? 'Owed ${money(valuationOf(inv, today).current)}'
          : money(valuationOf(inv, today).current);
    }
    grid.style = PdfGridStyle(
      font: body,
      cellPadding: PdfPaddings(left: 2, right: 2, top: 2, bottom: 2),
    );
    final res = grid.draw(
      page: page,
      bounds: Rect.fromLTWH(0, y, page.getClientSize().width, 0),
    );
    if (res != null) {
      page = res.page;
      y = res.bounds.bottom + 16;
    }
  }

  if (password.isNotEmpty) {
    doc.security.userPassword = password;
    doc.security.algorithm = PdfEncryptionAlgorithm.aesx256Bit;
  }
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}
