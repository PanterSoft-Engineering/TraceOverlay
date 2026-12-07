import 'dart:async';

import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/video.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('In/Out never cross; clearing markers resets them', () {
    final s = AppState()..setExportPoint(inAt: 10, outAt: 20);
    expect((s.exportIn, s.exportOut), (10, 20));
    s.setExportPoint(inAt: 25); // past Out -> Out dropped
    expect((s.exportIn, s.exportOut), (25, null));
    s.setExportPoint(outAt: 5); // before In -> In dropped
    expect((s.exportIn, s.exportOut), (null, 5));
    s.clearMarkers();
    expect((s.exportIn, s.exportOut), (null, null));
  });

  testWidgets('timeline shows draggable export handles', (tester) async {
    final state = AppState()..setExportPoint(inAt: 2, outAt: 6);
    final playback = VideoPlayback.detached(state)
      ..duration = const Duration(seconds: 10);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: TransportBar(playback: playback)),
    ));
    final handles = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').contains('Ziehen'));
    expect(handles, findsNWidgets(2));
    await tester.drag(handles.first, const Offset(40, 0));
    expect(state.exportIn, greaterThan(2));
    expect(playback.position.inMicroseconds / 1e6,
        closeTo(state.exportIn!, 1e-3));
  });

  testWidgets('dragging the range runs the newest seek, not the backlog',
      (tester) async {
    // mpv decodes each exact seek; queuing one per slider step made the
    // preview trail the thumb.
    final playback = VideoPlayback.detached(AppState());
    final ran = <int>[];
    final busy = Completer<void>();
    playback.debugSeek = (to) {
      ran.add(to.inSeconds);
      return ran.length == 1 ? busy.future : Future.value();
    };
    final first = playback.seek(const Duration(seconds: 1));
    for (var s = 2; s <= 9; s++) {
      playback.seek(Duration(seconds: s));
    }
    expect(playback.position, const Duration(seconds: 9),
        reason: 'the clock follows the thumb straight away');
    busy.complete();
    await first;
    expect(ran, [1, 9]);
  });
}
