import 'package:trace_overlay/dialogs/widget_manage.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show stateWith, textWidget;

Future<AppState> openManage(WidgetTester tester, {int widgets = 3}) async {
  final state = stateWith(
    signalCount: 2,
    widgets: [for (var i = 0; i < widgets; i++) textWidget('w$i')],
  );
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: darkAppTheme,
    home: Scaffold(body: WidgetManageDialog(state: state)),
  ));
  await tester.pumpAndSettle();
  return state;
}

void main() {
  group('Alle entfernen asks first', () {
    testWidgets('nothing is removed until it is confirmed', (tester) async {
      // The button wipes a layout that cannot be rebuilt from anywhere.
      final state = await openManage(tester);
      await tester.tap(find.text('Remove All'));
      await tester.pumpAndSettle();
      expect(find.text('Remove all widgets?'), findsOneWidget);
      expect(state.widgets.length, 3, reason: 'removed before confirming');
    });

    testWidgets('cancelling keeps every widget', (tester) async {
      final state = await openManage(tester);
      await tester.tap(find.text('Remove All'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(state.widgets.length, 3);
    });

    testWidgets('sits top right, away from Schließen', (tester) async {
      await openManage(tester);
      final remove = tester.getCenter(find.text('Remove All'));
      final title = tester.getCenter(find.text('Manage Widgets'));
      final close = tester.getCenter(find.text('Close'));
      expect(remove.dy, closeTo(title.dy, 8), reason: 'in the title row');
      expect(remove.dx, greaterThan(title.dx));
      expect(close.dy - remove.dy, greaterThan(300));
    });

    testWidgets('confirming removes them', (tester) async {
      final state = await openManage(tester);
      await tester.tap(find.text('Remove All'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(state.widgets, isEmpty);
    });

    testWidgets('the prompt says how many will go', (tester) async {
      await openManage(tester, widgets: 7);
      await tester.tap(find.text('Remove All'));
      await tester.pumpAndSettle();
      expect(find.textContaining('7 widgets'), findsOneWidget);
    });

    testWidgets('with nothing placed the button is disabled', (tester) async {
      await openManage(tester, widgets: 0);
      final button = tester.widget<TextButton>(find.ancestor(
          of: find.text('Remove All'),
          matching: find.byWidgetPredicate((w) => w is TextButton)));
      expect(button.onPressed, isNull);
    });
  });
}
