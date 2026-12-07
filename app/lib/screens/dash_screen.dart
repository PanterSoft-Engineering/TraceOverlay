import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_icons.dart';
import '../l10n.dart';
import '../menus.dart';
import '../model.dart';
import '../overlays/painters.dart';
import '../video.dart';

/// The dash: video with the configured overlay widgets on top.
///
/// Overlay positions are relative to the *displayed* video rectangle, not the
/// window, so a layout survives resizing and letterboxing -- same contract as
/// the PyQt build, and the reason saved .cfg files transfer between them.
class DashScreen extends StatelessWidget {
  const DashScreen({
    super.key,
    required this.state,
    required this.playback,
    this.active = true,
  });

  final AppState state;
  final VideoPlayback playback;

  /// False while the sync screen is on top; see [VideoSurface.active].
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            // Click the picture to play or pause, as handle_mouse_press does.
            // Overlays sit above this and take their own clicks in move mode.
            onTap: playback.togglePlay,
            child: Container(
              color: Colors.black,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final rect = playback.displayRect(constraints.biggest);
                  state.previewSize = rect.size;
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: VideoSurface(
                            playback: playback, active: active),
                      ),
                      // Only this subtree rebuilds as the video plays; the
                      // screen, the menu bar and the video surface stay put.
                      Positioned.fill(
                        child: ValueListenableBuilder<double>(
                          valueListenable: state.clock,
                          builder: (context, _, _) => Stack(
                            children: [
                              for (final w in state.widgets)
                                _Overlay(
                                  key: ValueKey(w.id),
                                  spec: w,
                                  state: state,
                                  area: rect,
                                  playback: playback,
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (state.moveMode)
                        Positioned(
                          left: 16,
                          top: 16,
                          child: _Badge(
                            tr(
                              'Verschiebe-Modus — $moveModeKey oder '
                                  '${shortcutLabel(cmd(LogicalKeyboardKey.keyE))} zum Beenden',
                              'Move mode — $moveModeKey or '
                                  '${shortcutLabel(cmd(LogicalKeyboardKey.keyE))} to exit',
                            ),
                            Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      if (state.videoPath.isEmpty)
                        Center(
                          child: _Badge(
                            tr('Kein Video geladen', 'No video loaded'),
                            Colors.white24,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        TransportBar(
          playback: playback,
          // A bare modifier key is easy to miss; this makes move mode
          // discoverable and shows whether it is on.
          trailing: IconButton(
            tooltip: state.moveMode
                ? tr(
                    'Verschieben beenden ($moveModeKey)',
                    'Exit move mode ($moveModeKey)',
                  )
                : tr(
                    'Widgets verschieben ($moveModeKey)',
                    'Move widgets ($moveModeKey)',
                  ),
            isSelected: state.moveMode,
            icon: const AppIcon(AppIcons.move, size: 20),
            selectedIcon: AppIcon(
              AppIcons.move,
              size: 20,
              color: Theme.of(context).colorScheme.primary,
            ),
            onPressed: () => state.setMoveMode(!state.moveMode),
          ),
        ),
      ],
    );
  }
}

class _Overlay extends StatelessWidget {
  const _Overlay({
    super.key,
    required this.spec,
    required this.state,
    required this.area,
    required this.playback,
  });

  final WidgetSpec spec;
  final AppState state;
  final Rect area;
  final VideoPlayback playback;

  /// Renders the video shifted and scaled so the region beneath the widget
  /// fills it -- the PyQt zoom widget grabs the same pixels off the scene.
  Widget _magnify(Size box) {
    final m = spec.num_('magnification', 2).clamp(1.0, 20.0);
    final topLeft = Offset(
      area.left + spec.rx * area.width,
      area.top + spec.ry * area.height,
    );
    return Transform.scale(
      scale: m,
      child: Transform.translate(
        offset: area.topLeft - topLeft,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: area.width,
          minHeight: 0,
          maxHeight: area.height,
          child: SizedBox(
            width: area.width,
            height: area.height,
            child: VideoSurface(playback: playback),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final child = OverlayRenderer.live(
      state,
      spec,
      magnifier: spec.type == 'Zoom Widget' ? _magnify : null,
    );
    return Positioned(
      left: area.left + spec.rx * area.width,
      top: area.top + spec.ry * area.height,
      // One layer per overlay: a gauge whose value changed does not drag the
      // other widgets' painters through a repaint with it.
      child: RepaintBoundary(
        child: state.moveMode
            ? _Draggable(spec: spec, state: state, area: area, child: child)
            : IgnorePointer(child: child),
      ),
    );
  }
}

class _Draggable extends StatefulWidget {
  const _Draggable({
    required this.spec,
    required this.state,
    required this.area,
    required this.child,
  });

  final WidgetSpec spec;
  final AppState state;
  final Rect area;
  final Widget child;

  @override
  State<_Draggable> createState() => _DraggableState();
}

/// Shift that pulls the nearest of [edges] onto the nearest of [targets], or 0
/// when none is within [range] px -- far from others a widget places freely.
double snapDelta(List<double> edges, Iterable<double> targets,
    {double range = 8}) {
  double? best;
  for (final e in edges) {
    for (final t in targets) {
      final d = t - e;
      if (d.abs() <= range && (best == null || d.abs() < best.abs())) best = d;
    }
  }
  return best ?? 0;
}

class _DraggableState extends State<_Draggable> {
  /// Every overlay currently in move mode, so a drag can snap to the others.
  static final _live = <_DraggableState>{};

  Offset _grabbedAt = Offset.zero;
  double _rxAtGrab = 0, _ryAtGrab = 0;
  Rect _rectAtGrab = Rect.zero;
  List<Rect> _others = const [];

  /// What the painter actually draws, in global coordinates.
  Rect get _painted {
    final box = context.findRenderObject()! as RenderBox;
    return paintedInset(widget.spec)
        .deflateRect(box.localToGlobal(Offset.zero) & box.size);
  }

  @override
  void initState() {
    super.initState();
    _live.add(this);
  }

  @override
  void dispose() {
    _live.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      // Listener, not onPanStart: the pan is only recognised once the pointer
      // has moved kTouchSlop, and with the video's tap detector overhead that
      // pending movement is dropped rather than replayed -- every drag would
      // start 20 px behind the cursor. onPointerDown fires before any of that.
      child: Listener(
        onPointerDown: (e) {
          _grabbedAt = e.position;
          _rxAtGrab = widget.spec.rx;
          _ryAtGrab = widget.spec.ry;
          _rectAtGrab = _painted;
          _others = [for (final o in _live) if (o != this) o._painted];
        },
        child: GestureDetector(
          onPanUpdate: (d) {
            var moved = d.globalPosition - _grabbedAt;
            // Magnetic alignment: edges and centres snap to other widgets'
            // edges and centres, both sides of each so they can also abut.
            final r = _rectAtGrab.shift(moved);
            moved += Offset(
              snapDelta([r.left, r.center.dx, r.right],
                  _others.expand((o) => [o.left, o.center.dx, o.right])),
              snapDelta([r.top, r.center.dy, r.bottom],
                  _others.expand((o) => [o.top, o.center.dy, o.bottom])),
            );
            widget.state.moveWidget(
              widget.spec.id,
              _rxAtGrab + moved.dx / widget.area.width,
              _ryAtGrab + moved.dy / widget.area.height,
            );
          },
          // The border is painted over the child, not around it: a bordered
          // decoration insets the child, and the overlays are fixed-size --
          // they overflow back over the border and hide it wherever they
          // paint to their edges. The padding pulls it in to what the painter
          // actually draws, so a gauge is not boxed by its dead margin.
          child: Stack(
            children: [
              widget.child,
              Positioned.fill(
                child: Padding(
                  padding: paintedInset(widget.spec),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 1.5,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .18),
      border: Border.all(color: color.withValues(alpha: .5)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontWeight: FontWeight.w600),
    ),
  );
}
