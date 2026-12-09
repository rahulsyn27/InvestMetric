// Works around a Syncfusion text-extraction bug (35.2.x) that makes real AIS
// PDFs from the income tax portal unreadable.
//
// A font's ToUnicode map may give one code several characters, written as a
// hex string with spaces: `<0066 0069>` for the "fi" ligature. Spaces inside
// a hex string are allowed by the PDF spec, but Syncfusion reads the string
// four characters at a time and throws a RangeError on the space, so every
// page fails. We remove the spaces from those strings before extracting text.
//
// This reaches into Syncfusion's internal classes; re-check it when upgrading.
// ignore_for_file: implementation_imports
import 'dart:convert';

import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:syncfusion_flutter_pdf/src/pdf/interfaces/pdf_interface.dart';
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/io/pdf_cross_table.dart';
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/pages/pdf_page.dart';
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_dictionary.dart';
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_stream.dart';

final _spacedHex = RegExp(r'<([0-9A-Fa-f]*\s[0-9A-Fa-f\s]*)>');
final _space = RegExp(r'\s');

/// Removes whitespace inside the hex strings of a ToUnicode CMap.
String fixCmapText(String cmap) => cmap.replaceAllMapped(
  _spacedHex,
  (m) => '<${m[1]!.replaceAll(_space, '')}>',
);

/// Rewrites, in memory, every ToUnicode map in [doc] that has spaced hex
/// strings. Never throws: a map it can't fix is left as it was.
void repairToUnicodeMaps(PdfDocument doc) {
  final seen = Set<Object>.identity();

  void fixFont(IPdfPrimitive? ref) {
    final font = PdfCrossTable.dereference(ref);
    if (font is! PdfDictionary || !seen.add(font)) return;
    final map = PdfCrossTable.dereference(font['ToUnicode']);
    if (map is! PdfStream || !seen.add(map)) return;
    try {
      map.decompress();
      final data = map.dataStream;
      if (data == null) return;
      final text = latin1.decode(data);
      final fixed = fixCmapText(text);
      if (fixed != text) map.data = latin1.encode(fixed);
    } catch (_) {
      // Leave it: extraction reports the page as unreadable.
    }
  }

  void fixResources(IPdfPrimitive? ref, int depth) {
    final res = PdfCrossTable.dereference(ref);
    if (res is! PdfDictionary || depth > 4 || !seen.add(res)) return;
    final fonts = PdfCrossTable.dereference(res['Font']);
    if (fonts is PdfDictionary) fonts.items?.values.forEach(fixFont);
    // Text inside form XObjects has its own resources.
    final xobjects = PdfCrossTable.dereference(res['XObject']);
    if (xobjects is PdfDictionary) {
      for (final x in xobjects.items?.values ?? const <IPdfPrimitive?>[]) {
        final form = PdfCrossTable.dereference(x);
        if (form is PdfDictionary) fixResources(form['Resources'], depth + 1);
      }
    }
  }

  try {
    for (var i = 0; i < doc.pages.count; i++) {
      var node = PdfPageHelper.getHelper(doc.pages[i]).dictionary;
      // Resources can be inherited from the page tree.
      for (var up = 0; node != null && up < 8; up++) {
        fixResources(node['Resources'], 0);
        final parent = PdfCrossTable.dereference(node['Parent']);
        node = parent is PdfDictionary ? parent : null;
      }
    }
  } catch (_) {
    // Best effort only.
  }
}
