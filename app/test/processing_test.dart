import 'package:trace_overlay/dialogs/processing.dart';
import 'package:trace_overlay/model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each field keeps its own code through a config round-trip', () {
    final w = WidgetSpec(
      id: 'chart',
      type: 'Chart Widget',
      params: {'signal1_name': '= chart.signal1_name'},
      fieldCode: {'signal1_name': 'speed * 3.6', 'signal2_name': 'rpm / 60'},
      fieldOutput: {'signal1_name': 'kmh'},
    );
    final back = WidgetSpec.fromConfig(w.toConfig());
    expect(back.fieldCode,
        {'signal1_name': 'speed * 3.6', 'signal2_name': 'rpm / 60'});
    // One field's snippet is not the other's.
    expect(back.fieldCode['signal1_name'],
        isNot(back.fieldCode['signal2_name']));
    // And the variable the user picked comes back with it.
    expect(back.fieldOutput['signal1_name'], 'kmh');
  });

  test('a field takes a channel of its own', () {
    // Two widgets, same field: the channels must not collide.
    expect(AppState.channelName('chart', 'signal1_name'),
        isNot(AppState.channelName('gauge', 'signal1_name')));
    expect(AppState.channelName('chart', 'signal1_name'),
        isNot(AppState.channelName('chart', 'signal2_name')));
  });

  test('the PyQt widget-wide code survives a config round-trip', () {
    // It is a sibling of `parameters`, where the PyQt build writes it;
    // dropping it here used to delete the code out of configs made there.
    final w = WidgetSpec(
        id: 'g1', type: 'Gauge Widget', params: {'signal_name': '= kmh'},
        code: 'kmh = speed * 3.6');
    final back = WidgetSpec.fromConfig(w.toConfig());
    expect(back.code, 'kmh = speed * 3.6');
    expect(back.str('signal_name'), '= kmh');
  });

  test('a config without processing code loads with none', () {
    final w = WidgetSpec.fromConfig(
        {'widget_id': 'g1', 'widget_type': 'Gauge Widget', 'parameters': {}});
    expect(w.code, '');
  });

  test('variable names match data_processor.signal_to_variable_name', () {
    expect(ProcessingDialogState.varName('Motor2_TorqueCurrent'),
        'motor2_torquecurrent');
    expect(ProcessingDialogState.varName('Vehicle Speed [km/h]'),
        'vehicle_speed_km_h');
    expect(ProcessingDialogState.varName('4WD'), '_4wd');
    expect(ProcessingDialogState.varName('---'), 'signal_value');
  });

  group('CodeEdits', () {
    TextEditingValue at(String text, int offset) => TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: offset));

    test('tab indents instead of leaving the field', () {
      final v = CodeEdits.tab(at('out = a', 0));
      expect(v.text, '    out = a');
      expect(v.selection.baseOffset, 4);
    });

    test('tab shifts a whole selected block', () {
      final v = CodeEdits.tab(const TextEditingValue(
          text: 'a = 1\nb = 2',
          selection: TextSelection(baseOffset: 0, extentOffset: 11)));
      expect(v.text, '    a = 1\n    b = 2');
      // Still selected, so it can be pressed again.
      expect(v.selection.extentOffset - v.selection.baseOffset, 19);
    });

    test('shift-tab takes one level back off', () {
      expect(CodeEdits.unTab(at('    out = a', 11)).text, 'out = a');
      // Never eats more than one level, or a non-space.
      expect(CodeEdits.unTab(at('  out', 5)).text, 'out');
      expect(CodeEdits.unTab(at('out', 3)).text, 'out');
    });

    test('a new line keeps the indentation', () {
      expect(CodeEdits.newline(at('    x = 1', 9)).text, '    x = 1\n    ');
    });

    test('and adds a level after a colon', () {
      final v = CodeEdits.newline(at('for i in x:', 11));
      expect(v.text, 'for i in x:\n    ');
      expect(v.selection.baseOffset, 16);
    });
  });

  group('CodeController highlighting', () {
    Set<Color?> coloursOf(String code, String part) {
      final marks = CodeController.colours(code);
      final at = code.indexOf(part);
      return marks.sublist(at, at + part.length).toSet();
    }

    test('keywords, numbers and comments each get their own colour', () {
      const code = 'if x > 12:  # note';
      expect(coloursOf(code, 'if').single, isNotNull);
      expect(coloursOf(code, '12').single, isNot(coloursOf(code, 'if').single));
      expect(coloursOf(code, '# note').single,
          isNot(coloursOf(code, '12').single));
    });

    test('a keyword inside a comment stays comment-coloured', () {
      const code = 'x = 1  # if for while';
      expect(coloursOf(code, '# if for while').single,
          coloursOf(code, '#').single);
    });

    test('a keyword inside a string stays string-coloured', () {
      const code = "x = 'if not'";
      expect(coloursOf(code, "'if not'").single, isNotNull);
      expect(coloursOf(code, "'if not'").length, 1);
    });

    test('plain identifiers are left to the base style', () {
      expect(coloursOf('vehicle_speed = 1', 'vehicle_speed').single, isNull);
    });
  });

  group('the variable a field is fed from', () {
    test('a bare expression has just the one', () {
      expect(ProcessingDialogState.candidates('vehicle_speed * 3.6'),
          ['output']);
      expect(ProcessingDialogState.candidates(''), ['output']);
    });

    test('every assignment is offered, in order and once', () {
      expect(
          ProcessingDialogState.candidates('a = speed * 2\nkmh = a * 1.8'),
          ['a', 'kmh']);
      expect(
          ProcessingDialogState.candidates('kmh = a\nkmh = kmh + 1'), ['kmh']);
    });

    test('a comparison is not an assignment', () {
      expect(ProcessingDialogState.candidates('kmh = a\nflag == 1'), ['kmh']);
    });
  });

  test('a computed field is shown by its variable, not its channel key', () {
    final w = WidgetSpec(
      id: 'table',
      type: 'Signal Table Widget',
      params: {'signal1_name': '= table.signal1_name', 'signal2_name': 'RPM'},
      fieldCode: {'signal1_name': 'kmh = speed * 3.6'},
      fieldOutput: {'signal1_name': 'kmh'},
    );
    expect(w.labelFor('signal1_name'), 'kmh');
    // A plain channel still shows its own name.
    expect(w.labelFor('signal2_name'), 'RPM');
  });
}
