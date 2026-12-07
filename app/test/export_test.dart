import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/export.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/overlays/painters.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show stateWith, textWidget;

/// `toImage` does real async work, which flutter_test's fake clock never lets
/// complete -- without runAsync the call simply never returns.
const short = Timeout(Duration(seconds: 30));

void main() {
  group('OffscreenRenderer', () {
    testWidgets('renders at the requested size regardless of the window',
        (tester) async {
      // The export runs at the video's resolution, which has nothing to do
      // with how big the window is.
      tester.view.physicalSize = const Size(400, 300);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final r = OffscreenRenderer(const Size(1920, 1080));
      addTearDown(r.dispose);
      final image = await tester.runAsync(
          () => r.toImage(const ColoredBox(color: Colors.red)));
      expect(image!.width, 1920);
      expect(image.height, 1080);
      image.dispose();
    }, timeout: short);

    testWidgets('rgba returns exactly four bytes per pixel', (tester) async {
      final r = OffscreenRenderer(const Size(64, 32));
      addTearDown(r.dispose);
      final bytes = await tester
          .runAsync(() => r.rgba(const ColoredBox(color: Colors.blue)));
      expect(bytes!.length, 64 * 32 * 4);
    }, timeout: short);

    testWidgets('produces RGBA in that channel order', (tester) async {
      // FFmpeg is told -pixel_format rgba; a swapped order silently tints the
      // whole export.
      final r = OffscreenRenderer(const Size(4, 4));
      addTearDown(r.dispose);
      final bytes = await tester
          .runAsync(() => r.rgba(const ColoredBox(color: Color(0xFFFF0000))));
      expect(bytes![0], 255, reason: 'R');
      expect(bytes[1], 0, reason: 'G');
      expect(bytes[2], 0, reason: 'B');
      expect(bytes[3], 255, reason: 'A');
    }, timeout: short);

    testWidgets('an empty overlay layer is fully transparent', (tester) async {
      // FFmpeg composites this over the video: an opaque background would
      // black the picture out entirely.
      final state = stateWith();
      final r = OffscreenRenderer(const Size(32, 32));
      addTearDown(r.dispose);
      final bytes = await tester.runAsync(() => r.rgba(
          OverlayLayer(state: state, size: const Size(32, 32), dataTime: 0)));
      expect(bytes!.every((b) => b == 0), isTrue,
          reason: 'overlay layer must start transparent');
    }, timeout: short);

    testWidgets('a placed widget actually marks the layer', (tester) async {
      // The transparency check above passes just as well if nothing renders.
      final state = stateWith(signalCount: 1, widgets: [
        textWidget('a', rx: 0, ry: 0),
      ]);
      final r = OffscreenRenderer(const Size(200, 100));
      addTearDown(r.dispose);
      final bytes = await tester.runAsync(() => r.rgba(
          OverlayLayer(state: state, size: const Size(200, 100), dataTime: 0)));
      expect(bytes!.any((b) => b != 0), isTrue,
          reason: 'the overlay drew nothing');
    }, timeout: short);

    testWidgets('can be reused for many frames', (tester) async {
      final r = OffscreenRenderer(const Size(48, 48));
      addTearDown(r.dispose);
      await tester.runAsync(() async {
        for (var i = 0; i < 5; i++) {
          final bytes = await r.rgba(ColoredBox(color: Color(0xFF000000 + i)));
          expect(bytes.length, 48 * 48 * 4);
        }
      });
    }, timeout: short);
  });

  group('OverlayLayer', () {
    testWidgets('places widgets relative to the export size, not the window',
        (tester) async {
      final state = stateWith(
          signalCount: 2, widgets: [textWidget('a', rx: .5, ry: .25)]);
      await tester.pumpWidget(MaterialApp(home: exportFrame(state)));
      // The renderer's own box, not the Text inside it: the chip adds padding.
      final pos = tester.getTopLeft(find.byType(OverlayRenderer));
      expect(pos.dx, closeTo(960, 1));
      expect(pos.dy, closeTo(270, 1));
    });

    testWidgets('scales widgets up from the preview they were arranged on',
        (tester) async {
      final state = stateWith(
          signalCount: 2, widgets: [textWidget('a', rx: .5, ry: .25)]);
      final r = find.byType(OverlayRenderer);
      double width() => tester.getTopRight(r).dx - tester.getTopLeft(r).dx;

      await tester.pumpWidget(MaterialApp(home: exportFrame(state)));
      final unscaled = width();
      // A 960 px wide dash exporting at 1920: every widget twice as big.
      state.previewSize = const Size(960, 540);
      await tester.pumpWidget(MaterialApp(home: exportFrame(state)));
      expect(width(), closeTo(unscaled * 2, 1));
      expect(tester.getTopLeft(r).dx, closeTo(960, 1));
    });

    testWidgets('reads signal values at the exported time, not the player time',
        (tester) async {
      // The export walks its own timeline; using the player's clock would
      // stamp every frame with whatever the UI happened to be showing.
      final state = stateWith(signalCount: 1, widgets: [textWidget('a')])
        ..videoTime = 999;
      state.curves['Signal_0'] = SignalCurve(
        'Signal_0',
        Float32List.fromList([0, 10, 20]),
        Float32List.fromList([0, 100, 200]),
      );
      await tester.pumpWidget(MaterialApp(
        home: OverlayLayer(
            state: state, size: const Size(320, 240), dataTime: 5),
      ));
      // valueAt(5) on that ramp is 50; value() would have used videoTime=999.
      expect(find.textContaining('50.0'), findsOneWidget);
    });
  });

  group('AppState.valueAt', () {
    test('samples an arbitrary point on the data clock', () {
      final s = stateWith(signalCount: 1)..videoTime = 0;
      s.curves['Signal_0'] = SignalCurve('Signal_0',
          Float32List.fromList([0, 10]), Float32List.fromList([0, 100]));
      expect(s.valueAt('Signal_0', 2.5), closeTo(25, 1e-6));
      expect(s.valueAt('Signal_0', 99), 100); // clamped
      expect(s.valueAt('missing', 1), isNull);
      expect(s.valueAt('', 1), isNull);
    });
  });

  group('ExportProgress', () {
    test('fraction runs from zero to one and clamps', () {
      expect(ExportProgress(0, 100, Duration.zero).fraction, 0);
      expect(ExportProgress(50, 100, Duration.zero).fraction, .5);
      expect(ExportProgress(150, 100, Duration.zero).fraction, 1);
    });

    test('a zero-length export does not divide by zero', () {
      expect(ExportProgress(0, 0, Duration.zero).fraction, 0);
    });

    test('no estimate until there is enough to estimate from', () {
      expect(
          ExportProgress(1, 100, const Duration(seconds: 1)).remaining, isNull);
    });

    test('estimates the remaining time from the rate so far', () {
      // 10 frames in 1 s, 90 to go -> about 9 s.
      final p = ExportProgress(10, 100, const Duration(seconds: 1));
      expect(p.remaining!.inMilliseconds, closeTo(9000, 50));
    });
  });
}

/// A 1920x1080 export layer, free of the 800x600 test window's constraints.
Widget exportFrame(AppState state) => OverflowBox(
      alignment: Alignment.topLeft,
      maxWidth: double.infinity,
      maxHeight: double.infinity,
      child: OverlayLayer(
          state: state, size: const Size(1920, 1080), dataTime: 0),
    );
