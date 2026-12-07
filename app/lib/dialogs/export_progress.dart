import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../export.dart';
import '../l10n.dart';

/// Modal progress for a running export, with a working cancel.
class ExportProgressDialog extends StatelessWidget {
  const ExportProgressDialog({
    super.key,
    required this.progress,
    required this.onCancel,
    required this.outputName,
  });

  final ValueListenable<ExportProgress?> progress;
  final VoidCallback onCancel;
  final String outputName;

  static String duration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return m > 0 ? '$m:$s min' : '${d.inSeconds} s';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Dismissing the dialog would leave FFmpeg running with nothing driving
      // it; cancelling is the only way out.
      canPop: false,
      child: AlertDialog(
        title: Text(tr('Video wird exportiert', 'Exporting video')),
        content: ValueListenableBuilder<ExportProgress?>(
          valueListenable: progress,
          builder: (context, p, _) => SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(outputName,
                  style: Theme.of(context).textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 16),
              LinearProgressIndicator(value: p?.fraction),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(p == null
                      ? tr('Vorbereiten…', 'Preparing…')
                      : tr('Bild ${p.frame} von ${p.total}',
                          'Frame ${p.frame} of ${p.total}')),
                  Text(p == null
                      ? ''
                      : '${(p.fraction * 100).toStringAsFixed(1)} %'),
                ],
              ),
              if (p?.remaining != null) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      tr('noch etwa ${duration(p!.remaining!)}',
                          'about ${duration(p.remaining!)} left'),
                      style: Theme.of(context).textTheme.labelSmall),
                ),
              ],
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: onCancel, child: Text(tr('Abbrechen', 'Cancel'))),
        ],
      ),
    );
  }
}
