import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../bridge.dart';
import '../app_icons.dart';
import '../l10n.dart';
import '../model.dart';

/// Import/export of widget layouts, matching the PyQt build's JSON so files
/// move between the two apps.
///
/// Version "1.0", `widget_configs` + `widget_positions`, is what
/// `MainWindow._create_export_data` writes; changing either key breaks files
/// already on disk.
class WidgetTransfer {
  static const version = '1.0';

  static Map<String, dynamic> exportData(List<WidgetSpec> widgets) => {
        'widget_configs': [for (final w in widgets) w.toConfig()],
        'widget_positions': {
          for (final w in widgets) w.id: [w.rx, w.ry]
        },
        'export_version': version,
        'export_timestamp': DateTime.now().toIso8601String(),
        'widget_count': widgets.length,
      };

  static Future<void> write(String path, List<WidgetSpec> widgets) =>
      File(path).writeAsString(
          const JsonEncoder.withIndent('  ').convert(exportData(widgets)));

  /// Reads an exported layout. Unknown or malformed entries are skipped rather
  /// than aborting: a partial import beats losing the whole file to one bad
  /// widget.
  static ({List<WidgetSpec> widgets, int skipped}) parse(
      String json, Set<String> knownTypes, String Function(String) uniqueId) {
    final data = jsonDecode(json);
    if (data is! Map) return (widgets: <WidgetSpec>[], skipped: 0);
    final positions = data['widget_positions'];
    final out = <WidgetSpec>[];
    var skipped = 0;
    for (final raw in (data['widget_configs'] as List? ?? const [])) {
      if (raw is! Map ||
          raw['widget_type'] is! String ||
          !knownTypes.contains(raw['widget_type'])) {
        skipped++;
        continue;
      }
      final originalId = '${raw['widget_id'] ?? 'widget'}';
      final spec = WidgetSpec.fromConfig({
        ...raw.cast<String, dynamic>(),
        'widget_id': uniqueId(originalId),
        'parameters': raw['parameters'] ?? {},
      });
      final p = positions is Map ? positions[originalId] : null;
      if (p is List && p.length == 2 && p[0] is num && p[1] is num) {
        spec.rx = (p[0] as num).toDouble().clamp(0.0, 1.0);
        spec.ry = (p[1] as num).toDouble().clamp(0.0, 1.0);
      }
      out.add(spec);
    }
    return (widgets: out, skipped: skipped);
  }
}

/// Preset chooser, mirroring the PyQt `load_widget_preset` flow: pick one, see
/// how many widgets and how many signals still need assigning, then confirm.
class PresetDialog extends StatelessWidget {
  const PresetDialog({super.key, required this.presets});

  final List<Preset> presets;

  static int unassignedSignals(List<Map<String, dynamic>> widgets) {
    var n = 0;
    for (final w in widgets) {
      final params = (w['parameters'] as Map?) ?? const {};
      params.forEach((k, v) {
        if ('$k'.toLowerCase().contains('signal') && (v == '' || v == null)) {
          n++;
        }
      });
    }
    return n;
  }

  @override
  Widget build(BuildContext context) {
    return SimpleDialog(
      title: Text(tr('Preset laden', 'Load Preset')),
      children: [
        SizedBox(
          width: 520,
          height: 420,
          child: presets.isEmpty
              ? Center(
                  child: Text(tr('Keine Presets gefunden', 'No presets found')))
              : ListView(children: [
                  for (final p in presets)
                    ListTile(
                      leading: const AppIcon(AppIcons.dashboardAdd),
                      title: Text(p.name),
                      subtitle: Text([
                        p.description,
                        '${p.widgets.length} Widgets',
                        if (unassignedSignals(p.widgets) > 0)
                          tr('${unassignedSignals(p.widgets)} Signale offen',
                              '${unassignedSignals(p.widgets)} signals open'),
                      ].where((s) => s.isNotEmpty).join('  ·  ')),
                      onTap: () => Navigator.pop(context, p),
                    ),
                ]),
        ),
      ],
    );
  }
}
