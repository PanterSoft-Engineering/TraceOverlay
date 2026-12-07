import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:flutter_test/flutter_test.dart';

SignalCurve curve(List<double> t, List<double> v) =>
    SignalCurve('x', Float32List.fromList(t), Float32List.fromList(v));

void main() {
  test('interpolates between samples', () {
    final c = curve([0, 1, 2], [0, 10, 20]);
    expect(c.at(0.5), closeTo(5, 1e-4));
    expect(c.at(1.75), closeTo(17.5, 1e-4));
  });

  test('hits sample points exactly', () {
    final c = curve([0, 1, 2], [0, 10, 20]);
    for (var i = 0; i < 3; i++) {
      expect(c.at(i.toDouble()), closeTo(i * 10, 1e-4));
    }
  });

  test('clamps outside the recorded range', () {
    final c = curve([1, 2], [10, 20]);
    expect(c.at(-99), 10);
    expect(c.at(99), 20);
  });

  test('survives duplicate timestamps and single-sample curves', () {
    expect(curve([1, 1, 2], [5, 6, 7]).at(1), 5);
    expect(curve([3], [42]).at(0), 42);
    expect(curve([], []).at(0).isNaN, isTrue);
  });

  test('binary search finds the right span in a long curve', () {
    final n = 10000;
    final c = curve(
      [for (var i = 0; i < n; i++) i.toDouble()],
      [for (var i = 0; i < n; i++) i * 2.0],
    );
    expect(c.at(4321.5), closeTo(8643, 1e-3));
  });
}
