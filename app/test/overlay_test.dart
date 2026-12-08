import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/dialogs/widget_config.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/overlays/painters.dart';
import 'package:trace_overlay/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real schemas, as `widget_types` reports them. Kept in the test so a
/// rendering regression shows up without a live Python process.
final schema = <String, Map<String, dynamic>>{
  'Text Widget': {'signal_name': 'V', 'text': 'Speed', 'text_size': 12, 'text_color': '#FFFFFF'},
  'Gauge Widget': {'signal_name': 'V', 'label': 'Speed', 'unit': 'kph', 'size': 160,
    'min_value': 0, 'max_value': 200, 'tick_count': 10, 'decimals': 0,
    'show_label': true, 'arc_color': '#00AAFF', 'needle_color': '#FF3333',
    'text_color': '#FFFFFF', 'bg_color': '#1A1A1A', 'style': 'Three-quarter'},
  'Single Bar Widget': {'signal_name': 'V', 'bar_width': 50, 'bar_height': 100,
    'min_value': 0, 'max_value': 100, 'color': '#00FF00'},
  'Dual Bar Widget': {'signal1_name': 'V', 'signal2_name': 'V', 'signal3_name': 'V',
    'bar_width': 50, 'bar_height': 100, 'spacing': 8, 'green_min_val': 0,
    'green_max_val': 100, 'red_min_val': 0, 'red_max_val': 100,
    'secondary_red_min_val': 0, 'secondary_red_max_val': 100},
  'AWD Distribution Widget': {'fl_signal': 'V', 'fr_signal': 'V', 'rl_signal': 'V',
    'rr_signal': 'V', 'bar_width': 50, 'bar_height': 100, 'H_spacing': 16,
    'V_spacing': 8, 'max_val': 100},
  'G-Force Widget': {'gforce_x_signal': 'V', 'gforce_y_signal': 'V', 'diameter': 100,
    'max_value': 1, 'invert': false, 'convert_to_g': false},
  'Indicator Widget': {'signal_name': 'V', 'diameter': 50, 'threshold': 0,
    'text': 'DRS', 'on_color': '#00FF00', 'off_color': '#CCCCCC'},
  'Shift Light Widget': {'signal_name': 'V', 'led_count': 10, 'led_size': 18,
    'spacing': 4, 'min_value': 0, 'max_value': 12000, 'green_leds': 4,
    'yellow_leds': 3, 'off_color': '#1A1A1A', 'show_value': true},
  'Signal Table Widget': {'width': 220, 'row_height': 22, 'decimals': 1,
    'show_background': true, 'text_color': '#FFFFFF',
    'signal1_name': 'V', 'label1': 'Speed', 'signal2_name': 'V', 'label2': ''},
  'Chart Widget': {'width': 400, 'height': 200, 'y_min': 0, 'y_max': 1,
    'show_border': true},
  'Course Widget': {'gps_lat_signal': 'LAT', 'gps_lon_signal': 'LON',
    'width': 500, 'height': 500, 'marker_size': 5, 'line_width': 2,
    'downsample_factor': 5, 'zoom_percent': 95, 'show_lap_overlay': true},
  'Rotation Widget': {'signal_name': 'V', 'image_path': '', 'width': 100,
    'height': 100, 'max_angle_left': -90, 'max_angle_right': 90},
  'Zoom Widget': {'width': 240, 'height': 180, 'magnification': 2.0,
    'border_color': '#FFFFFF'},
  'State Widget': {'signal_name': 'V', 'states': '0=N:#888888; 42=D:#00FF00',
    'label': 'Mode', 'default_color': '#FFFFFF', 'text_size': 24,
    'show_background': true},
  'Lap Timer Widget': {'course_widget': '', 'show_delta': true,
    'show_last': true, 'show_best': true, 'show_lap_number': true,
    'text_size': 22, 'text_color': '#FFFFFF', 'show_background': true},
  'Clock Widget': {'mode': 'Clock time (MF4)', 'prefix': 'T ', 'show_millis': true,
    'text_size': 16, 'text_color': '#FFFFFF', 'show_background': true},
  'Corner Widget': {'fl_signal': 'V', 'fr_signal': 'V', 'rl_signal': 'V',
    'rr_signal': 'V', 'label': 'Reifen', 'size': 160, 'decimals': 0,
    'show_values': true, 'min_value': 20, 'max_value': 120,
    'cold_color': '#0088FF', 'ok_color': '#00FF00', 'hot_color': '#FF3333'},
  'XY Widget': {'x_signal': 'V', 'y_signal': 'V', 'width': 200, 'height': 200,
    'x_min': -50, 'x_max': 100, 'y_min': 0, 'y_max': 100,
    'retention_time': 5.0, 'dot_color': '#FF6B1A'},
};

WidgetSpec spec(String type, [Map<String, dynamic>? overrides]) => WidgetSpec(
    id: 't', type: type, params: {...schema[type]!, ...?overrides});

Widget host(Widget child) =>
    MaterialApp(theme: darkAppTheme, home: Scaffold(body: Center(child: child)));

void main() {
  group('OverlayRenderer', () {
    for (final type in schema.keys) {
      testWidgets('$type renders with a live value', (tester) async {
        await tester.pumpWidget(
            host(OverlayRenderer(spec: spec(type), read: (_) => 42.0)));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$type renders with no data at all', (tester) async {
        await tester.pumpWidget(
            host(OverlayRenderer(spec: spec(type), read: (_) => null)));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$type survives an empty parameter map', (tester) async {
        // A config written by an older build can be missing any key; falling
        // back must not throw, or one stale .cfg takes down the whole dash.
        await tester.pumpWidget(host(OverlayRenderer(
            spec: WidgetSpec(id: 't', type: type, params: {}),
            read: (_) => 1.0)));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('unknown widget type degrades instead of throwing',
        (tester) async {
      await tester.pumpWidget(host(OverlayRenderer(
          spec: WidgetSpec(id: 't', type: 'Nonexistent', params: {}),
          read: (_) => 1.0)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('text widget shows its label and value', (tester) async {
      await tester.pumpWidget(host(
          OverlayRenderer(spec: spec('Text Widget'), read: (_) => 88.4)));
      expect(find.textContaining('Speed'), findsOneWidget);
      expect(find.textContaining('88.4'), findsOneWidget);
    });

    testWidgets('signal table falls back to the signal name without a label',
        (tester) async {
      await tester.pumpWidget(host(OverlayRenderer(
          spec: spec('Signal Table Widget'), read: (_) => 3.0)));
      expect(find.text('Speed'), findsOneWidget); // label1
      expect(find.text('V'), findsOneWidget); // label2 empty -> signal name
    });
  });

  group('new widgets', () {
    testWidgets('state widget maps the rounded value to its text',
        (tester) async {
      await tester.pumpWidget(host(
          OverlayRenderer(spec: spec('State Widget'), read: (_) => 41.7)));
      expect(find.text('D'), findsOneWidget);
      await tester.pumpWidget(host(
          OverlayRenderer(spec: spec('State Widget'), read: (_) => 7.0)));
      expect(find.text('7'), findsOneWidget); // no entry: the value itself
    });

    test('parseStates skips junk and reads colours', () {
      final s = parseStates('-1=R:#FF0000; x=bad; 0=N\n2 = Zeit: 10:00');
      expect(s.keys, [-1, 0, 2]);
      expect(s[-1]!.color, const Color(0xFFFF0000));
      expect(s[0]!.color, isNull);
      expect(s[2]!.text, 'Zeit: 10:00'); // a colon without # stays text
    });

    test('lap and clock formatting', () {
      expect(formatLapTime(83.4567), '1:23.457');
      expect(formatLapTime(59.9996), '1:00.000'); // no "0:60.000"
      expect(formatLapTime(null), '-:--.---');
      expect(formatDelta(0.234), '+0.23');
      expect(formatDelta(-1.5), '−1.50');
      expect(formatClock(65.5, false), '01:05');
      expect(formatClock(3725.25, true), '01:02:05.250');
      expect(formatClock(-3, false), '-00:03');
    });

    testWidgets('clock shows wall time from the recording start',
        (tester) async {
      await tester.pumpWidget(host(OverlayRenderer(
          spec: spec('Clock Widget', {'show_millis': false}),
          read: (_) => null,
          dataTime: 90,
          recordingStart: DateTime(2024, 8, 17, 14, 0, 0))));
      expect(find.text('T 14:01:30'), findsOneWidget);
    });
  });

  group('hexColor', () {
    test('parses #RRGGBB and is opaque', () {
      expect(hexColor('#FF6B1A'), const Color(0xFFFF6B1A));
    });
    test('falls back on junk rather than throwing', () {
      expect(hexColor('not-a-colour', Colors.red), Colors.red);
      expect(hexColor(null, Colors.red), Colors.red);
      expect(hexColor(42, Colors.red), Colors.red);
    });
  });

  group('WidgetSpec', () {
    test('config round trip keeps id, type and parameters', () {
      final w = spec('Gauge Widget');
      final back = WidgetSpec.fromConfig(w.toConfig());
      expect(back.id, w.id);
      expect(back.type, w.type);
      expect(back.params, w.params);
    });

    test('maps combo values stored in German (<= 1.1.0) to English', () {
      WidgetSpec load(String key, String value) => WidgetSpec.fromConfig({
            'widget_id': 'w', 'widget_type': 't',
            'parameters': {key: value, 'text': 'Voll'},
          });
      expect(load('style', 'Voll').params['style'], 'Full');
      expect(load('style', 'Halbbogen').params['style'], 'Half arc');
      expect(load('style', 'Dreiviertel').params['style'], 'Three-quarter');
      expect(load('mode', 'Videozeit').params['mode'], 'Video time');
      expect(load('mode', 'Datenzeit').params['mode'], 'Data time');
      expect(load('mode', 'Uhrzeit (MF4)').params['mode'], 'Clock time (MF4)');
      // Only the combo parameters: free text that happens to match stays.
      expect(load('style', 'Voll').params['text'], 'Voll');
    });

    test('reads numbers stored as int or double', () {
      final w = WidgetSpec(id: 'x', type: 'y', params: {'a': 3, 'b': 2.5});
      expect(w.num_('a'), 3.0);
      expect(w.num_('b'), 2.5);
      expect(w.num_('missing', 7), 7.0);
    });
  });

  group('AppState', () {
    test('uniqueId does not collide with a placed widget', () {
      final s = AppState()..widgets.add(spec('Text Widget'));
      expect(s.uniqueId('t'), 't2');
      expect(s.uniqueId('other'), 'other');
    });

    test('moveWidget clamps to the video rectangle', () {
      final s = AppState()..widgets.add(spec('Text Widget'));
      s.moveWidget('t', -5, 9);
      expect(s.widgets.single.rx, 0.0);
      expect(s.widgets.single.ry, 1.0);
    });

    test('dataTime applies the sync offset to the video clock', () {
      final s = AppState()
        ..videoTime = 10
        ..timestampOffset = -2.5;
      expect(s.dataTime, 7.5);
    });

    test('value returns null for an unknown or unset signal', () {
      final s = AppState();
      expect(s.value(''), isNull);
      expect(s.value('nope'), isNull);
    });
  });

  group('WidgetConfigDialog', () {
    WidgetType typeFrom(List<Map<String, dynamic>> fields) =>
        WidgetType.fromJson({
          'name': 'Demo',
          'fields': [
            for (final f in fields)
              {
                'label': f['name'],
                'default': null,
                'min': null,
                'max': null,
                'step': null,
                'options': <String>[],
                'group': null,
                'description': '',
                'required': false,
                ...f,
              }
          ],
        });

    Future<void> pumpField(WidgetTester tester, Map<String, dynamic> f) async {
      await tester.pumpWidget(MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(
            body: WidgetConfigDialog(type: typeFrom([f]), state: AppState())),
      ));
      await tester.pumpAndSettle();
    }

    /// Opens the dialog in a real route so the saved spec can be read back.
    Future<WidgetSpec?> pumpAndSave(
        WidgetTester tester, Map<String, dynamic> f,
        {required Future<void> Function(WidgetTester) edit}) async {
      WidgetSpec? saved;
      await tester.pumpWidget(MaterialApp(
        theme: darkAppTheme,
        home: Builder(builder: (context) {
          return Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                saved = await showDialog<WidgetSpec>(
                  context: context,
                  builder: (_) =>
                      WidgetConfigDialog(type: typeFrom([f]), state: AppState()),
                );
              },
              child: const Text('open'),
            ),
          );
        }),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await edit(tester);
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      return saved;
    }

    // One field per case: a single scrollable list would push later fields out
    // of the viewport and make the assertions depend on the dialog's height.
    testWidgets('signal fields get a searchable picker', (tester) async {
      await pumpField(tester, {'name': 's', 'type': 'signal', 'label': 'Signal'});
      expect(find.byType(Autocomplete<String>), findsOneWidget);
      expect(find.text('No MF4 file loaded'), findsOneWidget);
    });

    testWidgets('bool fields get a switch reflecting the default',
        (tester) async {
      await pumpField(tester,
          {'name': 'b', 'type': 'bool', 'label': 'Aktiv', 'default': true});
      expect(find.text('Aktiv'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('combo fields offer exactly the schema options',
        (tester) async {
      await pumpField(tester, {
        'name': 'm', 'type': 'combo', 'label': 'Modus',
        'options': ['A', 'B'], 'default': 'A',
      });
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('B'), findsOneWidget);
    });

    testWidgets('colour fields offer swatches', (tester) async {
      await pumpField(tester,
          {'name': 'c', 'type': 'color', 'label': 'Color', 'default': '#FF6B1A'});
      expect(find.text('Color'), findsOneWidget);
      expect(find.byType(InkWell), findsWidgets);
    });

    testWidgets('a valid number reaches the saved widget', (tester) async {
      final saved = await pumpAndSave(
        tester,
        {'name': 'n', 'type': 'int', 'label': 'Anzahl', 'default': 5},
        edit: (t) async {
          await t.enterText(find.widgetWithText(TextFormField, '5'), '12');
          await t.pump();
        },
      );
      expect(saved!.params['n'], 12);
    });

    testWidgets('an unparseable number keeps the last good value',
        (tester) async {
      // Otherwise a half-typed "-" or a stray letter writes null into the
      // config and the widget renders blank on the next load.
      final saved = await pumpAndSave(
        tester,
        {'name': 'n', 'type': 'int', 'label': 'Anzahl', 'default': 5},
        edit: (t) async {
          await t.enterText(find.widgetWithText(TextFormField, '5'), 'abc');
          await t.pump();
        },
      );
      expect(saved!.params['n'], 5);
    });

    testWidgets('the widget id and type land on the saved spec',
        (tester) async {
      final saved = await pumpAndSave(
        tester,
        {'name': 't', 'type': 'text', 'label': 'Text', 'default': 'hi'},
        edit: (t) async {},
      );
      expect(saved!.type, 'Demo');
      expect(saved.id, isNotEmpty);
      expect(saved.params['t'], 'hi');
    });

    testWidgets('a field with no schema default still starts from the type',
        (tester) async {
      final type = typeFrom([
        {'name': 'n', 'type': 'int', 'label': 'Anzahl', 'default': 5},
      ]);
      expect(type.defaults['n'], 5);
    });
  });
}
