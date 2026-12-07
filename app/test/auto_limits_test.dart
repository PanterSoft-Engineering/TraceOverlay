import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/dialogs/widget_config.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SignalInfo sig(String name, double min, double max) => SignalInfo.fromJson({
      'name': name, 'unit': '', 'count': 10,
      'min': min, 'max': max, 't0': 0.0, 't1': 10.0,
    });

WidgetType type(String name, List<Map<String, dynamic>> fields) =>
    WidgetType.fromJson({'name': name, 'fields': fields});

Map<String, dynamic> field(String name, String type,
        {Object? def, String group = 'Allgemein'}) =>
    {
      'name': name, 'label': name, 'type': type, 'default': def,
      'group': group, 'description': '', 'options': const [],
      'min': null, 'max': null, 'required': false,
    };

final gaugeLike = type('Gauge Widget', [
  field('signal_name', 'signal', def: ''),
  field('min_value', 'float', def: 0.0),
  field('max_value', 'float', def: 100.0),
  field('size', 'int', def: 160),
]);

Future<WidgetConfigDialogState> open(
  WidgetTester tester, {
  required WidgetType t,
  List<SignalInfo> signals = const [],
  Map<String, dynamic>? existing,
}) async {
  final state = AppState()..signals = signals;
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: darkAppTheme,
    home: Scaffold(
      body: WidgetConfigDialog(
        state: state,
        type: t,
        existing: existing == null
            ? null
            : WidgetSpec(id: 'w', type: t.name, params: existing),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return tester.state<WidgetConfigDialogState>(
      find.byType(WidgetConfigDialog));
}

/// A signal table as `SignalTableWidget.get_config_schema` declares it: six
/// signal slots, each with its own label.
final tableLike = type('Signal Table Widget', [
  for (var i = 1; i <= 6; i++) ...[
    field('signal${i}_name', 'signal', def: '', group: 'Signale'),
    field('label$i', 'text', def: '', group: 'Signale'),
  ],
]);

void main() {
  group('Auto min/max pair detection', () {
    testWidgets('finds min/max pairs by name', (tester) async {
      final d = await open(tester, t: gaugeLike);
      expect(d.autoLimitPairs, [('min_value', 'max_value')]);
    });

    testWidgets('an unpaired max is not a signal limit', (tester) async {
      // max_points and max_angle_left are settings, not limits: filling them
      // from the signal range would be nonsense.
      final d = await open(
          tester,
          t: type('Chart Widget', [
            field('signal1_name', 'signal', def: ''),
            field('max_points', 'int', def: 100),
            field('max_angle_left', 'float', def: -90.0),
          ]));
      expect(d.autoLimitPairs, isEmpty);
    });

    testWidgets('every pair in the schema is found', (tester) async {
      final d = await open(
          tester,
          t: type('Dual Bar Widget', [
            field('signal1_name', 'signal', def: ''),
            field('green_min_val', 'float', def: 0.0),
            field('green_max_val', 'float', def: 100.0),
            field('red_min_val', 'float', def: 0.0),
            field('red_max_val', 'float', def: 100.0),
          ]));
      expect(d.autoLimitPairs.length, 2);
    });

    testWidgets('a widget with no signal field gets no checkbox',
        (tester) async {
      final d = await open(
          tester,
          t: type('Zoom Widget', [
            field('y_min', 'float', def: 0.0),
            field('y_max', 'float', def: 1.0),
          ]));
      expect(d.autoLimitPairs, isEmpty);
      expect(find.text('Min/Max automatisch aus Signaldaten'), findsNothing);
    });

    testWidgets('a widget with its own auto limits is left alone',
        (tester) async {
      // The course widget has auto_gradient_limits; a second competing switch
      // would fight it.
      final d = await open(
          tester,
          t: type('Course Widget', [
            field('signal_name', 'signal', def: ''),
            field('gradient_min', 'float', def: 0.0),
            field('gradient_max', 'float', def: 1.0),
            field('auto_gradient_limits', 'bool', def: false),
          ]));
      expect(d.autoLimitPairs, isEmpty);
    });
  });

  group('Applying the limits', () {
    testWidgets('the checkbox fills min and max from the signal',
        (tester) async {
      final d = await open(tester,
          t: gaugeLike,
          signals: [sig('V', -12.5, 987.0)],
          existing: {'signal_name': 'V', 'min_value': 0.0, 'max_value': 100.0});
      await tester.tap(find.text('Min/Max automatisch aus Signaldaten'));
      await tester.pumpAndSettle();
      expect(d.result().params['min_value'], -12.5);
      expect(d.result().params['max_value'], 987.0);
    });

    testWidgets('the limits span every selected signal', (tester) async {
      final d = await open(
          tester,
          t: type('Dual Bar Widget', [
            field('signal1_name', 'signal', def: ''),
            field('signal2_name', 'signal', def: ''),
            field('green_min_val', 'float', def: 0.0),
            field('green_max_val', 'float', def: 100.0),
          ]),
          signals: [sig('A', 5, 20), sig('B', -3, 9)],
          existing: {'signal1_name': 'A', 'signal2_name': 'B'});
      d.applyAutoLimits();
      expect(d.result().params['green_min_val'], -3);
      expect(d.result().params['green_max_val'], 20);
    });

    testWidgets('an unloaded signal leaves the limits alone', (tester) async {
      final d = await open(tester,
          t: gaugeLike,
          existing: {'signal_name': 'nope', 'min_value': 1.0, 'max_value': 2.0});
      expect(d.signalLimits(), isNull);
      d.applyAutoLimits();
      expect(d.result().params['min_value'], 1.0);
      expect(d.result().params['max_value'], 2.0);
    });

    testWidgets('the fields lock while the checkbox is on', (tester) async {
      final d = await open(tester,
          t: gaugeLike,
          signals: [sig('V', 0, 50)],
          existing: {'signal_name': 'V'});
      expect(d.lockedByAutoLimits('min_value'), isFalse);
      expect(d.lockedByAutoLimits('size'), isFalse);
      await tester.tap(find.text('Min/Max automatisch aus Signaldaten'));
      await tester.pumpAndSettle();
      expect(d.lockedByAutoLimits('min_value'), isTrue);
      expect(d.lockedByAutoLimits('max_value'), isTrue);
      expect(d.lockedByAutoLimits('size'), isFalse,
          reason: 'only limit fields are filled automatically');
    });

    testWidgets('the choice is saved with the widget', (tester) async {
      final d = await open(tester,
          t: gaugeLike,
          signals: [sig('V', 0, 50)],
          existing: {'signal_name': 'V'});
      await tester.tap(find.text('Min/Max automatisch aus Signaldaten'));
      await tester.pumpAndSettle();
      expect(d.result().params['auto_min_max'], true);
    });

    testWidgets('turning it off unlocks the fields but keeps the values',
        (tester) async {
      final d = await open(tester,
          t: gaugeLike,
          signals: [sig('V', 0, 50)],
          existing: {'signal_name': 'V'});
      await tester.tap(find.text('Min/Max automatisch aus Signaldaten'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Min/Max automatisch aus Signaldaten'));
      await tester.pumpAndSettle();
      expect(d.lockedByAutoLimits('min_value'), isFalse);
      expect(d.result().params['max_value'], 50);
    });
  });
  group('Signal slots', () {
    final chartLike = type('Chart Widget', [
      for (var i = 1; i <= 4; i++) ...[
        field('signal${i}_name', 'signal', def: ''),
        field('signal${i}_color', 'color', def: '#00FF00'),
      ],
    ]);

    testWidgets('empty slots stay behind the + button', (tester) async {
      await open(tester, t: chartLike);
      expect(find.text('signal1_name'), findsOneWidget);
      expect(find.text('signal2_name'), findsNothing);
      expect(find.text('Signal hinzufügen'), findsOneWidget);
    });

    testWidgets('+ reveals the next slot', (tester) async {
      await open(tester, t: chartLike);
      await tester.tap(find.text('Signal hinzufügen'));
      await tester.pumpAndSettle();
      expect(find.text('signal2_name'), findsOneWidget);
      expect(find.text('signal3_name'), findsNothing);
    });

    testWidgets('filled slots are shown when the dialog opens', (tester) async {
      await open(tester, t: chartLike, existing: {
        'signal1_name': 'a', 'signal3_name': 'b',
      });
      expect(find.text('signal3_name'), findsOneWidget);
      expect(find.text('signal4_name'), findsNothing);
    });

    testWidgets('the last slot drops the + button', (tester) async {
      await open(tester, t: chartLike, existing: {'signal4_name': 'a'});
      expect(find.text('Signal hinzufügen'), findsNothing);
    });
  });

  group('Numbered slots reveal together', () {
    /// Labels of the text fields the form is showing.
    List<String> shown(WidgetTester tester) => [
          for (final f in tester.widgetList<TextField>(find.byType(TextField)))
            '${f.decoration?.labelText}'
        ];

    testWidgets('a label belongs to its signal, not to the form',
        (tester) async {
      // All six labels used to show under a single signal slot: slotOf did
      // not recognise `label3`, so every label counted as slot 0.
      await open(tester, t: tableLike);
      expect(shown(tester).where((l) => l.startsWith('signal')), hasLength(1));
      expect(shown(tester).where((l) => l.startsWith('label')), hasLength(1));
    });

    testWidgets('a filled signal brings its own label along', (tester) async {
      await open(tester, t: tableLike, existing: {
        'signal1_name': 'RPM',
        'signal2_name': 'Speed',
      });
      expect(shown(tester).where((l) => l.startsWith('signal')), hasLength(2));
      expect(shown(tester).where((l) => l.startsWith('label')),
          ['label1', 'label2']);
    });

    testWidgets('slotOf reads both halves of a slot', (tester) async {
      expect(WidgetConfigDialogState.slotOf('signal3_name'), 3);
      expect(WidgetConfigDialogState.slotOf('signal3_color'), 3);
      expect(WidgetConfigDialogState.slotOf('label3'), 3);
      expect(WidgetConfigDialogState.slotOf('max_points'), isNull);
      expect(WidgetConfigDialogState.slotOf('label'), isNull);
    });
  });
}
