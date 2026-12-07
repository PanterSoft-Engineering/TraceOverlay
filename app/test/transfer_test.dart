import 'dart:convert';

import 'package:trace_overlay/bridge.dart';
import 'package:trace_overlay/dialogs/widget_transfer.dart';
import 'package:trace_overlay/model.dart';
import 'package:flutter_test/flutter_test.dart';

const known = {'Text Widget', 'Gauge Widget'};
String identity(String s) => s;

WidgetSpec spec(String id, {double rx = .1, double ry = .2}) => WidgetSpec(
      id: id,
      type: 'Text Widget',
      params: {'signal_name': 'V', 'text': id},
      rx: rx,
      ry: ry,
    );

void main() {
  group('WidgetTransfer export format', () {
    test('matches the keys MainWindow._create_export_data writes', () {
      final data = WidgetTransfer.exportData([spec('a'), spec('b')]);
      expect(data.keys, containsAll([
        'widget_configs', 'widget_positions',
        'export_version', 'export_timestamp', 'widget_count',
      ]));
      expect(data['export_version'], '1.0');
      expect(data['widget_count'], 2);
      expect((data['widget_configs'] as List).first,
          {'widget_id': 'a', 'widget_type': 'Text Widget',
           'parameters': {'signal_name': 'V', 'text': 'a'},
           'processing_code': '',
           'x': .1, 'y': .2});
      expect(data['widget_positions'], {'a': [.1, .2], 'b': [.1, .2]});
    });

    test('a written layout reads back identically', () {
      final json = jsonEncode(
          WidgetTransfer.exportData([spec('a', rx: .3, ry: .7)]));
      final back = WidgetTransfer.parse(json, known, identity);
      expect(back.skipped, 0);
      expect(back.widgets.single.id, 'a');
      expect(back.widgets.single.rx, .3);
      expect(back.widgets.single.ry, .7);
      expect(back.widgets.single.params['text'], 'a');
    });

    test('processing code and field mappings survive the round trip', () {
      final src = spec('a')
        ..code = 'x = 1'
        ..fieldCode['signal_name'] = 'kmh = v * 3.6'
        ..fieldOutput['signal_name'] = 'kmh';
      final w = WidgetTransfer.parse(
              jsonEncode(WidgetTransfer.exportData([src])), known, identity)
          .widgets
          .single;
      expect(w.code, 'x = 1');
      expect(w.fieldCode['signal_name'], 'kmh = v * 3.6');
      expect(w.fieldOutput['signal_name'], 'kmh');
    });
  });

  group('WidgetTransfer.parse robustness', () {
    test('skips a widget whose type nobody registered', () {
      // Otherwise it is added and renders as an invisible box.
      final json = jsonEncode({
        'widget_configs': [
          {'widget_id': 'a', 'widget_type': 'Text Widget', 'parameters': {}},
          {'widget_id': 'b', 'widget_type': 'Ghost Widget', 'parameters': {}},
        ],
        'widget_positions': {},
      });
      final r = WidgetTransfer.parse(json, known, identity);
      expect(r.widgets.map((w) => w.id), ['a']);
      expect(r.skipped, 1);
    });

    test('a malformed entry does not lose the rest of the file', () {
      final json = jsonEncode({
        'widget_configs': [
          'not an object',
          {'widget_id': 'ok', 'widget_type': 'Text Widget', 'parameters': {}},
          {'widget_type': 42},
        ],
        'widget_positions': {},
      });
      final r = WidgetTransfer.parse(json, known, identity);
      expect(r.widgets.map((w) => w.id), ['ok']);
      expect(r.skipped, 2);
    });

    test('a bad position falls back instead of placing at NaN', () {
      final json = jsonEncode({
        'widget_configs': [
          {'widget_id': 'a', 'widget_type': 'Text Widget', 'parameters': {}}
        ],
        'widget_positions': {'a': 'nonsense'},
      });
      final w = WidgetTransfer.parse(json, known, identity).widgets.single;
      expect(w.rx.isNaN, isFalse);
      expect(w.rx, inInclusiveRange(0, 1));
    });

    test('an out-of-range position is clamped onto the video', () {
      final json = jsonEncode({
        'widget_configs': [
          {'widget_id': 'a', 'widget_type': 'Text Widget', 'parameters': {}}
        ],
        'widget_positions': {'a': [-3, 42]},
      });
      final w = WidgetTransfer.parse(json, known, identity).widgets.single;
      expect(w.rx, 0.0);
      expect(w.ry, 1.0);
    });

    test('ids are renamed through the supplied allocator', () {
      final json = jsonEncode({
        'widget_configs': [
          {'widget_id': 'a', 'widget_type': 'Text Widget', 'parameters': {}}
        ],
        'widget_positions': {'a': [.5, .5]},
      });
      final w =
          WidgetTransfer.parse(json, known, (id) => '${id}_1').widgets.single;
      expect(w.id, 'a_1');
      // Positions are keyed by the *original* id, so the lookup must happen
      // before renaming or every imported widget lands at the default spot.
      expect(w.rx, .5);
    });

    test('an empty or non-object document yields nothing, not an exception', () {
      expect(WidgetTransfer.parse('[]', known, identity).widgets, isEmpty);
      expect(WidgetTransfer.parse('{}', known, identity).widgets, isEmpty);
    });
  });

  group('PresetDialog', () {
    Preset preset(List<Map<String, dynamic>> widgets) => Preset.fromJson({
          'name': 'P',
          'description': 'd',
          'widgets': widgets,
        });

    test('counts signal parameters still needing assignment', () {
      final p = preset([
        {'widget_type': 'Text Widget',
         'parameters': {'signal_name': '', 'text': 'x'}},
        {'widget_type': 'Gauge Widget',
         'parameters': {'signal_name': 'V', 'label': ''}},
        {'widget_type': 'Text Widget',
         'parameters': {'gps_lat_signal': null, 'gps_lon_signal': ''}},
      ]);
      // Empty non-signal fields (label) must not be counted.
      expect(PresetDialog.unassignedSignals(p.widgets), 3);
    });

    test('a fully configured preset reports none outstanding', () {
      final p = preset([
        {'widget_type': 'Text Widget', 'parameters': {'signal_name': 'V'}}
      ]);
      expect(PresetDialog.unassignedSignals(p.widgets), 0);
    });
  });
}
