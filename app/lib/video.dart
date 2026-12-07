import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import 'app_icons.dart';
import 'model.dart';
import 'l10n.dart';

/// Owns the single video pipeline both screens share.
///
/// One player for the whole app, not one per screen: the PyQt build kept two
/// and had to pause each when switching screens to stop them drifting apart.
///
/// [VideoPlayback.detached] builds the same object without native media_kit,
/// which cannot load under `flutter_test`. Widget tests use it to render the
/// real screens; everything except the video surface itself behaves identically.
class VideoPlayback extends ChangeNotifier {
  VideoPlayback(this.state) : player = Player() {
    video = mkv.VideoController(player!);
    player!.stream.position.listen((p) {
      // Mid-seek, mpv still reports where the previous target landed; the
      // clock already shows the newest one, so do not drag it back.
      if (_seeking) return;
      position = p;
      state.setVideoTime(p.inMicroseconds / 1e6);
    });
    player!.stream.duration.listen((d) {
      duration = d;
      notifyListeners();
    });
    player!.stream.playing.listen((p) {
      playing = p;
      notifyListeners();
    });
    player!.stream.width.listen((w) {
      videoSize = Size((w ?? 0).toDouble(), videoSize.height);
      _capTexture();
      notifyListeners();
    });
    player!.stream.height.listen((h) {
      videoSize = Size(videoSize.width, (h ?? 0).toDouble());
      _capTexture();
      notifyListeners();
    });
  }

  VideoPlayback.detached(this.state) : player = null;

  final AppState state;
  final Player? player;
  mkv.VideoController? video;

  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;

  /// Decoded frame size, zero until the first frame arrives.
  Size videoSize = Size.zero;

  /// Frame rate for single-frame stepping. 25 is the app's documented default
  /// for containers that carry no frame-rate tag.
  double frameRate = 25;

  /// Longest edge the video is decoded to for playback. A 4K action-cam clip
  /// scaled to this by mpv costs a fraction of the per-frame texture upload,
  /// and no window here is 4K wide. The export never goes through the texture,
  /// so it still writes full resolution.
  static const double previewLongEdge = 1920;

  /// Asks mpv for a smaller texture when the source is larger than
  /// [previewLongEdge], keeping the source aspect ratio.
  void _capTexture() {
    final long = videoSize.longestSide;
    if (long <= previewLongEdge || videoSize.shortestSide <= 0) return;
    final scale = previewLongEdge / long;
    video?.setSize(
      width: (videoSize.width * scale).round(),
      height: (videoSize.height * scale).round(),
    );
  }

  Future<void> open(String path) async {
    state.clearMarkers();
    await player?.open(Media(path), play: false);
    notifyListeners();
  }

  Future<void> togglePlay() async {
    await player?.playOrPause();
  }

  Future<void> seek(Duration to) async {
    position = to;
    state.setVideoTime(to.inMicroseconds / 1e6);
    // A slider drag fires a seek per pointer move. media_kit runs them one
    // after another, each an exact (hr-seek) decode, so the picture trailed
    // the thumb by however many were queued. Only the newest target matters:
    // one seek runs, and whatever arrives meanwhile replaces the next one.
    if (_seeking) {
      _queuedSeek = to;
      return;
    }
    _seeking = true;
    try {
      for (Duration? next = to; next != null; next = _takeQueuedSeek()) {
        await (player?.seek(next) ?? debugSeek?.call(next));
      }
    } finally {
      _seeking = false;
    }
    notifyListeners();
  }

  bool _seeking = false;
  Duration? _queuedSeek;

  Duration? _takeQueuedSeek() {
    final next = _queuedSeek;
    _queuedSeek = null;
    return next;
  }

  /// Stands in for mpv's seek in the detached build, so tests can hold a seek
  /// open and watch what queues behind it.
  @visibleForTesting
  Future<void> Function(Duration to)? debugSeek;

  /// Steps by whole frames, never past the start of the clip.
  ///
  /// With a real player this is mpv's own frame-step, which walks decoded
  /// frames and so is exact whatever the clip's frame rate. [frameRate] only
  /// drives the detached (test) build.
  Future<void> step(int frames) async {
    final native = player?.platform;
    if (native is NativePlayer) {
      for (var i = 0; i < frames.abs(); i++) {
        await native.command([frames > 0 ? 'frame-step' : 'frame-back-step']);
      }
      return;
    }
    final to =
        position + Duration(microseconds: (frames * 1e6 / frameRate).round());
    return seek(_clamp(to));
  }

  /// Jumps by [seconds]. The PyQt build binds this to the left and right
  /// arrows at ten seconds a press.
  Future<void> scrub(double seconds) =>
      seek(_clamp(position + Duration(microseconds: (seconds * 1e6).round())));

  Duration _clamp(Duration to) {
    if (to < Duration.zero) return Duration.zero;
    if (duration > Duration.zero && to > duration) return duration;
    return to;
  }

  Future<void> setRate(double rate) async {
    state.playbackRate = rate;
    await player?.setRate(rate);
    notifyListeners();
  }

  /// Aspect-fit rectangle of the video inside [box] (letterbox or pillarbox).
  ///
  /// Overlay positions are relative to *this* rectangle, not the window, which
  /// is what makes a saved layout survive resizing -- same contract as the
  /// PyQt build, and why its .cfg files transfer unchanged.
  Rect displayRect(Size box) {
    final w = videoSize.width, h = videoSize.height;
    if (w <= 0 || h <= 0 || box.isEmpty) return Offset.zero & box;
    final scale = (box.width / w) < (box.height / h)
        ? box.width / w
        : box.height / h;
    final size = Size(w * scale, h * scale);
    return Rect.fromLTWH(
      (box.width - size.width) / 2,
      (box.height - size.height) / 2,
      size.width,
      size.height,
    );
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }
}

/// The video image, or a black panel when there is no native player.
///
/// [active] must be true for exactly one surface at a time: two `Texture`
/// widgets on one controller both consume the pixel buffer, so each gets every
/// other frame and the picture flickers. The inactive screen -- IndexedStack
/// keeps it mounted -- shows the black panel instead.
class VideoSurface extends StatelessWidget {
  const VideoSurface({super.key, required this.playback, this.active = true});

  final VideoPlayback playback;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final controller = playback.video;
    if (controller == null || !active) {
      return const ColoredBox(color: Colors.black);
    }
    return mkv.Video(controller: controller, controls: null);
  }
}

String formatTime(Duration d) {
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  final cs = (d.inMilliseconds.remainder(1000) ~/ 10).toString().padLeft(
    2,
    '0',
  );
  return d.inHours > 0 ? '${d.inHours}:$m:$s.$cs' : '$m:$s.$cs';
}

/// Transport bar: play/pause, frame step, scrubber, elapsed/total, speed.
class TransportBar extends StatelessWidget {
  const TransportBar({super.key, required this.playback, this.trailing});

  final VideoPlayback playback;

  /// Extra controls at the right-hand end, e.g. the dash's move-mode toggle.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    // Position ticks arrive on the clock, not through the player: only the
    // time readout and the slider follow it, so playback does not rebuild
    // every button, marker and tooltip 60 times a second.
    Widget onClock(Widget Function() build) => ListenableBuilder(
        listenable: playback.state.clock, builder: (_, _) => build());
    return AnimatedBuilder(
      animation: Listenable.merge([playback, playback.state]),
      builder: (context, _) {
        final max = playback.duration.inMilliseconds.toDouble();
        return Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: tr('Frame zurück', 'Previous frame'),
                    icon: const AppIcon(AppIcons.skipPrevious, size: 20),
                    onPressed: () => playback.step(-1),
                  ),
                  IconButton(
                    tooltip: playback.playing
                        ? 'Pause'
                        : tr('Wiedergabe', 'Play'),
                    icon: AppIcon(
                      playback.playing ? AppIcons.pause : AppIcons.play,
                    ),
                    onPressed: playback.togglePlay,
                  ),
                  IconButton(
                    tooltip: tr('Frame vor', 'Next frame'),
                    icon: const AppIcon(AppIcons.skipNext, size: 20),
                    onPressed: () => playback.step(1),
                  ),
                  const SizedBox(width: 4),
                  onClock(() => Text(formatTime(playback.position),
                      style: _mono(context))),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        // An explicit padding makes the track fill exactly
                        // the padded width, so a marker's x is plain maths.
                        const pad = 12.0;
                        final span = box.maxWidth - 2 * pad;
                        final st = playback.state;
                        double x(double sec) =>
                            pad + (sec * 1000 / max).clamp(0.0, 1.0) * span;
                        double sec(double dx) =>
                            ((dx - pad) / span).clamp(0.0, 1.0) * max / 1000;
                        final hasWindow =
                            st.exportIn != null || st.exportOut != null;
                        return Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            if (max > 0 && hasWindow)
                              Positioned(
                                left: x(st.exportIn ?? 0),
                                width: x(st.exportOut ?? max / 1000) -
                                    x(st.exportIn ?? 0),
                                height: 20,
                                child: ColoredBox(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: 0.18),
                                ),
                              ),
                            onClock(() => Slider(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: pad,
                                    vertical: 10,
                                  ),
                                  value: playback.position.inMilliseconds
                                      .clamp(0, max.round())
                                      .toDouble(),
                                  max: max <= 0 ? 1 : max,
                                  onChanged: max <= 0
                                      ? null
                                      : (v) => playback.seek(
                                          Duration(milliseconds: v.round()),
                                        ),
                                )),
                            if (max > 0)
                              for (final m in playback.state.markers)
                                Positioned(
                                  left: pad +
                                      (m * 1000 / max).clamp(0.0, 1.0) * span -
                                      4,
                                  child: _Marker(playback: playback, at: m),
                                ),
                            if (max > 0)
                              for (final (isIn, at) in [
                                (true, st.exportIn),
                                (false, st.exportOut),
                              ])
                                if (at != null)
                                  Positioned(
                                    left: x(at) - 5,
                                    child: _ExportHandle(
                                      playback: playback,
                                      isIn: isIn,
                                      at: at,
                                      onDrag: (dx) {
                                        final t = sec(x(at) + dx);
                                        isIn
                                            ? st.setExportPoint(inAt: t)
                                            : st.setExportPoint(outAt: t);
                                        // The preview follows the handle.
                                        playback.seek(Duration(
                                            microseconds: (t * 1e6).round()));
                                      },
                                    ),
                                  ),
                          ],
                        );
                      },
                    ),
                  ),
                  Text(formatTime(playback.duration), style: _mono(context)),
                  IconButton(
                    tooltip: tr('Marker setzen (M)', 'Set marker (M)'),
                    icon: const AppIcon(AppIcons.bookmarkAdd, size: 20),
                    onPressed: () => playback.state.addMarker(
                      playback.position.inMicroseconds / 1e6,
                    ),
                  ),
                  IconButton(
                    tooltip: tr(
                      'Export-Start setzen (I)',
                      'Set export start (I)',
                    ),
                    icon: const AppIcon(AppIcons.firstPage, size: 20),
                    onPressed: () => playback.state.setExportPoint(
                      inAt: playback.position.inMicroseconds / 1e6,
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Export-Ende setzen (O)', 'Set export end (O)'),
                    icon: const AppIcon(AppIcons.lastPage, size: 20),
                    onPressed: () => playback.state.setExportPoint(
                      outAt: playback.position.inMicroseconds / 1e6,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${(playback.state.playbackRate * 100).round()} %',
                    style: _mono(context),
                  ),
                  const SizedBox(width: 6),
                  ?trailing,
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  TextStyle? _mono(BuildContext context) => Theme.of(context)
      .textTheme
      .labelMedium
      ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

/// One timeline marker: click jumps to it, right-click removes it.
class _Marker extends StatelessWidget {
  const _Marker({required this.playback, required this.at});

  final VideoPlayback playback;
  final double at;

  @override
  Widget build(BuildContext context) {
    final time = Duration(microseconds: (at * 1e6).round());
    return Tooltip(
      message: tr(
        '${formatTime(time)} · Rechtsklick entfernt',
        '${formatTime(time)} · right-click removes',
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => playback.seek(time),
          onSecondaryTap: () => playback.state.removeMarker(at),
          child: SizedBox(
            width: 8,
            height: 22,
            child: Center(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.tertiary,
                child: const SizedBox(width: 2, height: 18),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Export In/Out bracket on the timeline: drag moves it (and the preview),
/// click jumps there, right-click clears it.
class _ExportHandle extends StatelessWidget {
  const _ExportHandle({
    required this.playback,
    required this.isIn,
    required this.at,
    required this.onDrag,
  });

  final VideoPlayback playback;
  final bool isIn;
  final double at;
  final ValueChanged<double> onDrag;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final side = BorderSide(color: color, width: 3);
    final time = Duration(microseconds: (at * 1e6).round());
    return Tooltip(
      message: tr(
        '${isIn ? 'Export-Start' : 'Export-Ende'} ${formatTime(time)}'
            ' · Ziehen verschiebt, Rechtsklick entfernt',
        '${isIn ? 'Export start' : 'Export end'} ${formatTime(time)}'
            ' · drag moves, right-click removes',
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => playback.seek(time),
          onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
          onSecondaryTap: () => playback.state.clearExportPoint(isIn: isIn),
          child: SizedBox(
            width: 10,
            height: 26,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: isIn
                    ? Border(left: side, top: side, bottom: side)
                    : Border(right: side, top: side, bottom: side),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
