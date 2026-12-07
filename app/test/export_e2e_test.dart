@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/export.dart';
import 'package:trace_overlay/model.dart';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end export: the real Python bridge, the real encoder selection, real
/// FFmpeg, real widget rendering. Everything below this level is unit-tested;
/// this is the only check that the pieces actually fit together.
///
/// Skipped when the backend or FFmpeg is unavailable, so the suite still runs
/// on a machine without them.
void main() {
  late Directory tmp;
  late Bridge bridge;
  late String clip;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('traceoverlay_export_test');
    // A two-second clip rather than the sample footage: 60 frames keeps this
    // a test rather than an errand.
    final made = await Process.run('ffmpeg', [
      '-y', '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=30:duration=2',
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
      '-pix_fmt', 'yuv420p', '-c:a', 'aac', '${tmp.path}/clip.mp4',
    ]);
    if (made.exitCode != 0) return;
    clip = '${tmp.path}/clip.mp4';
    bridge = await Bridge.start();
  });

  tearDownAll(() async {
    await bridge.dispose();
    await tmp.delete(recursive: true);
  });

  bool ready() => File("${tmp.path}/clip.mp4").existsSync();

  Future<AppState> loadedState() async {
    final state = AppState()..bridge = bridge;
    state.types = await bridge.widgetTypes();
    state.signals = await bridge.openMf4('assets/sample/sample.mf4');
    state.videoPath = clip;
    final signal = state.signals.first.name;
    state.widgets.add(WidgetSpec(
      id: 'speed',
      type: 'Text Widget',
      params: {'signal_name': signal, 'text': 'Speed', 'text_size': 14},
      rx: .05,
      ry: .05,
    ));
    state.widgets.add(WidgetSpec(
      id: 'gauge',
      type: 'Gauge Widget',
      params: {'signal_name': signal, 'label': 'RPM', 'size': 90,
        'min_value': 0, 'max_value': 100, 'arc_color': '#00AAFF'},
      rx: .6,
      ry: .5,
    ));
    await state.primeCurves();
    // A ramp under the widget's signal name: whichever channel the file
    // happens to list first may well be constant, which would make an
    // animating overlay and a frozen one look identical.
    state.curves[signal] = SignalCurve(
      signal,
      Float32List.fromList([0, 30, 60]),
      Float32List.fromList([0, 50, 100]),
    );
    return state;
  }

  testWidgets('renders one frame per source frame, on the source timeline',
      (tester) async {
    if (!ready()) {
      markTestSkipped('ffmpeg unavailable');
      return;
    }
    // The pipe is substituted here: FFmpeg is covered by pipe_test.dart, and
    // driving it and the rasterizer in one zone deadlocks. What this checks is
    // the wiring -- plan, frame size, frame count, output path.
    final sizes = <int>[];
    var frameCount = 0;
    var command = <String>[];
    final out = '${tmp.path}/wired.mp4';

    await tester.runAsync(() async {
      final state = await loadedState();
      state.timestampOffset = 2.5;
      await VideoExport(state).run(
        outputPath: out,
        onProgress: (_) {},
        pipe: ({
          required List<String> argv,
          required int total,
          required Future<Uint8List> Function(int) frame,
          required void Function(ExportProgress) onProgress,
          required bool Function() cancelled,
          required String outputPath,
        }) async {
          command = argv;
          frameCount = total;
          for (var i = 0; i < total; i++) {
            sizes.add((await frame(i)).length);
            onProgress(ExportProgress(i + 1, total, Duration.zero));
          }
        },
      );
    });

    expect(frameCount, 60, reason: 'one rendered frame per source frame');
    expect(sizes.length, 60);
    expect(sizes.every((n) => n == 320 * 240 * 4), isTrue,
        reason: '320x240 RGBA');
    expect(command.first, endsWith('ffmpeg'));
    expect(command.last, out);
  });

  testWidgets('the sync offset shifts which data lands on each frame',
      (tester) async {
    if (!ready()) {
      markTestSkipped('ffmpeg unavailable');
      return;
    }
    // Exporting without applying timestamp_offset silently produces a video
    // whose overlays are out of step with the footage -- the whole point of
    // the sync screen.
    Future<Uint8List> firstFrame(double offset) async {
      late Uint8List bytes;
      await tester.runAsync(() async {
        final state = await loadedState();
        state.timestampOffset = offset;
        await VideoExport(state).run(
          outputPath: '${tmp.path}/offset.mp4',
          onProgress: (_) {},
          pipe: ({
            required List<String> argv,
            required int total,
            required Future<Uint8List> Function(int) frame,
            required void Function(ExportProgress) onProgress,
            required bool Function() cancelled,
            required String outputPath,
          }) async {
            bytes = await frame(0);
          },
        );
      });
      return bytes;
    }

    // The ramp runs 0..100 over 0..60 s, so a 30 s offset is a visible jump.
    expect(await firstFrame(0), isNot(equals(await firstFrame(30))));
  });

  testWidgets('the exported frames differ, so the overlay is animating',
      (tester) async {
    if (!ready()) {
      markTestSkipped('ffmpeg unavailable');
      return;
    }
    // A frozen overlay would still produce a valid file of the right length;
    // this is what tells a working export from a stuck one.
    late AppState state;
    final frames = <List<int>>[];
    await tester.runAsync(() async {
      state = await loadedState();
      final r = OffscreenRenderer(const Size(320, 240));
      for (final t in [0.0, 30.0, 60.0]) {
        frames.add(await r.rgba(OverlayLayer(
            state: state, size: const Size(320, 240), dataTime: t)));
      }
      r.dispose();
    });
    expect(frames[0], isNot(equals(frames[1])));
    expect(frames[1], isNot(equals(frames[2])));
  });

  testWidgets('cancelling removes the half-written file', (tester) async {
    if (!ready()) {
      markTestSkipped('ffmpeg unavailable');
      return;
    }
    final out = '${tmp.path}/cancelled.mp4';
    await tester.runAsync(() async {
      final state = await loadedState();
      final job = VideoExport(state);
      await expectLater(
        job.run(
          outputPath: out,
          onProgress: (p) {
            if (p.frame >= 5) job.cancel();
          },
        ),
        throwsA(isA<ExportCancelled>()),
      );
    });
    expect(File(out).existsSync(), isFalse,
        reason: 'a cancelled export must not leave a file behind');
  });

  testWidgets('a screenshot is written in the configured format',
      (tester) async {
    if (!ready()) {
      markTestSkipped('ffmpeg unavailable');
      return;
    }
    for (final format in ['png', 'jpeg', 'bmp']) {
      late String written;
      await tester.runAsync(() async {
        final state = await loadedState();
        state.settings = {...state.settings, 'screenshot_format': format};
        written = await exportScreenshot(
          state: state,
          path: '${tmp.path}/shot_$format',
          videoFrame: null,
          size: const Size(320, 240),
        );
      });
      expect(File(written).existsSync(), isTrue, reason: format);
      expect(File(written).lengthSync(), greaterThan(100), reason: format);
    }
  });

  testWidgets('overlays can be left out of a screenshot', (tester) async {
    if (!ready()) {
      markTestSkipped('ffmpeg unavailable');
      return;
    }
    final sizes = <String, int>{};
    for (final include in [true, false]) {
      await tester.runAsync(() async {
        final state = await loadedState();
        state.settings = {
          ...state.settings,
          'screenshot_format': 'png',
          'screenshot_include_overlays': include,
        };
        final written = await exportScreenshot(
          state: state,
          path: '${tmp.path}/inc_$include',
          videoFrame: null,
          size: const Size(320, 240),
        );
        sizes['$include'] = File(written).lengthSync();
      });
    }
    // Overlays add detail, so the PNG cannot compress to the same size.
    expect(sizes['true'], isNot(equals(sizes['false'])));
  });
}
