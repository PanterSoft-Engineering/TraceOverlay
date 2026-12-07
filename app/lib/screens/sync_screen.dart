import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../bridge.dart';
import '../app_icons.dart';
import '../model.dart';
import '../theme.dart';
import '../video.dart';
import '../l10n.dart';

/// Sync screen: video above, one signal charted below, and the Sync button.
///
/// Mirrors the PyQt `SyncScreen` + `ChartWidget`: a single signal selector,
/// click the chart to select the nearest recorded point, then Sync sets
/// `offset = data − video`. Sync stays disabled until a point is selected,
/// because there is no data timestamp to sync against before that.
class SyncScreen extends StatefulWidget {
  const SyncScreen({
    super.key,
    required this.state,
    required this.playback,
    this.active = true,
  });

  final AppState state;
  final VideoPlayback playback;

  /// False while the dash is on top; see [VideoSurface.active].
  final bool active;

  @override
  State<SyncScreen> createState() => SyncScreenState();
}

class SyncScreenState extends State<SyncScreen> {
  String? _selectedSignal;
  SignalCurve? _curve;

  /// The plotted curve, for tests and for the zoom helpers.
  SignalCurve? get curve => _curve;
  bool _loading = false;

  /// The clicked data point, or null when the user has not picked one.
  ({double t, double v})? selectedPoint;

  AppState get state => widget.state;

  @override
  void didUpdateWidget(SyncScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A newly loaded MF4 invalidates the previous selection entirely.
    if (_selectedSignal != null &&
        !state.signals.any((s) => s.name == _selectedSignal)) {
      _selectedSignal = null;
      _curve = null;
      selectedPoint = null;
    }
  }

  /// Plots [name], reusing a curve already in memory.
  ///
  /// A signal placed on a dash widget has been fetched once already; going back
  /// to the bridge would re-transfer a 200k-point curve to draw the same line.
  Future<void> selectSignal(String? name) async {
    final cached = name == null ? null : state.curves[name];
    setState(() {
      _selectedSignal = name;
      _curve = cached;
      selectedPoint = null;
      _viewT0 = _viewT1 = null;
      _loading = name != null && cached == null;
    });
    if (name == null || cached != null || state.bridge == null) return;
    final c = await state.bridge!.curve(name);
    if (!mounted) return;
    state.curves[name] = c;
    setState(() {
      _curve = c;
      _loading = false;
    });
  }

  /// Snaps to the nearest recorded sample, as `ChartWidget.find_closest_point`
  /// does -- syncing against an interpolated position would pin the offset to a
  /// timestamp that is not actually in the data.
  /// Visible time window; null means the whole curve.
  double? _viewT0, _viewT1;

  /// Scale reported at the last trackpad pinch update, so each frame zooms by
  /// the change rather than the total.
  double _pinchScale = 1;

  /// The window actually shown, clamped to the curve.
  (double, double) view(SignalCurve c) {
    final full = (c.t.first, c.t.last);
    if (_viewT0 == null || _viewT1 == null) return full;
    return (_viewT0!, _viewT1!);
  }

  void _pickAt(double fraction, Rect plot) {
    final c = _curve;
    if (c == null || c.t.isEmpty) return;
    final (t0, t1) = view(c);
    final t = t0 + (t1 - t0) * fraction.clamp(0.0, 1.0);
    // Nearest sample: the one at or after t, or the one just before it.
    var best = c.lowerBound(t).clamp(0, c.t.length - 1);
    if (best > 0 && (c.t[best - 1] - t).abs() <= (c.t[best] - t).abs()) {
      best--;
    }
    setState(() => selectedPoint = (t: c.t[best], v: c.v[best]));
  }

  /// Zooms about [anchor] (0..1 across the plot), as a pyqtgraph ViewBox does.
  void zoom(double factor, double anchor) {
    final c = _curve;
    if (c == null || c.t.isEmpty) return;
    final (t0, t1) = view(c);
    final at = t0 + (t1 - t0) * anchor;
    var lo = at - (at - t0) * factor;
    var hi = at + (t1 - at) * factor;
    // Never past the recorded range, and never so tight there is nothing left
    // to see -- a millisecond window of a 100 Hz channel is one sample.
    if (hi - lo < 1e-3) return;
    if (lo < c.t.first) lo = c.t.first;
    if (hi > c.t.last) hi = c.t.last;
    setState(() {
      if (lo <= c.t.first && hi >= c.t.last) {
        _viewT0 = _viewT1 = null;
      } else {
        _viewT0 = lo;
        _viewT1 = hi;
      }
    });
  }

  /// Pans by a fraction of the visible window.
  void pan(double fraction) {
    final c = _curve;
    if (c == null || c.t.isEmpty || _viewT0 == null) return;
    final width = _viewT1! - _viewT0!;
    var lo = _viewT0! + width * fraction;
    var hi = _viewT1! + width * fraction;
    if (lo < c.t.first) {
      hi += c.t.first - lo;
      lo = c.t.first;
    }
    if (hi > c.t.last) {
      lo -= hi - c.t.last;
      hi = c.t.last;
    }
    setState(() {
      _viewT0 = lo < c.t.first ? c.t.first : lo;
      _viewT1 = hi > c.t.last ? c.t.last : hi;
    });
  }

  void resetZoom() => setState(() => _viewT0 = _viewT1 = null);

  /// `globals.timestamp_offset = data_timestamp - video_timestamp`
  void sync() {
    final p = selectedPoint;
    if (p == null) return;
    state.timestampOffset = p.t - state.videoTime;
    final offset = state.timestampOffset.toStringAsFixed(3);
    state.setStatus(() => tr(
          'Offset $offset s übernommen',
          'Offset $offset s applied',
        ));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          flex: 2,
          child: Container(
            color: Colors.black,
            child: Stack(
              children: [
                Positioned.fill(
                  child: VideoSurface(
                      playback: widget.playback, active: widget.active),
                ),
                if (state.videoPath.isEmpty)
                  Center(
                    child: Text(
                      tr('Kein Video geladen', 'No video loaded'),
                      style: const TextStyle(color: Colors.white38),
                    ),
                  ),
              ],
            ),
          ),
        ),
        TransportBar(playback: widget.playback),
        Expanded(child: _chartPane(context)),
      ],
    );
  }

  Widget _chartPane(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      // Fixed toolbar and readout rows with the plot absorbing what is left.
      // The window cannot go below 800x600 (MainFlutterWindow.minSize), which
      // always leaves the plot room.
      child: Column(
        children: [
          _toolbar(theme),
          Expanded(child: _plot(theme)),
          _readouts(theme),
        ],
      ),
    );
  }

  Widget _toolbar(ThemeData theme) => SizedBox(
    height: 52,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _selectedSignal,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Signal',
                  border: OutlineInputBorder(borderSide: BorderSide.none),
                ),
                hint: Text(
                  state.signals.isEmpty
                      ? tr('Keine MF4-Datei geladen', 'No MF4 file loaded')
                      : tr('Signal wählen', 'Select signal'),
                ),
                items: [
                  for (final s in state.signals)
                    DropdownMenuItem(
                      value: s.name,
                      child: Text(s.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: state.signals.isEmpty ? null : selectSignal,
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (_loading)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          IconButton(
            tooltip: tr('Hineinzoomen', 'Zoom in'),
            icon: const AppIcon(AppIcons.zoomIn, size: 18),
            onPressed: _curve == null ? null : () => zoom(0.5, 0.5),
          ),
          IconButton(
            tooltip: tr('Herauszoomen', 'Zoom out'),
            icon: const AppIcon(AppIcons.zoomOut, size: 18),
            onPressed: _viewT0 == null ? null : () => zoom(2, 0.5),
          ),
          IconButton(
            tooltip: tr('Zoom zurücksetzen', 'Reset zoom'),
            icon: const AppIcon(AppIcons.fit, size: 18),
            onPressed: _viewT0 == null ? null : resetZoom,
          ),
          const Spacer(),
          Text(
            'Offset  ${state.timestampOffset.toStringAsFixed(3)} s',
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: selectedPoint == null ? null : sync,
            icon: const AppIcon(AppIcons.link, size: 18),
            label: const Text('Sync'),
          ),
        ],
      ),
    ),
  );

  Widget _plot(ThemeData theme) {
    final c = _curve;
    if (c == null) {
      return Center(
        child: Text(
          state.signals.isEmpty
              ? tr(
                  'MF4-Datei laden, um Signale zu plotten',
                  'Load an MF4 file to plot signals',
                )
              : tr('Signal wählen', 'Select signal'),
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    final (t0, t1) = view(c);
    return LayoutBuilder(
      builder: (context, constraints) {
        final plot = Offset.zero & constraints.biggest;
        return Listener(
          // Wheel zooms about the pointer, drag pans, click picks a point:
          // the same handling a pyqtgraph PlotWidget gives the PyQt build.
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && plot.width > 0) {
              zoom(e.scrollDelta.dy > 0 ? 1.25 : 0.8,
                  (e.localPosition.dx / plot.width).clamp(0.0, 1.0));
            }
          },
          // A trackpad does not send scroll events on macOS: two-finger swipes
          // and pinches arrive as pan/zoom events instead, so a laptop had no
          // way to zoom at all.
          onPointerPanZoomStart: (e) => _pinchScale = 1,
          onPointerPanZoomUpdate: (e) {
            if (plot.width <= 0) return;
            final anchor = (e.localPosition.dx / plot.width).clamp(0.0, 1.0);
            if ((e.scale - _pinchScale).abs() > 0.005) {
              zoom(_pinchScale / e.scale, anchor);
              _pinchScale = e.scale;
            } else if (e.panDelta.dy != 0) {
              zoom(e.panDelta.dy > 0 ? 1.05 : 0.95, anchor);
            }
            // Horizontal panning is deliberately not handled here: Flutter
            // feeds trackpad pan to the drag recogniser as well, so the
            // onHorizontalDragUpdate below already moves the window. Doing it
            // in both places pans at double speed.
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // No double-tap-to-reset: a double-tap recogniser keeps the tap
            // in the gesture arena for its 300 ms timeout, so every point
            // selection would lag by that much. The toolbar has the reset.
            onTapDown: (d) => _pickAt(d.localPosition.dx / plot.width, plot),
            onHorizontalDragUpdate: (d) =>
                pan(-d.delta.dx / (plot.width == 0 ? 1 : plot.width)),
            // Two layers, not one painter: the trace is a whole-file envelope
            // and redrawing it just to move the position line cost more than a
            // frame. It sits in its own layer and is reused while the cursor,
            // which is one line, repaints on every clock tick.
            child: Stack(
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: ChartPainter(
                      curve: c,
                      selected: selectedPoint,
                      grid: theme.dividerColor,
                      accent: theme.colorScheme.primary,
                      trace: traceColor(c.name),
                      t0: t0,
                      t1: t1,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _CursorPainter(
                        state: state,
                        t0: t0,
                        t1: t1,
                        color: theme.colorScheme.onSurface
                            .withValues(alpha: .38)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _readouts(ThemeData theme) {
    final p = selectedPoint;
    final unit = state.signalsByName[_selectedSignal]?.unit ?? '';
    // Horizontally scrollable: a long signal name plus three readouts will not
    // fit a narrow window, and clipping the value is worse than scrolling it.
    return SizedBox(
      height: 52,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            ValueListenableBuilder<double>(
              valueListenable: state.clock,
              builder: (context, t, _) =>
                  _readout(theme, 'Video', '${t.toStringAsFixed(3)} s'),
            ),
            const SizedBox(width: 28),
            _readout(
              theme,
              tr('Daten-Cursor', 'Data cursor'),
              p == null ? '—' : '${p.t.toStringAsFixed(3)} s',
              color: theme.colorScheme.primary,
            ),
            if (p != null && _curve != null) ...[
              const SizedBox(width: 28),
              _readout(
                theme,
                _curve!.name,
                '${p.v.toStringAsFixed(3)}${unit.isEmpty ? "" : " $unit"}',
                color: traceColor(_curve!.name),
              ),
            ],
            if (p == null && _curve != null) ...[
              const SizedBox(width: 28),
              Text(
                tr(
                  'Punkt im Diagramm wählen, dann Sync',
                  'Pick a point in the chart, then Sync',
                ),
                style: theme.textTheme.labelSmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _readout(
    ThemeData theme,
    String label,
    String value, {
    Color? color,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: theme.textTheme.labelSmall?.copyWith(color: color)),
      Text(
        value,
        style: theme.textTheme.titleSmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );
}

class ChartPainter extends CustomPainter {
  ChartPainter({
    required this.curve,
    required this.selected,
    required this.grid,
    required this.accent,
    required this.trace,
    required this.t0,
    required this.t1,
  });

  final SignalCurve curve;
  final ({double t, double v})? selected;
  final Color grid, accent, trace;

  /// Visible time window.
  final double t0, t1;

  @override
  void paint(Canvas canvas, Size size) {
    if (curve.t.isEmpty || size.isEmpty) return;
    final span = (t1 - t0).abs() < 1e-9 ? 1.0 : t1 - t0;
    final r = curve.rangeIn(t0, t1);
    if (r == null) return; // every visible sample was NaN
    final lo = r.min, hi = r.max;
    final range = (hi - lo).abs() < 1e-9 ? 1.0 : hi - lo;

    final gridPaint = Paint()..color = grid;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    double yOf(double v) => size.height * (1 - (v - lo) / range);

    // Min/max envelope per pixel column. A 100 kHz-sample channel has hundreds
    // of samples behind every column: taking one interpolated value per column
    // throws the peaks away and draws a smoothed line that is not the data.
    final cols = size.width.ceil().clamp(2, 4096);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = trace;
    // Every segment in one drawRawPoints call, as the overlay chart does.
    final env = curve.envelope(t0, span, cols);
    final pts = Float32List(cols * 8);
    var n = 0;
    var prevY = double.nan;
    for (var col = 0; col < cols; col++) {
      if (env[2 * col].isNaN) continue;
      final x = size.width * (col + 0.5) / cols;
      final yTop = yOf(env[2 * col + 1]), yBottom = yOf(env[2 * col]);
      pts
        ..[n++] = x
        ..[n++] = yTop
        ..[n++] = x
        ..[n++] = yBottom;
      // Join columns so a slow signal still reads as a line, not dashes.
      if (!prevY.isNaN) {
        pts
          ..[n++] = x - size.width / cols
          ..[n++] = prevY
          ..[n++] = x
          ..[n++] = yTop;
      }
      prevY = yBottom;
    }
    canvas.drawRawPoints(
        PointMode.lines, Float32List.sublistView(pts, 0, n), paint);

    double xOf(double t) => size.width * ((t - t0) / span).clamp(0.0, 1.0);

    final p = selected;
    if (p != null && p.t >= t0 && p.t <= t1) {
      final x = xOf(p.t);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = accent
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(Offset(x, yOf(p.v)), 4, Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(ChartPainter old) =>
      old.curve != curve ||
      old.selected != selected ||
      old.t0 != t0 ||
      old.t1 != t1;
}

/// The video position on the data clock, the PyQt `display_marker` line.
///
/// Repaints straight off [AppState.clock] -- no rebuild, and nothing else in
/// the chart is touched.
class _CursorPainter extends CustomPainter {
  _CursorPainter(
      {required this.state,
      required this.t0,
      required this.t1,
      required this.color})
      : super(repaint: state.clock);

  final AppState state;
  final double t0, t1;

  /// From the theme: the old fixed white vanished on the light scheme.
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final span = (t1 - t0).abs() < 1e-9 ? 1.0 : t1 - t0;
    final x = size.width * ((state.dataTime - t0) / span).clamp(0.0, 1.0);
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = color
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_CursorPainter old) =>
      old.state != state ||
      old.t0 != t0 ||
      old.t1 != t1 ||
      old.color != color;
}
