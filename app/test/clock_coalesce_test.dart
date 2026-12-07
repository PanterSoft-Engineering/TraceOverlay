import 'package:flutter_test/flutter_test.dart';
import 'package:trace_overlay/model.dart';

void main() {
  testWidgets('clock ticks once per frame, not once per position report',
      (tester) async {
    final state = AppState();
    var ticks = 0;
    state.clock.addListener(() => ticks++);

    for (var i = 1; i <= 10; i++) {
      state.setVideoTime(i / 100);
    }
    expect(state.videoTime, closeTo(0.10, 1e-9), reason: 'time stays current');
    expect(ticks, 0, reason: 'nothing repaints before the frame');

    await tester.pump();
    expect(ticks, 1);
    expect(state.clock.value, closeTo(0.10, 1e-9), reason: 'latest wins');
  });
}
