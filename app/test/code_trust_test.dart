import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trace_overlay/dialogs/code_trust.dart';
import 'package:trace_overlay/l10n.dart';
import 'package:trace_overlay/model.dart';

WidgetSpec plain() =>
    WidgetSpec(id: 'p', type: 'Text Widget', params: {'text': 'p'});

WidgetSpec coded() => plain()
  ..code = 'import os'
  ..fieldCode['signal_name'] = 'kmh = v * 3.6'
  ..fieldOutput['signal_name'] = 'kmh';

/// Runs allowCode inside a page, taps [button] (null: no dialog expected)
/// and returns what allowCode returned.
Future<bool?> run(WidgetTester tester, List<WidgetSpec> widgets,
    String? button) async {
  bool? result;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () async =>
            result = await allowCode(context, widgets, 'layout.cfg'),
        child: const Text('load'),
      ),
    ),
  ));
  await tester.tap(find.text('load'));
  await tester.pumpAndSettle();
  if (button != null) {
    expect(find.textContaining('layout.cfg'), findsOneWidget);
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }
  return result;
}

void main() {
  test('hasCode sees widget-wide and per-field code', () {
    expect(plain().hasCode, isFalse);
    expect((plain()..code = 'x = 1').hasCode, isTrue);
    expect((plain()..fieldCode['f'] = 'y = 2').hasCode, isTrue);
    expect((plain()..fieldCode['f'] = '  ').hasCode, isFalse);
  });

  testWidgets('a file without code loads with no question', (tester) async {
    expect(await run(tester, [plain()], null), isTrue);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Run code keeps the code', (tester) async {
    final w = coded();
    expect(await run(tester, [w, plain()], tr('Code ausführen', 'Run code')),
        isTrue);
    expect(w.hasCode, isTrue);
  });

  testWidgets('Load without code strips every snippet', (tester) async {
    final w = coded();
    expect(
        await run(tester, [w], tr('Ohne Code laden', 'Load without code')),
        isTrue);
    expect(w.hasCode, isFalse);
    expect(w.fieldOutput, isEmpty);
  });

  testWidgets('Cancel stops the load', (tester) async {
    final w = coded();
    expect(await run(tester, [w], tr('Abbrechen', 'Cancel')), isFalse);
    expect(w.hasCode, isTrue);
  });
}
