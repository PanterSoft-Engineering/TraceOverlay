import 'dart:math' as math;
import 'dart:ui' as ui;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../bridge.dart';
import '../app_icons.dart';
import '../l10n.dart';
import '../model.dart';

/// Resolves an asset path from a config.
///
/// Configs store paths like `assets/icons/steeringWheel.png`, relative to the
/// checkout. A launched .app has cwd `/`, so a bare relative path finds
/// nothing and the widget shows its "missing image" placeholder forever.
///
/// Called per frame, so hits are remembered rather than re-checked on disk.
/// ponytail: misses are not cached, so a missing image keeps probing; a
/// deleted image keeps its stale hit until restart.
File? resolveAsset(String path) {
  if (path.isEmpty) return null;
  final key = '${Bridge.root}|$path';
  final hit = _assetHits[key];
  if (hit != null) return hit;
  final found = _findAsset(path);
  if (found != null) _assetHits[key] = found;
  return found;
}

final _assetHits = <String, File>{};

File? _findAsset(String path) {
  final direct = File(path);
  if (direct.isAbsolute) return direct.existsSync() ? direct : null;
  if (direct.existsSync()) return direct;
  final root = Bridge.root;
  if (root == null) return null;
  final fromRoot = File('$root/$path');
  return fromRoot.existsSync() ? fromRoot : null;
}

/// Room under an indicator for its label, which `add_text` puts below the
/// circle rather than inside it.
double _indicatorLabelHeight(WidgetSpec spec) {
  if (spec.str('text').isEmpty) return 0;
  final d = spec.num_('diameter', 50);
  return (d * 0.28 < 9 ? 9.0 : d * 0.28) * 1.6 + 8;
}

/// The PyQt build's palette (`widgets/design_constants.py`), so a widget that
/// moved over looks like the same widget.
abstract final class QtColors {
  static const success = Color(0xFF00FF00);
  static const danger = Color(0xFFFF3333);
  static const secondary = Color(0xFFFF8800);
  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFCCCCCC);
  static const gaugeTrack = Color(0xFF3C3C3C);
  static const borderSubtle = Color(0xFF666666);
}

/// Height the value label under a bar needs, matching SimpleBarComponent's
/// font sizing of `max(FONT_SIZE_XS, bar_width * 0.22)`.
double _barLabelHeight(WidgetSpec spec) => _barFontSize(spec) * 1.6 + 4;

double _barFontSize(WidgetSpec spec) {
  final w = spec.num_('bar_width', 50);
  return w * 0.22 < 9 ? 9 : w * 0.22;
}

/// Reads a `#RRGGBB` schema colour; falls back rather than throwing, because a
/// hand-edited config must not take the whole overlay down.
Color hexColor(Object? v, [Color fallback = Colors.white]) {
  if (v is! String) return fallback;
  final h = v.replaceAll('#', '');
  final n = int.tryParse(h, radix: 16);
  if (n == null) return fallback;
  return h.length <= 6 ? Color(0xFF000000 | n) : Color(n);
}

/// A number without a pointless `.0`: `2` rather than `2.0`, `2.5` as is.
String _trim(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

/// Dead space a painter leaves around what it actually draws, so move-mode
/// chrome can hug the drawing instead of the layout box. Only the gauge has
/// any: it insets its dial by 8% of the box, as `GaugeWidget.paint` does.
EdgeInsets paintedInset(WidgetSpec spec) => spec.type == 'Gauge Widget'
    ? EdgeInsets.all(spec.num_('size', 160) * 0.08)
    : EdgeInsets.zero;

/// Renders one placed widget. `read` returns the current value of a signal, or
/// null when it is unset or has no data.
class OverlayRenderer extends StatelessWidget {
  const OverlayRenderer({
    super.key,
    required this.spec,
    required this.read,
    this.course,
    this.dataTime = 0,
    this.magnifier,
    this.units = const {},
    this.curves = const {},
    this.onPreviewTap,
    this.recordingStart,
    this.timestampOffset = 0,
  });

  /// [spec] drawn from what [state] has loaded right now. Export overrides
  /// [read] and [dataTime] to render another instant.
  factory OverlayRenderer.live(
    AppState state,
    WidgetSpec spec, {
    double? Function(String signalName)? read,
    double? dataTime,
    Widget Function(Size)? magnifier,
  }) =>
      OverlayRenderer(
        spec: spec,
        read: read ?? state.value,
        course: state.courseFor(spec),
        recordingStart: state.bridge?.mf4Start,
        timestampOffset: state.timestampOffset,
        dataTime: dataTime ?? state.dataTime,
        units: state.units,
        curves: state.curves,
        magnifier: magnifier,
      );

  final WidgetSpec spec;
  final double? Function(String signalName) read;

  /// Projected GPS trace, for a course widget.
  final CoursePath? course;

  /// Current position on the data clock, for widgets that show history.
  final double dataTime;

  /// Builds the magnified video for a zoom widget at the given size. Only the
  /// dash screen can supply this -- it is the only place that knows where the
  /// video is on screen.
  final Widget Function(Size)? magnifier;

  /// Signal name to MF4 unit. Bars, gauges and charts print it beside the
  /// value, as `globals.format_signal_value` does.
  final Map<String, String> units;

  /// Full curves, for widgets that draw history rather than a single value.
  final Map<String, SignalCurve> curves;

  /// Called with the tapped point in unit-square coordinates: picks the lap
  /// trigger off a course preview, or the absolute-value label's corner off a
  /// G-force preview. Null makes the preview non-interactive.
  final void Function(Offset unit)? onPreviewTap;

  /// When the MF4 started recording, for a clock showing wall time.
  final DateTime? recordingStart;

  /// Seconds from the video clock to the data clock, so a clock can show
  /// video time while everything else runs on [dataTime].
  final double timestampOffset;

  String unitOf(String name) => units[name] ?? '';

  double? v(String field) => read(spec.str(field));

  @override
  Widget build(BuildContext context) {
    switch (spec.type) {
      case 'Text Widget':
        return _text();
      case 'Gauge Widget':
        return _paint(
          Size(spec.num_('size', 160), spec.num_('size', 160)),
          GaugePainter(spec, v('signal_name'), unitOf(spec.str('signal_name'))),
        );
      case 'Single Bar Widget':
        return _paint(
          Size(
            spec.num_('bar_width', 50),
            spec.num_('bar_height', 100) + _barLabelHeight(spec),
          ),
          SingleBarPainter(spec, v('signal_name'), unitOf),
        );
      case 'Dual Bar Widget':
        return _paint(
          // Bar 1 full width, bars 2 and 3 half width sharing the next slot,
          // exactly as DualBarWidget.set_bar_positions lays them out.
          Size(
            spec.num_('bar_width', 50) * 2 + spec.num_('spacing', 8),
            spec.num_('bar_height', 100) + _barLabelHeight(spec),
          ),
          DualBarPainter(
            spec,
            v('signal1_name'),
            v('signal2_name'),
            v('signal3_name'),
            unitOf,
          ),
        );
      case 'AWD Distribution Widget':
        return _paint(
          Size(
            spec.num_('bar_width', 50) * 2 + spec.num_('H_spacing', 16),
            spec.num_('bar_height', 100) * 2 + spec.num_('V_spacing', 8),
          ),
          AwdPainter(spec, [
            v('fl_signal'),
            v('fr_signal'),
            v('rl_signal'),
            v('rr_signal'),
          ]),
        );
      case 'G-Force Widget':
        final here = gForceAt(dataTime);
        final d = spec.num_('diameter', 100);
        // The box holds the dial plus whatever room the label needs beside it.
        final pad = GForcePainter.padFor(spec);
        final size = Size(d + pad.horizontal, d + pad.vertical);
        final painted = _paint(
          size,
          GForcePainter(spec, here?.dx, here?.dy, trail: _gForceTrail()),
        );
        if (onPreviewTap == null || !spec.flag('show_absolute')) return painted;
        // Tap or drag anywhere in the box to move the absolute-value label.
        // This takes the drag from the preview's InteractiveViewer; the dial
        // has nothing to pan to, and scroll still zooms. Half a dial of slack
        // either way: the label is meant to be able to sit beside the circle.
        Offset clampUnit(Offset u) =>
            Offset(u.dx.clamp(-0.5, 1.5), u.dy.clamp(-0.5, 1.5));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (e) => onPreviewTap!(
            clampUnit(
              Offset(
                (e.localPosition.dx - pad.left) / d,
                (e.localPosition.dy - pad.top) / d,
              ),
            ),
          ),
          // A drag moves by its own delta rather than jumping to the pointer:
          // the box grows as the label leaves the dial, which shifts the dial
          // under a pointer-following label and makes it run away.
          onPanUpdate: (e) => onPreviewTap!(
            clampUnit(
              Offset(
                spec.num_('abs_x', 0) + e.delta.dx / d,
                spec.num_('abs_y', 0) + e.delta.dy / d,
              ),
            ),
          ),
          child: painted,
        );
      case 'Indicator Widget':
        return _paint(
          Size(
            spec.num_('diameter', 50),
            spec.num_('diameter', 50) + _indicatorLabelHeight(spec),
          ),
          IndicatorPainter(spec, v('signal_name')),
        );
      case 'Shift Light Widget':
        return _paint(
          _shiftLightSize(),
          ShiftLightPainter(spec, v('signal_name')),
        );
      case 'Signal Table Widget':
        return _signalTable();
      case 'Chart Widget':
        return _paint(
          Size(spec.num_('width', 400), spec.num_('height', 200)),
          ChartPainter(spec, curves, dataTime, unitOf),
        );
      case 'Course Widget':
        final size = Size(spec.num_('width', 500), spec.num_('height', 500));
        final painted = _paint(size, CoursePainter(spec, course, dataTime));
        if (onPreviewTap == null) return painted;
        final pad = CoursePainter.padFor(spec);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => onPreviewTap!(
            Offset(
              ((d.localPosition.dx - pad) / (size.width - 2 * pad)).clamp(
                0.0,
                1.0,
              ),
              ((d.localPosition.dy - pad) / (size.height - 2 * pad)).clamp(
                0.0,
                1.0,
              ),
            ),
          ),
          child: painted,
        );
      case 'Rotation Widget':
        return _rotation();
      case 'Zoom Widget':
        return _zoom(context);
      case 'State Widget':
        return _state();
      case 'Lap Timer Widget':
        return _lapTimer();
      case 'Clock Widget':
        return _clock();
      case 'Corner Widget':
        final w = spec.num_('size', 160);
        return _paint(
          Size(w, w * 1.3),
          CornerPainter(spec, [
            v('fl_signal'),
            v('fr_signal'),
            v('rl_signal'),
            v('rr_signal'),
          ]),
        );
      case 'XY Widget':
        return _paint(
          Size(spec.num_('width', 200), spec.num_('height', 200)),
          XyPainter(spec, _xyTrail(), unitOf),
        );
      default:
        return _placeholder(context);
    }
  }

  /// The filtered reading at [t], in the channel's own units.
  ///
  /// Public so the filtering can be checked without rasterising a widget.
  ///
  /// `_update_dot` averages the last `filter_window` samples before plotting;
  /// reading the raw sample instead makes the dot jitter on accelerometer
  /// noise, and the trail with it. Conversion and clamping stay in the
  /// painter, which is where the dial geometry lives.
  Offset? gForceAt(double t) {
    final cx = curves[spec.str('gforce_x_signal')];
    final cy = curves[spec.str('gforce_y_signal')];
    if (cx == null || cy == null) {
      // No curve loaded: fall back to whatever the caller can read.
      final rx = read(spec.str('gforce_x_signal'));
      final ry = read(spec.str('gforce_y_signal'));
      return rx == null || ry == null ? null : Offset(rx, ry);
    }
    final window = spec.num_('filter_window', 1).toInt();
    final x = cx.averageAt(t, window), y = cy.averageAt(t, window);
    return x.isNaN || y.isNaN ? null : Offset(x, y);
  }

  /// Filtered positions over the last `retention_time` ms.
  ///
  /// The PyQt build accumulates these as playback runs; the curves are already
  /// in memory here, so the trail is sampled from them and survives a seek.
  List<Offset> _gForceTrail() {
    final seconds = spec.num_('retention_time', 1000) / 1000;
    if (seconds <= 0) return const [];
    // Enough points that the stroked path reads as a smooth streak.
    const samples = 40;
    final out = <Offset>[];
    for (var i = 0; i < samples; i++) {
      final t = dataTime - seconds * (1 - i / (samples - 1));
      if (t < 0) continue;
      final p = gForceAt(t);
      if (p != null) out.add(p);
    }
    return out;
  }

  Size _shiftLightSize() {
    final n = spec.num_('led_count', 10);
    final s = spec.num_('led_size', 18);
    final gap = spec.num_('spacing', 4);
    return Size(
      n * s + (n - 1) * gap,
      s + (spec.flag('show_value', true) ? 22 : 0),
    );
  }

  Widget _paint(Size size, CustomPainter painter) => SizedBox(
    width: size.width,
    height: size.height,
    child: CustomPaint(painter: painter, size: size),
  );

  Widget _text() {
    final value = v('signal_name');
    final label = spec.str('text', 'Value');
    return _Chip(
      child: Text(
        '$label${value == null ? "" : "  ${value.toStringAsFixed(1)}"}',
        style: TextStyle(
          fontSize: spec.num_('text_size', 12) * 1.4,
          fontWeight: FontWeight.w600,
          color: hexColor(spec.params['text_color']),
          shadows: const [Shadow(blurRadius: 6, color: Colors.black87)],
        ),
      ),
    );
  }

  Widget _signalTable() {
    final rows = <Widget>[];
    final decimals = spec.num_('decimals', 1).toInt();
    for (var i = 1; i <= 6; i++) {
      final name = spec.str('signal${i}_name');
      if (name.isEmpty) continue;
      final value = read(name);
      rows.add(
        SizedBox(
          height: spec.num_('row_height', 22),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  spec.str('label$i').isEmpty
                      ? spec.labelFor('signal${i}_name')
                      : spec.str('label$i'),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: hexColor(spec.params['text_color']),
                  ),
                ),
              ),
              Text(
                value?.toStringAsFixed(decimals) ?? '—',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: hexColor(spec.params['text_color']),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      width: spec.num_('width', 220),
      child: _Chip(
        opaque: spec.flag('show_background', true),
        child: Column(mainAxisSize: MainAxisSize.min, children: rows),
      ),
    );
  }

  /// An image rotated by its signal, clamped to the configured sweep.
  Widget _rotation() {
    final w = spec.num_('width', 100), h = spec.num_('height', 100);
    final path = spec.str('image_path');
    final left = spec.num_('max_angle_left', -90);
    final right = spec.num_('max_angle_right', 90);
    var angle = (v('signal_name') ?? 0).clamp(
      left < right ? left : right,
      left < right ? right : left,
    );
    if (spec.flag('invert_direction')) angle = -angle;
    final file = resolveAsset(path);
    final image = file == null
        ? AppIcon(
            AppIcons.imageMissing,
            size: w < h ? w : h,
            color: Colors.white24,
          )
        : Image.file(file, width: w, height: h, fit: BoxFit.contain);
    return SizedBox(
      width: w,
      height: h,
      child: Transform.rotate(
        // Keyed so the rotation is addressable: Image and the layout wrap the
        // subtree in Transforms of their own.
        key: const ValueKey('rotation'),
        angle: angle * math.pi / 180,
        child: image,
      ),
    );
  }

  /// Magnifies the video underneath, as the PyQt ZoomWidget does.
  Widget _zoom(BuildContext context) {
    final size = Size(spec.num_('width', 240), spec.num_('height', 180));
    final border = hexColor(spec.params['border_color']);
    return Container(
      width: size.width,
      height: size.height,
      decoration: BoxDecoration(border: Border.all(color: border, width: 2)),
      child: ClipRect(
        child: magnifier?.call(size) ?? const ColoredBox(color: Colors.black26),
      ),
    );
  }

  /// Samples of (x, y) over the last `retention_time` seconds, oldest first;
  /// the last one is the current position.
  List<Offset> _xyTrail() {
    final cx = curves[spec.str('x_signal')];
    final cy = curves[spec.str('y_signal')];
    if (cx == null || cy == null) {
      final x = v('x_signal'), y = v('y_signal');
      return x == null || y == null ? const [] : [Offset(x, y)];
    }
    final seconds = spec.num_('retention_time', 5);
    final n = seconds > 0 ? 120 : 1;
    final out = <Offset>[];
    for (var i = 0; i < n; i++) {
      final t = n == 1 ? dataTime : dataTime - seconds * (1 - i / (n - 1));
      if (t < 0) continue;
      final x = cx.at(t), y = cy.at(t);
      if (!x.isNaN && !y.isNaN) out.add(Offset(x, y));
    }
    return out;
  }

  TextStyle _overlayText(
    double size,
    Color color, [
    FontWeight weight = FontWeight.w700,
  ]) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
    shadows: const [Shadow(blurRadius: 6, color: Colors.black87)],
  );

  /// The text for the signal's current value from the `states` table, or the
  /// rounded value itself when the table has no entry for it.
  Widget _state() {
    final value = v('signal_name');
    final key = value != null && value.isFinite ? value.round() : null;
    final match = key == null ? null : parseStates(spec.str('states'))[key];
    final size = spec.num_('text_size', 24);
    final label = spec.str('label');
    return _Chip(
      opaque: spec.flag('show_background', true),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label.isNotEmpty)
            Text(
              label,
              style: _overlayText(
                size * 0.4 < 9 ? 9 : size * 0.4,
                QtColors.textSecondary,
                FontWeight.w500,
              ),
            ),
          Text(
            match?.text ?? key?.toString() ?? '—',
            style: _overlayText(
              size,
              match?.color ?? hexColor(spec.params['default_color']),
              FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  /// Current lap time, delta to the session best, last and best lap, from the
  /// lap trigger of a course widget.
  Widget _lapTimer() {
    final c = course;
    final info = c?.lapInfo(dataTime);
    final best = c?.sessionBest;
    final size = spec.num_('text_size', 22);
    final small = size * 0.55 < 9 ? 9.0 : size * 0.55;
    final color = hexColor(spec.params['text_color']);
    final delta = spec.flag('show_delta', true) ? c?.deltaAt(dataTime) : null;
    return _Chip(
      opaque: spec.flag('show_background', true),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (spec.flag('show_lap_number', true))
            Text(
              '${tr('Runde', 'Lap')} '
              '${info?.current == null ? '--' : info!.completed + 1}',
              style: _overlayText(
                small,
                QtColors.textSecondary,
                FontWeight.w500,
              ),
            ),
          Text(formatLapTime(info?.current), style: _overlayText(size, color)),
          if (spec.flag('show_delta', true))
            Text(
              formatDelta(delta),
              style: _overlayText(
                small * 1.2,
                delta == null
                    ? QtColors.textSecondary
                    : delta > 0
                    ? QtColors.danger
                    : QtColors.success,
              ),
            ),
          if (spec.flag('show_last', true))
            Text(
              'Last ${formatLapTime(info?.last)}',
              style: _overlayText(small, color, FontWeight.w500),
            ),
          if (spec.flag('show_best', true))
            Text(
              'Best ${formatLapTime(best)}',
              style: _overlayText(small, color, FontWeight.w500),
            ),
        ],
      ),
    );
  }

  Widget _clock() {
    final millis = spec.flag('show_millis');
    final String text;
    switch (spec.str('mode', 'Videozeit')) {
      case 'Uhrzeit (MF4)':
        // ponytail: assumes the data clock starts at the header's start time,
        // which is how asammdf reports timestamps. Wrong for a file whose
        // master channel carries its own offset.
        final wall = recordingStart?.add(
          Duration(microseconds: (dataTime * 1e6).round()),
        );
        text = wall == null
            ? '--:--:--'
            : formatClock(
                wall.hour * 3600 +
                    wall.minute * 60 +
                    wall.second +
                    wall.millisecond / 1000,
                millis,
                hours: true,
              );
      case 'Datenzeit':
        text = formatClock(dataTime, millis);
      default:
        text = formatClock(dataTime - timestampOffset, millis);
    }
    return _Chip(
      opaque: spec.flag('show_background', true),
      child: Text(
        '${spec.str('prefix')}$text',
        style: _overlayText(
          spec.num_('text_size', 16),
          hexColor(spec.params['text_color']),
          FontWeight.w600,
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) => _Chip(
    child: Text(
      '${spec.type}\n(not yet ported)',
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.labelSmall,
    ),
  );
}

/// Rounded translucent backing so overlay text stays readable on bright video.
class _Chip extends StatelessWidget {
  const _Chip({required this.child, this.opaque = true});

  final Widget child;
  final bool opaque;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: opaque
        ? BoxDecoration(
            color: Colors.black.withValues(alpha: .45),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: .12)),
          )
        : null,
    child: child,
  );
}

/// A state widget's `wert=Text[:#Farbe]; ...` table, keyed by integer value.
/// Malformed entries are skipped: a typo must not take the overlay down.
Map<int, ({String text, Color? color})> parseStates(String table) {
  final out = <int, ({String text, Color? color})>{};
  for (final entry in table.split(RegExp(r'[;\n]'))) {
    final eq = entry.indexOf('=');
    if (eq < 0) continue;
    final key = int.tryParse(entry.substring(0, eq).trim());
    if (key == null) continue;
    var text = entry.substring(eq + 1).trim();
    Color? color;
    final at = text.lastIndexOf(':#');
    if (at >= 0) {
      color = hexColor(text.substring(at + 1));
      text = text.substring(0, at).trim();
    }
    out[key] = (text: text, color: color);
  }
  return out;
}

/// `m:ss.mmm`, or dashes for no lap.
String formatLapTime(double? seconds) {
  if (seconds == null || !seconds.isFinite) return '-:--.---';
  final ms = (seconds * 1000).round();
  return '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}'
      '.${(ms % 1000).toString().padLeft(3, '0')}';
}

/// Signed to the hundredth: `+0.23` is slower than the reference.
String formatDelta(double? d) =>
    d == null ? '±-.--' : '${d >= 0 ? '+' : '−'}${d.abs().toStringAsFixed(2)}';

/// `mm:ss`, `hh:mm:ss` past an hour or when [hours] is set, with optional
/// milliseconds.
String formatClock(double seconds, bool millis, {bool hours = false}) {
  final ms = (seconds.abs() * 1000).round();
  String two(int n) => n.toString().padLeft(2, '0');
  final h = ms ~/ 3600000, m = ms ~/ 60000 % 60, s = ms ~/ 1000 % 60;
  var out = hours || h > 0
      ? '${two(h)}:${two(m)}:${two(s)}'
      : '${two(m)}:${two(s)}';
  if (millis) out += '.${(ms % 1000).toString().padLeft(3, '0')}';
  return seconds < 0 ? '-$out' : out;
}

// ── Painters ──────────────────────────────────────────────────────────────

double _frac(double? value, double min, double max) {
  if (value == null) return 0;
  if (max == min) return 0;
  return ((value - min) / (max - min)).clamp(0.0, 1.0);
}

/// Faithful to `GaugeWidget.paint`: arc track, coloured fill, major and minor
/// ticks with numbers on the majors, a triangular needle with a hub, and the
/// value, unit and label stacked in the middle.
/// Recorded gauge faces, keyed by everything on them. See [GaugePainter._dial].
final _dialCache = <String, ui.Picture>{};

class GaugePainter extends CustomPainter {
  GaugePainter(this.spec, this.value, this.signalUnit);
  final WidgetSpec spec;
  final double? value;
  final String signalUnit;

  /// (start, span) in degrees, 0 deg = 3 o'clock, counter-clockwise positive,
  /// as `_compute_angle_range` returns.
  (double, double) get _angles => switch (spec.str('style', 'Dreiviertel')) {
    'Voll' => (270.0, 360.0),
    'Halbbogen' => (180.0, 180.0),
    _ => (225.0, 270.0),
  };

  double get _ratio =>
      _frac(value, spec.num_('min_value', 0), spec.num_('max_value', 200));

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(s / 2, s / 2);
    final margin = s * 0.08;
    final radius = s / 2 - margin;
    final (start, span) = _angles;
    final penWidth = s * 0.04 < 4 ? 4.0 : s * 0.04;

    // Qt measures angles counter-clockwise with y up; Flutter measures them
    // clockwise with y down. Negating the start converts the angle, but the
    // sweep must stay positive: the gauge runs from its start angle *downwards*
    // in Qt terms, which is clockwise on screen. Negating both made the
    // coloured arc grow the wrong way round the dial.
    final arcRect = Rect.fromCircle(center: c, radius: radius - 4);

    // Face, empty track and tick ring: none of it depends on the value, and
    // it is by far the most drawing the gauge does -- sixty tick lines and a
    // dozen labels. Recorded once and replayed, the way CoursePainter keeps
    // its trace, so playback only pays for the arc, the needle and the text.
    canvas.drawPicture(_dial(size, c, radius, penWidth, s, arcRect));

    if (_ratio > 0) {
      canvas.drawArc(
        arcRect,
        _rad(-start),
        _rad(span * _ratio),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = penWidth
          ..color = hexColor(spec.params['arc_color'], const Color(0xFF00AAFF)),
      );
    }

    _drawNeedle(canvas, c, radius, s);
    _drawText(canvas, c, s);
  }

  /// Everything on the dial that the reading cannot change.
  ui.Picture _dial(
    Size size,
    Offset c,
    double radius,
    double penWidth,
    double s,
    Rect arcRect,
  ) {
    final (start, span) = _angles;
    final key = [
      size.width,
      size.height,
      spec.str('style', 'Dreiviertel'),
      spec.num_('tick_count', 10),
      spec.num_('min_value', 0),
      spec.num_('max_value', 200),
      spec.num_('decimals', 0),
      spec.params['bg_color'],
      spec.params['text_color'],
    ].join('\u0000');
    final hit = _dialCache[key];
    if (hit != null) return hit;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawCircle(
      c,
      radius,
      Paint()
        ..color = hexColor(spec.params['bg_color'], const Color(0xFF1A1A1A)),
    );
    canvas.drawArc(
      arcRect,
      _rad(-start),
      _rad(span),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = penWidth
        ..color = QtColors.gaugeTrack,
    );
    _drawTicks(canvas, c, radius, penWidth, s);

    // ponytail: wipe when full. A dash holds a handful of distinct dials; the
    // bound only exists so re-configuring a gauge all afternoon cannot grow it.
    if (_dialCache.length > 32) _dialCache.clear();
    return _dialCache[key] = recorder.endRecording();
  }

  static double _rad(double degrees) => degrees * math.pi / 180;

  void _drawTicks(
    Canvas canvas,
    Offset c,
    double radius,
    double penWidth,
    double s,
  ) {
    final (start, span) = _angles;
    final ticks = spec.num_('tick_count', 10).toInt().clamp(1, 60);
    const minorPerMajor = 5;
    final textColor = hexColor(spec.params['text_color']);
    final fontSize = s * 0.055 < 7 ? 7.0 : s * 0.055;
    final min = spec.num_('min_value', 0);
    final max = spec.num_('max_value', 200);
    final decimals = spec.num_('decimals', 0).toInt();

    for (var i = 0; i <= ticks * minorPerMajor; i++) {
      final frac = i / (ticks * minorPerMajor);
      final angle = _rad(start - frac * span);
      final major = i % minorPerMajor == 0;
      final len = radius * (major ? 0.12 : 0.06);
      final inner = radius - len - 2;
      final dir = Offset(math.cos(angle), -math.sin(angle));

      canvas.drawLine(
        c + dir * inner,
        c + dir * (radius - 2),
        Paint()
          ..color = textColor
          ..strokeWidth = major
              ? (penWidth * 0.5 < 1 ? 1 : penWidth * 0.5)
              : (penWidth * 0.25 < 0.5 ? 0.5 : penWidth * 0.25),
      );

      if (!major) continue;
      final tickValue = min + frac * (max - min);
      _label(
        canvas,
        tickValue.toStringAsFixed(decimals),
        c + dir * (inner - fontSize * 0.8),
        textColor,
        fontSize,
        FontWeight.w500,
      );
    }
  }

  void _drawNeedle(Canvas canvas, Offset c, double radius, double s) {
    final (start, span) = _angles;
    final angle = _rad(start - _ratio * span);
    final dir = Offset(math.cos(angle), -math.sin(angle));
    final perp = Offset(-dir.dy, dir.dx);
    final base = s * 0.018 < 2 ? 2.0 : s * 0.018;

    canvas.drawPath(
      Path()
        ..moveTo(c.dx + dir.dx * radius * 0.72, c.dy + dir.dy * radius * 0.72)
        ..lineTo(c.dx + perp.dx * base, c.dy + perp.dy * base)
        ..lineTo(c.dx - perp.dx * base, c.dy - perp.dy * base)
        ..close(),
      Paint()
        ..color = hexColor(
          spec.params['needle_color'],
          const Color(0xFFFF3333),
        ),
    );
    canvas.drawCircle(
      c,
      s * 0.035 < 3 ? 3 : s * 0.035,
      Paint()..color = hexColor(spec.params['text_color']),
    );
  }

  /// The value as the gauge shows it: clamped into the configured range, the
  /// way `update_from_signals` clamps before storing it. A signal that runs
  /// past either end reads as the end, not as a number off the dial.
  double get displayValue {
    final min = spec.num_('min_value', 0);
    final max = spec.num_('max_value', 200);
    final v = value ?? min;
    return v < min ? min : (v > max ? max : v);
  }

  void _drawText(Canvas canvas, Offset c, double s) {
    final textColor = hexColor(spec.params['text_color']);
    final decimals = spec.num_('decimals', 0).toInt();
    final valueSize = s * 0.13 < 10 ? 10.0 : s * 0.13;

    _label(
      canvas,
      displayValue.toStringAsFixed(decimals),
      Offset(c.dx, c.dy + s * 0.05 + valueSize * 0.6),
      textColor,
      valueSize,
      FontWeight.w700,
    );

    // The configured unit wins, otherwise the one from the MF4 channel.
    final unit = spec.str('unit').isNotEmpty ? spec.str('unit') : signalUnit;
    if (unit.isNotEmpty) {
      final unitSize = s * 0.07 < 7 ? 7.0 : s * 0.07;
      _label(
        canvas,
        unit,
        Offset(c.dx, c.dy + s * 0.05 + valueSize * 1.3 + unitSize * 0.6),
        textColor,
        unitSize,
        FontWeight.w500,
      );
    }
    if (spec.flag('show_label', true) && spec.str('label').isNotEmpty) {
      final labelSize = s * 0.065 < 7 ? 7.0 : s * 0.065;
      _label(
        canvas,
        spec.str('label'),
        Offset(c.dx, c.dy - s * 0.22 + labelSize * 0.6),
        textColor.withValues(alpha: .7),
        labelSize,
        FontWeight.w500,
      );
    }
  }

  @override
  bool shouldRepaint(GaugePainter old) =>
      old.value != value || old.spec != spec;
}

void _label(
  Canvas canvas,
  String text,
  Offset center,
  Color color,
  double size,
  FontWeight weight, {
  double? maxWidth,
}) {
  var tp = _measure(text, color, size, weight);
  // The unit is dropped when the slot is too tight, as SimpleBarComponent does
  // -- side-by-side bars would otherwise overlap into unreadable mush.
  if (maxWidth != null && tp.width > maxWidth && text.contains(' ')) {
    tp = _measure(text.split(' ').first, color, size, weight);
  }
  tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
}

/// Laid-out text, memoised.
///
/// Laying out a string is the single most expensive thing a painter does, and
/// most of the strings on a dash never change: a gauge lays out a dozen tick
/// labels per frame, so a dozen gauges spend the frame budget re-measuring
/// numbers that were the same last frame. Callers only paint the result and
/// read its size, so one instance per (text, style) is safe to share.
final _textCache = <String, TextPainter>{};

TextPainter _measure(String text, Color color, double size, FontWeight weight) {
  final key = '$text\u0000${color.toARGB32()}\u0000$size\u0000${weight.value}';
  final hit = _textCache[key];
  if (hit != null) return hit;
  // ponytail: wipe when full, not an LRU. Value readouts churn a new string
  // every frame, labels do not; a wipe costs one frame of re-layout and the
  // labels are back in the cache immediately.
  if (_textCache.length > 512) _textCache.clear();
  return _textCache[key] = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontWeight: weight,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
}

/// One bar as SimpleBarComponent draws it: a bordered track, a fill rising
/// from the bottom, and the value with its unit underneath.
void _bar(
  Canvas canvas,
  Rect track,
  double? value,
  double min,
  double max,
  Color color, {
  String unit = '',
  double fontSize = 11,
  bool showLabel = true,
  double? labelWidth,
}) {
  canvas.drawRect(track, Paint()..color = Colors.black54);
  final f = _frac(value, min, max);
  if (f > 0) {
    canvas.drawRect(
      Rect.fromLTRB(
        track.left,
        track.bottom - track.height * f,
        track.right,
        track.bottom,
      ),
      Paint()..color = color,
    );
  }
  canvas.drawRect(
    track,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white70,
  );

  if (!showLabel || value == null) return;
  final text = '${value.toStringAsFixed(1)}${unit.isEmpty ? '' : ' $unit'}';
  _label(
    canvas,
    text,
    Offset(track.center.dx, track.bottom + fontSize * 0.9),
    Colors.white,
    fontSize,
    FontWeight.w600,
    maxWidth: labelWidth,
  );
}

class SingleBarPainter extends CustomPainter {
  SingleBarPainter(this.spec, this.value, this.unitOf);
  final WidgetSpec spec;
  final double? value;
  final String Function(String) unitOf;

  @override
  void paint(Canvas canvas, Size size) => _bar(
    canvas,
    Rect.fromLTWH(0, 0, size.width, spec.num_('bar_height', 100)),
    value,
    spec.num_('min_value', 0),
    spec.num_('max_value', 100),
    hexColor(spec.params['color'], const Color(0xFF00FF00)),
    unit: unitOf(spec.str('signal_name')),
    fontSize: _barFontSize(spec),
    // No cap: a lone bar has the whole overlay to spill into, which is
    // what SimpleBarComponent's label_width=None means.
  );

  @override
  bool shouldRepaint(SingleBarPainter old) => old.value != value;
}

/// Bar 1 at full width; bars 2 and 3 at half width sharing the next slot.
///
/// That is what `DualBarWidget.set_bar_positions` produces: the optional third
/// bar sits flush against the second rather than occupying a slot of its own,
/// so the widget is two bar-widths wide, not three.
class DualBarPainter extends CustomPainter {
  DualBarPainter(this.spec, this.a, this.b, this.c, this.unitOf);
  final WidgetSpec spec;
  final double? a, b, c;
  final String Function(String) unitOf;

  @override
  void paint(Canvas canvas, Size size) {
    final w = spec.num_('bar_width', 50);
    final gap = spec.num_('spacing', 8);
    final h = spec.num_('bar_height', 100);
    final half = w / 2;
    final font = _barFontSize(spec);

    _bar(
      canvas,
      Rect.fromLTWH(0, 0, w, h),
      a,
      spec.num_('green_min_val', 0),
      spec.num_('green_max_val', 100),
      QtColors.success,
      unit: unitOf(spec.str('signal1_name')),
      fontSize: font,
      // The slot each bar owns, as DualBarWidget.init_ui passes it.
      labelWidth: w + gap,
    );

    _bar(
      canvas,
      Rect.fromLTWH(w + gap, 0, half, h),
      b,
      spec.num_('red_min_val', 0),
      spec.num_('red_max_val', 100),
      QtColors.danger,
      unit: unitOf(spec.str('signal2_name')),
      fontSize: font * 0.8,
      labelWidth: half,
    );

    _bar(
      canvas,
      Rect.fromLTWH(w + gap + half, 0, half, h),
      c,
      spec.num_('secondary_red_min_val', 0),
      spec.num_('secondary_red_max_val', 100),
      QtColors.secondary,
      unit: unitOf(spec.str('signal3_name')),
      fontSize: font * 0.8,
      labelWidth: half,
      showLabel: spec.str('signal3_name').isNotEmpty,
    );
  }

  @override
  bool shouldRepaint(DualBarPainter old) =>
      old.a != a || old.b != b || old.c != c;
}

/// Four bipolar bars, as `BarComponent` draws them: a zero line across the
/// middle, positive values growing up in green and negative values growing
/// down in red. Drawing `abs()` as a single upward bar loses the sign, which
/// on a torque channel is the difference between driving and recuperating.
class AwdPainter extends CustomPainter {
  AwdPainter(this.spec, this.values);
  final WidgetSpec spec;
  final List<double?> values; // fl, fr, rl, rr

  @override
  void paint(Canvas canvas, Size size) {
    final hs = spec.num_('H_spacing', 16), vs = spec.num_('V_spacing', 8);
    final w = (size.width - hs) / 2, h = (size.height - vs) / 2;
    final max = spec.num_('max_val', 100);
    final unipolar = spec.flag('unipolar');
    const at = [Offset(0, 0), Offset(1, 0), Offset(0, 1), Offset(1, 1)];
    for (var i = 0; i < 4; i++) {
      _bar(
        canvas,
        Rect.fromLTWH(at[i].dx * (w + hs), at[i].dy * (h + vs), w, h),
        values[i],
        max,
        unipolar,
      );
    }
  }

  /// Bipolar unless [unipolar], where the zero line sits on the bottom edge
  /// and the bar uses the full height for positive values.
  static void _bar(
    Canvas canvas,
    Rect track,
    double? value,
    double max,
    bool unipolar,
  ) {
    canvas.drawRect(track, Paint()..color = Colors.black54);
    final zero = unipolar ? track.bottom : track.top + track.height / 2;
    final span = unipolar ? track.height : track.height / 2;
    if (unipolar && value != null && value < 0) value = 0;

    if (value != null && max > 0 && value != 0) {
      final f = (value.abs() / max).clamp(0.0, 1.0);
      canvas.drawRect(
        value > 0
            ? Rect.fromLTRB(track.left, zero - span * f, track.right, zero)
            : Rect.fromLTRB(track.left, zero, track.right, zero + span * f),
        Paint()..color = value > 0 ? QtColors.success : QtColors.danger,
      );
    }

    canvas.drawLine(
      Offset(track.left, zero),
      Offset(track.right, zero),
      Paint()
        ..color = QtColors.textPrimary
        ..strokeWidth = 1,
    );
    canvas.drawRect(
      track,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = QtColors.textPrimary,
    );
  }

  @override
  bool shouldRepaint(AwdPainter old) =>
      !listEquals(old.values, values) ||
      old.spec.flag('unipolar') != spec.flag('unipolar');
}

/// As `GForceWidget` builds it: an outer circle at full diameter, a cross, one
/// inner circle at half diameter, the max and half-max values labelled in G at
/// the bottom right of each, a red dot, and a fading trail behind it.
/// As `GForceWidget` builds it: an outer circle, a cross, one inner circle at
/// half diameter, the max and half-max values labelled in G at the bottom
/// right of each, a red dot, and a smooth trail behind it.
class GForcePainter extends CustomPainter {
  GForcePainter(this.spec, this.x, this.y, {this.trail = const []});

  final WidgetSpec spec;

  /// Filtered, in the channel's own units -- see `OverlayRenderer._gForce`.
  final double? x, y;

  /// Recent filtered positions, oldest first, in the same units.
  final List<Offset> trail;

  double get maxValue => spec.num_('max_value', 1);

  /// Font the dial's labels use at diameter [d].
  static double _fontFor(double d) => d * 0.11 < 9 ? 9.0 : d * 0.11;

  /// Where the absolute-value label sits, relative to the dial's top left,
  /// and how big it is. Sized from a worst-case string rather than the current
  /// reading, so the widget's box does not resize on every frame.
  static (Offset, Size)? _absLabelBox(WidgetSpec spec) {
    if (!spec.flag('show_absolute')) return null;
    final d = spec.num_('diameter', 100);
    final t = _measure(
      '99.99G',
      QtColors.textPrimary,
      _fontFor(d),
      FontWeight.w500,
    );
    return (
      Offset(
        spec.num_('abs_x', 0).clamp(-0.5, 1.5) * d,
        spec.num_('abs_y', 0).clamp(-0.5, 1.5) * d,
      ),
      Size(t.width, t.height),
    );
  }

  /// Room the box needs around the dial for the label, which may be dragged
  /// outside it. Zero unless the absolute value is shown and moved out.
  static EdgeInsets padFor(WidgetSpec spec) {
    final box = _absLabelBox(spec);
    if (box == null) return EdgeInsets.zero;
    final (at, size) = box;
    final d = spec.num_('diameter', 100);
    return EdgeInsets.fromLTRB(
      math.max(0, -at.dx),
      math.max(0, -at.dy),
      math.max(0, at.dx + size.width - d),
      math.max(0, at.dy + size.height - d),
    );
  }

  /// Where a value lands inside the dial, clamped *radially*.
  ///
  /// `_update_dot` scales x and y together when the combined distance exceeds
  /// the radius; clamping each axis on its own gives a square envelope and
  /// lets the dot sit outside the circle in the corners.
  Offset _place(Offset raw, Offset centre, double reach) {
    final sign = spec.flag('invert') ? -1.0 : 1.0;
    final perG = spec.flag('convert_to_g') ? 9.81 : 1.0;
    var dx = raw.dx / perG / maxValue * reach * sign;
    var dy = raw.dy / perG / maxValue * reach * sign;
    final d = math.sqrt(dx * dx + dy * dy);
    if (d > reach) {
      dx *= reach / d;
      dy *= reach / d;
    }
    return centre + Offset(dx, -dy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // The box grows around the dial to hold the label; the dial itself stays
    // `diameter` wide and keeps its own top-left corner.
    final pad = padFor(spec);
    final dial = math.min(
      size.width - pad.horizontal,
      size.height - pad.vertical,
    );
    final radius = dial / 2;
    final c = Offset(pad.left + radius, pad.top + radius);
    final dot = dial * 0.1;
    final reach = radius - dot / 2;

    canvas.drawCircle(c, radius - 1, Paint()..color = Colors.black54);

    final muted = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = QtColors.textSecondary;
    canvas.drawLine(
      Offset(c.dx - radius, c.dy),
      Offset(c.dx + radius, c.dy),
      muted,
    );
    canvas.drawLine(
      Offset(c.dx, c.dy - radius),
      Offset(c.dx, c.dy + radius),
      muted,
    );
    // One inner ring at half diameter, not a set of them: that is the ring the
    // half-scale label belongs to.
    canvas.drawCircle(c, radius / 2, muted);
    canvas.drawCircle(
      c,
      radius - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = QtColors.textPrimary,
    );

    final fontSize = _fontFor(dial);
    _measure(
      '${_trim(maxValue)}G',
      QtColors.textPrimary,
      fontSize,
      FontWeight.w500,
    ).paint(canvas, Offset(c.dx, c.dy + radius - fontSize * 1.4 - 5));
    _measure(
      '${_trim(maxValue / 2)}G',
      QtColors.textSecondary,
      fontSize,
      FontWeight.w500,
    ).paint(canvas, Offset(c.dx, c.dy + radius / 2 - fontSize * 1.4 - 5));

    // One stroked path at a fixed alpha, as the PyQt trail item is drawn.
    // Discrete circles at a handful of sample times read as a flickering
    // string of beads rather than a trail.
    if (trail.length > 1) {
      final path = Path();
      var p = _place(trail.first, c, reach);
      path.moveTo(p.dx, p.dy);
      for (var i = 1; i < trail.length; i++) {
        final next = _place(trail[i], c, reach);
        final mid = Offset((p.dx + next.dx) / 2, (p.dy + next.dy) / 2);
        path.quadraticBezierTo(p.dx, p.dy, mid.dx, mid.dy);
        p = next;
      }
      path.lineTo(p.dx, p.dy);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = dot
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = QtColors.danger.withValues(alpha: 178 / 255),
      );
    }

    canvas.drawCircle(
      _place(Offset(x ?? 0, y ?? 0), c, reach),
      dot / 2,
      Paint()..color = QtColors.danger,
    );

    if (spec.flag('show_absolute')) {
      final perG = spec.flag('convert_to_g') ? 9.81 : 1.0;
      final abs = math.sqrt((x ?? 0) * (x ?? 0) + (y ?? 0) * (y ?? 0)) / perG;
      // Default is the free top-left corner of the dial; `abs_x`/`abs_y` move
      // it, dragged in the preview, and may be dragged outside the dial --
      // `padFor` has already made room for it.
      _measure(
        '${abs.toStringAsFixed(2)}G',
        QtColors.textPrimary,
        fontSize,
        FontWeight.w500,
      ).paint(
        canvas,
        c -
            Offset(radius, radius) +
            Offset(
              spec.num_('abs_x', 0).clamp(-0.5, 1.5) * dial,
              spec.num_('abs_y', 0).clamp(-0.5, 1.5) * dial,
            ),
      );
    }
  }

  /// `%g`-style, as the Qt labels are formatted.
  @override
  bool shouldRepaint(GForcePainter old) =>
      old.x != x ||
      old.y != y ||
      old.trail.length != trail.length ||
      old.spec.num_('abs_x', 0) != spec.num_('abs_x', 0) ||
      old.spec.num_('abs_y', 0) != spec.num_('abs_y', 0);
}

/// A filled circle that switches colour at a threshold, with its label
/// underneath -- `IndicatorWidget`.
class IndicatorPainter extends CustomPainter {
  IndicatorPainter(this.spec, this.value);
  final WidgetSpec spec;
  final double? value;

  /// `update_from_signals` compares with `>=`. A boolean channel with the
  /// threshold set to 1 never lights up under a strict `>`, which is most of
  /// what these are used for.
  bool get isOn => value != null && value! >= spec.num_('threshold', 0);

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = spec.num_('diameter', 50);
    final color = isOn
        ? hexColor(spec.params['on_color'], QtColors.success)
        : hexColor(spec.params['off_color'], QtColors.textSecondary);
    final c = Offset(diameter / 2, diameter / 2);
    canvas.drawCircle(c, diameter / 2, Paint()..color = color);

    // Label below the circle, not inside it: add_text positions it at
    // diameter + Spacing.SM in TEXT_PRIMARY.
    final text = spec.str('text');
    if (text.isEmpty) return;
    final fontSize = diameter * 0.28 < 9 ? 9.0 : diameter * 0.28;
    _label(
      canvas,
      text,
      Offset(c.dx, diameter + 8 + fontSize / 2),
      QtColors.textPrimary,
      fontSize,
      FontWeight.w500,
    );
  }

  @override
  bool shouldRepaint(IndicatorPainter old) => old.isOn != isOn;
}

class ShiftLightPainter extends CustomPainter {
  ShiftLightPainter(this.spec, this.value);
  final WidgetSpec spec;
  final double? value;

  @override
  void paint(Canvas canvas, Size size) {
    final n = spec.num_('led_count', 10).toInt();
    final s = spec.num_('led_size', 18);
    final gap = spec.num_('spacing', 4);
    final green = spec.num_('green_leds', 4).toInt();
    final yellow = spec.num_('yellow_leds', 3).toInt();
    final f = _frac(
      value,
      spec.num_('min_value', 0),
      spec.num_('max_value', 12000),
    );
    final lit = (f * n).round();
    final off = hexColor(spec.params['off_color'], const Color(0xFF1A1A1A));

    for (var i = 0; i < n; i++) {
      final on = i < lit;
      final color = !on
          ? off
          : i < green
          ? const Color(0xFF2ECC71)
          : i < green + yellow
          ? const Color(0xFFF1C40F)
          : const Color(0xFFE74C3C);
      final r = Rect.fromLTWH(i * (s + gap), 0, s, s);
      if (on) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(r.inflate(2), Radius.circular(s / 2)),
          Paint()
            ..color = color.withValues(alpha: .4)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular(s / 2)),
        Paint()..color = color,
      );
    }
    if (spec.flag('show_value', true)) {
      _label(
        canvas,
        value?.toStringAsFixed(0) ?? '—',
        Offset(size.width / 2, s + 12),
        Colors.white,
        14,
        FontWeight.w700,
      );
    }
  }

  @override
  bool shouldRepaint(ShiftLightPainter old) => old.value != value;
}

/// Rolling chart, as `ChartWidget.paint` draws it: up to eight traces over a
/// window ending at the current position, y fixed to the configured range, and
/// the range printed with signal 1's unit.
///
/// The PyQt build accumulates points as playback advances and refills the
/// window after a seek; here the whole curve is already in memory, so the
/// window is sampled directly and a seek needs no special case.
class ChartPainter extends CustomPainter {
  ChartPainter(this.spec, this.curves, this.dataTime, this.unitOf);

  final WidgetSpec spec;
  final Map<String, SignalCurve> curves;
  final double dataTime;
  final String Function(String) unitOf;

  /// Window length in seconds. A `time_window` of 0 falls back to
  /// `max_points`, matching `_window_size` -- which on a fast channel is a
  /// hundred-second window and hundreds of samples per pixel column, so the
  /// default is ten seconds and 0 has to be asked for.
  double get window {
    final t = spec.num_('time_window', 10);
    return t > 0 ? t : spec.num_('max_points', 100);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);

    final yMin = spec.num_('y_min', 0);
    final yMax = spec.num_('y_max', 1);
    final span = (yMax - yMin).abs() < 1e-12 ? 1.0 : yMax - yMin;
    final start = (dataTime - window) < 0 ? 0.0 : dataTime - window;
    final width = dataTime - start;

    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black45);

    if (width > 0) {
      // Min/max envelope per pixel column. A column of a ten-second window on
      // a fast channel covers hundreds of samples: one interpolated value per
      // column throws the peaks away and draws a smoothed line that is not the
      // data.
      final cols = size.width.ceil().clamp(2, 4096);
      // Every nth sample, for channels far faster than the chart can show. The
      // stride is counted from the start of the recording, not from the window,
      // so a sample is either used or skipped for good -- picking it relative
      // to the moving window would re-choose on every frame and make the drawn
      // past wobble.
      final stride = spec.num_('sample_step', 1).clamp(1.0, 1000.0).toInt();
      for (var i = 1; i <= _maxTraces; i++) {
        final name = spec.str('signal${i}_name');
        final curve = curves[name];
        if (name.isEmpty || curve == null || curve.t.isEmpty) continue;
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..color = hexColor(
            spec.params['signal${i}_color'],
            _defaultTraceColors[(i - 1) % _defaultTraceColors.length],
          );
        // Clamped into the range as ChartWidget.clamp_value does, so an
        // overshoot rides the top edge instead of vanishing off the widget.
        double y(double v) =>
            size.height *
            (1 - ((v < yMin ? yMin : (v > yMax ? yMax : v)) - yMin) / span);
        // Every segment in one drawRawPoints call: the same segments in the
        // same order as a drawLine each, without thousands of draw ops a
        // frame.
        final env = curve.envelope(start, width, cols, stride);
        final pts = Float32List(cols * 8);
        var n = 0;
        var prevBottom = double.nan;
        for (var col = 0; col < cols; col++) {
          if (env[2 * col].isNaN) continue;
          final x = size.width * (col + 0.5) / cols;
          final top = y(env[2 * col + 1]), bottom = y(env[2 * col]);
          pts
            ..[n++] = x
            ..[n++] = top
            ..[n++] = x
            ..[n++] = bottom;
          if (!prevBottom.isNaN) {
            pts
              ..[n++] = x - size.width / cols
              ..[n++] = prevBottom
              ..[n++] = x
              ..[n++] = top;
          }
          prevBottom = bottom;
        }
        canvas.drawRawPoints(
            ui.PointMode.lines, Float32List.sublistView(pts, 0, n), paint);
      }
    }

    if (spec.flag('show_border', true)) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = QtColors.borderSubtle,
      );
    }

    final unit = unitOf(spec.str('signal1_name'));
    final fontSize = size.height * 0.06 < 9 ? 9.0 : size.height * 0.06;
    String axis(double v) =>
        '${_trim(v)}${unit.isEmpty ? '' : ' $unit'}'.trimRight();
    _measure(
      axis(yMax),
      Colors.white70,
      fontSize,
      FontWeight.w500,
    ).paint(canvas, const Offset(4, 2));
    _measure(
      axis(yMin),
      Colors.white70,
      fontSize,
      FontWeight.w500,
    ).paint(canvas, Offset(4, size.height - fontSize * 1.6 - 2));
  }

  /// `%g`-style: drop a trailing ".0" the way Qt's `:g` format does.
  /// Mirrors `ChartWidget.MAX_SIGNALS` / `TRACE_COLORS`.
  static const _maxTraces = 8;
  static const _defaultTraceColors = [
    Color(0xFF00FF00),
    Color(0xFFFF0000),
    Color(0xFF0088FF),
    Color(0xFFFFD700),
    Color(0xFFFF8800),
    Color(0xFF00AAFF),
    Color(0xFFFF00FF),
    Color(0xFF00FFFF),
  ];

  @override
  bool shouldRepaint(ChartPainter old) =>
      old.dataTime != dataTime || old.spec != spec || old.curves != curves;
}

/// The drawn track, kept per [CoursePath] so playback only pays for the
/// marker. A coloured trace is one `drawLine` per sample -- thousands of them
/// -- and redrawing that on every frame is a dropped frame on its own.
/// The entry dies with the CoursePath it belongs to; re-priming the course
/// builds a new one.
///
/// It is kept as an image, not as a recorded picture: replaying a picture
/// still costs the rasteriser all of its draw calls, every frame. A 20 000
/// point trace measured 4.1 ms a frame that way and 0.3 ms as one blit.
final _trackCache =
    Expando<
      ({Size size, double width, Offset? finish, double dpr, ui.Image image})
    >();

/// Pixels per logical pixel, for rasterising the track sharp. Read from the
/// platform rather than a BuildContext: a painter has none.
///
/// ponytail: the implicit view's ratio, not the one the window is actually on.
/// Wrong only on a second monitor of a different density, where the blit is
/// resampled instead of pixel-exact.
double get _dpr =>
    ui.PlatformDispatcher.instance.implicitView?.devicePixelRatio ?? 1.0;

class CoursePainter extends CustomPainter {
  CoursePainter(this.spec, this.course, this.dataTime);

  final WidgetSpec spec;
  final CoursePath? course;
  final double dataTime;

  @override
  void paint(Canvas canvas, Size size) {
    final c = course;
    if (c == null || c.isEmpty) {
      _label(
        canvas,
        tr('Keine GPS-Daten', 'No GPS data'),
        size.center(Offset.zero),
        Colors.white38,
        12,
        FontWeight.w500,
      );
      return;
    }
    // The quantile zoom (zoom_percent) deliberately crops the view, so outlier
    // fixes land outside the unit square. Without this they draw over whatever
    // else is on the dash. Measured on a real log: x spans -0.69..2.62.

    canvas.clipRect(Offset.zero & size);

    final lineWidth = spec.num_('line_width', 2);
    final marker = spec.num_('marker_size', 5);
    // The projection puts the extremes at 0 and 1, so at 100% zoom the stroke
    // and the marker would sit half outside the clip. Draw into an inset box.
    final pad = padFor(spec);
    final inner = Size(
      (size.width - 2 * pad).clamp(1.0, size.width),
      (size.height - 2 * pad).clamp(1.0, size.height),
    );
    canvas.translate(pad, pad);

    final finish = c.finish;
    final dpr = _dpr;
    var cached = _trackCache[c];
    if (cached == null ||
        cached.size != size ||
        cached.width != lineWidth ||
        cached.finish != finish ||
        cached.dpr != dpr) {
      // Rasterised over the whole widget, not just the inset box: a stroke on
      // the edge of the trace runs half a line width past it and would be cut
      // off by an image that stopped at the box.
      final recorder = ui.PictureRecorder();
      final into = Canvas(recorder)
        ..scale(dpr)
        ..translate(pad, pad);
      _drawTrack(into, inner, c, lineWidth, finish);
      final picture = recorder.endRecording();
      cached?.image.dispose();
      cached = (
        size: size,
        width: lineWidth,
        finish: finish,
        dpr: dpr,
        image: picture.toImageSync(
          (size.width * dpr).ceil().clamp(1, 8192),
          (size.height * dpr).ceil().clamp(1, 8192),
        ),
      );
      picture.dispose();
      _trackCache[c] = cached;
    }
    canvas.drawImageRect(
      cached.image,
      Offset.zero &
          Size(cached.image.width.toDouble(), cached.image.height.toDouble()),
      Offset(-pad, -pad) & size,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final pos = c.positionAt(dataTime);
    final here = Offset(pos.dx * inner.width, pos.dy * inner.height);
    canvas.drawCircle(here, marker + 2, Paint()..color = Colors.black54);
    canvas.drawCircle(here, marker, Paint()..color = const Color(0xFFFF6B1A));

    if (spec.flag('lap_trigger_enabled')) {
      final u = c.unitOf(
        spec.num_('lap_trigger_latitude'),
        spec.num_('lap_trigger_longitude'),
      );
      if (u != null) {
        final p = Offset(u.dx * inner.width, u.dy * inner.height);
        canvas.drawCircle(
          p,
          marker + 3,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0xFF00E5FF),
        );
      }
    }

    if (spec.flag('show_lap_overlay', true) && c.laps.isNotEmpty) {
      canvas.translate(-pad, -pad);
      _lapOverlay(canvas, size, c.overlayLines(dataTime));
    }
  }

  /// Margin the track is drawn inside, so a hit test can undo it.
  static double padFor(WidgetSpec spec) =>
      spec.num_('line_width', 2) / 2 + spec.num_('marker_size', 5) + 2;

  /// The static part: the trace and the finish line. Recorded once per size.
  static void _drawTrack(
    Canvas canvas,
    Size size,
    CoursePath c,
    double lineWidth,
    Offset? finish,
  ) {
    Offset at(int i) => Offset(c.x[i] * size.width, c.y[i] * size.height);

    final colors = c.colors;
    if (colors == null) {
      final path = Path()..moveTo(at(0).dx, at(0).dy);
      for (var i = 1; i < c.t.length; i++) {
        path.lineTo(at(i).dx, at(i).dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.white70,
      );
    } else {
      // Per-segment colour, so drawPoints/drawPath cannot batch it; one line
      // per sample is why the trace is downsampled on the Python side.
      final paint = Paint()
        ..strokeWidth = lineWidth
        ..strokeCap = StrokeCap.round;
      for (var i = 1; i < c.t.length; i++) {
        canvas.drawLine(at(i - 1), at(i), paint..color = Color(colors[i]));
      }
    }

    if (finish != null) {
      final p = Offset(finish.dx * size.width, finish.dy * size.height);
      canvas.drawLine(
        p + const Offset(0, -7),
        p + const Offset(0, 7),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2,
      );
    }
  }

  /// Places the lap readout at `lap_overlay_pos_*_percent` of the space left
  /// over once the text is laid out -- the same arithmetic as
  /// `_position_lap_overlay`, so 50/50 centres it and 100 puts it flush
  /// against the right or bottom edge.
  void _lapOverlay(Canvas canvas, Size size, List<String> lines) {
    const fontSize = 12.0;
    const lineHeight = fontSize * 1.35;
    final painters = [
      for (final l in lines)
        _measure(
          l,
          QtColors.textPrimary.withValues(alpha: .9),
          fontSize,
          FontWeight.w600,
        ),
    ];
    var textWidth = 0.0;
    for (final p in painters) {
      if (p.width > textWidth) textWidth = p.width;
    }
    final textHeight = lineHeight * painters.length;

    final availableW = (size.width - textWidth) < 0
        ? 0.0
        : size.width - textWidth;
    final availableH = (size.height - textHeight) < 0
        ? 0.0
        : size.height - textHeight;
    final left =
        spec.num_('lap_overlay_pos_x_percent', 50).clamp(0.0, 100.0) /
        100 *
        availableW;
    final top =
        spec.num_('lap_overlay_pos_y_percent', 50).clamp(0.0, 100.0) /
        100 *
        availableH;

    for (var i = 0; i < painters.length; i++) {
      painters[i].paint(canvas, Offset(left, top + i * lineHeight));
    }
  }

  @override
  bool shouldRepaint(CoursePainter old) =>
      old.course != course || old.dataTime != dataTime || old.spec != spec;
}

/// Top view of a car with one box per wheel, coloured cold → ok → hot over
/// the configured range: tyre temperatures, pressures, brake temperatures.
class CornerPainter extends CustomPainter {
  CornerPainter(this.spec, this.values);

  final WidgetSpec spec;

  /// FL, FR, RL, RR.
  final List<double?> values;

  Color colorFor(double? v) {
    if (v == null) return QtColors.gaugeTrack;
    final f = _frac(v, spec.num_('min_value', 20), spec.num_('max_value', 120));
    final cold = hexColor(spec.params['cold_color'], const Color(0xFF0088FF));
    final ok = hexColor(spec.params['ok_color'], QtColors.success);
    final hot = hexColor(spec.params['hot_color'], QtColors.danger);
    return f < .5
        ? Color.lerp(cold, ok, f * 2)!
        : Color.lerp(ok, hot, (f - .5) * 2)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(w * .3, h * .04, w * .7, h * .96),
      Radius.circular(w * .08),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xDD2A2A2A));
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = QtColors.borderSubtle,
    );

    final decimals = spec.num_('decimals', 0).toInt();
    for (var i = 0; i < 4; i++) {
      final left = i.isEven, front = i < 2;
      final r = Rect.fromLTRB(
        left ? w * .04 : w * .72,
        front ? h * .1 : h * .58,
        left ? w * .28 : w * .96,
        front ? h * .42 : h * .9,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular(w * .04)),
        Paint()..color = colorFor(values[i]),
      );
      if (spec.flag('show_values', true)) {
        _label(
          canvas,
          values[i]?.toStringAsFixed(decimals) ?? '—',
          r.center,
          Colors.black,
          math.max(9, r.width * .32),
          FontWeight.w700,
          maxWidth: r.width,
        );
      }
    }

    final label = spec.str('label');
    if (label.isNotEmpty) {
      _label(
        canvas,
        label,
        Offset(w / 2, h / 2),
        QtColors.textPrimary,
        math.max(9, w * .07),
        FontWeight.w600,
        maxWidth: w * .38,
      );
    }
  }

  @override
  bool shouldRepaint(CornerPainter old) =>
      old.spec != spec || !listEquals(old.values, values);
}

/// Any two signals against each other, with a fading trail: torque over rpm,
/// steering over speed. The G-force dial is the special case with a circle.
class XyPainter extends CustomPainter {
  XyPainter(this.spec, this.points, this.unitOf);

  final WidgetSpec spec;

  /// Oldest first; the last one is the current position.
  final List<Offset> points;
  final String Function(String) unitOf;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final xMin = spec.num_('x_min', 0), xMax = spec.num_('x_max', 100);
    final yMin = spec.num_('y_min', 0), yMax = spec.num_('y_max', 100);
    Offset at(Offset p) => Offset(
      _frac(p.dx, xMin, xMax) * size.width,
      (1 - _frac(p.dy, yMin, yMax)) * size.height,
    );

    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black45);
    final muted = Paint()
      ..strokeWidth = 1
      ..color = QtColors.borderSubtle;
    // Zero lines, where zero is on the scale.
    if (xMin < 0 && xMax > 0) {
      final x = at(Offset.zero).dx;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), muted);
    }
    if (yMin < 0 && yMax > 0) {
      final y = at(Offset.zero).dy;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), muted);
    }
    canvas.drawRect(Offset.zero & size, muted..style = PaintingStyle.stroke);

    final dot = hexColor(spec.params['dot_color'], const Color(0xFFFF6B1A));
    if (points.length > 1) {
      final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
      for (final p in points.skip(1)) {
        final q = at(p);
        path.lineTo(q.dx, q.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..color = dot.withValues(alpha: .45),
      );
    }
    if (points.isNotEmpty) {
      final here = at(points.last);
      canvas.drawCircle(here, 6, Paint()..color = Colors.black54);
      canvas.drawCircle(here, 4.5, Paint()..color = dot);
    }

    final fontSize = math.max(9.0, size.height * .06);
    String axis(double v, String field) {
      final unit = unitOf(spec.str(field));
      return '${_trim(v)}${unit.isEmpty ? '' : ' $unit'}';
    }

    _measure(
      axis(yMax, 'y_signal'),
      Colors.white70,
      fontSize,
      FontWeight.w500,
    ).paint(canvas, const Offset(4, 2));
    final xLabel = _measure(
      axis(xMax, 'x_signal'),
      Colors.white70,
      fontSize,
      FontWeight.w500,
    );
    xLabel.paint(
      canvas,
      Offset(size.width - xLabel.width - 4, size.height - xLabel.height - 2),
    );
  }

  @override
  bool shouldRepaint(XyPainter old) =>
      old.spec != spec || !listEquals(old.points, points);
}
