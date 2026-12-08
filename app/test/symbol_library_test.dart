import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trace_overlay/dialogs/symbol_library.dart';

void main() {
  test('the shipped index lists existing files, each with a license', () {
    final index = File('../assets/icons/symbols.json');
    final all = [
      for (final j in jsonDecode(index.readAsStringSync()) as List)
        LibrarySymbol.fromJson((j as Map).cast<String, dynamic>()),
    ];
    expect(all, isNotEmpty);
    for (final s in all) {
      expect(File('../${s.path}').existsSync(), isTrue, reason: s.path);
      expect(s.license, isNotEmpty, reason: s.path);
    }
  });

  testWidgets('picking a symbol returns its config path', (tester) async {
    const symbols = [
      LibrarySymbol('Wheel', 'assets/icons/tabler/wheel.png', 'Tabler', 'MIT'),
      LibrarySymbol('Fan', 'assets/icons/fan.png', 'TraceOverlay', 'MIT'),
    ];
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              picked = await pickSymbol(context, symbols: symbols),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tabler (MIT)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('assets/icons/fan.png')));
    await tester.pumpAndSettle();
    expect(picked, 'assets/icons/fan.png');
  });
}
