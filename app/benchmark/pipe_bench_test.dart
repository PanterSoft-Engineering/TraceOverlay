@Timeout(Duration(minutes: 10))
library;

// ignore_for_file: avoid_print -- a benchmark reports on stdout.
import 'dart:io';
import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/export.dart';
import 'package:flutter_test/flutter_test.dart';

/// Export pipe throughput: real FFmpeg and encoder, 1080p, synthetic frames.
///
/// The render is simulated (a fixed delay) because rendering and a blocking
/// pipe cannot share a flutter_test zone -- see pipe_test.dart. What this
/// measures is how well rendering and encoding overlap: in lockstep a frame
/// costs render + encode, overlapped it costs the larger of the two.
void main() {
  late Directory tmp;
  late Bridge bridge;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('traceoverlay_pipe_bench');
    await Process.run('ffmpeg', [
      '-y', '-f', 'lavfi', '-i', 'testsrc=size=1920x1080:rate=30:duration=4',
      '-pix_fmt', 'yuv420p', '${tmp.path}/clip.mp4',
    ]);
    bridge = await Bridge.start();
  });

  tearDownAll(() async {
    await bridge.dispose();
    await tmp.delete(recursive: true);
  });

  Future<double> run(Duration render) async {
    final out = '${tmp.path}/out.mp4';
    final p = await bridge.call('export_plan', {
      'video_path': '${tmp.path}/clip.mp4',
      'output_path': out,
    });
    final frame = Uint8List((p['width'] as int) * (p['height'] as int) * 4);
    final total = p['frame_count'] as int;
    final sw = Stopwatch()..start();
    await pipeFrames(
      argv: [for (final a in p['argv'] as List) '$a'],
      total: total,
      outputPath: out,
      cancelled: () => false,
      onProgress: (_) {},
      frame: (i) => Future.delayed(render, () => frame),
    );
    return sw.elapsedMilliseconds / total;
  }

  test('export pipe, 1080p', () async {
    final encode = await run(Duration.zero);
    const render = Duration(milliseconds: 20);
    final both = await run(render);
    print('pipe    encode only ${encode.toStringAsFixed(1)} ms/frame, '
        'with ${render.inMilliseconds} ms render ${both.toStringAsFixed(1)} '
        'ms/frame (lockstep would be ~${(encode + 20).toStringAsFixed(1)})');
  });
}
