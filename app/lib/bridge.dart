import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart' show kReleaseMode;

import 'l10n.dart';

/// Index `lo` with `xs[lo] <= at < xs[lo + 1]`; [xs] sorted, and [at]
/// strictly inside its range (callers clamp the ends first).
int _bracket(List<double> xs, double at) {
  var lo = 0, hi = xs.length - 1;
  while (hi - lo > 1) {
    final mid = (lo + hi) >> 1;
    if (xs[mid] <= at) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// One numeric channel's metadata, as reported by `open_mf4`.
class SignalInfo {
  SignalInfo.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String,
        unit = j['unit'] as String,
        count = j['count'] as int,
        min = (j['min'] as num?)?.toDouble(),
        max = (j['max'] as num?)?.toDouble(),
        t0 = (j['t0'] as num).toDouble(),
        t1 = (j['t1'] as num).toDouble();

  final String name, unit;
  final int count;

  /// Null until the channel has been decoded: `open_mf4` only lists what the
  /// file's metadata knows, so that opening a big MF4 stays instant.
  final double? min, max;
  final double t0, t1;
}

/// A signal's full curve, interpolated locally so playback never hits IPC.
class SignalCurve {
  SignalCurve(this.name, this.t, this.v);

  final String name;
  final Float32List t, v;

  /// Linear interpolation at [time]; clamps outside the recorded range.
  double at(double time) {
    if (t.isEmpty) return double.nan;
    if (time <= t.first) return v.first;
    if (time >= t.last) return v.last;
    final lo = _bracket(t, time), hi = lo + 1;
    final span = t[hi] - t[lo];
    if (span == 0) return v[lo];
    final r = (time - t[lo]) / span;
    return v[lo] * (1 - r) + v[hi] * r; // stable form: no overflow on big values
  }

  /// Smallest and largest sample in `[from, to)`, or the interpolated value
  /// when the span falls between two samples.
  ///
  /// Drawing one value per pixel column throws away everything between
  /// samples; a column of a dense channel covers hundreds of them.
  /// [stride] uses only every nth sample: a 200 Hz channel on a chart that is
  /// 400 px wide has no room for all of it, and scanning what cannot be drawn
  /// is what makes a busy dash stutter. Counted from the start of the
  /// recording so the same samples are picked every frame.
  ({double min, double max})? rangeIn(double from, double to, [int stride = 1]) {
    if (t.isEmpty) return null;
    final r = _scan(lowerBound(from), lowerBound(to), stride, from);
    return r.min.isNaN ? null : r;
  }

  /// [rangeIn] of each of [cols] equal columns of `[from, from + width)`,
  /// as `min, max` pairs, NaN for a column with no value. Neighbouring columns
  /// share a boundary, so each is searched for once rather than twice -- a
  /// chart asks for this per trace per frame.
  Float64List envelope(double from, double width, int cols, [int stride = 1]) {
    final out = Float64List(cols * 2);
    if (t.isEmpty) return out..fillRange(0, out.length, double.nan);
    var lo = lowerBound(from);
    for (var c = 0; c < cols; c++) {
      final start = from + width * c / cols;
      final hi = lowerBound(from + width * (c + 1) / cols, lo);
      final r = _scan(lo, hi, stride, start);
      out[2 * c] = r.min;
      out[2 * c + 1] = r.max;
      lo = hi;
    }
    return out;
  }

  /// Min/max of every [stride]th sample in `[i, end)`, or the value
  /// interpolated at [from] when that holds none; NaN when that is NaN too.
  ({double min, double max}) _scan(int i, int end, int stride, double from) {
    if (stride > 1) i += (stride - i % stride) % stride;
    var lo = double.infinity, hi = -double.infinity;
    for (; i < end; i += stride) {
      final value = v[i];
      if (value.isNaN) continue;
      if (value < lo) lo = value;
      if (value > hi) hi = value;
    }
    if (lo > hi) {
      // Zoomed in past the sample rate: interpolate rather than leave a gap.
      final value = at(from);
      return (min: value, max: value);
    }
    return (min: lo, max: hi);
  }

  /// First index at or after [lo] whose timestamp is >= [time].
  int lowerBound(double time, [int lo = 0]) {
    var hi = t.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (t[mid] < time) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Mean of the [window] samples at or before [time].
  ///
  /// `GForceWidget` keeps a deque of the last `filter_window` values and plots
  /// their average; without it the dot jitters on every noisy accelerometer
  /// sample.
  double averageAt(double time, int window) {
    if (t.isEmpty) return double.nan;
    if (window <= 1) return at(time);
    // Binary search, not a walk from index 0: the G-force widget calls this
    // 80 times a frame and a linear scan got slower the further playback ran,
    // which is exactly what the stutter looked like.
    var hi = lowerBound(time);
    if (hi >= t.length || t[hi] > time) hi--;
    if (hi < 0) hi = 0;
    while (hi + 1 < t.length && t[hi + 1] <= time) {
      hi++; // duplicate timestamps: keep the last one, as the scan did
    }
    final lo = (hi - window + 1) < 0 ? 0 : hi - window + 1;
    var sum = 0.0, n = 0;
    for (var i = lo; i <= hi; i++) {
      if (!v[i].isNaN) {
        sum += v[i];
        n++;
      }
    }
    return n == 0 ? double.nan : sum / n;
  }
}

/// Client for `src/bridge.py`, spawned as a child process.
///
/// The Python side owns MF4 parsing and video decoding; Dart owns everything
/// the user sees. Requests are newline-delimited JSON, matched by id so calls
/// may overlap; a response's arrays follow its line as raw bytes
/// ([FrameReader]).
class Bridge {
  Bridge._(this._proc);

  final Process _proc;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _curves = <String, SignalCurve>{};
  final _processed = <String, Map<String, SignalCurve>>{};
  final _courses = <String, CoursePath>{};

  /// Time bases by the bridge's `tkey`: every channel of an MF4 data group
  /// shares one, so it crosses the pipe and sits in memory once.
  final _times = <String, Float32List>{};
  final _reader = FrameReader();
  int _nextId = 1;

  /// Where `src/bridge.py` was found. Configs store asset paths relative to
  /// it (`assets/icons/steeringWheel.png`), and a launched .app has cwd `/`.
  static String? root;

  static Future<Bridge> start({String? python, String? repoRoot}) async {
    // Debug and profile runs always use the checkout's source: a frozen copy
    // left in the build folder would silently answer with yesterday's code.
    final bundled = kReleaseMode && python == null && repoRoot == null
        ? _bundledBridge()
        : null;
    final root = bundled?.parent.path ?? repoRoot ?? _findRepoRoot();
    if (root == null) {
      throw BridgeError('Could not find src/bridge.py. Launch from the repo, '
          'or set TRACEOVERLAY_REPO to the checkout path.');
    }
    Bridge.root = root;
    final proc = bundled != null
        ? await Process.start(bundled.path, [], workingDirectory: root)
        : await Process.start(
            python ?? _venvPython(root),
            ['src/bridge.py'],
            workingDirectory: root,
          );
    final b = Bridge._(proc);
    proc.stdout.listen((chunk) => b._reader.add(chunk, b._onMessage));
    proc.stderr
        .transform(utf8.decoder)
        .listen((e) => stderr.write('[bridge] $e'));
    return b;
  }

  /// Locates the checkout holding `src/bridge.py`.
  ///
  /// A launched .app bundle has cwd `/`, so the working directory alone is not
  /// enough; this also walks up from the executable, which sits deep inside
  /// `app/build/macos/.../Runner.app/Contents/MacOS`.
  ///
  /// Development-time lookup; release builds use [_bundledBridge].
  static String? _findRepoRoot() {
    final env = Platform.environment['TRACEOVERLAY_REPO'];
    if (env != null && File('$env/src/bridge.py').existsSync()) return env;
    for (final start in [Directory.current, File(Platform.resolvedExecutable).parent]) {
      var dir = start;
      for (var i = 0; i < 12; i++) {
        if (File('${dir.path}/src/bridge.py').existsSync()) return dir.path;
        if (dir.parent.path == dir.path) break;
        dir = dir.parent;
      }
    }
    return null;
  }

  /// The PyInstaller-frozen bridge a release ships (see ci/package.py):
  /// `Contents/Resources/bridge/` in the .app, `bridge/` beside the exe
  /// elsewhere. Its folder also holds `assets/`, so it doubles as [root].
  static File? _bundledBridge() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final path = Platform.isMacOS
        ? '$exeDir/../Resources/bridge/bridge'
        : Platform.isWindows
            ? '$exeDir\\bridge\\bridge.exe'
            : '$exeDir/bridge/bridge';
    final f = File(path);
    return f.existsSync() ? File(f.absolute.uri.normalizePath().toFilePath()) : null;
  }

  static String _venvPython(String root) {
    final venv = Platform.isWindows
        ? '$root\\.venv\\Scripts\\python.exe'
        : '$root/.venv/bin/python3';
    if (File(venv).existsSync()) return venv;
    return Platform.isWindows ? 'python' : 'python3';
  }

  void _onMessage(Map<String, dynamic> msg) {
    final c = _pending.remove(msg['id'] as int?);
    if (c == null) return;
    if (msg['ok'] == true) {
      c.complete((msg['result'] as Map).cast<String, dynamic>());
    } else {
      // A message meant for the user comes as an English template plus its
      // values (src/bridge.py UserMessage), so it shows in the UI language.
      final key = msg['error_key'] as String?;
      c.completeError(BridgeError(key == null
          ? msg['error'] as String? ?? 'unknown'
          : tr(key, (msg['error_args'] as Map? ?? const {})
              .cast<String, Object?>())));
    }
  }

  Future<Map<String, dynamic>> call(String method,
      [Map<String, dynamic> params = const {}]) {
    final id = _nextId++;
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    _proc.stdin
        .writeln(jsonEncode({'id': id, 'method': method, 'params': params}));
    return c.future;
  }

  /// When the open MF4 started recording, from its header; null if unknown.
  DateTime? mf4Start;

  Future<List<SignalInfo>> openMf4(String path) async {
    _curves.clear();
    _times.clear();
    _courses.clear();
    _processed.clear();
    final r = await call('open_mf4', {'path': path});
    final start = r['start'] as num?;
    mf4Start = start == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch((start * 1000).round());
    return [
      for (final s in r['signals'] as List)
        SignalInfo.fromJson((s as Map).cast<String, dynamic>())
    ];
  }

  /// Metadata of one channel with its min/max filled in, which means
  /// decoding it. Only the channels a widget points at are worth that.
  Future<SignalInfo> describe(String name) async =>
      SignalInfo.fromJson(await call('describe', {'name': name}));

  /// Fetches a curve once and keeps it; repeat calls are free.
  Future<SignalCurve> curve(String name) async {
    final hit = _curves[name];
    if (hit != null) return hit;
    final r = await call('signal', {'name': name, 'known': [..._times.keys]});
    final key = r['tkey'] as String?;
    var t = key == null ? null : _times[key];
    if (t == null || r['t'] != null) t = _f32(r['t']!);
    if (key != null) _times[key] = t;
    return _curves[name] = SignalCurve(name, t, _f32(r['v']!));
  }

  /// Curves a widget's data-processing code produces, keyed by the output
  /// variable it assigned. Cached per snippet: the run walks every sample of
  /// every channel the code touches.
  Future<Map<String, SignalCurve>> process(String code) async {
    final hit = _processed[code];
    if (hit != null) return hit;
    final r = await call('process', {'code': code});
    final t = _f32(r['t']!);
    return _processed[code] = {
      for (final e in (r['outputs'] as Map).entries)
        '${e.key}': SignalCurve('${e.key}', t, _f32(e.value!))
    };
  }

  /// Widget type schemas, fetched once. Defining them in Python and rendering
  /// the form in Dart keeps one source of truth per widget.
  Future<List<WidgetType>> widgetTypes() async {
    final r = await call('widget_types');
    return [
      for (final t in r['types'] as List)
        WidgetType.fromJson((t as Map).cast<String, dynamic>())
    ];
  }

  /// Shipped widget presets, as the PyQt `load_widget_preset` reads them.
  Future<List<Preset>> presets() async {
    final r = await call('presets');
    return [
      for (final p in r['presets'] as List)
        Preset.fromJson((p as Map).cast<String, dynamic>())
    ];
  }

  /// Projected GPS trace for a course widget. Cached per parameter set: the
  /// projection walks the whole track and only changes when the widget is
  /// reconfigured or a new file is loaded.
  Future<CoursePath> coursePath(Map<String, dynamic> params) async {
    final key = jsonEncode(params);
    final hit = _courses[key];
    if (hit != null) return hit;
    final r = await call('course_path', params);
    return _courses[key] = CoursePath.fromJson(r);
  }

  Future<Map<String, dynamic>> loadSettings() => call('load_settings');

  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> values) =>
      call('save_settings', values);

  Future<Map<String, dynamic>> rememberRecent(String kind, String path) =>
      call('remember_recent', {'kind': kind, 'path': path});

  Future<Map<String, dynamic>> loadConfig(String path) =>
      call('load_config', {'path': path});

  Future<void> saveConfig(String path, Map<String, dynamic> data) =>
      call('save_config', {'path': path, ...data});

  /// An array off the wire: raw bytes, or base64 from a hand-written reply.
  static Float32List _f32(Object blob) => _bytes(blob).buffer.asFloat32List();

  static Uint8List _bytes(Object blob) =>
      blob is Uint8List ? blob : base64Decode(blob as String);

  Future<void> dispose() async {
    await _proc.stdin.close();
    _proc.kill();
  }
}

/// Splits the bridge's stdout into messages: a JSON line, then the raw bytes
/// of the arrays it lists under `bin`, each swapped in for its `{"$bin": i}`.
class FrameReader {
  Uint8List _buf = Uint8List(1 << 16);
  int _len = 0;

  void add(List<int> chunk, void Function(Map<String, dynamic>) onMessage) {
    if (_len + chunk.length > _buf.length) {
      var size = _buf.length;
      while (size < _len + chunk.length) {
        size *= 2;
      }
      _buf = Uint8List(size)..setRange(0, _len, _buf);
    }
    _buf.setRange(_len, _len + chunk.length, chunk);
    _len += chunk.length;

    var at = 0;
    while (true) {
      var nl = at;
      while (nl < _len && _buf[nl] != 10) {
        nl++;
      }
      if (nl == _len) break;
      final msg =
          jsonDecode(utf8.decode(_buf.sublist(at, nl))) as Map<String, dynamic>;
      final sizes = [for (final n in msg.remove('bin') as List? ?? []) n as int];
      final end = nl + 1 + sizes.fold<int>(0, (a, n) => a + n);
      if (end > _len) break; // body still arriving; the line is re-read then
      var p = nl + 1;
      final blobs = [
        // sublist copies: a Float32List view needs its own aligned buffer.
        for (final n in sizes) _buf.sublist(p, p += n),
      ];
      onMessage(blobs.isEmpty ? msg : _fill(msg, blobs) as Map<String, dynamic>);
      at = end;
    }
    if (at > 0) {
      _buf.setRange(0, _len - at, _buf, at);
      _len -= at;
    }
  }

  static Object? _fill(Object? o, List<Uint8List> blobs) {
    if (o is Map) {
      final i = o[r'$bin'];
      if (i is int && o.length == 1) return blobs[i];
      return <String, dynamic>{
        for (final e in o.entries) '${e.key}': _fill(e.value, blobs)
      };
    }
    if (o is List) return [for (final v in o) _fill(v, blobs)];
    return o;
  }
}

class BridgeError implements Exception {
  BridgeError(this.message);
  final String message;
  @override
  String toString() => 'BridgeError: $message';
}


/// One configurable parameter of a widget, as declared in Python.
class FieldDef {
  FieldDef.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String,
        type = j['type'] as String,
        _label = j['label'] as String,
        defaultValue = j['default'],
        min = (j['min'] as num?)?.toDouble(),
        max = (j['max'] as num?)?.toDouble(),
        step = (j['step'] as num?)?.toDouble(),
        options = [for (final o in j['options'] as List) o as String],
        _optionLabels = [
          for (final o in j['option_labels'] as List? ?? const []) o as String
        ],
        group = j['group'] as String?,
        _description = j['description'] as String? ?? '',
        required = j['required'] as bool? ?? false;

  final String name, type, _label;
  final Object? defaultValue;
  final double? min, max, step;
  final List<String> options;
  final List<String> _optionLabels;
  final String? group;
  final String _description;
  final bool required;

  /// Shown in the UI language; the schema is English.
  String get label => tr(_label);
  String get description => tr(_description);

  /// What the UI shows for [option], a value configs store as is.
  String optionLabel(String option) {
    final i = options.indexOf(option);
    return tr(i >= 0 && i < _optionLabels.length ? _optionLabels[i] : option);
  }
}

class WidgetType {
  WidgetType.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String,
        fields = [
          for (final f in j['fields'] as List)
            FieldDef.fromJson((f as Map).cast<String, dynamic>())
        ];

  final String name;
  final List<FieldDef> fields;

  Map<String, dynamic> get defaults =>
      {for (final f in fields) f.name: f.defaultValue};
}


class Preset {
  Preset.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String,
        description = j['description'] as String? ?? '',
        widgets = [
          for (final w in j['widgets'] as List)
            (w as Map).cast<String, dynamic>()
        ];

  final String name, description;
  final List<Map<String, dynamic>> widgets;
}


/// A GPS trace projected into the unit square, with optional per-point colour.
class CoursePath {
  CoursePath.fromJson(Map<String, dynamic> j)
      : t = Bridge._f32(j['t']!),
        x = Bridge._f32(j['x']!),
        y = Bridge._f32(j['y']!),
        colors = j['colors'] == null
            ? null
            : Bridge._bytes(j['colors']!).buffer.asUint32List(),
        laps = [
          for (final l in j['laps'] as List)
            (start: ((l as List)[0] as num).toDouble(),
             end: (l[1] as num).toDouble())
        ],
        finish = j['finish'] == null
            ? null
            : Offset(((j['finish'] as List)[0] as num).toDouble(),
                ((j['finish'] as List)[1] as num).toDouble()),
        view = j['view'] == null
            ? null
            : [for (final v in j['view'] as List) (v as num).toDouble()];

  final Float32List t, x, y;
  final Uint32List? colors;
  final List<({double start, double end})> laps;
  final Offset? finish;

  /// The projected view box as `[latMin, latMax, lonMin, lonMax]`, or null for
  /// a course built before the bridge reported it.
  final List<double>? view;

  /// (lat, lon) of a point in unit-square coordinates. The cos(phi0) factor
  /// cancels out of the x mapping, so the box alone inverts the projection.
  (double, double)? geoAt(Offset u) {
    final v = view;
    if (v == null) return null;
    return (v[1] - u.dy * (v[1] - v[0]), v[2] + u.dx * (v[3] - v[2]));
  }

  /// The inverse of [geoAt]: where a lat/lon lands on the unit square.
  Offset? unitOf(double lat, double lon) {
    final v = view;
    if (v == null || v[1] == v[0] || v[3] == v[2]) return null;
    return Offset((lon - v[2]) / (v[3] - v[2]), (v[1] - lat) / (v[1] - v[0]));
  }

  bool get isEmpty => t.isEmpty;

  /// Index of the sample nearest [time]. Binary search: a course carries tens
  /// of thousands of points and this runs once per rendered frame.
  int indexAt(double time) {
    if (t.isEmpty) return 0;
    if (time <= t.first) return 0;
    if (time >= t.last) return t.length - 1;
    final lo = _bracket(t, time), hi = lo + 1;
    return (time - t[lo]).abs() <= (t[hi] - time).abs() ? lo : hi;
  }

  /// Interpolated position at [time], in unit-square coordinates.
  ///
  /// The trace is downsampled on the Python side (`downsample_factor`), so
  /// snapping to the nearest stored point makes the marker step along in
  /// jumps and trail behind the video. `update_car_position` projects the
  /// current lat/lon instead, which is smooth -- interpolating between the two
  /// neighbouring points gives the same thing from the data already here.
  Offset positionAt(double time) {
    if (t.isEmpty) return Offset.zero;
    if (t.length == 1 || time <= t.first) return Offset(x.first, y.first);
    if (time >= t.last) return Offset(x.last, y.last);
    final lo = _bracket(t, time), hi = lo + 1;
    final span = t[hi] - t[lo];
    if (span <= 0) return Offset(x[lo], y[lo]);
    final r = (time - t[lo]) / span;
    return Offset(x[lo] + (x[hi] - x[lo]) * r, y[lo] + (y[hi] - y[lo]) * r);
  }

  /// Laps completed by [time], and the elapsed time in the current one.
  ({int completed, double? best, double? current, double? last}) lapInfo(
      double time) {
    final done = [for (final l in laps) if (l.end <= time) l.end - l.start];
    double? best;
    for (final d in done) {
      if (best == null || d < best) best = d;
    }
    double? current;
    for (final l in laps) {
      if (l.start <= time && time < l.end) current = time - l.start;
    }
    return (
      completed: done.length,
      best: best,
      current: current,
      last: done.isEmpty ? null : done.last,
    );
  }

  /// Distance travelled along the trace up to each sample.
  ///
  /// ponytail: in unit-square lengths, not metres. x and y are scaled
  /// separately, so this is skewed -- but every lap shares the skew, and the
  /// delta only ever compares laps with each other.
  late final Float64List _dist = () {
    final d = Float64List(t.length);
    for (var i = 1; i < t.length; i++) {
      final dx = x[i] - x[i - 1], dy = y[i] - y[i - 1];
      d[i] = d[i - 1] + math.sqrt(dx * dx + dy * dy);
    }
    return d;
  }();

  /// Linear interpolation of [ys] over [xs] at [at]; [xs] must be sorted.
  static double _interp(List<double> xs, List<double> ys, double at) {
    if (at <= xs.first) return ys.first;
    if (at >= xs.last) return ys.last;
    final lo = _bracket(xs, at), hi = lo + 1;
    final span = xs[hi] - xs[lo];
    if (span <= 0) return ys[lo];
    return ys[lo] + (ys[hi] - ys[lo]) * (at - xs[lo]) / span;
  }

  /// Seconds behind (+) or ahead (-) of the session's best lap at the same
  /// point of the track, or null outside a lap.
  ///
  /// Same point = same distance since the lap started. The cumulative
  /// distance never decreases, so the best lap's time at that distance is one
  /// inverse interpolation over the whole trace.
  double? deltaAt(double time) {
    if (t.length < 2 || laps.length < 2) return null;
    ({double start, double end})? best, now;
    for (final l in laps) {
      if (best == null || l.end - l.start < best.end - best.start) best = l;
      if (l.start <= time && time < l.end) now = l;
    }
    if (best == null || now == null) return null;
    double dAt(double s) => _interp(t, _dist, s);
    final target = dAt(best.start) + dAt(time) - dAt(now.start);
    // A lap that has run further than the best lap ever did compares against
    // the best lap's finish.
    final atBest = target >= dAt(best.end)
        ? best.end
        : _interp(_dist, t, target).clamp(best.start, best.end);
    return (time - now.start) - (atBest - best.start);
  }

  /// Fastest lap over the whole file, including laps not yet driven by now.
  double? get sessionBest {
    double? best;
    for (final l in laps) {
      final d = l.end - l.start;
      if (best == null || d < best) best = d;
    }
    return best;
  }

  /// How many recent laps the overlay lists.
  static const recentLapHistory = 3;

  /// The three overlay lines `LapTracker.format_overlay_text` produces.
  ///
  /// Best is the session best over the whole file, not just the laps driven so
  /// far -- that is what the PyQt build shows, because the crossings are
  /// precomputed before playback starts.
  List<String> overlayLines(double time) {
    String secs(double v) => '${v.toStringAsFixed(2)}s';

    final best = sessionBest, current = lapInfo(time).current;
    final done = [for (final l in laps) if (l.end <= time) l.end - l.start];
    final recent = done.reversed.take(recentLapHistory).map(secs).toList();

    return [
      '${tr('Best')}: ${best == null ? '--' : secs(best)}',
      '${tr('Current')}: ${current == null ? '--' : secs(current)}',
      recent.isEmpty
          ? '${tr('Last')} $recentLapHistory: --'
          : '${tr('Last')} ${recent.length}: ${recent.join(' / ')}',
    ];
  }
}
