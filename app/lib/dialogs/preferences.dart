import 'package:flutter/material.dart';

import '../app_icons.dart';
import '../l10n.dart';
import '../model.dart';

/// Preferences, with the PyQt build's four tabs: Erscheinungsbild, Allgemein,
/// Zuletzt verwendet, Export.
///
/// Values live in the Python settings file, so the export code reads exactly
/// what was set here rather than a second copy of the same choices.
class PreferencesDialog extends StatefulWidget {
  const PreferencesDialog({super.key, required this.state, this.initialTab});

  final AppState state;

  /// Tab to open on, e.g. 'Export' for the Export-Einstellungen menu item.
  final String? initialTab;

  static const tabs = ['Appearance', 'General', 'Recent', 'Export'];

  @override
  State<PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<PreferencesDialog> {
  late Map<String, dynamic> _values = Map.of(widget.state.settings);

  T read<T>(String key, T fallback) {
    final v = _values[key];
    return v is T ? v : fallback;
  }

  void set(String key, Object? value) => setState(() => _values[key] = value);

  @override
  Widget build(BuildContext context) {
    final index = widget.initialTab == null
        ? 0
        : PreferencesDialog.tabs.indexOf(widget.initialTab!).clamp(0, 3);
    return AlertDialog(
      title: Text(tr('Settings')),
      content: SizedBox(
        width: 700,
        height: 520,
        child: DefaultTabController(
          length: PreferencesDialog.tabs.length,
          initialIndex: index,
          child: Column(children: [
            TabBar(
              isScrollable: true,
              tabs: [
                for (var i = 0; i < PreferencesDialog.tabs.length; i++)
                  Tab(
                      text: tr(PreferencesDialog.tabs[i])),
              ],
            ),
            Expanded(
              child: TabBarView(children: [
                _appearance(),
                _general(),
                _recent(),
                _export(),
              ]),
            ),
          ]),
        ),
      ),
      actions: [
        // AlertDialog lays actions out in an OverflowBar, which is not a Flex:
        // a Spacer here throws ParentDataWidget errors.
        TextButton(
          onPressed: () => setState(() => _values = Map.of(defaultSettings)),
          child: Text(tr('Reset')),
        ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: () => Navigator.pop(context, _values),
          child: Text(tr('Apply')),
        ),
      ],
    );
  }

  Widget _pane(List<Widget> children) => ListView(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        children: children,
      );

  Widget _group(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      );

  Widget _dropdown(String label, String key, Map<String, String> options) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          SizedBox(width: 200, child: Text(label)),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: options.containsKey(read(key, ''))
                  ? read<String>(key, '')
                  : options.keys.first,
              decoration: const InputDecoration(isDense: true),
              items: [
                for (final e in options.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value))
              ],
              onChanged: (v) => set(key, v),
            ),
          ),
        ]),
      );

  Widget _switch(String label, String key, {String? subtitle}) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: subtitle == null ? null : Text(subtitle),
        value: read(key, false),
        onChanged: (v) => set(key, v),
      );

  Widget _appearance() => _pane([
        _group(tr('Display'), [
          _dropdown(tr('Color scheme:'), 'theme',
              {'dark': tr('Dark'), 'light': tr('Light')}),
        ]),
      ]);

  Widget _general() => _pane([
        _group(tr('Language'), [
          _dropdown(tr('Interface language:'),
              'language', languages),
        ]),
        _group(tr('Window'), [
          _switch(tr('Remember window size'),
              'restore_window_size',
              subtitle: tr('Use the same size on next launch')),
        ]),
        _group(tr('Recent files'), [
          Row(children: [
            SizedBox(
                width: 200,
                child: Text(tr('Maximum count:'))),
            Expanded(
              child: Slider(
                value: read('max_recent_files', 10).toDouble().clamp(1, 30),
                min: 1,
                max: 30,
                divisions: 29,
                label: '${read('max_recent_files', 10)}',
                onChanged: (v) => set('max_recent_files', v.round()),
              ),
            ),
            SizedBox(
                width: 32, child: Text('${read('max_recent_files', 10)}')),
          ]),
        ]),
      ]);

  Widget _recent() {
    Widget list(String title, String key) {
      final items = (read(key, const <dynamic>[])).cast<dynamic>();
      return _group(title, [
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(tr('No entries')),
          )
        else
          for (final p in items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const AppIcon(AppIcons.file, size: 18),
              title: Text('$p',
                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
            ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: items.isEmpty ? null : () => set(key, const []),
            icon: const AppIcon(AppIcons.clearAll, size: 18),
            label: Text(tr('Clear list')),
          ),
        ),
      ]);
    }

    return _pane([
      list('Videos', 'recent_video'),
      list(tr('MF4 files'), 'recent_mf4'),
      list(tr('Configurations'), 'recent_config'),
    ]);
  }

  Widget _export() => _pane([
        _group('Video Export', [
          _dropdown(tr('Quality preset:'), 'quality_preset',
              {
            'fast': tr('fast'),
            'balanced': tr('balanced'),
            'quality': tr('quality'),
          }),
          _dropdown(tr('Resolution:'), 'resolution', {
            'native': tr('Native'),
            '720p': '720p',
            '1080p': '1080p',
            '4k': '4K',
          }),
          _dropdown('Codec:', 'codec',
              const {'h264': 'H.264', 'h265': 'H.265 / HEVC'}),
          _dropdown(tr('Output format:'), 'output_format',
              const {'mp4': 'MP4', 'mov': 'MOV', 'mkv': 'MKV'}),
          _switch(tr('Custom bitrate'),
              'custom_bitrate_enabled'),
          Row(children: [
            const SizedBox(width: 200, child: Text('Bitrate:')),
            Expanded(
              child: Slider(
                value: read('custom_bitrate_mbps', 10.0).toDouble().clamp(1, 100),
                min: 1,
                max: 100,
                divisions: 99,
                label: '${read('custom_bitrate_mbps', 10.0).toStringAsFixed(1)} Mbps',
                onChanged: read('custom_bitrate_enabled', false)
                    ? (v) => set('custom_bitrate_mbps',
                        double.parse(v.toStringAsFixed(1)))
                    : null,
              ),
            ),
            SizedBox(
              width: 70,
              child: Text(
                  '${read('custom_bitrate_mbps', 10.0).toStringAsFixed(1)} Mbps',
                  style: const TextStyle(fontSize: 12)),
            ),
          ]),
          _switch(
              tr('Use GPU acceleration (if available)'),
              'use_gpu'),
        ]),
        _group('Screenshot Export', [
          _dropdown('Format:', 'screenshot_format',
              const {'png': 'PNG', 'jpeg': 'JPEG', 'bmp': 'BMP'}),
          _switch(tr('Include overlays'),
              'screenshot_include_overlays'),
        ]),
      ]);
}

/// Mirrors bridge.py's SETTINGS_DEFAULTS, for the Reset button and for tests
/// that run without a backend.
const defaultSettings = <String, dynamic>{
  'language': 'en',
  'theme': 'dark',
  'max_recent_files': 10,
  'restore_window_size': true,
  'recent_video': <String>[],
  'recent_mf4': <String>[],
  'recent_config': <String>[],
  'quality_preset': 'balanced',
  'use_gpu': true,
  'resolution': 'native',
  'codec': 'h264',
  'custom_bitrate_enabled': false,
  'custom_bitrate_mbps': 10.0,
  'output_format': 'mp4',
  'screenshot_format': 'png',
  'screenshot_include_overlays': true,
};
