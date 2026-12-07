import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/dialogs/widget_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> f(String name, String type, {Object? def}) => {
      'name': name, 'label': name, 'type': type, 'default': def,
      'group': 'Allgemein', 'description': '', 'options': const [],
      'min': null, 'max': null, 'required': false,
    };

WidgetType t(String name, List<Map<String, dynamic>> fields) =>
    WidgetType.fromJson({'name': name, 'fields': fields});

void main() {
  // Every type the renderer knows must preview without data loaded: the
  // chooser draws them all before an MF4 is open.
  final types = [
    t('Text Widget', [f('signal_name', 'signal', def: '')]),
    t('Gauge Widget', [
      f('signal_name', 'signal', def: ''),
      f('min_value', 'float', def: 0.0),
      f('max_value', 'float', def: 100.0),
    ]),
    t('Single Bar Widget', [f('signal_name', 'signal', def: '')]),
    t('Dual Bar Widget', [
      f('signal1_name', 'signal', def: ''),
      f('signal2_name', 'signal', def: ''),
    ]),
    t('AWD Distribution Widget', [
      for (final n in ['fl', 'fr', 'rl', 'rr']) f('${n}_signal', 'signal', def: '')
    ]),
    t('G-Force Widget', [
      f('gforce_x_signal', 'signal', def: ''),
      f('gforce_y_signal', 'signal', def: ''),
      f('max_value', 'float', def: 1.0),
    ]),
    t('Indicator Widget', [f('signal_name', 'signal', def: '')]),
    t('Shift Light Widget', [f('signal_name', 'signal', def: '')]),
    t('Signal Table Widget', [f('signal1_name', 'signal', def: '')]),
    t('Chart Widget', [
      f('signal1_name', 'signal', def: ''),
      f('y_min', 'float', def: 0.0),
      f('y_max', 'float', def: 1.0),
    ]),
    t('Course Widget', [
      f('gps_lat_signal', 'signal', def: ''),
      f('gps_lon_signal', 'signal', def: ''),
    ]),
    t('Rotation Widget', [f('signal_name', 'signal', def: '')]),
    t('Zoom Widget', const []),
    t('State Widget', [f('signal_name', 'signal', def: '')]),
    t('Lap Timer Widget', const []),
    t('Clock Widget', const []),
    t('Corner Widget', [
      for (final n in ['fl', 'fr', 'rl', 'rr']) f('${n}_signal', 'signal', def: '')
    ]),
    t('XY Widget', [
      f('x_signal', 'signal', def: ''),
      f('y_signal', 'signal', def: ''),
    ]),
  ];

  testWidgets('every widget type previews with demo data', (tester) async {
    for (final type in types) {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: Center(child: widgetTypePreview(type)))));
      expect(tester.takeException(), isNull, reason: type.name);
    }
  });

  testWidgets('data-driven previews show values, not empty frames',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: widgetTypePreview(types[8], width: 200, height: 120)))));
    // Signal table with no signal names would render nothing at all.
    expect(find.textContaining('signal1_name'), findsOneWidget);
  });
}
