import 'package:trace_overlay/dialogs/export_range.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('markers set export start and end', (tester) async {
    (double, double)? result;
    await tester.pumpWidget(MaterialApp(
      // The test font draws every glyph 1em wide; halve it to real widths.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(0.5),
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showExportRangeDialog(
            context,
            duration: 100,
            position: 0,
            markers: const [10, 40],
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start = Marker ▾'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('00:10.00').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('= Marker ▾').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('00:40.00').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(result, (10.0, 40.0));
  });
}
