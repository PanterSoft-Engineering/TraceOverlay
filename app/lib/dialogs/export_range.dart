import 'package:flutter/material.dart';

import '../l10n.dart';
import '../video.dart' show formatTime;

/// Picks the part of the video to export. Returns (start, end) in seconds.
///
/// Starts from [start]/[end] (the timeline's In/Out points). Dragging a handle
/// calls [onPreview] with that time so the preview behind the dialog -- kept
/// visible by the light barrier and bottom placement -- shows the frame.
/// Timeline [markers] can be picked as start or end.
Future<(double, double)?> showExportRangeDialog(
  BuildContext context, {
  required double duration,
  required double position,
  double start = 0,
  double? end,
  List<double> markers = const [],
  ValueChanged<double>? onPreview,
}) {
  var range = RangeValues(
    start.clamp(0, duration),
    (end ?? duration).clamp(0, duration),
  );
  if (range.start >= range.end) range = RangeValues(0, duration);
  String t(double s) => formatTime(Duration(microseconds: (s * 1e6).round()));
  return showDialog<(double, double)>(
    context: context,
    barrierColor: Colors.black12,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        alignment: Alignment.bottomCenter,
        title: Text(tr('Exportbereich', 'Export range')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RangeSlider(
                values: range,
                max: duration,
                onChanged: (r) {
                  if (r.start != range.start) onPreview?.call(r.start);
                  if (r.end != range.end) onPreview?.call(r.end);
                  setState(() => range = r);
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Start ${t(range.start)}'),
                  Text(tr('Länge ${t(range.end - range.start)}',
                      'Length ${t(range.end - range.start)}')),
                  Text(tr('Ende ${t(range.end)}', 'End ${t(range.end)}')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: position < range.end
                        ? () => setState(
                            () => range = RangeValues(position, range.end),
                          )
                        : null,
                    child: const Text('Start = Position'),
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => range = RangeValues(0, duration)),
                    child: Text(tr('Ganzes Video', 'Whole video')),
                  ),
                  TextButton(
                    onPressed: position > range.start
                        ? () => setState(
                            () => range = RangeValues(range.start, position),
                          )
                        : null,
                    child: Text(tr('Ende = Position', 'End = Position')),
                  ),
                ],
              ),
              if (markers.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    PopupMenuButton<double>(
                      tooltip: '',
                      onSelected: (m) {
                        onPreview?.call(m);
                        setState(() => range = RangeValues(m, range.end));
                      },
                      itemBuilder: (_) => [
                        for (final m in markers)
                          PopupMenuItem(
                            value: m,
                            enabled: m < range.end,
                            child: Text(t(m)),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: const Text('Start = Marker ▾'),
                      ),
                    ),
                    PopupMenuButton<double>(
                      tooltip: '',
                      onSelected: (m) {
                        onPreview?.call(m);
                        setState(() => range = RangeValues(range.start, m));
                      },
                      itemBuilder: (_) => [
                        for (final m in markers)
                          PopupMenuItem(
                            value: m,
                            enabled: m > range.start,
                            child: Text(t(m)),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(tr('Ende = Marker ▾', 'End = Marker ▾')),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: range.end > range.start
                ? () => Navigator.pop(context, (range.start, range.end))
                : null,
            child: Text(tr('Weiter', 'Continue')),
          ),
        ],
      ),
    ),
  );
}
