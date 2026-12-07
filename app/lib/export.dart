import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'model.dart';
import 'overlays/painters.dart';
import 'l10n.dart';

/// Renders a widget tree to an image at an arbitrary size, off screen.
///
/// The export runs at the video's resolution, which has nothing to do with the
/// window size, and must work while the dash is not even the visible screen.
/// A RepaintBoundary in the live tree can only capture what is on screen at
/// the size it is on screen, so the export drives its own pipeline instead.
class OffscreenRenderer {
  OffscreenRenderer(this.size, {this.pixelRatio = 1.0}) {
    _boundary = RenderRepaintBoundary();
    _view = RenderView(
      view: ui.PlatformDispatcher.instance.views.first,
      configuration: ViewConfiguration(
        physicalConstraints: BoxConstraints.tight(size * pixelRatio),
        logicalConstraints: BoxConstraints.tight(size),
        devicePixelRatio: pixelRatio,
      ),
      child: RenderPositionedBox(child: _boundary),
    );
    _pipeline = PipelineOwner()..rootNode = _view;
    _view.prepareInitialFrame();
    _build = BuildOwner(focusManager: FocusManager());
  }

  final Size size;
  final double pixelRatio;

  late final RenderRepaintBoundary _boundary;
  late final RenderView _view;
  late final PipelineOwner _pipeline;
  late final BuildOwner _build;
  RenderObjectToWidgetElement<RenderBox>? _element;

  /// Lays out [child] and returns the raw RGBA bytes, row-major, 4 bytes per
  /// pixel -- exactly what FFmpeg's `-pixel_format rgba` input expects.
  Future<Uint8List> rgba(Widget child) async {
    final image = await toImage(child);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<ui.Image> toImage(Widget child) async {
    layout(child);
    return _boundary.toImage(pixelRatio: pixelRatio);
  }

  /// Builds, lays out and records [child] without rasterising it -- the part
  /// of a frame the UI thread pays for.
  void layout(Widget child) {
    _element = RenderObjectToWidgetAdapter<RenderBox>(
      container: _boundary,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox.fromSize(size: size, child: child),
      ),
    ).attachToRenderTree(_build, _element);
    _build.buildScope(_element!);
    _build.finalizeTree();
    _pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
  }

  void dispose() {
    _pipeline.rootNode = null;
  }
}

/// The overlay layer alone, on transparent background, laid out for [size].
///
/// FFmpeg composites this over the decoded video, so the video itself is not
/// drawn here -- only what the widgets add.
class OverlayLayer extends StatelessWidget {
  const OverlayLayer({
    super.key,
    required this.state,
    required this.size,
    required this.dataTime,
  });

  final AppState state;
  final Size size;
  final double dataTime;

  @override
  Widget build(BuildContext context) {
    // Widgets have fixed sizes, so they are laid out against the frame they
    // were arranged on -- the dash preview -- and scaled up from there. Laid
    // out at the full output size they would come out a fraction as big.
    final pw = state.previewSize.width;
    final ref = pw > 0 ? Size(pw, pw * size.height / size.width) : size;
    return SizedBox.fromSize(
      size: size,
      child: FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: ref,
          child: Stack(children: [
            for (final w in state.widgets)
              Positioned(
                left: w.rx * ref.width,
                top: w.ry * ref.height,
                child: OverlayRenderer.live(
                  state,
                  w,
                  read: (name) => state.valueAt(name, dataTime),
                  dataTime: dataTime,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Progress of a running export, for the dialog to show.
class ExportProgress {
  ExportProgress(this.frame, this.total, this.elapsed);
  final int frame, total;
  final Duration elapsed;

  double get fraction => total <= 0 ? 0 : (frame / total).clamp(0.0, 1.0);

  /// Rough time remaining from the rate so far; null until it means something.
  Duration? get remaining {
    if (frame < 10 || fraction <= 0) return null;
    final perFrame = elapsed.inMicroseconds / frame;
    return Duration(microseconds: (perFrame * (total - frame)).round());
  }
}

class ExportCancelled implements Exception {
  @override
  String toString() => tr('Export abgebrochen', 'Export cancelled');
}

/// How [VideoExport] delivers frames. Substituted in tests so the rendering
/// side can be exercised without a real FFmpeg on the other end --
/// `flutter_test` cannot drive the rasterizer and a blocking pipe write in the
/// same zone without deadlocking.
typedef FramePipe = Future<void> Function({
  required List<String> argv,
  required int total,
  required Future<Uint8List> Function(int index) frame,
  required void Function(ExportProgress) onProgress,
  required bool Function() cancelled,
  required String outputPath,
});

/// Feeds [total] frames from [frame] into FFmpeg and waits for it to finish.
///
/// Separate from the rendering so each half can be tested on its own: the
/// renderer needs a Flutter engine and the pipe needs a real process, and
/// `flutter_test` cannot drive both at once -- awaiting the rasterizer and a
/// blocking pipe write in the same zone deadlocks.
Future<void> pipeFrames({
  required List<String> argv,
  required int total,
  required Future<Uint8List> Function(int index) frame,
  required void Function(ExportProgress) onProgress,
  required bool Function() cancelled,
  required String outputPath,
}) async {
  final proc = await Process.start(argv.first, argv.sublist(1));
  final tail = <String>[];
  final logDone = proc.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((l) {
    tail.add(l);
    // FFmpeg is chatty and only the end matters when it fails; an unbounded
    // buffer would hold the whole log for a long export.
    if (tail.length > 40) tail.removeAt(0);
  }).asFuture<void>();
  unawaited(proc.stdout.drain<void>());

  final clock = Stopwatch()..start();
  // One frame renders while FFmpeg encodes the one before: in lockstep each
  // side sat idle while the other worked. Never more than two in flight.
  Future<Uint8List>? next = total > 0 ? frame(0) : null;
  var sent = 0;
  try {
    for (var i = 0; i < total; i++) {
      final bytes = await next!;
      next = null;
      if (cancelled()) {
        await _abort(proc, outputPath);
        throw ExportCancelled();
      }
      if (i + 1 < total) next = frame(i + 1);
      proc.stdin.add(bytes);
      // Flushed per frame, not left to the close: IOSink buffers whatever it
      // is handed, and a 1080p export is ~8 MB a frame, so a few thousand
      // frames of raw video would sit in memory waiting for FFmpeg.
      await proc.stdin.flush();
      onProgress(ExportProgress(++sent, total, clock.elapsed));
    }
    await proc.stdin.close();
  } on ExportCancelled {
    rethrow;
  } on SocketException {
    // A broken pipe means FFmpeg stopped reading on its own. That is either a
    // failure (bad arguments, an encoder the machine lacks) or a normal finish:
    // the frame count is the container's estimate, and with -shortest FFmpeg
    // ends once the source video runs out, even if more overlay frames were
    // planned. Only the exit code tells the two apart.
  } catch (e) {
    next?.ignore(); // its result, or error, is no longer wanted
    await _abort(proc, outputPath);
    rethrow;
  }

  final code = await proc.exitCode;
  if (code == 0) {
    // FFmpeg may stop reading early; finish the bar only if it did.
    if (sent < total) onProgress(ExportProgress(total, total, clock.elapsed));
  } else {
    await logDone;
    await discardFile(outputPath);
    final why = tr('FFmpeg beendet mit Code $code', 'FFmpeg exited with code $code');
    throw Exception('$why\n${tail.join('\n')}');
  }
}

/// Stops FFmpeg and removes the partial output.
///
/// stdin is closed first: on SIGTERM FFmpeg tries to finish the file and goes
/// back to reading its input, so killing it with the pipe still open leaves it
/// waiting for frames that will never come. SIGKILL then makes the exit
/// deterministic -- the file is being deleted either way.
Future<void> _abort(Process proc, String outputPath) async {
  try {
    await proc.stdin.close();
  } catch (_) {
    // Already broken because the process is gone; nothing to do.
  }
  proc.kill(ProcessSignal.sigkill);
  await proc.exitCode;
  await discardFile(outputPath);
}

Future<void> discardFile(String path) async {
  final f = File(path);
  if (await f.exists()) await f.delete();
}

/// Drives an overlay export: renders every frame and pipes it to FFmpeg.
class VideoExport {
  VideoExport(this.state);

  final AppState state;
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  /// Runs the export, reporting progress. Returns the written path.
  ///
  /// Throws [ExportCancelled] after cleaning up the partial file, so a cancel
  /// never leaves a half-written video behind looking like a finished one.
  Future<String> run({
    required String outputPath,
    required void Function(ExportProgress) onProgress,
    FramePipe pipe = pipeFrames,
    double start = 0,
    double? end,
  }) async {
    final plan = await state.bridge!.call('export_plan', {
      'video_path': state.videoPath,
      'output_path': outputPath,
      'settings': state.settings,
      'start': start,
      'end': end,
    });

    final size = Size((plan['width'] as int).toDouble(),
        (plan['height'] as int).toDouble());
    final fps = (plan['fps'] as num).toDouble();
    final t0 = (plan['start'] as num).toDouble() + state.timestampOffset;
    final renderer = OffscreenRenderer(size);
    try {
      await pipe(
        argv: [for (final a in plan['argv'] as List) '$a'],
        total: plan['frame_count'] as int,
        outputPath: outputPath,
        cancelled: () => _cancelled,
        onProgress: onProgress,
        // The clock counts rendered frames, not wall time: an overlay must sit
        // on the frame it belongs to no matter how long rendering took.
        frame: (i) => renderer.rgba(OverlayLayer(
            state: state, size: size, dataTime: t0 + i / fps)),
      );
      return outputPath;
    } finally {
      renderer.dispose();
    }
  }
}

/// Grabs one frame with its overlays, for the screenshot export.
///
/// The video frame comes from the player (the UI has no decoder); the overlays
/// are rendered at the same size and composited on top, then handed to Python
/// which owns the image encoders.
Future<String> exportScreenshot({
  required AppState state,
  required String path,
  required Uint8List? videoFrame,
  required Size size,
}) async {
  final includeOverlays =
      state.settings['screenshot_include_overlays'] != false;
  final format = '${state.settings['screenshot_format'] ?? 'png'}';

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
      Offset.zero & size, Paint()..color = const Color(0xFF000000));

  if (videoFrame != null) {
    final codec = await ui.instantiateImageCodec(videoFrame);
    final frame = (await codec.getNextFrame()).image;
    canvas.drawImageRect(
      frame,
      Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
      Offset.zero & size,
      Paint(),
    );
    frame.dispose();
  }

  if (includeOverlays) {
    final renderer = OffscreenRenderer(size);
    try {
      final overlays = await renderer.toImage(
        OverlayLayer(state: state, size: size, dataTime: state.dataTime),
      );
      canvas.drawImage(overlays, Offset.zero, Paint());
      overlays.dispose();
    } finally {
      renderer.dispose();
    }
  }

  final image = await recorder
      .endRecording()
      .toImage(size.width.round(), size.height.round());
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();

  final result = await state.bridge!.call('encode_image', {
    'rgba': base64Encode(data!.buffer.asUint8List()),
    'width': size.width.round(),
    'height': size.height.round(),
    'path': path,
    'image_format': format,
  });
  return result['path'] as String;
}
