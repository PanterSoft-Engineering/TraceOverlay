import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/app_icons.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/overlays/painters.dart';
import 'package:trace_overlay/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_icons_test.dart' show byGlyph;

String f32(List<double> v) =>
    base64Encode(Float32List.fromList(v).buffer.asUint8List());

CoursePath path({
  List<double> t = const [0, 1, 2, 3],
  List<double> x = const [0, 1, 1, 0],
  List<double> y = const [0, 0, 1, 1],
  List<int>? colors,
  List<List<double>> laps = const [],
  List<double>? finish,
  List<double>? view,
}) =>
    CoursePath.fromJson({
      'view': view,
      't': f32(t),
      'x': f32(x),
      'y': f32(y),
      'colors': colors == null
          ? null
          : base64Encode(Uint32List.fromList(colors).buffer.asUint8List()),
      'laps': laps,
      'finish': finish,
    });

WidgetSpec course([Map<String, dynamic>? overrides]) => WidgetSpec(
      id: 'c',
      type: 'Course Widget',
      params: {
        'gps_lat_signal': 'LAT',
        'gps_lon_signal': 'LON',
        'width': 300,
        'height': 300,
        'marker_size': 5,
        'line_width': 2,
        'show_lap_overlay': true,
        ...?overrides,
      },
    );

Widget host(Widget child) =>
    MaterialApp(theme: darkAppTheme, home: Scaffold(body: Center(child: child)));

void main() {
  group('CoursePath', () {
    test('decodes points, colours, laps and the finish marker', () {
      final p = path(
        colors: [0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFFFFFF],
        laps: [
          [0, 1],
          [1, 2]
        ],
        finish: [0.5, 0.5],
      );
      expect(p.t.length, 4);
      expect(p.colors!.first, 0xFFFF0000);
      expect(p.laps.length, 2);
      expect(p.finish, const Offset(0.5, 0.5));
    });

    test('indexAt finds the nearest sample and clamps at both ends', () {
      final p = path(t: [0, 10, 20]);
      expect(p.indexAt(-5), 0);
      expect(p.indexAt(0), 0);
      expect(p.indexAt(4), 0); // nearer 0 than 10
      expect(p.indexAt(6), 1); // nearer 10
      expect(p.indexAt(20), 2);
      expect(p.indexAt(999), 2);
    });

    test('indexAt handles a single-sample and an empty trace', () {
      expect(path(t: [7], x: [0], y: [0]).indexAt(3), 0);
      expect(path(t: [], x: [], y: []).indexAt(1), 0);
    });

    test('deltaAt compares with the best lap at the same distance', () {
      // Straight line at 1 unit/s; lap 2 (the best) doubles speed halfway.
      final t = <double>[], x = <double>[];
      for (var i = 0; i <= 10; i++) {
        t.add(i.toDouble());
        x.add(i.toDouble()); // lap 1: 0..10 in 10 s
      }
      for (var i = 1; i <= 5; i++) {
        t.add(10.0 + i);
        x.add(10.0 + i); // lap 2: first half at 1/s
      }
      for (var i = 1; i <= 5; i++) {
        t.add(15.0 + i * .5);
        x.add(15.0 + i); // second half at 2/s: lap 2 takes 7.5 s
      }
      final p = path(t: t, x: x, y: List.filled(t.length, 0), laps: [
        [0, 10],
        [10, 17.5]
      ]);
      expect(p.deltaAt(4), closeTo(0, 1e-4)); // same pace in the first half
      expect(p.deltaAt(9), closeTo(2, 1e-4)); // 9 s vs 7 s to x = 9
      expect(p.deltaAt(16), closeTo(0, 1e-4)); // the best lap vs itself
      expect(p.deltaAt(30), isNull); // outside every lap
      expect(path(laps: [[0, 3]]).deltaAt(1), isNull); // nothing to compare
    });

    test('lapInfo counts only laps finished by now', () {
      final p = path(laps: [
        [0, 10],
        [10, 25],
        [25, 40]
      ]);
      expect(p.lapInfo(5).completed, 0);
      expect(p.lapInfo(12).completed, 1);
      expect(p.lapInfo(100).completed, 3);
    });

    test('lapInfo reports the best completed lap, not the fastest so far', () {
      final p = path(laps: [
        [0, 10],
        [10, 17],
        [17, 40]
      ]);
      expect(p.lapInfo(12).best, 10); // only lap 1 is finished at t=12
      expect(p.lapInfo(100).best, 7);
    });

    test('geoAt and unitOf invert each other', () {
      // [latMin, latMax, lonMin, lonMax]; y counts down from latMax.
      final p = path(view: [48.0, 49.0, 11.0, 13.0]);
      expect(p.geoAt(const Offset(0, 0)), (49.0, 11.0));
      expect(p.geoAt(const Offset(1, 1)), (48.0, 13.0));
      final u = p.unitOf(48.25, 12.0)!;
      expect(u.dx, closeTo(0.5, 1e-9));
      expect(u.dy, closeTo(0.75, 1e-9));
      expect(path().geoAt(Offset.zero), isNull); // no view reported
    });

    test('lapInfo reports elapsed time inside the current lap', () {
      final p = path(laps: [
        [10, 20]
      ]);
      expect(p.lapInfo(14).current, 4);
      expect(p.lapInfo(25).current, isNull);
    });
  });

  group('Course widget rendering', () {
    testWidgets('says so when there is no GPS data', (tester) async {
      await tester.pumpWidget(
          host(OverlayRenderer(spec: course(), read: (_) => null)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('draws a trace, coloured or plain', (tester) async {
      for (final colors in [
        null,
        [0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFFFFFF]
      ]) {
        await tester.pumpWidget(host(OverlayRenderer(
          spec: course(),
          read: (_) => null,
          course: path(colors: colors),
          dataTime: 1.5,
        )));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('renders with laps, a finish marker and the overlay on',
        (tester) async {
      await tester.pumpWidget(host(OverlayRenderer(
        spec: course(),
        read: (_) => null,
        course: path(laps: [
          [0, 1],
          [1, 2]
        ], finish: [0.5, 0]),
        dataTime: 1.5,
      )));
      expect(tester.takeException(), isNull);
    });

    test('points outside the unit square are clipped to the widget box',
        () async {
      // The quantile zoom crops the view, so outlier fixes project outside
      // 0..1 -- on a real log, x spans -0.69..2.62. Unclipped they draw
      // across the rest of the dash.
      //
      // In a 200x200 widget the trace runs (100,0) -> (100,180) -> (300,180)
      // -> (300,320) in pixels: one leg inside the box, one well outside it.
      // Probing a point on each tells clipping apart from drawing nothing.
      Future<int> alphaAt(int px, int py) async {
        final recorder = ui.PictureRecorder();
        CoursePainter(
          course({'show_lap_overlay': false, 'line_width': 6}),
          path(t: [0, 1, 2, 3], x: [0.5, 0.5, 1.5, 1.5],
              y: [0.0, 0.9, 0.9, 1.6]),
          0,
        ).paint(Canvas(recorder), const Size(200, 200));
        final image = await recorder.endRecording().toImage(400, 400);
        final bytes = await image.toByteData();
        return bytes!.getUint8((py * 400 + px) * 4 + 3);
      }

      expect(await alphaAt(300, 250), 0,
          reason: 'the trace drew outside its box');
      // ...and the same stroke inside the box is still drawn, so the clip is
      // not simply hiding everything.
      expect(await alphaAt(100, 90), greaterThan(0));
    });

    test('the trace at the very edge of the view is not clipped', () async {
      // At 100% zoom the projection puts the extremes at 0 and 1, so without
      // the inset the stroke is drawn half outside the clip.
      final recorder = ui.PictureRecorder();
      CoursePainter(
        course({'show_lap_overlay': false, 'line_width': 6, 'width': 200,
            'height': 200}),
        path(t: [0, 1], x: [1, 1], y: [0, 1]),
        0,
      ).paint(Canvas(recorder), const Size(200, 200));
      final image = await recorder.endRecording().toImage(400, 400);
      final bytes = await image.toByteData();
      int alphaAt(int px, int py) => bytes!.getUint8((py * 400 + px) * 4 + 3);
      // pad = 6/2 + 5 + 2 = 10, so x=1 lands at 190 and the 6px stroke runs
      // 187..193 -- entirely inside the 200-wide box. Unclipped it would sit
      // at 197..203 and lose half its width to the edge.
      expect(alphaAt(192, 100), greaterThan(0));
      expect(alphaAt(199, 100), 0);
    });

    testWidgets('tapping the course reports the point in unit coordinates',
        (tester) async {
      Offset? tapped;
      await tester.pumpWidget(host(OverlayRenderer(
        spec: course({'width': 200, 'height': 200}),
        read: (_) => null,
        course: path(view: [48.0, 49.0, 11.0, 13.0]),
        onPreviewTap: (u) => tapped = u,
      )));
      await tester.tapAt(tester.getCenter(find.byType(CustomPaint).first));
      expect(tapped!.dx, closeTo(0.5, 0.01));
      expect(tapped!.dy, closeTo(0.5, 0.01));
    });

    testWidgets('tapping a G-force preview moves the absolute label',
        (tester) async {
      Offset? tapped;
      await tester.pumpWidget(host(OverlayRenderer(
        spec: WidgetSpec(id: 'g', type: 'G-Force Widget', params: {
          'diameter': 200,
          'show_absolute': true,
        }),
        read: (_) => null,
        onPreviewTap: (u) => tapped = u,
      )));
      final centre = tester.getCenter(find.byType(CustomPaint).first);
      await tester.tapAt(centre);
      expect(tapped!.dx, closeTo(0.5, 0.01));
      expect(tapped!.dy, closeTo(0.5, 0.01));

      // Dragging moves it too, by its own delta -- the spec here never
      // updates, so only the direction of the last step can be checked.
      tapped = null;
      await tester.dragFrom(centre, const Offset(50, -50));
      expect(tapped!.dx, greaterThan(0));
      expect(tapped!.dy, lessThan(0));
    });

    testWidgets('a zoomed view still reports the tapped point correctly',
        (tester) async {
      // The config preview wraps the course in an InteractiveViewer so the
      // trigger can be placed precisely; the tap must land where it looks.
      Offset? tapped;
      final ctrl = TransformationController(Matrix4.identity()
        ..scaleByDouble(4.0, 4.0, 4.0, 1.0)
        ..translateByDouble(-75.0, -75.0, 0.0, 1.0));
      await tester.pumpWidget(host(SizedBox(
        width: 200,
        height: 200,
        child: InteractiveViewer(
          transformationController: ctrl,
          maxScale: 12,
          child: OverlayRenderer(
            spec: course({'width': 200, 'height': 200}),
            read: (_) => null,
            course: path(view: [48.0, 49.0, 11.0, 13.0]),
            onPreviewTap: (u) => tapped = u,
          ),
        ),
      )));
      // Centre of the viewport shows the child point (75+25, 75+25).
      await tester.tapAt(tester.getCenter(find.byType(InteractiveViewer)));
      final pad = CoursePainter.padFor(course());
      expect(tapped!.dx, closeTo((100 - pad) / (200 - 2 * pad), 0.02));
      expect(tapped!.dy, closeTo((100 - pad) / (200 - 2 * pad), 0.02));
    });

    testWidgets('an empty trace does not crash the painter', (tester) async {
      await tester.pumpWidget(host(OverlayRenderer(
        spec: course(),
        read: (_) => null,
        course: path(t: [], x: [], y: []),
      )));
      expect(tester.takeException(), isNull);
    });
  });

  group('Rotation widget', () {
    WidgetSpec rot([Map<String, dynamic>? o]) => WidgetSpec(
          id: 'r',
          type: 'Rotation Widget',
          params: {
            'signal_name': 'STEER',
            'image_path': '',
            'width': 100,
            'height': 100,
            'max_angle_left': -90,
            'max_angle_right': 90,
            ...?o,
          },
        );

    testWidgets('a missing image shows a placeholder instead of throwing',
        (tester) async {
      await tester
          .pumpWidget(host(OverlayRenderer(spec: rot(), read: (_) => 30.0)));
      expect(byGlyph(AppIcons.imageMissing), findsOneWidget);
    });

    testWidgets('the angle is clamped to the configured sweep', (tester) async {
      Future<double> angleFor(double value, {bool invert = false}) async {
        await tester.pumpWidget(host(OverlayRenderer(
            spec: rot({'invert_direction': invert}), read: (_) => value)));
        final t = tester.widget<Transform>(
            find.byKey(const ValueKey('rotation')));
        // Recover the rotation from the matrix, in degrees.
        final m = t.transform;
        return math.atan2(m.storage[1], m.storage[0]) * 180 / math.pi;
      }

      expect(await angleFor(45), closeTo(45, 0.01));
      expect(await angleFor(500), closeTo(90, 0.01)); // clamped right
      expect(await angleFor(-500), closeTo(-90, 0.01)); // clamped left
      expect(await angleFor(45, invert: true), closeTo(-45, 0.01));
    });

    testWidgets('no signal value leaves the image unrotated', (tester) async {
      await tester
          .pumpWidget(host(OverlayRenderer(spec: rot(), read: (_) => null)));
      final t = tester.widget<Transform>(
          find.byKey(const ValueKey('rotation')));
      expect(math.atan2(t.transform.storage[1], t.transform.storage[0]),
          closeTo(0, 1e-9));
    });
  });

  group('Zoom widget', () {
    final zoom = WidgetSpec(id: 'z', type: 'Zoom Widget', params: {
      'width': 240,
      'height': 180,
      'magnification': 2.0,
      'border_color': '#FFFFFF',
    });

    testWidgets('falls back to a plain panel without a magnifier',
        (tester) async {
      await tester
          .pumpWidget(host(OverlayRenderer(spec: zoom, read: (_) => null)));
      expect(tester.takeException(), isNull);
      // 240 outer, less the 2 px border on each side.
      expect(tester.getSize(find.byType(ClipRect).first).width, 236);
    });

    testWidgets('shows whatever the magnifier builds', (tester) async {
      await tester.pumpWidget(host(OverlayRenderer(
        spec: zoom,
        read: (_) => null,
        magnifier: (size) => const Text('magnified'),
      )));
      expect(find.text('magnified'), findsOneWidget);
    });
  });
}
