import 'dart:convert';
import 'dart:typed_data';

import 'package:trace_overlay/bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Two responses as bridge.py writes them: a JSON line, then raw blob bytes.
  // The float bytes include 0x0A, which must not be taken for a line end.
  final floats = Float32List.fromList([1.0, 8.5e-45, -3.25]);
  final wire = <int>[
    ...utf8.encode('{"id": 1, "ok": true, "result": {"v": {"\$bin": 0}, '
        '"n": [{"\$bin": 1}]}, "bin": [12, 2]}\n'),
    ...floats.buffer.asUint8List(),
    7, 9,
    ...utf8.encode('{"id": 2, "ok": true, "result": {"pong": true}}\n'),
  ];

  List<Map<String, dynamic>> feed(int chunk) {
    final got = <Map<String, dynamic>>[];
    final r = FrameReader();
    for (var i = 0; i < wire.length; i += chunk) {
      r.add(wire.sublist(i, (i + chunk).clamp(0, wire.length)), got.add);
    }
    return got;
  }

  for (final chunk in [1, 5, 1000]) {
    test('reassembles messages from $chunk-byte chunks', () {
      final got = feed(chunk);
      expect(got.length, 2);
      final v = (got[0]['result']['v'] as Uint8List).buffer.asFloat32List();
      expect(v, floats);
      expect(got[0]['result']['n'][0], [7, 9]);
      expect(got[0].containsKey('bin'), isFalse);
      expect(got[1], {'id': 2, 'ok': true, 'result': {'pong': true}});
    });
  }
}
