import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'widgets/common.dart';

/// Opens the phone's share sheet with a file made on the phone (CSV, PDF):
/// save it to Files / Drive, email it to a CA, and so on.
Future<void> shareFile(
  BuildContext context, {
  required String name,
  required String mimeType,
  Uint8List? bytes,
  String? text,
}) async {
  final data = bytes ?? Uint8List.fromList(utf8.encode(text ?? ''));
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(data, mimeType: mimeType, name: name)],
        fileNameOverrides: [name],
        subject: name,
      ),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Couldn\'t share the file: $e');
  }
}

/// Shares several text files at once (e.g. holdings + transactions CSV).
Future<void> shareTextFiles(
  BuildContext context,
  List<(String name, String mimeType, String text)> files,
) async {
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          for (final (name, mime, text) in files)
            XFile.fromData(
              Uint8List.fromList(utf8.encode(text)),
              mimeType: mime,
              name: name,
            ),
        ],
        fileNameOverrides: [for (final f in files) f.$1],
      ),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Couldn\'t share the files: $e');
  }
}
