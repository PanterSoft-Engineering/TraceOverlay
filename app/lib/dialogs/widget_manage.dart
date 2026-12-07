import 'package:flutter/material.dart';

import '../bridge.dart';
import '../app_icons.dart';
import '../l10n.dart';
import '../model.dart';
import '../overlays/painters.dart';
import 'widget_config.dart';

/// "Manage Widgets": list what is placed, edit, duplicate, or remove.
class WidgetManageDialog extends StatefulWidget {
  const WidgetManageDialog({super.key, required this.state});

  final AppState state;

  @override
  State<WidgetManageDialog> createState() => _WidgetManageDialogState();
}

class _WidgetManageDialogState extends State<WidgetManageDialog> {
  AppState get state => widget.state;

  WidgetType? _typeOf(WidgetSpec w) {
    for (final t in state.types) {
      if (t.name == w.type) return t;
    }
    return null;
  }

  /// Wiping every widget cannot be undone, so it asks first -- as the menu's
  /// Remove All does.
  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Alle Widgets entfernen?', 'Remove all widgets?')),
        content: Text(tr(
            '${widget.state.widgets.length} Widgets werden gelöscht. '
                'Das lässt sich nicht rückgängig machen.',
            '${widget.state.widgets.length} widgets will be deleted. '
                'This cannot be undone.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Entfernen', 'Remove'))),
        ],
      ),
    );
    if (ok == true && mounted) {
      widget.state.clearWidgets();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // Alle entfernen sits up here, away from Schließen, so reaching for the
      // close button cannot land on it.
      title: Row(children: [
        Expanded(child: Text(tr('Widgets verwalten', 'Manage Widgets'))),
        TextButton.icon(
          onPressed: state.widgets.isEmpty ? null : _confirmClear,
          icon: const AppIcon(AppIcons.deleteAll, size: 18),
          label: Text(tr('Alle entfernen', 'Remove All')),
        ),
      ]),
      content: SizedBox(
        width: 620,
        height: 460,
        child: state.widgets.isEmpty
            ? Center(child: Text(tr('Keine Widgets platziert', 'No widgets placed')))
            : ListView.separated(
                itemCount: state.widgets.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final w = state.widgets[i];
                  return ListTile(
                    leading: SizedBox(
                      width: 56,
                      height: 40,
                      child: FittedBox(
                        child: OverlayRenderer.live(state, w),
                      ),
                    ),
                    title: Text(w.id),
                    subtitle: Text(
                      '${w.type}  ·  '
                      '${(w.rx * 100).round()} % / ${(w.ry * 100).round()} %',
                    ),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: tr('Bearbeiten', 'Edit'),
                        icon: const AppIcon(AppIcons.tune),
                        onPressed: () => _edit(w),
                      ),
                      IconButton(
                        tooltip: tr('Duplizieren', 'Duplicate'),
                        icon: const AppIcon(AppIcons.duplicate),
                        onPressed: () => _duplicate(w),
                      ),
                      IconButton(
                        tooltip: tr('Entfernen', 'Remove'),
                        icon: const AppIcon(AppIcons.delete),
                        onPressed: () {
                          state.removeWidget(w.id);
                          setState(() {});
                        },
                      ),
                    ]),
                  );
                },
              ),
      ),
      actions: [
        FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Schließen', 'Close'))),
      ],
    );
  }

  Future<void> _edit(WidgetSpec w) async {
    final type = _typeOf(w);
    if (type == null) return;
    final result = await showDialog<WidgetSpec>(
      context: context,
      builder: (_) =>
          WidgetConfigDialog(type: type, state: state, existing: w),
    );
    if (result != null) {
      state.primeCurves();
      setState(() {});
    }
  }

  void _duplicate(WidgetSpec w) {
    state.addWidget(w.copyWith(
      id: state.uniqueId('${w.id}_copy'),
      rx: (w.rx + 0.04).clamp(0.0, 1.0),
      ry: (w.ry + 0.04).clamp(0.0, 1.0),
    ));
    setState(() {});
  }
}
