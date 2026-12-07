@Timeout(Duration(minutes: 10))
library;

// ignore_for_file: avoid_print -- a benchmark reports on stdout.
import 'dart:io';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/export.dart';
import 'package:trace_overlay/model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Overlay rendering benchmark: the real bridge, the real MF4, one widget of
/// every registered type, each signal field on one of the densest channels.
///
///   cd app && flutter test benchmark/      (or `make bench` from the root)
///
/// Kept out of test/ so the regular suite does not pay for it. Reports
/// median / p95 per frame for the two costs that matter:
///   ui      build + layout + paint of the whole overlay layer (playback)
///   export  the same plus rasterising and reading back 1080p RGBA
/// Run the release app for absolute numbers; this is for before/after.
const mf4 = 'assets/sample/sample.mf4';

void main() {
  late Bridge bridge;
  late AppState state;
  late double t0, t1;

  setUpAll(() async {
    bridge = await Bridge.start();
    state = AppState()..bridge = bridge;
    state.types = await bridge.widgetTypes();
    state.signals = await bridge.openMf4(mf4);

    final dense = [
      for (final s in state.signals.toList()
        ..sort((a, b) => b.count.compareTo(a.count)))
        if (!s.name.contains('LATITUDE') && !s.name.contains('LONGITUDE'))
          s.name
    ];
    var next = 0;
    final types = state.types.toList()..sort((a, b) => a.name.compareTo(b.name));
    for (final (i, type) in types.indexed) {
      final params = type.defaults;
      for (final f in type.fields.where((f) => f.type == 'signal')) {
        params[f.name] = dense[next++ % 40];
      }
      if (type.name == 'Course Widget') {
        params['gps_lat_signal'] = 'GPS_Latitude';
        params['gps_lon_signal'] = 'GPS_Longitude';
        params['lap_finish_track_percent'] = 50.0;
      }
      state.widgets.add(WidgetSpec(
        id: 'w$i',
        type: type.name,
        params: params,
        rx: (i % 5) / 5,
        ry: (i ~/ 5) / 4,
      ));
    }
    final sw = Stopwatch()..start();
    await state.primeCurves();
    print('primeCurves: ${state.curves.length} curves, '
        '${state.coursePaths.length} course(s) in ${sw.elapsedMilliseconds} ms');
    final times = [for (final c in state.curves.values) c.t];
    t0 = times.map((t) => t.first).reduce((a, b) => a > b ? a : b);
    t1 = times.map((t) => t.last).reduce((a, b) => a < b ? a : b);
  });

  tearDownAll(() => bridge.dispose());

  String stats(String label, List<int> us) {
    us.sort();
    ms(int v) => (v / 1000).toStringAsFixed(2);
    return '$label  median ${ms(us[us.length ~/ 2])} ms  '
        'p95 ${ms(us[(us.length * .95).floor()])} ms  (n=${us.length})';
  }

  Widget layer(Size size, double t) =>
      OverlayLayer(state: state, size: size, dataTime: t);

  testWidgets('ui frame (build + layout + paint), 1280x720', (tester) async {
    const size = Size(1280, 720);
    final r = OffscreenRenderer(size);
    addTearDown(r.dispose);
    const frames = 600;
    for (var i = 0; i < 60; i++) {
      r.layout(layer(size, t0 + i / 30)); // warm-up: text caches, JIT
    }
    final us = <int>[];
    final sw = Stopwatch();
    for (var i = 0; i < frames; i++) {
      final t = t0 + (t1 - t0) * i / frames;
      sw
        ..reset()
        ..start();
      r.layout(layer(size, t));
      us.add(sw.elapsedMicroseconds);
    }
    print(stats('ui     ', us));

    // Which widget the time goes to: the same timeline, one type at a time.
    final all = state.widgets.toList();
    addTearDown(() => state.widgets
      ..clear()
      ..addAll(all));
    final per = <String, int>{};
    for (final w in all) {
      state.widgets
        ..clear()
        ..add(w);
      final us = <int>[];
      for (var i = 0; i < 200; i++) {
        final t = t0 + (t1 - t0) * i / 200;
        sw
          ..reset()
          ..start();
        r.layout(layer(size, t));
        us.add(sw.elapsedMicroseconds);
      }
      us.sort();
      per[w.type] = us[us.length ~/ 2];
    }
    for (final e in per.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value))) {
      print('  ${e.key.padRight(26)} ${(e.value / 1000).toStringAsFixed(3)} ms');
    }
  });

  testWidgets('export frame (ui + raster + RGBA readback), 1920x1080',
      (tester) async {
    const size = Size(1920, 1080);
    final r = OffscreenRenderer(size);
    addTearDown(r.dispose);
    const frames = 90;
    await tester.runAsync(() async {
      for (var i = 0; i < 10; i++) {
        await r.rgba(layer(size, t0 + i / 30));
      }
      final us = <int>[];
      final sw = Stopwatch();
      for (var i = 0; i < frames; i++) {
        final t = t0 + (t1 - t0) * i / frames;
        sw
          ..reset()
          ..start();
        await r.rgba(layer(size, t));
        us.add(sw.elapsedMicroseconds);
      }
      print(stats('export ', us));
      // The floor: rasterising and reading back nothing at all.
      us.clear();
      for (var i = 0; i < frames; i++) {
        sw
          ..reset()
          ..start();
        await r.rgba(const SizedBox.expand());
        us.add(sw.elapsedMicroseconds);
      }
      print(stats('  empty', us));

      final all = state.widgets.toList();
      final per = <String, int>{};
      try {
        for (final w in all) {
          state.widgets
            ..clear()
            ..add(w);
          final us = <int>[];
          for (var i = 0; i < 30; i++) {
            sw
              ..reset()
              ..start();
            await r.rgba(layer(size, t0 + (t1 - t0) * i / 30));
            us.add(sw.elapsedMicroseconds);
          }
          us.sort();
          per[w.type] = us[us.length ~/ 2];
        }
      } finally {
        state.widgets
          ..clear()
          ..addAll(all);
      }
      for (final e in per.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value))) {
        print('  ${e.key.padRight(26)} ${(e.value / 1000).toStringAsFixed(2)} ms');
      }
    });
  });

  test('bench file exists', () => expect(File('../$mf4').existsSync(), true));
}
