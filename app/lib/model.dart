import 'dart:io' show Platform;
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'bridge.dart';
import 'dialogs/preferences.dart';
import 'l10n.dart';

/// One placed overlay widget: which type, its parameters, and where it sits.
///
/// Position is relative (0..1) to the displayed video rectangle, so layouts
/// move between window sizes unchanged.
class WidgetSpec {
  WidgetSpec({
    required this.id,
    required this.type,
    required this.params,
    this.code = '',
    Map<String, String>? fieldCode,
    Map<String, String>? fieldOutput,
    this.rx = 0.1,
    this.ry = 0.1,
  })  : fieldCode = fieldCode ?? {},
        fieldOutput = fieldOutput ?? {};

  factory WidgetSpec.fromConfig(Map<String, dynamic> j) => WidgetSpec(
        id: j['widget_id'] as String,
        type: j['widget_type'] as String,
        params: _legacyOptions((j['parameters'] as Map).cast<String, dynamic>()),
        code: j['processing_code'] as String? ?? '',
        fieldCode: (j['processing_fields'] as Map?)?.cast<String, String>(),
        fieldOutput:
            (j['processing_outputs'] as Map?)?.cast<String, String>(),
        rx: _unit(j['x']),
        ry: _unit(j['y']),
      );

  /// Combo values stored in German up to 1.1.0, by parameter.
  static const _germanOptions = {
    'style': {
      'Voll': 'Full',
      'Halbbogen': 'Half arc',
      'Dreiviertel': 'Three-quarter',
    },
    'mode': {
      'Videozeit': 'Video time',
      'Datenzeit': 'Data time',
      'Uhrzeit (MF4)': 'Clock time (MF4)',
    },
  };

  /// Older files load with today's English combo values.
  static Map<String, dynamic> _legacyOptions(Map<String, dynamic> params) => {
        for (final e in params.entries)
          e.key: _germanOptions[e.key]?[e.value] ?? e.value,
      };

  /// A stored position clamped on-screen; missing or malformed is the default.
  static double _unit(Object? v) =>
      v is num ? v.toDouble().clamp(0.0, 1.0) : 0.1;

  final String id;
  final String type;
  Map<String, dynamic> params;

  /// Widget-wide data-processing code. A sibling of `parameters` in the .cfg,
  /// not one of them -- that is where the earlier PyQt version writes it, and
  /// dropping it here once silently deleted the code out of configs made there.
  /// Only that version writes it; this app edits [fieldCode] instead.
  String code;

  /// Per signal field, the code that computes that field's channel. Each
  /// field owns its snippet: editing one cannot change what another shows.
  final Map<String, String> fieldCode;

  /// Per signal field, the variable in [fieldCode] whose values the field
  /// shows. A snippet may compute several; this is the one that was picked.
  final Map<String, String> fieldOutput;

  double rx, ry;

  /// True when loading this widget would run Python code.
  bool get hasCode =>
      code.trim().isNotEmpty || fieldCode.values.any((c) => c.trim().isNotEmpty);

  /// Strips all processing code, for a file the user does not trust.
  void dropCode() {
    code = '';
    fieldCode.clear();
    fieldOutput.clear();
  }

  Map<String, dynamic> toConfig() => {
        'widget_id': id,
        'widget_type': type,
        'parameters': params,
        'processing_code': code,
        if (fieldCode.isNotEmpty) 'processing_fields': fieldCode,
        if (fieldOutput.isNotEmpty) 'processing_outputs': fieldOutput,
        'x': rx,
        'y': ry,
      };

  /// A copy with its own maps, so editing one never changes the other.
  WidgetSpec copyWith({String? id, double? rx, double? ry}) => WidgetSpec(
        id: id ?? this.id,
        type: type,
        params: Map.of(params),
        code: code,
        fieldCode: Map.of(fieldCode),
        fieldOutput: Map.of(fieldOutput),
        rx: rx ?? this.rx,
        ry: ry ?? this.ry,
      );

  /// What to call [field] on screen: the variable its own code assigns, so a
  /// computed row reads `kmh` and not the generated channel key behind it.
  String labelFor(String field) => fieldOutput[field] ?? str(field);

  double num_(String key, [double fallback = 0]) =>
      (params[key] as num?)?.toDouble() ?? fallback;
  String str(String key, [String fallback = '']) =>
      params[key] as String? ?? fallback;
  bool flag(String key, [bool fallback = false]) =>
      params[key] as bool? ?? fallback;
}

/// Prefix of a channel produced by data-processing code, as opposed to one
/// read from the MF4.
const derivedPrefix = '= ';

/// Everything the two screens share: loaded files, signals, overlay layout,
/// and the video/data time offset.
class AppState extends ChangeNotifier {
  Bridge? bridge;
  String? backendError;

  String videoPath = '';
  String mf4Path = '';
  String? configPath;

  List<WidgetType> types = const [];
  final Map<String, SignalCurve> curves = {};

  /// Projected GPS traces, keyed by the course widget's id.
  final Map<String, CoursePath> coursePaths = {};

  final List<WidgetSpec> widgets = [];
  bool moveMode = false;

  /// Size the video last had on the dash. Widgets have fixed sizes and are
  /// placed against this, so the export lays them out at it and scales up.
  Size previewSize = Size.zero;

  /// Seconds added to the video clock to land on the data clock.
  double timestampOffset = 0;

  /// Current video position in seconds.
  double videoTime = 0;

  /// Ticks on every position update, deliberately *not* through
  /// [notifyListeners]: that rebuilt the whole app -- MaterialApp, both
  /// screens, the menu bar -- tens of times a second and is what made playback
  /// stutter. Only what actually shows the clock listens: the dash overlays,
  /// the transport bar and the sync cursor.
  final clock = ValueNotifier<double>(0);
  double playbackRate = 1.0;

  /// Preferences, mirroring bridge.py's SETTINGS_DEFAULTS.
  Map<String, dynamic> settings = Map.of(defaultSettings);

  bool get lightTheme => settings['theme'] == 'light';

  /// Status bar text. Kept as the code that builds it, not the finished
  /// string, so switching the UI language re-translates what is shown.
  String get status =>
      _status?.call() ?? tr('No file loaded');
  String Function()? _status;

  double get dataTime => videoTime + timestampOffset;

  Map<String, SignalInfo> get signalsByName => _byName ??=
      {for (final s in signals) s.name: s};

  /// Signal name to MF4 unit, for widgets that print it beside the value.
  ///
  /// Both maps are built once per signal list, not per call: the dash asks for
  /// [units] once per overlay per frame, and a 500 channel MF4 made that
  /// thousands of map entries a frame.
  Map<String, String> get units =>
      _unitOf ??= {for (final s in signals) s.name: s.unit};

  Map<String, SignalInfo>? _byName;
  Map<String, String>? _unitOf;

  set signals(List<SignalInfo> list) {
    _signals = list;
    _byName = null;
    _unitOf = null;
  }

  List<SignalInfo> get signals => _signals;
  List<SignalInfo> _signals = const [];

  Future<void> connect() async {
    try {
      bridge = await Bridge.start();
      types = await bridge!.widgetTypes();
      settings = await bridge!.loadSettings();
    } catch (e) {
      backendError = '$e';
      _status = () => tr('Backend failed: {e}', {'e': e});
    }
    notifyListeners();
  }

  void setStatus(String Function() text) {
    _status = text;
    notifyListeners();
  }

  Future<void> applySettings(Map<String, dynamic> values) async {
    settings = await bridge?.saveSettings(values) ?? values;
    notifyListeners();
  }

  /// Records a file in the matching most-recent list.
  Future<void> remember(String kind, String path) async {
    if (bridge == null || path.isEmpty) return;
    settings = await bridge!.rememberRecent(kind, path);
    notifyListeners();
  }

  Future<void> openMf4(String path) async {
    setStatus(() => tr('Loading {base}…', {'base': _base(path)}));
    signals = await bridge!.openMf4(path);
    curves.clear();
    mf4Path = path;
    final n = signals.length;
    setStatus(() => tr('{n} signals · {base}', {'n': n, 'base': _base(path)}));
    await primeCurves();
  }

  /// Fetches every curve the placed widgets reference. Playback reads them
  /// synchronously, so they must already be in memory when it starts.
  Future<void> primeCurves() async {
    if (bridge == null || signals.isEmpty) return;
    final known = signalsByName;
    final wanted = <String>{
      for (final w in widgets)
        for (final t in types.where((t) => t.name == w.type))
          for (final f in t.fields.where((f) => f.type == 'signal'))
            if (w.str(f.name).isNotEmpty) w.str(f.name),
    }.where(known.containsKey);
    for (final name in wanted) {
      if (curves.containsKey(name)) continue;
      curves[name] = await bridge!.curve(name);
    }
    await primeProcessed();
    await primeCourses();
    notifyListeners();
  }

  /// Runs the processing code of every widget and publishes what it produced.
  Future<void> primeProcessed() async {
    // ponytail: snapshot -- widgets can be edited while the awaits below run.
    for (final w in widgets.toList()) {
      try {
        if (w.code.trim().isNotEmpty) await publishProcessed(w.code);
        for (final e in w.fieldCode.entries) {
          if (e.value.trim().isEmpty) continue;
          w.params[e.key] = await publishProcessedAs(
              e.value, w.id, e.key, w.fieldOutput[e.key]);
        }
      } catch (e) {
        // A snippet that no longer matches the loaded file must not stop the
        // other widgets loading; its channel is simply missing.
        _status = () => tr('Data processing "{id}": {e}', {'id': w.id, 'e': e});
      }
    }
  }

  /// Runs one field's snippet and publishes its result as that field's own
  /// channel. Returns the channel name, which is what the field is set to.
  ///
  /// The name carries the widget and the field, so no two fields can end up
  /// sharing a channel, and it is rewritten on every prime -- renaming the
  /// widget cannot leave a field pointing at a channel nobody produces.
  Future<String> publishProcessedAs(String code, String widgetId, String field,
      [String? output]) async {
    final outs = await bridge!.process(code);
    final name = channelName(widgetId, field);
    // Whichever variable was picked in the editor. Falling back to the last
    // one assigned keeps snippets written before there was a choice working.
    curves[name] = outs[output] ?? outs.values.last;
    return name;
  }

  /// Channel a field's own snippet writes to.
  static String channelName(String widgetId, String field) =>
      '$derivedPrefix$widgetId.$field';

  /// Runs a widget-wide snippet, publishing every array it assigns as a
  /// channel named `= <variable>`. Only configs of the earlier PyQt version
  /// carry one.
  Future<List<String>> publishProcessed(String code) async {
    final outs = await bridge!.process(code);
    final names = [for (final n in outs.keys) '$derivedPrefix$n'];
    outs.forEach((n, c) => curves['$derivedPrefix$n'] = c);
    return names;
  }

  /// Projects the GPS trace for every course widget. Done once per widget
  /// configuration, not per frame: the projection walks the whole track.
  Future<void> primeCourses() async {
    // ponytail: snapshot -- widgets can be edited while the awaits below run.
    for (final w in widgets.where((w) => w.type == 'Course Widget').toList()) {
      final lat = w.str('gps_lat_signal');
      final lon = w.str('gps_lon_signal');
      if (lat.isEmpty || lon.isEmpty) {
        coursePaths.remove(w.id);
        continue;
      }
      try {
        coursePaths[w.id] = await bridge!.coursePath(courseParams(w));
      } catch (e) {
        // A widget pointed at the wrong channels must not stop the others
        // loading; it renders its "no GPS data" state instead.
        coursePaths.remove(w.id);
        _status = () => tr('Course "{id}": {e}', {'id': w.id, 'e': e});
      }
    }
  }

  /// The course [w] draws from: its own, or for a lap timer the course widget
  /// it names -- the first one placed when it names none.
  CoursePath? courseFor(WidgetSpec w) {
    if (w.type != 'Lap Timer Widget') return coursePaths[w.id];
    final id = w.str('course_widget');
    if (id.isNotEmpty) return coursePaths[id];
    for (final c in widgets.where((c) => c.type == 'Course Widget')) {
      final path = coursePaths[c.id];
      if (path != null) return path;
    }
    return null;
  }

  /// Fills in [name]'s min/max, which `open_mf4` leaves unknown. True when
  /// the range is now known.
  Future<bool> describe(String name) async {
    final i = signals.indexWhere((s) => s.name == name);
    if (i < 0 || bridge == null) return false;
    if (signals[i].min != null) return true;
    try {
      signals = List.of(signals)..[i] = await bridge!.describe(name);
      return signals[i].min != null;
    } catch (_) {
      return false; // a channel that will not decode simply has no range
    }
  }

  /// Value of [name] at the current data time, or null if unavailable.
  double? value(String name) => valueAt(name, dataTime);

  /// Value of [name] at an arbitrary point on the data clock. The export walks
  /// its own timeline rather than the player's, so it cannot use [value].
  double? valueAt(String name, double time) {
    if (name.isEmpty) return null;
    final c = curves[name];
    if (c == null) return null;
    final v = c.at(time);
    return v.isNaN ? null : v;
  }

  bool _clockPending = false;

  /// mpv reports `time-pos` once per decoded frame -- faster than the display
  /// at high playback rates -- and every report used to repaint every overlay.
  /// With a dozen widgets that overruns the frame budget and the picture
  /// stutters, so the clock is coalesced to at most one tick per frame.
  void setVideoTime(double seconds) {
    videoTime = seconds;
    if (_clockPending) return;
    _clockPending = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _clockPending = false;
      clock.value = videoTime;
    });
  }

  void addWidget(WidgetSpec w) {
    widgets.add(w);
    notifyListeners();
    primeCurves();
  }

  void removeWidget(String id) {
    widgets.removeWhere((w) => w.id == id);
    notifyListeners();
  }

  void clearWidgets() {
    widgets.clear();
    notifyListeners();
  }

  void setWidgets(Iterable<WidgetSpec> ws) {
    widgets
      ..clear()
      ..addAll(ws);
    notifyListeners();
  }

  void moveWidget(String id, double rx, double ry) {
    final w = widgets.firstWhere((w) => w.id == id);
    w.rx = rx.clamp(0.0, 1.0);
    w.ry = ry.clamp(0.0, 1.0);
    notifyListeners();
  }

  /// Marked video positions in seconds, sorted. Reset when a video opens.
  // ponytail: session-only, not saved in the .cfg; add a `markers` key there
  // if they need to survive a restart.
  final List<double> markers = [];

  /// Adds a marker at [seconds] unless one already sits within a frame of it.
  void addMarker(double seconds) {
    if (markers.any((m) => (m - seconds).abs() < 0.04)) return;
    markers
      ..add(seconds)
      ..sort();
    notifyListeners();
  }

  void removeMarker(double seconds) {
    markers.remove(seconds);
    notifyListeners();
  }

  void clearMarkers() {
    markers.clear();
    exportIn = exportOut = null;
    notifyListeners();
  }

  /// Export window (seconds) set on the timeline; null = video start / end.
  // ponytail: session-only like [markers].
  double? exportIn, exportOut;

  /// Sets In or Out; a point that would cross the other one clears that one.
  void setExportPoint({double? inAt, double? outAt}) {
    if (inAt != null) {
      exportIn = inAt;
      if (exportOut != null && exportOut! <= inAt) exportOut = null;
    }
    if (outAt != null) {
      exportOut = outAt;
      if (exportIn != null && exportIn! >= outAt) exportIn = null;
    }
    notifyListeners();
  }

  void clearExportPoint({required bool isIn}) {
    isIn ? exportIn = null : exportOut = null;
    notifyListeners();
  }

  void setMoveMode(bool on) {
    moveMode = on;
    notifyListeners();
  }

  /// A widget id that does not collide with one already placed.
  String uniqueId(String base) {
    var id = base;
    var n = 2;
    while (widgets.any((w) => w.id == id)) {
      id = '$base$n';
      n++;
    }
    return id;
  }

  static String _base(String p) => p.split(Platform.pathSeparator).last;
}

/// The `course_path` request for a course widget. Shared with the config
/// dialog, which previews a course that is not placed yet.
Map<String, dynamic> courseParams(WidgetSpec w) => {
      'lat_signal': w.str('gps_lat_signal'),
      'lon_signal': w.str('gps_lon_signal'),
      'color_signal': w.str('color_signal'),
      'zoom_percent': w.num_('zoom_percent', 100).toInt(),
      'downsample_factor': w.num_('downsample_factor', 5).toInt(),
      'gradient_palette': w.str('gradient_palette', 'Turbo'),
      'gradient_inverted': w.flag('gradient_inverted'),
      'gradient_min': w.num_('gradient_min'),
      'gradient_max': w.num_('gradient_max'),
      'auto_gradient_limits': w.flag('auto_gradient_limits'),
      'lap_trigger_enabled': w.flag('lap_trigger_enabled'),
      'lap_trigger_latitude': w.num_('lap_trigger_latitude'),
      'lap_trigger_longitude': w.num_('lap_trigger_longitude'),
      'lap_trigger_radius_m': w.num_('lap_trigger_radius_m', 5),
      'lap_finish_track_percent': w.num_('lap_finish_track_percent', -1),
      'lap_min_time_s': w.num_('lap_min_time_s', 1),
    };
