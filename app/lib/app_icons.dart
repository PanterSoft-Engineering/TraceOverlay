import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Draws one glyph on a 24×24 grid. [line] is the 1.8-unit round stroke,
/// [fill] the same colour filled.
typedef AppGlyph = void Function(Canvas c, Paint line, Paint fill);

/// The app's own UI icon, a drop-in for [Icon]: same `size`/`color`, and it takes
/// both from the surrounding [IconTheme] (so buttons still dim it when
/// disabled). Drawn as paths, so it stays sharp at any size without an icon
/// font or SVG dependency.
class AppIcon extends StatelessWidget {
  const AppIcon(this.glyph, {super.key, this.size, this.color});

  final AppGlyph glyph;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? 24;
    var c = color ?? theme.color ?? const Color(0xFF000000);
    final opacity = theme.opacity ?? 1;
    if (opacity < 1) c = c.withValues(alpha: c.a * opacity);
    return SizedBox.square(
      dimension: s,
      child: CustomPaint(painter: _GlyphPainter(glyph, c)),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);

  final AppGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.shortestSide / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    glyph(canvas, line, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}

abstract final class AppIcons {
  static const AppGlyph play = _play;
  static const AppGlyph pause = _pause;
  static const AppGlyph skipPrevious = _skipPrevious;
  static const AppGlyph skipNext = _skipNext;
  static const AppGlyph firstPage = _firstPage;
  static const AppGlyph lastPage = _lastPage;
  static const AppGlyph bookmarkAdd = _bookmarkAdd;
  static const AppGlyph zoomIn = _zoomIn;
  static const AppGlyph zoomOut = _zoomOut;
  static const AppGlyph fit = _fit;
  static const AppGlyph link = _link;
  static const AppGlyph move = _move;
  static const AppGlyph dashboardAdd = _dashboardAdd;
  static const AppGlyph file = _file;
  static const AppGlyph clearAll = _clearAll;
  static const AppGlyph deleteAll = _deleteAll;
  static const AppGlyph tune = _tune;
  static const AppGlyph duplicate = _duplicate;
  static const AppGlyph delete = _delete;
  static const AppGlyph imageMissing = _imageMissing;
  static const AppGlyph add = _add;
  static const AppGlyph folderOpen = _folderOpen;
  static const AppGlyph formula = _formula;
  static const AppGlyph check = _check;
  static const AppGlyph search = _search;
  static const AppGlyph symbols = _symbols;
}

/// Polyline through x,y pairs.
Path _p(List<double> xy, {bool close = false}) {
  final path = Path()..moveTo(xy[0], xy[1]);
  for (var i = 2; i < xy.length; i += 2) {
    path.lineTo(xy[i], xy[i + 1]);
  }
  if (close) path.close();
  return path;
}

/// Filled with rounded corners: the stroke's round join softens the fill.
void _solid(Canvas c, Paint line, Paint fill, Path path) => c
  ..drawPath(path, fill)
  ..drawPath(path, line);

void _play(Canvas c, Paint line, Paint fill) =>
    _solid(c, line, fill, _p([7.5, 5, 7.5, 19, 18.5, 12], close: true));

void _pause(Canvas c, Paint line, Paint fill) {
  for (final x in [6.5, 13.5]) {
    c.drawRRect(
      RRect.fromLTRBR(x, 5, x + 4, 19, const Radius.circular(1.2)),
      fill,
    );
  }
}

void _skipPrevious(Canvas c, Paint line, Paint fill) {
  c.drawLine(const Offset(6, 6), const Offset(6, 18), line);
  _solid(c, line, fill, _p([18, 6.5, 18, 17.5, 9.5, 12], close: true));
}

void _skipNext(Canvas c, Paint line, Paint fill) {
  c.drawLine(const Offset(18, 6), const Offset(18, 18), line);
  _solid(c, line, fill, _p([6, 6.5, 6, 17.5, 14.5, 12], close: true));
}

void _firstPage(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(6, 6), const Offset(6, 18), line)
  ..drawPath(_p([17, 6, 11, 12, 17, 18]), line);

void _lastPage(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(18, 6), const Offset(18, 18), line)
  ..drawPath(_p([7, 6, 13, 12, 7, 18]), line);

void _bookmarkAdd(Canvas c, Paint line, Paint fill) => c
  ..drawPath(_p([12, 4, 5, 4, 5, 20, 10.5, 16, 16, 20, 16, 12]), line)
  ..drawLine(const Offset(18, 3), const Offset(18, 9), line)
  ..drawLine(const Offset(15, 6), const Offset(21, 6), line);

void _lens(Canvas c, Paint line) => c
  ..drawCircle(const Offset(10.5, 10.5), 6.5, line)
  ..drawLine(const Offset(15.3, 15.3), const Offset(20, 20), line);

void _zoomIn(Canvas c, Paint line, Paint fill) {
  _lens(c, line);
  c
    ..drawLine(const Offset(8, 10.5), const Offset(13, 10.5), line)
    ..drawLine(const Offset(10.5, 8), const Offset(10.5, 13), line);
}

void _zoomOut(Canvas c, Paint line, Paint fill) {
  _lens(c, line);
  c.drawLine(const Offset(8, 10.5), const Offset(13, 10.5), line);
}

void _search(Canvas c, Paint line, Paint fill) => _lens(c, line);

void _fit(Canvas c, Paint line, Paint fill) => c
  ..drawPath(_p([4, 9, 4, 4, 9, 4]), line)
  ..drawPath(_p([15, 4, 20, 4, 20, 9]), line)
  ..drawPath(_p([20, 15, 20, 20, 15, 20]), line)
  ..drawPath(_p([9, 20, 4, 20, 4, 15]), line);

void _link(Canvas c, Paint line, Paint fill) {
  const r = Radius.circular(4);
  c
    ..save()
    ..translate(12, 12)
    ..rotate(-math.pi / 4)
    ..drawRRect(RRect.fromLTRBR(-10.5, -4, -1.5, 4, r), line)
    ..drawRRect(RRect.fromLTRBR(1.5, -4, 10.5, 4, r), line)
    ..drawLine(const Offset(-4.5, 0), const Offset(4.5, 0), line)
    ..restore();
}

void _move(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(12, 3), const Offset(12, 21), line)
  ..drawLine(const Offset(3, 12), const Offset(21, 12), line)
  ..drawPath(_p([9, 6, 12, 3, 15, 6]), line)
  ..drawPath(_p([9, 18, 12, 21, 15, 18]), line)
  ..drawPath(_p([6, 9, 3, 12, 6, 15]), line)
  ..drawPath(_p([18, 9, 21, 12, 18, 15]), line);

void _dashboardAdd(Canvas c, Paint line, Paint fill) {
  const r = Radius.circular(1.5);
  c
    ..drawRRect(RRect.fromLTRBR(4, 4, 10.5, 10.5, r), line)
    ..drawRRect(RRect.fromLTRBR(13.5, 4, 20, 10.5, r), line)
    ..drawRRect(RRect.fromLTRBR(4, 13.5, 10.5, 20, r), line)
    ..drawLine(const Offset(16.75, 13.5), const Offset(16.75, 20), line)
    ..drawLine(const Offset(13.5, 16.75), const Offset(20, 16.75), line);
}

void _symbols(Canvas c, Paint line, Paint fill) {
  const r = Radius.circular(1.5);
  c
    ..drawRRect(RRect.fromLTRBR(4, 4, 10.5, 10.5, r), line)
    ..drawRRect(RRect.fromLTRBR(13.5, 4, 20, 10.5, r), line)
    ..drawRRect(RRect.fromLTRBR(4, 13.5, 10.5, 20, r), line)
    ..drawRRect(RRect.fromLTRBR(13.5, 13.5, 20, 20, r), line);
}

void _file(Canvas c, Paint line, Paint fill) => c
  ..drawPath(_p([6, 3, 14, 3, 19, 8, 19, 21, 6, 21], close: true), line)
  ..drawPath(_p([14, 3, 14, 8, 19, 8]), line);

void _clearAll(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(8, 7), const Offset(20, 7), line)
  ..drawLine(const Offset(6, 12), const Offset(18, 12), line)
  ..drawLine(const Offset(4, 17), const Offset(16, 17), line);

void _deleteAll(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(2.5, 7), const Offset(12.5, 7), line)
  ..drawPath(_p([6, 7, 6, 5, 9, 5, 9, 7]), line)
  ..drawPath(_p([4, 7, 4.8, 19, 10.2, 19, 11, 7]), line)
  ..drawLine(const Offset(15, 9), const Offset(21, 9), line)
  ..drawLine(const Offset(15, 13), const Offset(19.5, 13), line)
  ..drawLine(const Offset(15, 17), const Offset(18, 17), line);

void _tune(Canvas c, Paint line, Paint fill) {
  // Slider rails broken around each knob, so the knob reads as a ring.
  for (final (y, x) in [(7.0, 15.0), (12.0, 9.0), (17.0, 14.0)]) {
    c
      ..drawLine(Offset(4, y), Offset(x - 2.3, y), line)
      ..drawCircle(Offset(x, y), 2.3, line)
      ..drawLine(Offset(x + 2.3, y), Offset(20, y), line);
  }
}

void _duplicate(Canvas c, Paint line, Paint fill) => c
  ..drawRRect(RRect.fromLTRBR(8, 8, 20, 20, const Radius.circular(2)), line)
  ..drawPath(
    Path()
      ..moveTo(4, 15.5)
      ..lineTo(4, 6)
      ..quadraticBezierTo(4, 4, 6, 4)
      ..lineTo(15.5, 4),
    line,
  );

void _delete(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(4, 6.5), const Offset(20, 6.5), line)
  ..drawPath(_p([9, 6.5, 9, 4, 15, 4, 15, 6.5]), line)
  ..drawPath(_p([6, 6.5, 7, 20, 17, 20, 18, 6.5]), line)
  ..drawLine(const Offset(10, 10.5), const Offset(10, 16), line)
  ..drawLine(const Offset(14, 10.5), const Offset(14, 16), line);

void _imageMissing(Canvas c, Paint line, Paint fill) => c
  ..drawRRect(RRect.fromLTRBR(4, 5, 20, 19, const Radius.circular(2)), line)
  ..drawPath(_p([4, 16, 9, 11, 13, 15]), line)
  ..drawCircle(const Offset(15.5, 9.5), 1.5, line)
  ..drawLine(const Offset(3, 3), const Offset(21, 21), line);

void _add(Canvas c, Paint line, Paint fill) => c
  ..drawLine(const Offset(12, 5), const Offset(12, 19), line)
  ..drawLine(const Offset(5, 12), const Offset(19, 12), line);

void _folderOpen(Canvas c, Paint line, Paint fill) => c
  ..drawPath(_p([3, 18.5, 3, 5, 9, 5, 11, 7.5, 18, 7.5, 18, 10]), line)
  ..drawPath(_p([3, 18.5, 6.5, 10, 21.5, 10, 18, 18.5], close: true), line);

void _formula(Canvas c, Paint line, Paint fill) =>
    c.drawPath(_p([18, 5, 6, 5, 12, 12, 6, 19, 18, 19]), line);

void _check(Canvas c, Paint line, Paint fill) =>
    c.drawPath(_p([5, 12.5, 10, 17.5, 19.5, 7]), line);
