import 'package:flutter/material.dart';

import '../l10n.dart';
import '../model.dart';

/// Processing code in a file runs with the user's rights, so a file from
/// elsewhere must not run it unasked. False: the user cancelled the load.
/// Declining the code strips it from [widgets] and loads the rest.
Future<bool> allowCode(
  BuildContext context,
  List<WidgetSpec> widgets,
  String file,
) async {
  final n = widgets.where((w) => w.hasCode).length;
  if (n == 0 || !context.mounted) return n == 0;
  final choice = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(tr('Datei enthält Code', 'File contains code')),
      content: Text(
        tr(
          '$file enthält Python-Code in $n Widgets. Er läuft mit deinen '
              'Rechten auf diesem Rechner. Nur ausführen, wenn du der '
              'Quelle vertraust.',
          '$file contains Python code in $n widgets. It runs with your '
              'rights on this computer. Only run it if you trust the source.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Abbrechen', 'Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'drop'),
          child: Text(tr('Ohne Code laden', 'Load without code')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, 'run'),
          child: Text(tr('Code ausführen', 'Run code')),
        ),
      ],
    ),
  );
  if (choice == null) return false;
  if (choice == 'drop') {
    for (final w in widgets) {
      w.dropCode();
    }
  }
  return true;
}
