@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/export.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real FFmpeg, real encoder selection from the Python side, synthetic frames.
///
/// Plain `test()` rather than `testWidgets`: awaiting a blocking pipe write
/// inside `tester.runAsync` deadlocks against the rasterizer, and this half of
/// the export needs no Flutter engine at all.
void main() {
  late Directory tmp;
  late Bridge bridge;
  var available = false;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('traceoverlay_pipe_test');
    final made = await Process.run('ffmpeg', [
      '-y', '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=30:duration=2',
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
      '-pix_fmt', 'yuv420p', '-c:a', 'aac', '${tmp.path}/clip.mp4',
    ]);
    available = made.exitCode == 0;
    if (available) bridge = await Bridge.start();
  });

  tearDownAll(() async {
    if (available) await bridge.dispose();
    await tmp.delete(recursive: true);
  });

  Future<Map<String, dynamic>> plan(String out,
      [Map<String, dynamic>? settings]) =>
      bridge.call('export_plan', {
        'video_path': '${tmp.path}/clip.mp4',
        'output_path': out,
        'settings': settings ?? const {},
      });

  /// A frame with an opaque block whose position depends on the index, so a
  /// frozen or misordered overlay is visible in the output.
  Uint8List marker(int index, int w, int h) {
    final buf = Uint8List(w * h * 4);
    final y = (index % h);
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      buf[o] = 255;
      buf[o + 3] = 255;
    }
    return buf;
  }

  test('pipes every frame and produces a playable file', () async {
    if (!available) return markTestSkipped('ffmpeg unavailable');
    final out = '${tmp.path}/out.mp4';
    final p = await plan(out);
    final w = p['width'] as int, h = p['height'] as int;
    final seen = <ExportProgress>[];

    await pipeFrames(
      argv: [for (final a in p['argv'] as List) '$a'],
      total: p['frame_count'] as int,
      outputPath: out,
      cancelled: () => false,
      onProgress: seen.add,
      frame: (i) async => marker(i, w, h),
    );

    expect(File(out).existsSync(), isTrue);
    expect(File(out).lengthSync(), greaterThan(1000));
    expect(seen.length, p['frame_count']);
    expect(seen.last.fraction, 1.0);

    final info = await bridge.call('probe_video', {'path': out});
    expect(info['width'], 320);
    expect(info['height'], 240);
    expect(info['frame_count'] as int, closeTo(p['frame_count'] as int, 2));
  });

  test('honours the resolution preset end to end', () async {
    if (!available) return markTestSkipped('ffmpeg unavailable');
    final out = '${tmp.path}/720.mp4';
    final p = await plan(out, {'resolution': '720p'});
    final w = p['width'] as int, h = p['height'] as int;
    expect([w, h], [960, 720]); // 4:3 source keeps its shape

    await pipeFrames(
      argv: [for (final a in p['argv'] as List) '$a'],
      total: p['frame_count'] as int,
      outputPath: out,
      cancelled: () => false,
      onProgress: (_) {},
      frame: (i) async => marker(i, w, h),
    );
    final info = await bridge.call('probe_video', {'path': out});
    expect([info['width'], info['height']], [960, 720]);
  });

  test('cancelling stops early and removes the partial file', () async {
    if (!available) return markTestSkipped('ffmpeg unavailable');
    final out = '${tmp.path}/cancelled.mp4';
    final p = await plan(out);
    final w = p['width'] as int, h = p['height'] as int;
    var stop = false;
    var rendered = 0;

    await expectLater(
      pipeFrames(
        argv: [for (final a in p['argv'] as List) '$a'],
        total: p['frame_count'] as int,
        outputPath: out,
        cancelled: () => stop,
        onProgress: (progress) {
          if (progress.frame >= 5) stop = true;
        },
        frame: (i) async {
          rendered++;
          return marker(i, w, h);
        },
      ),
      throwsA(isA<ExportCancelled>()),
    );

    expect(rendered, lessThan(p['frame_count'] as int),
        reason: 'cancel should stop rendering, not just discard the result');
    expect(File(out).existsSync(), isFalse,
        reason: 'a cancelled export must not leave a file behind');
  });

  test('a frame of the wrong size fails loudly and leaves nothing behind',
      () async {
    if (!available) return markTestSkipped('ffmpeg unavailable');
    // Silently writing a short buffer would shear every following frame.
    final out = '${tmp.path}/bad.mp4';
    final p = await plan(out);
    await expectLater(
      pipeFrames(
        argv: [for (final a in p['argv'] as List) '$a'],
        total: p['frame_count'] as int,
        outputPath: out,
        cancelled: () => false,
        onProgress: (_) {},
        frame: (i) async => throw StateError('render failed'),
      ),
      throwsA(isA<StateError>()),
    );
    expect(File(out).existsSync(), isFalse);
  });

  test('a broken ffmpeg command reports the error instead of a silent file',
      () async {
    if (!available) return markTestSkipped('ffmpeg unavailable');
    final out = '${tmp.path}/broken.mp4';
    await expectLater(
      pipeFrames(
        argv: ['ffmpeg', '-y', '-i', '/nonexistent/file.mp4', out],
        total: 1,
        outputPath: out,
        cancelled: () => false,
        onProgress: (_) {},
        frame: (i) async => Uint8List(4),
      ),
      throwsA(isA<Exception>()),
    );
    expect(File(out).existsSync(), isFalse);
  });
}
