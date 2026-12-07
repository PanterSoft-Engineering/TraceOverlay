import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/app_icons.dart';
import 'package:trace_overlay/main.dart';
import 'package:trace_overlay/menus.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/screens/dash_screen.dart';
import 'package:trace_overlay/screens/sync_screen.dart';
import 'package:trace_overlay/theme.dart';
import 'package:trace_overlay/video.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_icons_test.dart' show byGlyph;

import 'screens_test.dart' show stateWith, textWidget, pumpAt;

/// Samples at 0, 5 and 10 s. Snapping must land on one of these, never between.
SignalCurve threePoint(String name) => SignalCurve(
      name,
      Float32List.fromList([0, 5, 10]),
      Float32List.fromList([0, 50, 100]),
    );

Future<SyncScreenState> pumpSync(WidgetTester tester,
    {String? plotted, Size size = const Size(1280, 800)}) async {
  final s = stateWith(signalCount: 3);
  if (plotted != null) s.curves[plotted] = threePoint(plotted);
  await pumpAt(tester, size,
      SyncScreen(state: s, playback: VideoPlayback.detached(s)));
  final chart = tester.state<SyncScreenState>(find.byType(SyncScreen));
  if (plotted != null) {
    await chart.selectSignal(plotted);
    await tester.pump();
  }
  return chart;
}

/// Drags a widget with a real pointer sequence.
///
/// `tester.drag` compensates for the gesture slop only when nothing else could
/// claim the pointer; with the video's click-to-play detector overhead it
/// silently delivers 20 px less than asked, which is a harness artefact rather
/// than app behaviour. Several small moves is what a mouse actually sends.
Future<void> dragBy(WidgetTester tester, Key key, Offset total,
    {int steps = 10}) async {
  final gesture = await tester.startGesture(tester.getCenter(find.byKey(key)));
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(total / steps.toDouble());
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();
}

void main() {
  group('Sync workflow (SyncScreen.sync_timestamps)', () {
    testWidgets('Sync is disabled until a data point is selected',
        (tester) async {
      // The PyQt build reads ChartWidget.get_current_data_timestamp(), which
      // is None until the user clicks the chart; syncing before that would
      // subtract from nothing.
      await pumpSync(tester);
      final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Sync'));
      expect(button.onPressed, isNull);
    });

    testWidgets('Sync becomes available once a point is selected',
        (tester) async {
      await pumpSync(tester, plotted: 'Signal_0');
      await tester.tapAt(tester.getCenter(find.byType(CustomPaint).last));
      await tester.pump();
      final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Sync'));
      expect(button.onPressed, isNotNull);
    });

    testWidgets('offset is data minus video, as in sync_timestamps',
        (tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      chart.state.videoTime = 2.0;
      chart.selectedPoint = (t: 5.0, v: 50.0);
      chart.sync();
      expect(chart.state.timestampOffset, 3.0);
    });

    testWidgets('a negative offset is kept, not clamped', (tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      chart.state.videoTime = 8.0;
      chart.selectedPoint = (t: 5.0, v: 50.0);
      chart.sync();
      expect(chart.state.timestampOffset, -3.0);
    });

    testWidgets('sync with nothing selected changes nothing', (tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      chart.state.timestampOffset = 1.5;
      chart.sync();
      expect(chart.state.timestampOffset, 1.5);
    });

    testWidgets('clicking the chart snaps to a recorded sample', (tester) async {
      // find_closest_point returns an actual data point; an interpolated
      // timestamp would pin the offset to a time not present in the file.
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      final plot = find.byType(CustomPaint).last;
      await tester.tapAt(tester.getCenter(plot));
      await tester.pump();
      expect(chart.selectedPoint, isNotNull);
      expect([0.0, 5.0, 10.0], contains(chart.selectedPoint!.t));
    });

    testWidgets('clicking near the left edge selects the first sample',
        (tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      final box = tester.getRect(find.byType(CustomPaint).last);
      await tester.tapAt(Offset(box.left + 2, box.center.dy));
      await tester.pump();
      expect(chart.selectedPoint!.t, 0.0);
      expect(chart.selectedPoint!.v, 0.0);
    });

    testWidgets('the selected value comes from the sample, not the cursor',
        (tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      final box = tester.getRect(find.byType(CustomPaint).last);
      await tester.tapAt(Offset(box.right - 2, box.center.dy));
      await tester.pump();
      expect(chart.selectedPoint!.t, 10.0);
      expect(chart.selectedPoint!.v, 100.0);
    });

    testWidgets('loading a different MF4 drops the stale selection',
        (tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      // A new file with entirely different channel names.
      chart.state.signals = [
        SignalInfo.fromJson({
          'name': 'Other', 'unit': '', 'count': 2,
          'min': 0.0, 'max': 1.0, 't0': 0.0, 't1': 1.0,
        })
      ];
      await tester.pumpWidget(MaterialApp(
        theme: darkAppTheme,
        home: SyncScreen(
            state: chart.state, playback: VideoPlayback.detached(chart.state)),
      ));
      await tester.pump();
      expect(chart.selectedPoint, isNull);
    });
  });

  group('Sync chart zoom and pan', () {
    Future<SyncScreenState> chartWith(WidgetTester tester) async {
      final chart = await pumpSync(tester, plotted: 'Signal_0');
      // Signal_0 runs 0..10 s.
      return chart;
    }

    testWidgets('starts showing the whole curve', (tester) async {
      final chart = await chartWith(tester);
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, 0);
      expect(t1, 10);
    });

    testWidgets('zooming in narrows the window around the anchor',
        (tester) async {
      // The PyQt build gets this free from pyqtgraph's ViewBox; without it
      // there is no way to look at a detail of a long run.
      final chart = await chartWith(tester);
      chart.zoom(0.5, 0.5);
      await tester.pump();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t1 - t0, closeTo(5, 1e-6));
      expect((t0 + t1) / 2, closeTo(5, 1e-6), reason: 'anchored at the middle');
    });

    testWidgets('the anchor is where the pointer is', (tester) async {
      final chart = await chartWith(tester);
      chart.zoom(0.5, 0.0);
      await tester.pump();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, 0);
      expect(t1, closeTo(5, 1e-6));
    });

    testWidgets('zooming back out returns to the full curve', (tester) async {
      final chart = await chartWith(tester);
      chart.zoom(0.5, 0.5);
      await tester.pump();
      chart.zoom(4, 0.5);
      await tester.pump();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, 0);
      expect(t1, 10);
    });

    testWidgets('the window never leaves the recorded range', (tester) async {
      final chart = await chartWith(tester);
      chart.zoom(0.25, 0.0);
      await tester.pump();
      chart.pan(-5);
      await tester.pump();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, greaterThanOrEqualTo(0.0));
      expect(t1, lessThanOrEqualTo(10.0));
      expect(t1, greaterThan(t0));
    });

    testWidgets('panning at full zoom does nothing', (tester) async {
      final chart = await chartWith(tester);
      chart.pan(0.5);
      await tester.pump();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, 0);
      expect(t1, 10);
    });

    testWidgets('a mouse wheel zooms', (tester) async {
      // The plumbing, not just the method: nothing tested that a real scroll
      // event ever reached zoom().
      final chart = await chartWith(tester);
      final centre = tester.getCenter(find.byType(CustomPaint).last);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(centre));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -120)));
      await tester.pumpAndSettle();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t1 - t0, lessThan(10));
    });

    testWidgets('a trackpad pinch zooms', (tester) async {
      // macOS sends trackpad gestures as pan/zoom events, not scroll events,
      // so a laptop had no way to zoom at all.
      final chart = await chartWith(tester);
      final centre = tester.getCenter(find.byType(CustomPaint).last);
      final pointer = TestPointer(1, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pointer.panZoomStart(centre));
      await tester.sendEventToBinding(pointer.panZoomUpdate(centre, scale: 2));
      await tester.pumpAndSettle();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t1 - t0, lessThan(10), reason: 'pinch did not zoom in');
    });

    testWidgets('a trackpad two-finger swipe pans exactly once', (tester) async {
      // Flutter feeds trackpad pan to the drag recogniser too; handling it in
      // the Listener as well panned at double speed.
      final chart = await chartWith(tester);
      chart.zoom(0.25, 0.5);
      await tester.pump();
      final before = chart.view(chart.curve!);
      final centre = tester.getCenter(find.byType(CustomPaint).last);
      final pointer = TestPointer(1, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pointer.panZoomStart(centre));
      await tester.sendEventToBinding(
          pointer.panZoomUpdate(centre, pan: const Offset(-200, 0)));
      await tester.pumpAndSettle();
      final width = before.$2 - before.$1;
      final moved = chart.view(chart.curve!).$1 - before.$1;
      final plotWidth =
          tester.getSize(find.byType(CustomPaint).last).width;
      expect(moved, closeTo(width * 200 / plotWidth, 1e-6));
    });

    testWidgets('a vertical trackpad swipe zooms', (tester) async {
      // The gesture a two-finger scroll makes on a laptop, which arrives as a
      // pan/zoom event rather than a scroll.
      final chart = await chartWith(tester);
      final centre = tester.getCenter(find.byType(CustomPaint).last);
      final pointer = TestPointer(1, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pointer.panZoomStart(centre));
      for (var i = 1; i <= 6; i++) {
        await tester.sendEventToBinding(
            pointer.panZoomUpdate(centre, pan: Offset(0, -20.0 * i)));
      }
      await tester.pumpAndSettle();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t1 - t0, lessThan(10), reason: 'swiping up did not zoom in');
    });

    testWidgets('the toolbar can zoom without a pointer device',
        (tester) async {
      final chart = await chartWith(tester);
      await tester.tap(byGlyph(AppIcons.zoomIn));
      await tester.pumpAndSettle();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t1 - t0, closeTo(5, 1e-6));
      await tester.tap(byGlyph(AppIcons.zoomOut));
      await tester.pumpAndSettle();
      expect(chart.view(chart.curve!).$2 - chart.view(chart.curve!).$1, 10);
    });

    testWidgets('reset is offered only once zoomed', (tester) async {
      final chart = await chartWith(tester);
      IconButton resetButton() => tester.widget<IconButton>(
          find.ancestor(
              of: byGlyph(AppIcons.fit),
              matching: find.byType(IconButton)));
      expect(resetButton().onPressed, isNull);
      chart.zoom(0.5, 0.5);
      await tester.pumpAndSettle();
      expect(resetButton().onPressed, isNotNull);
      await tester.tap(byGlyph(AppIcons.fit));
      await tester.pumpAndSettle();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, 0);
      expect(t1, 10);
    });

    testWidgets('picking maps into the zoomed window', (tester) async {
      // Selecting against the full range while zoomed puts the cursor
      // somewhere else entirely.
      final chart = await chartWith(tester);
      chart.zoom(0.5, 1.0); // show 5..10
      await tester.pump();
      final box = tester.getRect(find.byType(CustomPaint).last);
      await tester.tapAt(Offset(box.left + 2, box.center.dy));
      await tester.pump();
      expect(chart.selectedPoint!.t, 5.0);
    });

    testWidgets('changing signal resets the window', (tester) async {
      final chart = await chartWith(tester);
      chart.state.curves['Signal_1'] = threePoint('Signal_1');
      chart.zoom(0.5, 0.5);
      await tester.pump();
      await chart.selectSignal('Signal_1');
      await tester.pump();
      final (t0, t1) = chart.view(chart.curve!);
      expect(t0, 0);
      expect(t1, 10);
    });
  });

  group('Dash overlay placement (relative to the displayed video)', () {
    Future<AppState> pumpDash(WidgetTester tester,
        {required Size window,
        required Size video,
        required List<WidgetSpec> widgets,
        bool moveMode = false}) async {
      final s = stateWith(signalCount: 2, widgets: widgets)
        ..moveMode = moveMode;
      final p = VideoPlayback.detached(s)..videoSize = video;
      await pumpAt(tester, window, DashScreen(state: s, playback: p));
      return s;
    }

    testWidgets('a widget at 0,0 sits at the top-left of the video, not the '
        'window', (tester) async {
      // 16:9 video in a square-ish area letterboxes, so the video's top-left is
      // below the window's. Anchoring to the window would float overlays off
      // the picture -- the bug the relative-position contract exists to avoid.
      await pumpDash(tester,
          window: const Size(800, 800),
          video: const Size(1920, 1080),
          widgets: [textWidget('a', rx: 0, ry: 0)]);
      final pos = tester.getTopLeft(find.byKey(const ValueKey('a')));
      expect(pos.dx, closeTo(0, 0.5));
      expect(pos.dy, greaterThan(50)); // pushed down by the letterbox bar
    });

    testWidgets('a pillarboxed video offsets overlays horizontally too',
        (tester) async {
      // A portrait video in a landscape window leaves bars on the left and
      // right; an overlay at rx=0 belongs at the picture's left edge, not the
      // window's. Landscape video only ever bars top and bottom, so a
      // letterbox-only test cannot tell the two anchorings apart.
      const window = Size(900, 600);
      const video = Size(1080, 1920);
      final s = await pumpDash(tester,
          window: window,
          video: video,
          widgets: [textWidget('a', rx: 0, ry: 0)]);
      final rect = (VideoPlayback.detached(s)..videoSize = video)
          .displayRect(Size(window.width, window.height - 44));
      expect(rect.left, greaterThan(100), reason: 'expected pillarboxing');
      final pos = tester.getTopLeft(find.byKey(const ValueKey('a')));
      expect(pos.dx, closeTo(rect.left, 0.5));
    });

    testWidgets('a widget at 0.5,0.5 sits at the centre of the video',
        (tester) async {
      await pumpDash(tester,
          window: const Size(960, 700),
          video: const Size(1920, 1080),
          widgets: [textWidget('c', rx: .5, ry: .5)]);
      final pos = tester.getTopLeft(find.byKey(const ValueKey('c')));
      expect(pos.dx, closeTo(480, 1));
    });

    testWidgets('the same layout lands proportionally at another window size',
        (tester) async {
      // A saved .cfg must place widgets the same way on a different display.
      Future<double> centreFractionAt(Size window) async {
        final s = await pumpDash(tester,
            window: window,
            video: const Size(1920, 1080),
            widgets: [textWidget('c', rx: .25, ry: .25)]);
        final p = VideoPlayback.detached(s)..videoSize = const Size(1920, 1080);
        final rect = p.displayRect(Size(window.width, window.height - 44));
        final pos = tester.getTopLeft(find.byKey(const ValueKey('c')));
        return (pos.dx - rect.left) / rect.width;
      }

      expect(await centreFractionAt(const Size(1200, 800)), closeTo(.25, .01));
      expect(await centreFractionAt(const Size(700, 900)), closeTo(.25, .01));
    });

    testWidgets('overlays ignore pointers outside move mode', (tester) async {
      await pumpDash(tester,
          window: const Size(900, 600),
          video: const Size(1920, 1080),
          widgets: [textWidget('a')]);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('a')),
              matching: find.byType(IgnorePointer)),
          findsOneWidget);
    });

    testWidgets('move mode makes overlays draggable and drag updates the '
        'relative position', (tester) async {
      final s = await pumpDash(tester,
          window: const Size(1000, 700),
          video: const Size(1920, 1080),
          widgets: [textWidget('a', rx: .2, ry: .2)],
          moveMode: true);
      final rect = (VideoPlayback.detached(s)
            ..videoSize = const Size(1920, 1080))
          .displayRect(const Size(1000, 700 - 44));
      await dragBy(tester, const ValueKey('a'), const Offset(100, 0));
      expect(s.widgets.single.rx, closeTo(.2 + 100 / rect.width, .01));
      expect(s.widgets.single.ry, closeTo(.2, .001));
    });

    testWidgets('a dragged widget snaps to a nearby widget edge but still '
        'places freely further away', (tester) async {
      final s = await pumpDash(tester,
          window: const Size(1000, 700),
          video: const Size(1920, 1080),
          widgets: [textWidget('a', rx: .1, ry: .1), textWidget('b', rx: .5, ry: .8)],
          moveMode: true);
      final width = (VideoPlayback.detached(s)
            ..videoSize = const Size(1920, 1080))
          .displayRect(const Size(1000, 700 - 44))
          .width;
      final a = s.widgets.first, b = s.widgets.last;

      // 5 px short of a's left edge: pulled onto it.
      await dragBy(tester, const ValueKey('b'), Offset((a.rx - b.rx) * width + 5, 0));
      expect(b.rx, closeTo(a.rx, 1e-9));
      expect(b.ry, closeTo(.8, .001));

      // The app rebuilds on notifyListeners; this harness does not.
      tester.element(find.byType(DashScreen)).markNeedsBuild();
      await tester.pump();

      // 30 px is out of range: lands exactly where it was dropped.
      await dragBy(tester, const ValueKey('b'), const Offset(30, 0));
      expect(b.rx, closeTo(a.rx + 30 / width, .001));
    });

    testWidgets('a widget dragged past the edge is clamped, not lost',
        (tester) async {
      final s = await pumpDash(tester,
          window: const Size(1000, 700),
          video: const Size(1920, 1080),
          widgets: [textWidget('a', rx: .9, ry: .9)],
          moveMode: true);
      await dragBy(tester, const ValueKey('a'), const Offset(5000, 5000));
      expect(s.widgets.single.rx, 1.0);
      expect(s.widgets.single.ry, 1.0);
    });
  });

  group('Menus mirror the PyQt menu bar', () {
    testWidgets('the PyQt menus and their entries are present, plus Hilfe', (tester) async {
      final s = stateWith(signalCount: 2);
      await pumpAt(tester, const Size(1400, 900),
          MainWindow(state: s, playback: VideoPlayback.detached(s)));
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));

      expect(menus.menus.keys.toList(), [
        'Datei', 'Bearbeiten', 'Ansicht', 'Widgets', 'Wiedergabe', 'Hilfe',
      ]);
      String labels(String menu) =>
          menus.menus[menu]!.map((a) => a.label).join('|');

      expect(labels('Datei'), contains('Video laden'));
      expect(labels('Datei'), contains('MF4-Daten laden'));
      expect(labels('Datei'), contains('Konfiguration speichern'));
      expect(labels('Datei'), contains('Konfiguration laden'));
      expect(labels('Datei'), contains('Video mit Overlay exportieren'));
      expect(labels('Datei'), contains('Screenshot exportieren'));
      expect(labels('Bearbeiten'), contains('Export-Einstellungen'));
      expect(labels('Bearbeiten'), contains('Einstellungen'));
      expect(
          menus.menus['Bearbeiten']!.first.run, isNotNull,
          reason: 'preferences must be reachable');
      expect(labels('Ansicht'), contains('Sync Screen'));
      expect(labels('Ansicht'), contains('Dash Screen'));
      // The full PyQt Widgets menu, in order.
      expect(
          menus.menus['Widgets']!
              .map((a) => a.label)
              .where((l) => l.isNotEmpty)
              .toList(),
          [
            'Widget hinzufügen',
            'Preset laden',
            'Widgets verwalten',
            'Widgets verschieben',
            'Alle Widgets entfernen',
            'Widget-Konfiguration exportieren',
            'Widget-Konfiguration importieren',
            'Widgets aus Konfiguration übernehmen',
          ]);
      // The PyQt playback menu offers exactly these eight speeds.
      for (final pct in [25, 50, 75, 100, 125, 150, 175, 200]) {
        expect(labels('Wiedergabe'), contains('$pct %'));
      }
    });

    testWidgets('the current playback speed is ticked', (tester) async {
      final s = stateWith()..playbackRate = 1.5;
      await pumpAt(tester, const Size(1400, 900),
          MainWindow(state: s, playback: VideoPlayback.detached(s)));
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      final ticked = menus.menus['Wiedergabe']!
          .where((a) => a.label.contains('✓'))
          .map((a) => a.label.split(' ').first);
      expect(ticked, ['150']);
    });

    testWidgets('MF4 loading is disabled until the backend is up',
        (tester) async {
      final s = stateWith(); // no bridge
      await pumpAt(tester, const Size(1400, 900),
          MainWindow(state: s, playback: VideoPlayback.detached(s)));
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      final mf4 = menus.menus['Datei']!
          .firstWhere((a) => a.label == 'MF4-Daten laden');
      expect(mf4.run, isNull);
    });
  });

  group('Screen switching', () {
    testWidgets('Ansicht switches between Sync and Dash', (tester) async {
      final s = stateWith(signalCount: 2, widgets: [textWidget('a')]);
      await pumpAt(tester, const Size(1400, 900),
          MainWindow(state: s, playback: VideoPlayback.detached(s)));
      expect(find.text('Sync'), findsWidgets); // status pill starts on Sync

      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      menus.menus['Ansicht']!.firstWhere((a) => a.label == 'Dash Screen').run!();
      await tester.pump();
      expect(find.text('Dash'), findsOneWidget);
    });

    testWidgets('move mode is reflected in the status bar', (tester) async {
      final s = stateWith(widgets: [textWidget('a')]);
      await pumpAt(tester, const Size(1400, 900),
          MainWindow(state: s, playback: VideoPlayback.detached(s)));
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      menus.menus['Widgets']!
          .firstWhere((a) => a.label == 'Widgets verschieben')
          .run!();
      await tester.pump();
      expect(find.text('Verschiebe-Modus'), findsOneWidget);
    });
  });
}
