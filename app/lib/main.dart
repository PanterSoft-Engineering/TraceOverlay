import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'dart:io';

import 'bridge.dart';
import 'export.dart';
import 'dialogs/export_progress.dart';
import 'dialogs/export_range.dart';
import 'dialogs/preferences.dart';
import 'dialogs/code_trust.dart';
import 'dialogs/widget_config.dart';
import 'dialogs/widget_manage.dart';
import 'dialogs/widget_transfer.dart';
import 'l10n.dart';
import 'menus.dart';
import 'model.dart';
import 'screens/dash_screen.dart';
import 'shortcuts.dart';
import 'screens/sync_screen.dart';
import 'theme.dart';
import 'update.dart';
import 'video.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await loadCatalogs();
  runApp(const TraceOverlayApp());
}

class TraceOverlayApp extends StatefulWidget {
  const TraceOverlayApp({super.key, this.state, this.playback});

  /// Injected by tests, which have no Python backend or player to connect to.
  final AppState? state;
  final VideoPlayback? playback;

  @override
  State<TraceOverlayApp> createState() => _TraceOverlayAppState();
}

class _TraceOverlayAppState extends State<TraceOverlayApp> {
  // Owned here rather than in MainWindow so the Erscheinungsbild preference
  // can repaint the whole app, dialogs included.
  late final _state = widget.state ?? AppState();

  @override
  void initState() {
    super.initState();
    _state.addListener(() => setState(() {}));
    if (widget.state == null) _state.connect();
  }

  // The Windows engine crashes (null deref in accessibility_bridge.cc) once
  // AXTree rejects a semantics update, which Tooltips and Sliders in routes
  // trigger as soon as any UI Automation client (Narrator, touch keyboard,
  // password managers, ...) turns semantics on. Sending no semantics tree on
  // Windows avoids it. Drop this when flutter/flutter#182444 and #190357 are
  // fixed.
  @override
  Widget build(BuildContext context) {
    final lang = _state.settings['language'] as String? ?? 'en';
    // A setting for a catalog that is gone falls back to English.
    uiLanguage = languages.containsKey(lang) ? lang : 'en';
    return ExcludeSemantics(
      excluding: Platform.isWindows,
      child: MaterialApp(
        title: 'TraceOverlay',
        // Flutter's own strings (text field menus, tooltips) follow suit.
        locale: Locale(uiLanguage),
        supportedLocales: [for (final code in languages.keys) Locale(code)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: themeFor(_state.settings['theme'] as String? ?? 'dark'),
        builder: (_, child) => ConfirmOnEnter(child: child!),
        home: MainWindow(state: _state, playback: widget.playback),
      ),
    );
  }
}

class MainWindow extends StatefulWidget {
  const MainWindow({super.key, this.state, this.playback});

  /// Injected by widget tests; media_kit cannot initialise under
  /// `flutter_test`, so the real window would be untestable without this.
  final AppState? state;
  final VideoPlayback? playback;

  @override
  State<MainWindow> createState() => _MainWindowState();
}

class _MainWindowState extends State<MainWindow> {
  late final AppState _state = widget.state ?? AppState();
  late final VideoPlayback _playback = widget.playback ?? VideoPlayback(_state);

  /// 0 = Sync, 1 = Dash -- same order as the PyQt QStackedWidget.
  int _screen = 0;

  @override
  void initState() {
    super.initState();
    _state.addListener(_onState);
    // The playback speed is shown as a tick in the Wiedergabe menu, and the
    // menus are rebuilt from this State. Without this the tick stayed on the
    // rate that was selected before, since setRate notifies the playback and
    // nothing else. Position updates go through the clock, not this
    // listener, so the app is not rebuilt per frame.
    _playback.addListener(_onState);
    if (widget.state == null) {
      _state.connect();
      _checkForUpdate(silent: true);
    }
  }

  void _onState() => setState(() {});

  @override
  void dispose() {
    _state.removeListener(_onState);
    _playback.removeListener(_onState);
    _playback.dispose();
    _state.bridge?.dispose();
    super.dispose();
  }

  // ── Datei ───────────────────────────────────────────────────────────

  Future<void> _loadVideo() async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Video', extensions: ['mp4', 'avi', 'mov']),
      ],
    );
    if (f == null) return;
    _state.videoPath = f.path;
    await _playback.open(f.path);
    await _state.remember('video', f.path);
    _state.setStatus(() => 'Video: ${f.name}');
  }

  Future<void> _loadMf4() async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'MF4', extensions: ['mf4']),
      ],
    );
    if (f == null || _state.bridge == null) return;
    try {
      await _state.openMf4(f.path);
      await _state.remember('mf4', f.path);
    } catch (e) {
      _alert(tr('Could not load MF4'), '$e');
    }
  }

  /// Overwrites the loaded/last saved config; asks for a file only when
  /// there is none yet.
  Future<void> _saveConfig() async {
    final current = _state.configPath;
    if (current == null) return _saveConfigAs();
    await _writeConfig(current);
  }

  Future<void> _saveConfigAs() async {
    // No type filter: macOS dims existing files when one is set, which
    // blocks clicking an old config to overwrite it.
    final current = _state.configPath;
    final loc = await getSaveLocation(
      suggestedName:
          current == null ? 'layout.cfg' : File(current).uri.pathSegments.last,
      initialDirectory: current == null ? null : File(current).parent.path,
    );
    if (loc == null) return;
    await _writeConfig(withExtension(loc.path, const ['cfg']));
  }

  Future<void> _writeConfig(String path) async {
    if (_state.bridge == null) return;
    await _state.bridge!.saveConfig(path, {
      'video_path': _state.videoPath,
      'mf4_path': _state.mf4Path,
      'timestamp_offset': _state.timestampOffset,
      'markers': _state.markers,
      'widgets': [for (final w in _state.widgets) w.toConfig()],
    });
    _state.configPath = path;
    await _state.remember('config', path);
    _state.setStatus(() => tr('Configuration saved'));
  }

  Future<void> _loadConfig() async {
    final f = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: tr('Configuration'),
          extensions: const ['cfg'],
        ),
      ],
    );
    if (f == null || _state.bridge == null) return;
    final cfg = await _state.bridge!.loadConfig(f.path);
    final widgets = [
      for (final w in cfg['widgets'] as List)
        WidgetSpec.fromConfig((w as Map).cast<String, dynamic>()),
    ];
    if (!mounted || !await allowCode(context, widgets, f.name)) return;

    _state.setWidgets(widgets);
    _state.timestampOffset = (cfg['timestamp_offset'] as num).toDouble();

    final video = cfg['video_path'] as String;
    if (video.isNotEmpty) {
      if (File(video).existsSync()) {
        _state.videoPath = video;
        await _playback.open(video);
      } else {
        _alert(
          tr('Video from configuration is missing'),
          video,
        );
      }
    }
    // After the video opens, which clears the previous video's markers.
    for (final m in cfg['markers'] as List? ?? const []) {
      _state.addMarker((m as num).toDouble());
    }
    final mf4 = cfg['mf4_path'] as String;
    // An empty path must not open a file dialog the user never asked for.
    if (mf4.isNotEmpty) {
      try {
        await _state.openMf4(mf4);
      } catch (e) {
        _alert(
          tr('MF4 from configuration is missing'),
          '$mf4\n\n$e',
        );
      }
    }
    _state.configPath = f.path;
    await _state.remember('config', f.path);
    _state.setStatus(
      () => tr('Configuration loaded: {name}', {'name': f.name}),
    );
  }

  Future<void> _exportVideo() async {
    if (_state.videoPath.isEmpty || _state.bridge == null) {
      _alert(
        tr('No video'),
        tr('Load a video first.'),
      );
      return;
    }
    final duration = _playback.duration.inMicroseconds / 1e6;
    final range = duration > 0
        ? await showExportRangeDialog(
            context,
            duration: duration,
            position: _state.videoTime,
            start: _state.exportIn ?? 0,
            end: _state.exportOut,
            markers: _state.markers,
            onPreview: (t) => _playback
                .seek(Duration(microseconds: (t * 1e6).round())),
          )
        : (0.0, null);
    if (range == null || !mounted) return;
    // Keep the chosen window on the timeline for the next export.
    if (range.$2 != null) {
      _state.setExportPoint(inAt: range.$1, outAt: range.$2);
    }
    final ext = '${_state.settings['output_format'] ?? 'mp4'}';
    final loc = await getSaveLocation(
      suggestedName: 'export.$ext',
      acceptedTypeGroups: [
        XTypeGroup(label: 'Video', extensions: [ext]),
      ],
    );
    if (loc == null || !mounted) return;
    final path = withExtension(loc.path, [ext]);

    final job = VideoExport(_state);
    final progress = ValueNotifier<ExportProgress?>(null);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ExportProgressDialog(
        progress: progress,
        onCancel: job.cancel,
        outputName: path,
      ),
    );
    try {
      await job.run(
        outputPath: path,
        onProgress: (p) => progress.value = p,
        start: range.$1,
        end: range.$2,
      );
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      _state.setStatus(() => tr('Export finished: {path}', {'path': path}));
    } on ExportCancelled {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      _state.setStatus(() => tr('Export cancelled'));
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      _alert(tr('Export failed'), '$e');
    } finally {
      progress.dispose();
    }
  }

  Future<void> _exportScreenshot() async {
    if (_state.videoPath.isEmpty || _state.bridge == null) {
      _alert(
        tr('No video'),
        tr('Load a video first.'),
      );
      return;
    }
    final fmt = '${_state.settings['screenshot_format'] ?? 'png'}';
    final loc = await getSaveLocation(
      suggestedName: 'screenshot.${fmt == 'jpeg' ? 'jpg' : fmt}',
      acceptedTypeGroups: [
        XTypeGroup(label: tr('Image'), extensions: [fmt]),
      ],
    );
    if (loc == null) return;
    final path = withExtension(
        loc.path, fmt == 'jpeg' || fmt == 'jpg' ? const ['jpg', 'jpeg'] : [fmt]);
    try {
      // The player owns the decoded pixels; the UI has no decoder of its own.
      final frame = await _playback.player?.screenshot(format: 'image/png');
      final size = _playback.videoSize.isEmpty
          ? const Size(1920, 1080)
          : _playback.videoSize;
      final written = await exportScreenshot(
        state: _state,
        path: path,
        videoFrame: frame,
        size: size,
      );
      _state.setStatus(
        () => tr('Screenshot saved: {written}', {'written': written}),
      );
    } catch (e) {
      _alert(tr('Screenshot failed'), '$e');
    }
  }

  void _exportSettings() => _preferences(tab: 'Export');

  Future<void> _preferences({String? tab}) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => PreferencesDialog(state: _state, initialTab: tab),
    );
    if (result != null) await _state.applySettings(result);
  }

  // ── Widgets ─────────────────────────────────────────────────────────

  Future<void> _addWidget() async {
    if (_state.types.isEmpty) return;
    final type = await pickWidgetType(context, _state.types);
    if (type == null || !mounted) return;
    final spec = await showDialog<WidgetSpec>(
      context: context,
      builder: (_) => WidgetConfigDialog(type: type, state: _state),
    );
    if (spec != null) {
      _state.addWidget(spec);
      setState(() => _screen = 1);
    }
  }

  Future<void> _loadPreset() async {
    if (_state.bridge == null) return;
    final presets = await _state.bridge!.presets();
    if (!mounted) return;
    final chosen = await showDialog<Preset>(
      context: context,
      builder: (_) => PresetDialog(presets: presets),
    );
    if (chosen == null || !mounted) return;
    final open = PresetDialog.unassignedSignals(chosen.widgets);
    final ok = await _confirm(
      tr('Load preset "{name}"?', {'name': chosen.name}),
      [
        tr('{length} widgets will be added.', {'length': chosen.widgets.length}),
        if (open > 0)
          tr('{open} signal assignments still need to be set.', {'open': open}),
      ].join('\n\n'),
      tr('Load'),
    );
    if (ok != true) return;
    for (final w in chosen.widgets) {
      // Preset ids collide with whatever is already placed; the PyQt build
      // suffixes them the same way.
      _state.addWidget(
        WidgetSpec(
          id: _state.uniqueId('${w['widget_id'] ?? 'preset_widget'}'),
          type: w['widget_type'] as String,
          params: ((w['parameters'] as Map?) ?? {}).cast<String, dynamic>(),
        ),
      );
    }
    _state.setStatus(
      () => tr('{length} widgets loaded from "{name}"', {'length': chosen.widgets.length, 'name': chosen.name}),
    );
    setState(() => _screen = 1);
  }

  Future<void> _exportWidgets() async {
    if (_state.widgets.isEmpty) {
      _alert(
        tr('Nothing to export'),
        tr('No widgets are placed.'),
      );
      return;
    }
    final loc = await getSaveLocation(
      suggestedName: 'widgets.json',
      acceptedTypeGroups: [
        const XTypeGroup(label: 'JSON', extensions: ['json']),
      ],
    );
    if (loc == null) return;
    await WidgetTransfer.write(
        withExtension(loc.path, const ['json']), _state.widgets);
    final n = _state.widgets.length;
    _state.setStatus(() => tr('{n} widgets exported', {'n': n}));
  }

  Future<void> _importWidgets() async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'JSON', extensions: ['json']),
      ],
    );
    if (f == null) return;
    try {
      final result = WidgetTransfer.parse(await File(f.path).readAsString(), {
        for (final t in _state.types) t.name,
      }, _state.uniqueId);
      if (!mounted || !await allowCode(context, result.widgets, f.name)) {
        return;
      }
      for (final w in result.widgets) {
        _state.addWidget(w);
      }
      _state.setStatus(
        () => tr('{length} widgets imported', {'length': result.widgets.length}) +
            (result.skipped > 0
                ? tr(', {skipped} skipped', {'skipped': result.skipped})
                : ''),
      );
      if (result.widgets.isNotEmpty) setState(() => _screen = 1);
    } catch (e) {
      _alert(tr('Import failed'), '$e');
    }
  }

  /// Pulls just the widgets out of another .cfg, leaving paths and offset alone.
  Future<void> _transferWidgets() async {
    final f = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: tr('Configuration'),
          extensions: const ['cfg'],
        ),
      ],
    );
    if (f == null || _state.bridge == null) return;
    final cfg = await _state.bridge!.loadConfig(f.path);
    final incoming = [
      for (final raw in cfg['widgets'] as List)
        WidgetSpec.fromConfig((raw as Map).cast<String, dynamic>())
    ];
    if (!mounted || !await allowCode(context, incoming, f.name)) return;
    final clashes =
        incoming.where((w) => _state.widgets.any((e) => e.id == w.id)).length;
    var overwrite = false;
    if (clashes > 0) {
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            tr('Widgets already exist'),
          ),
          content: Text(
            tr('{clashes} widgets have the same ID as ones already placed. Overwrite or keep both?', {'clashes': clashes}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'merge'),
              child: Text(tr('Keep both')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'overwrite'),
              child: Text(tr('Overwrite')),
            ),
          ],
        ),
      );
      if (choice == null) return;
      overwrite = choice == 'overwrite';
    }
    var n = 0;
    for (final w in incoming) {
      if (overwrite) _state.removeWidget(w.id);
      _state.addWidget(w.copyWith(id: _state.uniqueId(w.id)));
      n++;
    }
    _state.setStatus(
      () => tr('{n} widgets transferred from {name}', {'n': n, 'name': f.name}),
    );
    if (n > 0) setState(() => _screen = 1);
  }

  Future<bool?> _confirm(String title, String body, String action) =>
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      );

  void _manageWidgets() => showDialog(
    context: context,
    builder: (_) => WidgetManageDialog(state: _state),
  );

  Future<void> _clearWidgets() async {
    if (_state.widgets.isEmpty) return;
    final ok = await _confirm(
      tr('Remove all widgets?'),
      tr('{length} widgets will be deleted.', {'length': _state.widgets.length}),
      tr('Remove'),
    );
    if (ok == true) _state.clearWidgets();
  }

  // ── Hilfe ───────────────────────────────────────────────────────────

  /// [silent] is the startup check: it only speaks up when there is an update.
  Future<void> _checkForUpdate({bool silent = false}) async {
    final latest = await checkForUpdate();
    if (!mounted) return;
    if (latest == null) {
      if (!silent) {
        _alert(
          tr('No update available'),
          tr('Installed: {appVersion}', {'appVersion': appVersion}),
        );
      }
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tr('Version {latest} available', {'latest': latest}),
        ),
        content: Text(
          tr('Installed: {appVersion}\n\nDownload, install and restart now?', {'appVersion': appVersion}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Later')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Update')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final progress = ValueNotifier<double?>(null);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text(
          tr('Downloading version {latest}…', {'latest': latest}),
        ),
        content: ValueListenableBuilder(
          valueListenable: progress,
          builder: (_, v, _) => LinearProgressIndicator(value: v),
        ),
      ),
    );
    try {
      await installUpdate(latest, (p) => progress.value = p); // exits on success
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      _alert(tr('Update failed'), '$e');
    }
  }

  // ── Chrome ──────────────────────────────────────────────────────────

  /// Every key the app answers to, spelled the way this OS labels it. The menu
  /// accelerators are read from the menus, so the list cannot drift from them.
  void _showShortcuts() {
    final rows = <(String, String)>[
      (tr('Space'), tr('Play / pause')),
      ('← / →', tr('10 s back / forward')),
      ('↓ / ↑', tr('One frame back / forward')),
      ('M', tr('Set marker')),
      ('I / O', tr('Set export start / end')),
      (
        moveModeKey,
        tr('Toggle move mode (tap alone)'),
      ),
      for (final a in _menus.values.expand((e) => e))
        if (a.key != null) (shortcutLabel(a.key!), a.label),
      (
        isMac ? '↩' : 'Enter',
        tr('Highlighted dialog button'),
      ),
      ('Esc', tr('Close dialog')),
    ];
    final mono = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600);
    _show(
      tr('Keyboard Shortcuts'),
      SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Table(
            columnWidths: const {0: IntrinsicColumnWidth()},
            children: [
              for (final (keys, what) in rows)
                TableRow(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 4, 24, 4),
                    child: Text(keys, style: mono),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(what),
                  ),
                ]),
            ],
          ),
        ),
      ),
    );
  }

  void _alert(String title, String body) => _show(title, Text(body));

  void _show(String title, Widget content) => showDialog(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: content,
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  Map<String, List<MenuAction>> get _menus => {
    tr('File'): [
      item(
        tr('Load Video'),
        _loadVideo,
        key: cmd(LogicalKeyboardKey.keyO),
      ),
      item(
        tr('Load MF4 Data'),
        _state.bridge == null ? null : _loadMf4,
        key: cmd(LogicalKeyboardKey.keyM),
      ),
      separator,
      item(
        tr('Save Configuration'),
        _saveConfig,
        key: cmd(LogicalKeyboardKey.keyS),
      ),
      item(
        tr('Save Configuration As…'),
        _saveConfigAs,
        key: SingleActivator(LogicalKeyboardKey.keyS,
            meta: isMac, control: !isMac, shift: true),
      ),
      item(tr('Load Configuration'), _loadConfig),
      separator,
      item(
        tr('Export Video with Overlay'),
        _exportVideo,
      ),
      item(
        tr('Export Screenshot'),
        _exportScreenshot,
      ),
    ],
    tr('Edit'): [
      item(
        tr('Settings…'),
        () => _preferences(),
        key: cmd(LogicalKeyboardKey.comma),
      ),
      item(tr('Export Settings…'), _exportSettings),
    ],
    tr('View'): [
      item(
        'Sync Screen',
        () => setState(() => _screen = 0),
        key: cmd(LogicalKeyboardKey.digit1),
      ),
      item(
        'Dash Screen',
        () => setState(() => _screen = 1),
        key: cmd(LogicalKeyboardKey.digit2),
      ),
    ],
    'Widgets': [
      item(
        tr('Add Widget'),
        _state.types.isEmpty ? null : _addWidget,
      ),
      item(
        tr('Load Preset'),
        _state.bridge == null ? null : _loadPreset,
      ),
      item(tr('Manage Widgets'), _manageWidgets),
      separator,
      item(
        _state.moveMode
            ? tr('Exit Move Mode')
            : tr('Move Widgets'),
        () => _state.setMoveMode(!_state.moveMode),
        key: cmd(LogicalKeyboardKey.keyE),
      ),
      separator,
      item(tr('Remove All Widgets'), _clearWidgets),
      separator,
      item(
        tr('Export Widget Configuration'),
        _exportWidgets,
      ),
      item(
        tr('Import Widget Configuration'),
        _state.types.isEmpty ? null : _importWidgets,
      ),
      item(
        tr('Transfer Widgets from Configuration'),
        _state.bridge == null ? null : _transferWidgets,
      ),
    ],
    tr('Playback'): [
      for (final pct in [25, 50, 75, 100, 125, 150, 175, 200])
        item(
          '$pct %${(_state.playbackRate * 100).round() == pct ? "  ✓" : ""}',
          () => _playback.setRate(pct / 100),
        ),
    ],
    tr('Help'): [
      item(tr('Keyboard Shortcuts…'), _showShortcuts),
      item(
        tr('Check for Updates…'),
        () => _checkForUpdate(),
      ),
    ],
  };

  @override
  Widget build(BuildContext context) {
    return AppMenuBar(
      menus: _menus,
      child: PlaybackShortcuts(
        state: _state,
        playback: _playback,
        child: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: IndexedStack(
                  index: _screen,
                  children: [
                    SyncScreen(
                      state: _state,
                      playback: _playback,
                      active: _screen == 0,
                    ),
                    DashScreen(
                      state: _state,
                      playback: _playback,
                      active: _screen == 1,
                    ),
                  ],
                ),
              ),
              _StatusBar(state: _state, screen: _screen),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom status bar: screen, loaded files, widget count, offset.
class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.state, required this.screen});

  final AppState state;
  final int screen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: t.dividerColor)),
      ),
      child: Row(
        children: [
          _Pill(screen == 0 ? 'Sync' : 'Dash'),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              state.status,
              style: t.textTheme.labelSmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (state.moveMode) ...[
            _Pill(
              tr('Move Mode'),
              color: t.colorScheme.primary,
            ),
            const SizedBox(width: 12),
          ],
          Text(
            '${state.widgets.length} Widgets · Δ '
            '${state.timestampOffset.toStringAsFixed(3)} s',
            style: t.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).hintColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Windows' save dialog hands back the name exactly as typed, so "v2" arrives
/// without the extension its file type filter shows. FFmpeg and the encoders
/// pick the format from the extension and fail on a bare name.
String withExtension(String path, List<String> extensions) {
  final dot = path.lastIndexOf('.');
  final sep = path.lastIndexOf(RegExp(r'[\\/]'));
  if (dot > sep &&
      extensions.contains(path.substring(dot + 1).toLowerCase())) {
    return path;
  }
  return '$path.${extensions.first}';
}
