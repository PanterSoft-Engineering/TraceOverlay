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
      title: Text(tr('File contains code')),
      content: Text(
        tr('{file} contains Python code in {n} widgets. It runs with your rights on this computer. Only run it if you trust the source.', {'file': file, 'n': n}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'drop'),
          child: Text(tr('Load without code')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, 'run'),
          child: Text(tr('Run code')),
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
