import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/main.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/screens/dash_screen.dart';
import 'package:trace_overlay/screens/sync_screen.dart';
import 'package:trace_overlay/theme.dart';
import 'package:trace_overlay/video.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Window sizes the app can actually be at. 800x600 is the enforced minimum
/// (`MainFlutterWindow.minSize`, matching the PyQt window), so the layout only
/// has to work from there up -- but it has to work at *every* shape from there
/// up, including ones nothing but a dragged window edge would produce.
///
/// A RenderFlex overflow throws in tests, which is what makes pumping at each
/// of these catch a pane that outgrows its parent.
const sizes = <String, Size>{
  'minimum 800x600': Size(800, 600),
  'laptop 1512x945': Size(1512, 945),
  'wide 2560x1080': Size(2560, 1080),
  'short and wide 1600x600': Size(1600, 600),
  'tall and narrow 800x1400': Size(800, 1400),
  'square 900x900': Size(900, 900),
};

AppState stateWith({int signalCount = 0, List<WidgetSpec> widgets = const []}) {
  final s = AppState();
  s.signals = [
    for (var i = 0; i < signalCount; i++)
      SignalInfo.fromJson({
        'name': 'Signal_$i',
        'unit': 'kph',
        'count': 3,
        'min': 0.0,
        'max': 100.0,
        't0': 0.0,
        't1': 10.0,
      })
  ];
  s.widgets.addAll(widgets);
  return s;
}

SignalCurve curve(String name) => SignalCurve(
      name,
      Float32List.fromList([0, 5, 10]),
      Float32List.fromList([0, 50, 100]),
    );

WidgetSpec textWidget(String id, {double rx = 0.1, double ry = 0.1}) =>
    WidgetSpec(
      id: id,
      type: 'Text Widget',
      params: {'signal_name': 'Signal_0', 'text': id, 'text_size': 12},
      rx: rx,
      ry: ry,
    );

Future<void> pumpAt(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: darkAppTheme, home: child));
  await tester.pump();
}

void main() {
  group('SyncScreen layout', () {
    for (final entry in sizes.entries) {
      testWidgets('fits at ${entry.key} with no file loaded', (tester) async {
        final s = stateWith();
        await pumpAt(tester, entry.value,
            SyncScreen(state: s, playback: VideoPlayback.detached(s)));
        expect(tester.takeException(), isNull);
      });

      testWidgets('fits at ${entry.key} with 486 signals loaded',
          (tester) async {
        // The real a real log has 486 channels; the first attempt laid
        // them out as chips in a Column and overflowed by 695 px.
        final s = stateWith(signalCount: 486);
        await pumpAt(tester, entry.value,
            SyncScreen(state: s, playback: VideoPlayback.detached(s)));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('fits with a signal plotted and a point selected',
        (tester) async {
      final s = stateWith(signalCount: 486);
      s.curves['Signal_0'] = curve('Signal_0');
      await pumpAt(tester, const Size(1200, 800),
          SyncScreen(state: s, playback: VideoPlayback.detached(s)));
      final chart = tester.state<SyncScreenState>(find.byType(SyncScreen));
      chart.selectedPoint = (t: 5.0, v: 50.0);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('DashScreen layout', () {
    for (final entry in sizes.entries) {
      testWidgets('fits at ${entry.key} with widgets placed', (tester) async {
        final s = stateWith(signalCount: 4, widgets: [
          textWidget('a', rx: 0, ry: 0),
          textWidget('b', rx: 1, ry: 1),
          textWidget('c', rx: .5, ry: .5),
        ]);
        await pumpAt(tester, entry.value,
            DashScreen(state: s, playback: VideoPlayback.detached(s)));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('fits in move mode', (tester) async {
      final s = stateWith(signalCount: 4, widgets: [textWidget('a')])
        ..moveMode = true;
      await pumpAt(tester, const Size(900, 600),
          DashScreen(state: s, playback: VideoPlayback.detached(s)));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Verschiebe-Modus'), findsOneWidget);
    });
  });

  group('MainWindow layout', () {
    for (final entry in sizes.entries) {
      testWidgets('fits at ${entry.key}', (tester) async {
        final s = stateWith(signalCount: 60, widgets: [textWidget('a')]);
        await pumpAt(
            tester,
            entry.value,
            MainWindow(state: s, playback: VideoPlayback.detached(s)));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('status bar reports screen, widget count and offset',
        (tester) async {
      final s = stateWith(widgets: [textWidget('a'), textWidget('b')])
        ..timestampOffset = -1.25;
      await pumpAt(tester, const Size(1200, 800),
          MainWindow(state: s, playback: VideoPlayback.detached(s)));
      expect(find.text('Sync'), findsWidgets);
      // One combined label, so this also pins the offset's sign and precision.
      expect(find.text('2 Widgets · Δ -1.250 s'), findsOneWidget);
    });
  });

  group('displayRect', () {
    VideoPlayback withVideo(Size v) =>
        VideoPlayback.detached(AppState())..videoSize = v;

    test('letterboxes a wide video in a square box', () {
      final r = withVideo(const Size(1920, 1080))
          .displayRect(const Size(800, 800));
      expect(r.width, 800);
      expect(r.height, closeTo(450, 0.01));
      expect(r.top, closeTo(175, 0.01)); // centred
      expect(r.left, 0);
    });

    test('pillarboxes a tall video in a wide box', () {
      final r =
          withVideo(const Size(1080, 1920)).displayRect(const Size(800, 400));
      expect(r.height, 400);
      expect(r.width, closeTo(225, 0.01));
      expect(r.left, closeTo(287.5, 0.01));
    });

    test('an exact aspect match fills the box with no bars', () {
      final r =
          withVideo(const Size(1920, 1080)).displayRect(const Size(960, 540));
      expect(r, const Rect.fromLTWH(0, 0, 960, 540));
    });

    test('falls back to the whole box before the first frame arrives', () {
      // videoSize is zero until decoding starts; dividing by it would produce
      // NaN positions for every overlay.
      final r = withVideo(Size.zero).displayRect(const Size(800, 600));
      expect(r, const Rect.fromLTWH(0, 0, 800, 600));
      expect(r.width.isNaN, isFalse);
    });

    test('an empty box does not produce NaN', () {
      final r = withVideo(const Size(1920, 1080)).displayRect(Size.zero);
      expect(r.width.isNaN, isFalse);
      expect(r.height.isNaN, isFalse);
    });
  });

  group('formatTime', () {
    test('shows minutes, seconds and centiseconds', () {
      expect(formatTime(const Duration(seconds: 65, milliseconds: 340)),
          '01:05.34');
    });
    test('adds hours only when there are hours', () {
      expect(formatTime(const Duration(hours: 2, minutes: 3, seconds: 4)),
          '2:03:04.00');
      expect(formatTime(Duration.zero), '00:00.00');
    });
  });

  group('VideoPlayback without a native player', () {
    test('seek and step move the clock and tell AppState', () async {
      final s = AppState();
      final p = VideoPlayback.detached(s);
      await p.seek(const Duration(seconds: 4));
      expect(s.videoTime, 4.0);
      await p.step(1); // 25 fps default
      expect(s.videoTime, closeTo(4.04, 1e-6));
      await p.step(-2);
      expect(s.videoTime, closeTo(3.96, 1e-6));
    });

    test('setRate records the rate for the status bar', () async {
      final s = AppState();
      await VideoPlayback.detached(s).setRate(1.5);
      expect(s.playbackRate, 1.5);
    });
  });
}
