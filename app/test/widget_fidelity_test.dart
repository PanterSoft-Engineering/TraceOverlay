import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/l10n.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/overlays/painters.dart';
import 'package:trace_overlay/screens/sync_screen.dart' as sync;
import 'package:trace_overlay/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String f32(List<double> v) =>
    base64Encode(Float32List.fromList(v).buffer.asUint8List());

/// Paints one widget and reports which pixels it touched.
Future<_Shot> shoot( // ignore: library_private_types_in_public_api
    CustomPainter painter, Size size,
    {Size canvas = const Size(600, 400)}) async {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  final image =
      await recorder.endRecording().toImage(canvas.width.toInt(), canvas.height.toInt());
  final bytes = await image.toByteData();
  image.dispose();
  return _Shot(bytes!.buffer.asUint8List(), canvas.width.toInt());
}

class _Shot {
  _Shot(this.pixels, this.width);
  final Uint8List pixels;
  final int width;

  int alphaAt(int x, int y) => pixels[(y * width + x) * 4 + 3];

  /// The whole pixel, for comparing two shots outright.
  int rgbaAt(int x, int y) {
    final o = (y * width + x) * 4;
    return (pixels[o] << 24) | (pixels[o + 1] << 16) | (pixels[o + 2] << 8) |
        pixels[o + 3];
  }
  bool opaqueAt(int x, int y) => alphaAt(x, y) > 8;

  /// Rightmost column with anything drawn in it, between two rows.
  ///
  /// Bounded to the bar band on purpose: the value labels are centred under
  /// their bars and may overhang, exactly as they do in Qt, so including them
  /// would measure the text and not the geometry.
  int rightEdgeBetween(int topRow, int bottomRow) {
    for (var x = width - 1; x >= 0; x--) {
      for (var y = topRow; y < bottomRow; y++) {
        if (opaqueAt(x, y)) return x;
      }
    }
    return -1;
  }

  /// True where the green trace was drawn, as opposed to the chart's own
  /// background.
  bool isTrace(int x, int y) => isGreen(x, y);

  bool isGreen(int x, int y) {
    final o = (y * width + x) * 4;
    return pixels[o + 1] > 120 && pixels[o] < 120 && pixels[o + 2] < 120;
  }

  /// Light ink -- ticks, rings and text -- against the dark widget grounds.
  /// "Is this pixel drawn" is useless on widgets that fill their own
  /// background, which most of them do.
  bool isLight(int x, int y) {
    final o = (y * width + x) * 4;
    return pixels[o] > 150 && pixels[o + 1] > 150 && pixels[o + 2] > 150;
  }

  int lightIn(int x0, int x1, int y0, int y1) {
    var n = 0;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if (isLight(x, y)) n++;
      }
    }
    return n;
  }

  bool isRed(int x, int y) {
    final o = (y * width + x) * 4;
    return pixels[o] > 120 && pixels[o + 1] < 120 && pixels[o + 2] < 120;
  }

  int get distinctColors {
    final seen = <int>{};
    for (var i = 0; i < pixels.length; i += 4) {
      if (pixels[i + 3] > 8) {
        seen.add(pixels[i] << 16 | pixels[i + 1] << 8 | pixels[i + 2]);
      }
    }
    return seen.length;
  }
}

WidgetSpec dual({String third = 'S3'}) => WidgetSpec(
      id: 'd',
      type: 'Dual Bar Widget',
      params: {
        'signal1_name': 'S1',
        'signal2_name': 'S2',
        'signal3_name': third,
        'bar_width': 50,
        'bar_height': 100,
        'spacing': 8,
        'green_min_val': 0,
        'green_max_val': 100,
        'red_min_val': 0,
        'red_max_val': 100,
        'secondary_red_min_val': 0,
        'secondary_red_max_val': 100,
      },
    );

String noUnit(String _) => '';

void main() {
  group('Dual bar geometry matches set_bar_positions', () {
    test('is two bar widths wide, not three', () async {
      // Bars 2 and 3 share the second slot at half width each; treating the
      // third as a slot of its own made the widget 50% too wide.
      final shot = await shoot(
          DualBarPainter(dual(), 100, 100, 100, noUnit), const Size(108, 100));
      expect(shot.rightEdgeBetween(0, 100), closeTo(50 + 8 + 50, 1));
    });

    test('the third bar sits flush against the second', () async {
      final shot = await shoot(
          DualBarPainter(dual(), 0, 100, 100, noUnit), const Size(108, 100));
      // Bar 2 spans 58..83, bar 3 spans 83..108: no gap between them.
      expect(shot.opaqueAt(70, 50), isTrue, reason: 'bar 2');
      expect(shot.opaqueAt(95, 50), isTrue, reason: 'bar 3');
      expect(shot.opaqueAt(54, 50), isFalse, reason: 'gap after bar 1');
    });

    test('bars fill from the bottom in proportion to their value', () async {
      final shot = await shoot(
          DualBarPainter(dual(), 25, 0, 0, noUnit), const Size(108, 100));
      // 25% of 100 px fills the bottom quarter only.
      expect(shot.opaqueAt(25, 90), isTrue);
      final low = shot.pixels[((90 * 600) + 25) * 4 + 1]; // green channel
      final high = shot.pixels[((10 * 600) + 25) * 4 + 1];
      expect(low, greaterThan(high));
    });

    test('an unset third signal draws a track but no value', () async {
      final withThird = await shoot(
          DualBarPainter(dual(), 50, 50, 50, noUnit), const Size(108, 100));
      final without = await shoot(
          DualBarPainter(dual(third: ''), 50, 50, null, noUnit),
          const Size(108, 100));
      expect(without.rightEdgeBetween(0, 100), closeTo(108, 1),
          reason: 'track still drawn');
      // The track is there but nothing fills it and no value is printed.
      expect(without.opaqueAt(95, 50), isTrue);
      expect(without.pixels, isNot(equals(withThird.pixels)));
    });

    test('a standalone bar keeps the unit, a crowded one drops it', () async {
      // SimpleBarComponent passes label_width=None for a lone bar -- it has the
      // whole overlay to spill into -- but the dual bar passes each bar's slot,
      // so side-by-side labels cannot overlap into mush.
      int ink(_Shot s) {
        var n = 0;
        for (var y = 101; y < 400; y++) {
          for (var x = 0; x < 600; x++) {
            if (s.opaqueAt(x, y)) n++;
          }
        }
        return n;
      }

      final single = WidgetSpec(id: 's', type: 'Single Bar Widget', params: {
        'signal_name': 'S1',
        'bar_width': 50,
        'bar_height': 100,
        'min_value': 0,
        'max_value': 100,
        'color': '#00FF00',
      });
      final bare =
          await shoot(SingleBarPainter(single, 50, noUnit), const Size(50, 100));
      final united = await shoot(
          SingleBarPainter(single, 50, (_) => 'bar'), const Size(50, 100));
      expect(ink(bare), greaterThan(0), reason: 'no value printed');
      expect(ink(united), greaterThan(ink(bare)),
          reason: 'a lone bar must show its unit');

      final crowded = await shoot(
          DualBarPainter(dual(), 50, 50, 50, (_) => 'bar'), const Size(108, 100));
      final crowdedBare = await shoot(
          DualBarPainter(dual(), 50, 50, 50, noUnit), const Size(108, 100));
      expect(ink(crowded), ink(crowdedBare),
          reason: 'a unit that does not fit its slot is dropped');
    });
  });

  group('Gauge draws a scale', () {
    WidgetSpec gauge([Map<String, dynamic>? o]) => WidgetSpec(
          id: 'g',
          type: 'Gauge Widget',
          params: {
            'signal_name': 'V',
            'label': 'Speed',
            'unit': '',
            'size': 200,
            'min_value': 0,
            'max_value': 200,
            'tick_count': 10,
            'decimals': 0,
            'show_label': true,
            'arc_color': '#00AAFF',
            'needle_color': '#FF3333',
            'text_color': '#FFFFFF',
            'bg_color': '#1A1A1A',
            'style': 'Three-quarter',
            ...?o,
          },
        );

    test('ticks and their numbers are drawn', () async {
      // The first port drew an arc and a needle but no scale at all.
      final withTicks =
          await shoot(GaugePainter(gauge(), 100, ''), const Size(200, 200));
      final noTicks = await shoot(
          GaugePainter(gauge({'tick_count': 1}), 100, ''), const Size(200, 200));
      expect(withTicks.distinctColors, greaterThan(noTicks.distinctColors));
    });

    test('more ticks means more marks', () async {
      // Counting opaque pixels is useless here: the gauge paints a filled
      // background disc, so the lit area is the same either way. Count how
      // many pixels near the rim are close to white instead -- that is ink
      // from ticks and their numbers.
      int rimInk(_Shot s) {
        var n = 0;
        for (var y = 0; y < 200; y++) {
          for (var x = 0; x < 200; x++) {
            final o = (y * s.width + x) * 4;
            if (s.pixels[o] > 200 && s.pixels[o + 1] > 200 && s.pixels[o + 2] > 200) {
              n++;
            }
          }
        }
        return n;
      }

      final few = await shoot(
          GaugePainter(gauge({'tick_count': 2}), 50, ''), const Size(200, 200));
      final many = await shoot(
          GaugePainter(gauge({'tick_count': 20}), 50, ''), const Size(200, 200));
      expect(rimInk(many), greaterThan(rimInk(few)));
      expect(rimInk(few), greaterThan(0), reason: 'no ticks drawn at all');
    });

    test('the major ticks are labelled with their values', () async {
      // Two gauges differing only in max_value: same ticks, same needle (both
      // parked at the minimum), same arc. Only the printed numbers change, so
      // identical output means no numbers are drawn.
      final small = await shoot(
          GaugePainter(gauge({'max_value': 200}), 0, ''), const Size(200, 200));
      final large = await shoot(
          GaugePainter(gauge({'max_value': 200000}), 0, ''),
          const Size(200, 200));
      expect(small.pixels, isNot(equals(large.pixels)));
    });

    test('the arc fills clockwise from the lower left', () async {
      // Qt measures angles counter-clockwise with y up, Flutter clockwise with
      // y down. Negating the sweep as well as the start made the coloured arc
      // grow backwards round the dial.
      // Half scale on a 0..200 dial. A three-quarter gauge starts at 225 deg
      // (lower left) and sweeps 270 deg, so at half it has just reached the
      // top and the right-hand side is still bare. Centre (100,100), arc
      // radius 80, stroke 8.
      final half = await shoot(
          GaugePainter(gauge({'arc_color': '#00FF00'}), 100, ''),
          const Size(200, 200));
      // Points on the arc's own 8 px stroke: centre (100,100), radius 80, at
      // 150 deg and 255 deg clockwise from +x in Flutter's convention.
      expect(half.isGreen(31, 140), isTrue, reason: 'lower left, filled');
      expect(half.isGreen(79, 23), isTrue, reason: 'near the top, filled');
      expect(half.isGreen(157, 157), isFalse,
          reason: 'lower right must still be bare at half scale');
    });

    test('the unfilled track covers the same three quarters', () async {
      // The grey track is drawn with its own sweep; reversing it puts the dial
      // opening at the top instead of the bottom, which is only visible when
      // nothing is filled over it.
      final empty = await shoot(
          GaugePainter(gauge(), 0, ''), const Size(200, 200));
      bool isTrack(int x, int y) {
        final o = (y * empty.width + x) * 4;
        // #3C3C3C track against the #1A1A1A background disc.
        return empty.pixels[o] > 45 && empty.pixels[o] < 80 &&
            empty.pixels[o + 1] > 45 && empty.pixels[o + 1] < 80;
      }

      expect(isTrack(31, 140), isTrue, reason: 'lower left is on the track');
      expect(isTrack(79, 23), isTrue, reason: 'near the top is on the track');
      expect(isTrack(100, 180), isFalse,
          reason: 'the bottom is the dial opening');
    });

    test('the needle moves with the value', () async {
      final low = await shoot(GaugePainter(gauge(), 0, ''), const Size(200, 200));
      final high =
          await shoot(GaugePainter(gauge(), 200, ''), const Size(200, 200));
      expect(low.pixels, isNot(equals(high.pixels)));
    });

    test('the signal unit is shown when none is configured', () async {
      final none = await shoot(GaugePainter(gauge(), 100, ''), const Size(200, 200));
      final fromSignal =
          await shoot(GaugePainter(gauge(), 100, 'kph'), const Size(200, 200));
      expect(fromSignal.pixels, isNot(equals(none.pixels)));
    });

    test('a configured unit wins over the signal unit', () async {
      final a = await shoot(
          GaugePainter(gauge({'unit': 'rpm'}), 100, 'kph'), const Size(200, 200));
      final b = await shoot(
          GaugePainter(gauge({'unit': 'rpm'}), 100, ''), const Size(200, 200));
      expect(a.pixels, equals(b.pixels));
    });

    test('a value below the range reads as the minimum', () async {
      // update_from_signals clamps before storing, so a signal that runs past
      // either end shows the end rather than a number off the dial.
      final under = await shoot(
          GaugePainter(gauge({'min_value': 0, 'max_value': 100}), -40, ''),
          const Size(200, 200));
      final atMin = await shoot(
          GaugePainter(gauge({'min_value': 0, 'max_value': 100}), 0, ''),
          const Size(200, 200));
      expect(under.pixels, equals(atMin.pixels));
    });

    test('a value above the range reads as the maximum', () async {
      final over = await shoot(
          GaugePainter(gauge({'min_value': 0, 'max_value': 100}), 4000, ''),
          const Size(200, 200));
      final atMax = await shoot(
          GaugePainter(gauge({'min_value': 0, 'max_value': 100}), 100, ''),
          const Size(200, 200));
      expect(over.pixels, equals(atMax.pixels));
    });

    test('a range spanning zero puts the needle in the middle at zero',
        () async {
      final centred = await shoot(
          GaugePainter(gauge({'min_value': -100, 'max_value': 100}), 0, ''),
          const Size(200, 200));
      final half = await shoot(
          GaugePainter(gauge({'min_value': 0, 'max_value': 200}), 100, ''),
          const Size(200, 200));
      // Same fraction of the sweep either way; only the printed numbers differ,
      // so the needle and arc must land in the same place.
      expect(centred.isGreen(0, 0), half.isGreen(0, 0));
      expect(GaugePainter(gauge({'min_value': -100, 'max_value': 100}), -100, '')
          .displayValue, -100);
      expect(GaugePainter(gauge({'min_value': -100, 'max_value': 100}), -500, '')
          .displayValue, -100);
      expect(GaugePainter(gauge({'min_value': -100, 'max_value': 100}), 25, '')
          .displayValue, 25);
    });

    test('every style renders', () async {
      for (final style in ['Full', 'Half arc', 'Three-quarter']) {
        final shot = await shoot(
            GaugePainter(gauge({'style': style}), 100, ''), const Size(200, 200));
        expect(shot.distinctColors, greaterThan(2), reason: style);
      }
    });
  });

  group('Chart draws traces', () {
    SignalCurve ramp(String name) => SignalCurve(
          name,
          Float32List.fromList([0, 50, 100]),
          Float32List.fromList([0, 50, 100]),
        );

    WidgetSpec chart([Map<String, dynamic>? o]) => WidgetSpec(
          id: 'c',
          type: 'Chart Widget',
          params: {
            'width': 400,
            'height': 200,
            'max_points': 100,
            'y_min': 0,
            'y_max': 100,
            'time_window': 10,
            'show_border': true,
            'signal1_name': 'A',
            'signal1_color': '#00FF00',
            ...?o,
          },
        );

    test('a configured signal actually draws a trace', () async {
      // The first port drew only a frame and grid: the chart was inert.
      final empty = await shoot(
          ChartPainter(chart(), const {}, 50, noUnit), const Size(400, 200));
      final drawn = await shoot(
          ChartPainter(chart(), {'A': ramp('A')}, 50, noUnit),
          const Size(400, 200));
      expect(drawn.distinctColors, greaterThan(empty.distinctColors));
    });

    test('the trace follows the data as time advances', () async {
      final early = await shoot(
          ChartPainter(chart(), {'A': ramp('A')}, 20, noUnit),
          const Size(400, 200));
      final late_ = await shoot(
          ChartPainter(chart(), {'A': ramp('A')}, 80, noUnit),
          const Size(400, 200));
      expect(early.pixels, isNot(equals(late_.pixels)));
    });

    test('three signals draw three colours', () async {
      // Distinct curves, or the traces stack on the same pixels and only the
      // last colour is visible.
      final curves = {
        'A': ramp('A'),
        'B': SignalCurve('B', Float32List.fromList([0, 100]),
            Float32List.fromList([80, 80])),
        'C': SignalCurve('C', Float32List.fromList([0, 100]),
            Float32List.fromList([20, 20])),
      };
      final one = await shoot(
          ChartPainter(chart(), curves, 50, noUnit), const Size(400, 200));
      final three = await shoot(
          ChartPainter(
              chart({
                'signal2_name': 'B',
                'signal2_color': '#FF0000',
                'signal3_name': 'C',
                'signal3_color': '#0088FF',
              }),
              curves,
              50,
              noUnit),
          const Size(400, 200));
      expect(three.distinctColors, greaterThan(one.distinctColors));
    });

    test('spikes survive on the dash chart too', () async {
      // The dash chart had the same one-sample-per-column bug as the sync
      // chart: a fast channel drew as a smoothed line that is not the data.
      // Spike spacing deliberately not a whole number of pixel columns: with
      // 400 columns over 40 s a spike every 200 samples lands exactly on a
      // column boundary, so even point sampling would catch them by luck.
      final t = Float32List(20000), v = Float32List(20000);
      for (var i = 0; i < 20000; i++) {
        t[i] = i / 500; // 40 s of data
        v[i] = i % 197 == 0 ? 100 : 0;
      }
      final shot = await shoot(
          ChartPainter(chart({'time_window': 40, 'show_border': false}),
              {'A': SignalCurve('A', t, v)}, 40, noUnit),
          const Size(400, 200));
      var topColumns = 0;
      for (var x = 0; x < 400; x++) {
        for (var y = 0; y < 5; y++) {
          if (shot.isGreen(x, y)) {
            topColumns++;
            break;
          }
        }
      }
      expect(topColumns, greaterThan(20), reason: 'the peaks were sampled away');
    });

    test('sample_step uses every nth sample, and the same ones every frame',
        () async {
      // A 500 Hz spike train: one sample in four is high, so a stride of 4
      // either catches every spike or none, depending on where it starts.
      final t = Float32List(20000), v = Float32List(20000);
      for (var i = 0; i < 20000; i++) {
        t[i] = i / 500; // 40 s
        v[i] = i % 4 == 1 ? 100 : 0;
      }
      final curves = {'A': SignalCurve('A', t, v)};

      Future<int> topColumns(double at, Map<String, dynamic> opts) async {
        final shot = await shoot(
            ChartPainter(
                chart({'time_window': 40, 'show_border': false, ...opts}),
                curves,
                at,
                noUnit),
            const Size(400, 200));
        var n = 0;
        for (var x = 0; x < 400; x++) {
          for (var y = 0; y < 5; y++) {
            if (shot.isGreen(x, y)) {
              n++;
              break;
            }
          }
        }
        return n;
      }

      // Stride 4 from index 0 lands on 0, 4, 8 ... and misses every spike.
      expect(await topColumns(40, {'sample_step': 4}), 0);
      // Off by default: every sample, so the peaks are all there.
      expect(await topColumns(40, {}), greaterThan(300));
      // Which samples the stride picks is fixed to the recording, not to the
      // window, so an arbitrary position picks exactly the same ones.
      expect(await topColumns(37.3, {'sample_step': 4}), 0);
    });

    test('rangeIn reports the spread across a span', () {
      final c = SignalCurve('A', Float32List.fromList([0, 1, 2, 3]),
          Float32List.fromList([5, -2, 9, 0]));
      expect(c.rangeIn(0, 4), (min: -2.0, max: 9.0));
      expect(c.rangeIn(1, 2), (min: -2.0, max: -2.0));
      // Between samples: interpolate rather than leave a gap.
      final between = c.rangeIn(1.4, 1.6)!;
      expect(between.min, between.max);
      expect(between.min, closeTo(2.4, 1e-6));
      expect(c.rangeIn(99, 100)!.min, 0);
      // A stride counted from index 0: samples 0 and 2 only.
      expect(c.rangeIn(0, 4, 2), (min: 5.0, max: 9.0));
      // Same stride, entered mid-span: still samples 2, never 1 or 3.
      expect(c.rangeIn(1, 4, 2), (min: 9.0, max: 9.0));
      expect(SignalCurve('A', Float32List(0), Float32List(0)).rangeIn(0, 1),
          isNull);
    });

    test('envelope is rangeIn per column, exactly', () {
      final t = Float32List.fromList([for (var i = 0; i < 500; i++) i * 0.01]);
      final v = Float32List.fromList(
          [for (var i = 0; i < 500; i++) i % 97 == 0 ? double.nan : (i * 7) % 13 - 6.0]);
      final c = SignalCurve('A', t, v);
      for (final (from, width, cols, stride) in [
        (-1.0, 7.0, 400, 1), // past both ends
        (1.23, 2.0, 300, 3),
        (2.0, 0.05, 64, 1), // zoomed past the sample rate
      ]) {
        final env = c.envelope(from, width, cols, stride);
        for (var col = 0; col < cols; col++) {
          final r = c.rangeIn(from + width * col / cols,
              from + width * (col + 1) / cols, stride);
          expect(env[2 * col].isNaN ? null : (min: env[2 * col], max: env[2 * col + 1]),
              r, reason: 'column $col of ($from, $width, $cols, $stride)');
        }
      }
    });

    test('a time_window of zero falls back to max_points', () {
      expect(ChartPainter(chart({'time_window': 0}), const {}, 0, noUnit).window,
          100);
      expect(ChartPainter(chart(), const {}, 0, noUnit).window, 10);
    });

    test('values outside the y range are clamped, not drawn off the widget',
        () async {
      final wild = SignalCurve('A', Float32List.fromList([0, 100]),
          Float32List.fromList([-5000, 5000]));
      final shot = await shoot(
          ChartPainter(chart(), {'A': wild}, 50, noUnit), const Size(400, 200));
      // Nothing may appear below or right of the widget's own box.
      expect(shot.opaqueAt(300, 260), isFalse);
      expect(shot.opaqueAt(450, 100), isFalse);
    });

    test('an out-of-range excursion rides the top edge', () async {
      // Qt clamps the value into the y range, so an overshoot draws along the
      // top of the chart. Relying on the clip instead lets the line shoot out
      // of view and the chart shows a gap where the data was highest.
      final spike = SignalCurve(
        'A',
        Float32List.fromList([40, 44, 56, 60]),
        Float32List.fromList([50, 5000, 5000, 50]),
      );
      // Border off: its top edge runs along y=0 across the full width and
      // would light every column of the scan regardless of the trace.
      final shot = await shoot(
          ChartPainter(chart({'show_border': false}), {'A': spike}, 60, noUnit),
          const Size(400, 200));
      // Look for the trace's own colour: the chart paints an opaque
      // background, so "is this pixel drawn" is true everywhere.
      var greenAlongTop = 0;
      for (var x = 100; x < 300; x++) {
        for (var y = 0; y < 6; y++) {
          if (shot.isTrace(x, y)) {
            greenAlongTop++;
            break;
          }
        }
      }
      expect(greenAlongTop, greaterThan(100),
          reason: 'the clamped trace should run along the top edge');
    });

    test('a missing curve leaves the frame intact', () async {
      final shot = await shoot(
          ChartPainter(chart(), const {}, 50, noUnit), const Size(400, 200));
      expect(shot.distinctColors, greaterThan(0));
    });
  });

  group('AWD bars are bipolar', () {
    WidgetSpec awd() => WidgetSpec(id: 'a', type: 'AWD Distribution Widget',
        params: {
          'fl_signal': 'FL', 'fr_signal': 'FR',
          'rl_signal': 'RL', 'rr_signal': 'RR',
          'bar_width': 50, 'bar_height': 100,
          'H_spacing': 16, 'V_spacing': 8, 'max_val': 100,
        });

    // Top-left bar spans x 0..50, y 0..100, so its zero line sits at y = 50.
    Future<_Shot> awdShot(double? fl) =>
        shoot(AwdPainter(awd(), [fl, null, null, null]), const Size(116, 208));

    test('a positive value grows up from the middle in green', () async {
      final shot = await awdShot(80);
      expect(shot.isGreen(25, 20), isTrue, reason: 'above the zero line');
      expect(shot.isGreen(25, 80), isFalse, reason: 'below it stays empty');
    });

    test('a negative value grows down from the middle in red', () async {
      // Drawing abs() as one upward bar loses the sign, which on a torque
      // channel is the difference between driving and recuperating.
      final shot = await awdShot(-80);
      expect(shot.isRed(25, 80), isTrue, reason: 'below the zero line');
      expect(shot.isGreen(25, 20), isFalse, reason: 'nothing above it');
    });

    test('equal positive and negative values are not drawn the same',
        () async {
      final up = await awdShot(60);
      final down = await awdShot(-60);
      expect(up.pixels, isNot(equals(down.pixels)));
    });

    test('the fill is proportional to max_val', () async {
      final small = await awdShot(20);
      final large = await awdShot(90);
      expect(small.isGreen(25, 45), isTrue);
      expect(small.isGreen(25, 10), isFalse);
      expect(large.isGreen(25, 10), isTrue);
    });

    test('an overshoot is clamped inside the bar', () async {
      final shot = await awdShot(5000);
      expect(shot.isGreen(25, 2), isTrue);
      expect(shot.isGreen(25, 60), isFalse, reason: 'must not cross zero');
    });

    test('an overshoot cannot spill into the bar above', () async {
      // Unclamped, a value of 50x the maximum reaches thousands of pixels past
      // the top of its own bar and paints straight over its neighbour.
      final shot = await shoot(
          AwdPainter(awd(), [null, null, 5000, null]), const Size(116, 208));
      expect(shot.isGreen(25, 130), isTrue, reason: 'its own bar is filled');
      expect(shot.isGreen(25, 20), isFalse,
          reason: 'the bar above must stay empty');
    });

    test('no value leaves the bar empty but still framed', () async {
      final shot = await awdShot(null);
      expect(shot.isGreen(25, 20), isFalse);
      expect(shot.isRed(25, 80), isFalse);
      expect(shot.opaqueAt(25, 50), isTrue, reason: 'zero line and border');
    });

    test('uses the PyQt palette', () {
      expect(QtColors.success, const Color(0xFF00FF00));
      expect(QtColors.danger, const Color(0xFFFF3333));
      expect(QtColors.secondary, const Color(0xFFFF8800));
    });
  });

group('resolveAsset', () {
    test('finds a file that exists relative to the working directory', () {
      // The test process runs in app/, where pubspec.yaml certainly exists.
      expect(resolveAsset('pubspec.yaml'), isNotNull);
    });

    test('returns null for a path that is nowhere', () {
      expect(resolveAsset('no/such/file.png'), isNull);
      expect(resolveAsset(''), isNull);
    });

    test('an absolute path is used as-is', () {
      final here = File('pubspec.yaml').absolute.path;
      expect(resolveAsset(here)?.path, here);
      expect(resolveAsset('/definitely/not/here.png'), isNull);
    });

    test('a config-relative path resolves against the checkout', () {
      // Configs store "assets/icons/steeringWheel.png", relative to the repo
      // root. A launched .app has cwd "/", so without the root the rotation
      // widget shows its placeholder forever.
      expect(resolveAsset('assets/icons/steeringWheel.png'), isNull,
          reason: 'not reachable from app/ without a root');
      Bridge.root = Directory.current.parent.path;
      addTearDown(() => Bridge.root = null);
      final found = resolveAsset('assets/icons/steeringWheel.png');
      expect(found, isNotNull, reason: 'should resolve against the checkout');
      expect(found!.existsSync(), isTrue);
    });
  });

  group('G-force widget shows its scale', () {
    WidgetSpec gforce([Map<String, dynamic>? o]) => WidgetSpec(
          id: 'g',
          type: 'G-Force Widget',
          params: {
            'gforce_x_signal': 'X',
            'gforce_y_signal': 'Y',
            'diameter': 200,
            'max_value': 2.0,
            'invert': false,
            'convert_to_g': false,
            'retention_time': 1000,
            ...?o,
          },
        );

    test('labels the rings with the configured maximum', () async {
      // The first port drew three bare rings and no scale, so nothing said
      // what the circles meant. Same rings and dot either way here; only the
      // printed numbers differ.
      final two = await shoot(
          GForcePainter(gforce({'max_value': 2.0}), 0, 0), const Size(200, 200));
      final wide = await shoot(
          GForcePainter(gforce({'max_value': 1888.0}), 0, 0),
          const Size(200, 200));
      expect(wide.lightIn(100, 200, 100, 200),
          greaterThan(two.lightIn(100, 200, 100, 200)));
    });

    test('both the outer and the inner ring are labelled', () async {
      // Two dials whose outer maximum is the same but whose half-maximum has a
      // different number of digits: only the inner label can change.
      final a = await shoot(
          GForcePainter(gforce({'max_value': 2.0}), 0, 0), const Size(200, 200));
      final b = await shoot(
          GForcePainter(gforce({'max_value': 2.4}), 0, 0), const Size(200, 200));
      expect(a.lightIn(100, 200, 110, 160),
          isNot(equals(b.lightIn(100, 200, 110, 160))),
          reason: 'the inner label is missing or not the half value');

      final outer = await shoot(
          GForcePainter(gforce({'max_value': 8.0}), 0, 0), const Size(200, 200));
      expect(outer.lightIn(100, 200, 165, 199), greaterThan(0),
          reason: 'no outer label');
    });

    test('there is exactly one inner ring, at half radius', () async {
      final shot =
          await shoot(GForcePainter(gforce(), 0, 0), const Size(200, 200));
      // Centre (100,100), outer radius 100, inner 50. A 1 px antialiased
      // stroke lands between pixels, so scan a small band rather than one dot.
      expect(shot.lightIn(147, 154, 97, 104), greaterThan(0),
          reason: 'no ring at half radius');
      expect(shot.lightIn(130, 137, 97, 104), 0,
          reason: 'nothing at a third of the radius');
      expect(shot.lightIn(164, 171, 97, 104), 0,
          reason: 'nothing at two thirds');
    });

    test('the dot moves with the value and is clamped to the circle',
        () async {
      final centre =
          await shoot(GForcePainter(gforce(), 0, 0), const Size(200, 200));
      final right =
          await shoot(GForcePainter(gforce(), 2, 0), const Size(200, 200));
      final miles =
          await shoot(GForcePainter(gforce(), 500, 0), const Size(200, 200));
      expect(centre.pixels, isNot(equals(right.pixels)));
      expect(right.pixels, equals(miles.pixels),
          reason: 'beyond max must clamp to the rim');
    });

    test('convert_to_g divides the raw channel by g', () async {
      // _update_dot divides by 9.81, not the exact g. One G is half way out on
      // a 2 G dial, so the dot lands where the rim clamp cannot hide it.
      final raw = await shoot(
          GForcePainter(gforce({'convert_to_g': true}), 9.81, 0),
          const Size(200, 200));
      final asG =
          await shoot(GForcePainter(gforce(), 1, 0), const Size(200, 200));
      final unconverted = await shoot(
          GForcePainter(gforce(), 9.81, 0), const Size(200, 200));
      expect(raw.pixels, equals(asG.pixels));
      expect(raw.pixels, isNot(equals(unconverted.pixels)));
    });

    test('invert mirrors the dot', () async {
      final normal =
          await shoot(GForcePainter(gforce(), 1, 0), const Size(200, 200));
      final inverted = await shoot(
          GForcePainter(gforce({'invert': true}), 1, 0), const Size(200, 200));
      final mirrored =
          await shoot(GForcePainter(gforce(), -1, 0), const Size(200, 200));
      expect(inverted.pixels, equals(mirrored.pixels));
      expect(inverted.pixels, isNot(equals(normal.pixels)));
    });

    test('the dot is clamped radially, not per axis', () async {
      // _update_dot scales x and y together when the combined distance passes
      // the radius. Clamping each axis alone gives a square envelope and lets
      // the dot sit outside the circle in the corners.
      final corner =
          await shoot(GForcePainter(gforce(), 2, 2), const Size(200, 200));
      bool dotAt(int x, int y) {
        final o = (y * corner.width + x) * 4;
        return corner.pixels[o] > 200 &&
            corner.pixels[o + 1] < 90 &&
            corner.pixels[o + 2] < 90;
      }

      // Centre (100,100), reach 90. The 45-degree rim is at ~(164,36).
      expect(dotAt(163, 37), isTrue, reason: 'on the rim at 45 degrees');
      expect(dotAt(188, 12), isFalse, reason: 'a square clamp would reach here');
    });

    test('the absolute value is shown as text, where abs_x/abs_y put it',
        () async {
      final off =
          await shoot(GForcePainter(gforce(), 1, 1), const Size(200, 200));
      final corner = await shoot(
          GForcePainter(gforce({'show_absolute': true}), 1, 1),
          const Size(200, 200));
      expect(corner.pixels, isNot(equals(off.pixels)), reason: 'no label');

      // Bottom-left corner, outside the circle: empty until abs_x/abs_y put
      // the label there.
      expect(corner.lightIn(0, 40, 180, 200), 0);
      final moved = await shoot(
          GForcePainter(
              gforce({'show_absolute': true, 'abs_x': 0.0, 'abs_y': 0.9}), 1, 1),
          const Size(200, 200));
      expect(moved.lightIn(0, 40, 180, 200), greaterThan(0));

      // And it may be pushed clear of the dial: the box grows to hold it, so
      // nothing is cut off.
      final out = gforce({'show_absolute': true, 'abs_x': 1.2, 'abs_y': 0.0});
      final pad = GForcePainter.padFor(out);
      expect(pad.right, greaterThan(40), reason: 'the box did not grow');
      final outside = await shoot(GForcePainter(out, 1, 1),
          Size(200 + pad.horizontal, 200 + pad.vertical));
      // x < 26 is clear of the circle for y < 30, so only the label can light
      // this patch up.
      expect(outside.lightIn(0, 25, 0, 30), 0, reason: 'still in the corner');
      expect(corner.lightIn(0, 25, 0, 30), greaterThan(0));
    });

    test('a trail is drawn behind the dot', () async {
      final bare =
          await shoot(GForcePainter(gforce(), 1, 1), const Size(200, 200));
      final trailed = await shoot(
          GForcePainter(gforce(), 1, 1,
              trail: const [Offset(-1, -1), Offset(0, 0), Offset(.5, .5)]),
          const Size(200, 200));
      expect(trailed.pixels, isNot(equals(bare.pixels)));
    });
  });

  group('G-force filtering', () {
    OverlayRenderer renderer(int window, SignalCurve x, SignalCurve y) =>
        OverlayRenderer(
          spec: WidgetSpec(id: 'g', type: 'G-Force Widget', params: {
            'gforce_x_signal': 'X',
            'gforce_y_signal': 'Y',
            'diameter': 200,
            'max_value': 2.0,
            'filter_window': window,
            'retention_time': 1000,
          }),
          read: (_) => null,
          curves: {'X': x, 'Y': y},
          dataTime: 4,
        );

    test('the widget plots the filtered value, not the raw sample', () {
      // Without this the dot chases every accelerometer sample and the trail
      // behind it flickers.
      final x = SignalCurve('X', Float32List.fromList([0, 1, 2, 3, 4]),
          Float32List.fromList([0, 10, -10, 10, -10]));
      final y = SignalCurve('Y', Float32List.fromList([0, 1, 2, 3, 4]),
          Float32List.fromList([0, 0, 0, 0, 0]));
      expect(renderer(1, x, y).gForceAt(4)!.dx, -10);
      expect(renderer(4, x, y).gForceAt(4)!.dx, closeTo(0, 1e-9));
    });

    test('no curve falls back to the plain reading', () {
      final spec = WidgetSpec(id: 'g', type: 'G-Force Widget', params: {
        'gforce_x_signal': 'X', 'gforce_y_signal': 'Y', 'filter_window': 8,
      });
      final r = OverlayRenderer(spec: spec, read: (_) => 3.5);
      expect(r.gForceAt(0), const Offset(3.5, 3.5));
    });

    SignalCurve noisy() => SignalCurve(
          'X',
          Float32List.fromList([0, 1, 2, 3, 4]),
          Float32List.fromList([0, 10, -10, 10, -10]),
        );

    test('averageAt means the last N samples, as the deque does', () {
      final c = noisy();
      expect(c.averageAt(4, 1), -10);
      expect(c.averageAt(4, 2), 0);
      expect(c.averageAt(4, 4), closeTo(0, 1e-9));
      // Fewer samples available than the window: average what there is.
      expect(c.averageAt(1, 8), closeTo(5, 1e-9));
    });

    test('a window of one or less is the raw value', () {
      final c = noisy();
      expect(c.averageAt(2, 1), -10);
      expect(c.averageAt(2, 0), c.at(2));
    });

    test('filtering damps the swing an unfiltered reading would show', () {
      final c = noisy();
      final unfiltered = (c.averageAt(3, 1) - c.averageAt(4, 1)).abs();
      final filtered = (c.averageAt(3, 4) - c.averageAt(4, 4)).abs();
      expect(filtered, lessThan(unfiltered),
          reason: 'this is what stops the dot and trail flickering');
    });

    test('an empty curve yields NaN rather than throwing', () {
      final empty = SignalCurve('X', Float32List(0), Float32List(0));
      expect(empty.averageAt(1, 4).isNaN, isTrue);
    });

    test('the binary search picks the same window as a linear scan', () {
      // averageAt used to walk from index 0, which got slower the further
      // playback ran. Same answers, including duplicate timestamps and times
      // before the first sample.
      final t = Float32List(500), v = Float32List(500);
      for (var i = 0; i < 500; i++) {
        t[i] = (i ~/ 2) / 10; // every timestamp appears twice
        v[i] = (i % 17).toDouble();
      }
      final c = SignalCurve('X', t, v);
      double scanned(double time, int window) {
        var hi = 0;
        while (hi + 1 < t.length && t[hi + 1] <= time) {
          hi++;
        }
        final lo = (hi - window + 1) < 0 ? 0 : hi - window + 1;
        var sum = 0.0;
        for (var i = lo; i <= hi; i++) {
          sum += v[i];
        }
        return sum / (hi - lo + 1);
      }

      for (final time in [-3.0, 0.0, 0.05, 4.2, 12.5, 24.9, 25.0, 99.0]) {
        for (final window in [2, 5, 40]) {
          expect(c.averageAt(time, window), closeTo(scanned(time, window), 1e-9),
              reason: 'time $time, window $window');
        }
      }
    });
  });

  group('Course marker follows the video', () {
    CoursePath straight() => CoursePath.fromJson({
          // Downsampled like the real trace: one point every 5 s.
          't': f32([0, 5, 10]),
          'x': f32([0, 0.5, 1]),
          'y': f32([0, 0.5, 1]),
          'colors': null,
          'laps': const [],
          'finish': null,
        });

    test('the position is interpolated, not snapped to a stored point', () {
      // Snapping makes the marker step along in jumps and trail the video;
      // update_car_position projects the current lat/lon, which is smooth.
      final p = straight();
      expect(p.positionAt(2.5).dx, closeTo(0.25, 1e-6));
      expect(p.positionAt(2.5).dy, closeTo(0.25, 1e-6));
      expect(p.positionAt(7.5).dx, closeTo(0.75, 1e-6));
    });

    test('it moves continuously between stored points', () {
      final p = straight();
      var last = -1.0;
      for (var t = 0.0; t <= 10; t += 0.5) {
        final x = p.positionAt(t).dx;
        expect(x, greaterThan(last), reason: 'stalled at t=$t');
        last = x;
      }
    });

    test('it clamps at both ends of the trace', () {
      final p = straight();
      expect(p.positionAt(-99), const Offset(0, 0));
      expect(p.positionAt(999).dx, closeTo(1, 1e-6));
    });

    // Plain test, not testWidgets: toImage never completes under the fake
    // clock testWidgets installs.
    test('the drawn marker moves as the video plays', () async {
      final spec = WidgetSpec(id: 'c', type: 'Course Widget', params: {
        'gps_lat_signal': 'LAT', 'gps_lon_signal': 'LON',
        'width': 200, 'height': 200, 'marker_size': 6, 'line_width': 2,
        'show_lap_overlay': false,
      });
      Future<_Shot> at(double t) =>
          shoot(CoursePainter(spec, straight(), t), const Size(200, 200));
      final early = await at(1);
      final later = await at(9);
      expect(early.pixels, isNot(equals(later.pixels)));
      // The marker is orange; it should be near the start early on.
      bool marker(_Shot s, int x, int y) {
        final o = (y * s.width + x) * 4;
        return s.pixels[o] > 200 && s.pixels[o + 1] > 80 &&
            s.pixels[o + 1] < 170 && s.pixels[o + 2] < 80;
      }

      // The track is drawn inside a pad of line_width/2 + marker + 2 = 9, so
      // unit u lands at 9 + u * 182.
      expect(marker(early, 27, 27), isTrue, reason: 'near the start');
      expect(marker(later, 173, 173), isTrue, reason: 'near the end');
    });

    test('an empty or single-point trace does not crash', () {
      expect(
          CoursePath.fromJson({
            't': f32([]), 'x': f32([]), 'y': f32([]),
            'colors': null, 'laps': const [], 'finish': null,
          }).positionAt(1),
          Offset.zero);
      expect(
          CoursePath.fromJson({
            't': f32([3]), 'x': f32([0.2]), 'y': f32([0.4]),
            'colors': null, 'laps': const [], 'finish': null,
          }).positionAt(99).dx,
          closeTo(0.2, 1e-6));
    });
  });

  group('Sync chart shows the real data', () {
    /// 20 000 samples, a full-scale spike every 500. One pixel column of an
    /// 800 px plot covers 25 samples, so point-sampling per column misses
    /// almost every spike and draws a flat line that is not the data.
    SignalCurve spiky() {
      final t = Float32List(20000), v = Float32List(20000);
      for (var i = 0; i < 20000; i++) {
        t[i] = i / 2000;
        v[i] = i % 497 == 0 ? 100 : 0;
      }
      return SignalCurve('S', t, v);
    }

    Future<_Shot> plot(SignalCurve c, {double t0 = 0, double t1 = 10}) => shoot(
          sync.ChartPainter(
            curve: c,
            selected: null,
            grid: const Color(0x00000000),
            accent: const Color(0xFF00AAFF),
            trace: const Color(0xFF00FF00),
            t0: t0,
            t1: t1,
          ),
          const Size(800, 200),
          canvas: const Size(800, 200),
        );

    test('spikes survive: the trace is not smoothed away', () async {
      final shot = await plot(spiky());
      // Every spike reaches the top of the plot. Count columns with ink in the
      // top few rows: with 40 spikes across the run there should be many.
      var topColumns = 0;
      for (var x = 0; x < 800; x++) {
        for (var y = 0; y < 5; y++) {
          if (shot.isGreen(x, y)) {
            topColumns++;
            break;
          }
        }
      }
      expect(topColumns, greaterThan(20),
          reason: 'the peaks were sampled away');
    });

    test('a column with samples spanning a range is drawn as that range',
        () async {
      // One column covering both 0 and 100 must be a full-height stroke, not a
      // single interpolated dot.
      final c = SignalCurve(
        'S',
        Float32List.fromList([0, 0.001, 0.002, 10]),
        Float32List.fromList([0, 100, 0, 0]),
      );
      final shot = await plot(c);
      expect(shot.isGreen(0, 2), isTrue, reason: 'top of the range');
      expect(shot.isGreen(0, 197), isTrue, reason: 'bottom of the range');
    });

    test('the y axis scales to the visible window', () async {
      // A flat stretch next to a spike must fill the plot when zoomed into,
      // not sit as a pinned line at the bottom of the full-run range.
      final c = SignalCurve(
        'S',
        Float32List.fromList([0, 1, 2, 3, 4, 5]),
        Float32List.fromList([0, 1, 2, 1, 0, 1000]),
      );
      final zoomed = await plot(c, t0: 0, t1: 4);
      var top = 0, bottom = 0;
      for (var x = 0; x < 800; x++) {
        for (var y = 0; y < 6; y++) {
          if (zoomed.isGreen(x, y)) top++;
        }
        for (var y = 194; y < 200; y++) {
          if (zoomed.isGreen(x, y)) bottom++;
        }
      }
      expect(top, greaterThan(0), reason: 'nothing reaches the top');
      expect(bottom, greaterThan(0), reason: 'nothing reaches the bottom');
    });

    test('zooming in shows only the requested window', () async {
      final c = SignalCurve(
        'S',
        Float32List.fromList([0, 5, 10]),
        Float32List.fromList([0, 100, 0]),
      );
      final full = await plot(c);
      final zoomed = await plot(c, t0: 4.9, t1: 5.1);
      expect(full.pixels, isNot(equals(zoomed.pixels)));
    });

    test('an empty window draws nothing rather than throwing', () async {
      final c = SignalCurve('S', Float32List.fromList([0, 1]),
          Float32List.fromList([0, 1]));
      final shot = await plot(c, t0: 50, t1: 60);
      expect(shot.lightIn(0, 800, 0, 200), 0);
    });
  });

  group('Indicator widget', () {
    WidgetSpec ind([Map<String, dynamic>? o]) => WidgetSpec(
          id: 'i',
          type: 'Indicator Widget',
          params: {
            'signal_name': 'S',
            'diameter': 60,
            'threshold': 1.0,
            'text': '',
            'on_color': '#00FF00',
            'off_color': '#CCCCCC',
            ...?o,
          },
        );

    test('lights up when the value equals the threshold', () {
      // update_from_signals uses >=. A boolean channel with the threshold at 1
      // never lights under a strict >, which is most of what these are for.
      expect(IndicatorPainter(ind(), 1).isOn, isTrue);
      expect(IndicatorPainter(ind(), 1.5).isOn, isTrue);
      expect(IndicatorPainter(ind(), 0.999).isOn, isFalse);
    });

    test('a threshold of zero is met by zero', () {
      expect(IndicatorPainter(ind({'threshold': 0.0}), 0).isOn, isTrue);
    });

    test('no value is off', () {
      expect(IndicatorPainter(ind(), null).isOn, isFalse);
    });

    test('on and off use the configured colours', () async {
      final on = await shoot(IndicatorPainter(ind(), 1), const Size(60, 60));
      final off = await shoot(IndicatorPainter(ind(), 0), const Size(60, 60));
      expect(on.isGreen(30, 30), isTrue);
      expect(off.isGreen(30, 30), isFalse);
      expect(off.isLight(30, 30), isTrue, reason: 'off is light grey, not blank');
    });

    test('the label sits below the circle, not inside it', () async {
      // add_text puts it at diameter + Spacing.SM in TEXT_PRIMARY.
      final shot = await shoot(
          IndicatorPainter(ind({'text': 'TS'}), 1), const Size(60, 90));
      var insideCircle = 0, below = 0;
      for (var y = 20; y < 40; y++) {
        for (var x = 20; x < 40; x++) {
          if (shot.isLight(x, y)) insideCircle++;
        }
      }
      for (var y = 62; y < 90; y++) {
        for (var x = 0; x < 60; x++) {
          if (shot.isLight(x, y)) below++;
        }
      }
      expect(below, greaterThan(0), reason: 'no label under the circle');
      expect(insideCircle, 0, reason: 'the label must not be drawn on the dot');
    });
  });

  group('Course lap overlay', () {
    CoursePath withLaps(List<List<double>> laps) => CoursePath.fromJson({
          't': f32([0, 50, 100]),
          'x': f32([0, 0.5, 1]),
          'y': f32([0, 0.5, 1]),
          'colors': null,
          'laps': laps,
          'finish': null,
        });

    WidgetSpec courseSpec([Map<String, dynamic>? o]) => WidgetSpec(
          id: 'c',
          type: 'Course Widget',
          params: {
            'gps_lat_signal': 'LAT',
            'gps_lon_signal': 'LON',
            'width': 400,
            'height': 300,
            'marker_size': 5,
            'line_width': 2,
            'show_lap_overlay': true,
            ...?o,
          },
        );

    // format_overlay_text's English; the German UI's wording is checked below.
    setUp(() => uiLanguage = 'en');
    tearDown(() => uiLanguage = 'en');

    test('follows the UI language', () {
      uiLanguage = 'de';
      expect(withLaps(const []).overlayLines(5),
          ['Beste: --', 'Aktuell: --', 'Letzte 3: --']);
    });

    test('reads Best / Current / Last, as format_overlay_text does', () {
      final p = withLaps([
        [0, 10],
        [10, 17],
        [17, 40],
      ]);
      // Mid-way through the third lap.
      expect(p.overlayLines(20), [
        'Best: 7.00s',
        'Current: 3.00s',
        'Last 2: 7.00s / 10.00s',
      ]);
    });

    test('says so before any lap is finished', () {
      expect(withLaps(const []).overlayLines(5),
          ['Best: --', 'Current: --', 'Last 3: --']);
    });

    test('lists at most the three most recent, newest first', () {
      final p = withLaps([
        [0, 10],
        [10, 21],
        [21, 33],
        [33, 46],
        [46, 60],
      ]);
      expect(p.overlayLines(100).last, 'Last 3: 14.00s / 13.00s / 12.00s');
    });

    test('between laps there is no current time', () {
      final p = withLaps([
        [0, 10],
        [20, 30],
      ]);
      expect(p.overlayLines(15)[1], 'Current: --');
      expect(p.overlayLines(25)[1], 'Current: 5.00s');
    });

    /// Ink the overlay adds in a horizontal band, isolated by differencing
    /// against the same widget with the overlay switched off -- the course
    /// trace is light too and would otherwise be counted as overlay.
    Future<int> overlayInk(Map<String, dynamic> pos, int y0, int y1) async {
      int band(_Shot s) {
        var n = 0;
        for (var y = y0; y < y1; y++) {
          for (var x = 0; x < 400; x++) {
            if (s.isLight(x, y)) n++;
          }
        }
        return n;
      }

      final path = withLaps([
        [0, 10]
      ]);
      final on = await shoot(
          CoursePainter(courseSpec(pos), path, 5), const Size(400, 300));
      final off = await shoot(
          CoursePainter(courseSpec({...pos, 'show_lap_overlay': false}), path, 5),
          const Size(400, 300));
      return band(on) - band(off);
    }

    test('the overlay is centred by default, not pinned to the top', () async {
      // 50 % of the leftover space on both axes, which is what
      // _position_lap_overlay does with DEFAULT_OVERLAY_POSITION_PERCENT.
      expect(await overlayInk(const {}, 120, 180), greaterThan(0),
          reason: 'nothing in the middle');
      expect(await overlayInk(const {}, 0, 40), 0,
          reason: 'the overlay is still pinned to the top');
    });

    /// Ink the overlay adds in a vertical strip, differenced the same way.
    Future<int> overlayInkColumns(
        Map<String, dynamic> pos, int x0, int x1) async {
      int strip(_Shot s) {
        var n = 0;
        for (var y = 0; y < 300; y++) {
          for (var x = x0; x < x1; x++) {
            if (s.isLight(x, y)) n++;
          }
        }
        return n;
      }

      final path = withLaps([
        [0, 10]
      ]);
      final on = await shoot(
          CoursePainter(courseSpec(pos), path, 5), const Size(400, 300));
      final off = await shoot(
          CoursePainter(courseSpec({...pos, 'show_lap_overlay': false}), path, 5),
          const Size(400, 300));
      return strip(on) - strip(off);
    }

    test('the horizontal position is honoured too', () async {
      // Band probes cover the full width, so they cannot tell left from right.
      const left = {
        'lap_overlay_pos_x_percent': 0.0,
        'lap_overlay_pos_y_percent': 50.0,
      };
      const right = {
        'lap_overlay_pos_x_percent': 100.0,
        'lap_overlay_pos_y_percent': 50.0,
      };
      expect(await overlayInkColumns(left, 0, 120), greaterThan(0));
      expect(await overlayInkColumns(left, 320, 400), 0);
      expect(await overlayInkColumns(right, 320, 400), greaterThan(0));
      expect(await overlayInkColumns(right, 0, 120), 0);
    });

    test('the position follows the configured percentages', () async {
      const topLeft = {
        'lap_overlay_pos_x_percent': 0.0,
        'lap_overlay_pos_y_percent': 0.0,
      };
      const bottomRight = {
        'lap_overlay_pos_x_percent': 100.0,
        'lap_overlay_pos_y_percent': 100.0,
      };
      expect(await overlayInk(topLeft, 0, 60), greaterThan(0),
          reason: 'top left');
      expect(await overlayInk(topLeft, 240, 300), 0);
      expect(await overlayInk(bottomRight, 240, 300), greaterThan(0),
          reason: 'bottom right');
      expect(await overlayInk(bottomRight, 0, 60), 0);
    });

    test('a percentage outside 0..100 is clamped onto the widget', () async {
      final shot = await shoot(
          CoursePainter(
              courseSpec({
                'lap_overlay_pos_x_percent': 500.0,
                'lap_overlay_pos_y_percent': -200.0,
              }),
              withLaps([[0, 10]]),
              5),
          const Size(400, 300));
      var outside = 0;
      for (var y = 0; y < 400; y++) {
        for (var x = 400; x < 600; x++) {
          if (shot.isLight(x, y)) outside++;
        }
      }
      expect(outside, 0, reason: 'the overlay left the widget');
    });

    test('turning the overlay off draws none of it', () async {
      final on = await shoot(
          CoursePainter(courseSpec(), withLaps([[0, 10]]), 5),
          const Size(400, 300));
      final off = await shoot(
          CoursePainter(
              courseSpec({'show_lap_overlay': false}), withLaps([[0, 10]]), 5),
          const Size(400, 300));
      expect(on.pixels, isNot(equals(off.pixels)));
    });
  });

  group('Positions from a saved config', () {
    WidgetSpec at(Object? x, Object? y) => WidgetSpec.fromConfig({
          'widget_id': 'a',
          'widget_type': 'Text Widget',
          'parameters': <String, dynamic>{},
          'x': x,
          'y': y,
        });

    test('round-trip through toConfig', () {
      final w = WidgetSpec.fromConfig(at(0.4, 0.6).toConfig());
      expect(w.rx, closeTo(0.4, 1e-9));
      expect(w.ry, closeTo(0.6, 1e-9));
    });

    test('out-of-range is clamped, missing or malformed keeps the default',
        () {
      final w = at(-3, 42);
      expect((w.rx, w.ry), (0.0, 1.0));
      expect(at(null, 'nonsense').rx, 0.1);
    });
  });

  group('Widgets render through OverlayRenderer with units', () {
    testWidgets('units reach the renderer', (tester) async {
      final state = AppState()
        ..signals = [
          SignalInfo.fromJson({
            'name': 'S1', 'unit': 'kph', 'count': 2,
            'min': 0.0, 'max': 1.0, 't0': 0.0, 't1': 1.0,
          })
        ];
      expect(state.units['S1'], 'kph');
      await tester.pumpWidget(MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(
          body: Center(
            child: OverlayRenderer(
              spec: dual(),
              read: (_) => 42,
              units: state.units,
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });
  });
}
