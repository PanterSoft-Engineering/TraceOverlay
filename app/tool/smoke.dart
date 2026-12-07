// ignore_for_file: avoid_print -- this is a command-line check, not app code.
// End-to-end check of the Dart <-> Python bridge against a real MF4.
// Run from the repo root: dart run app/tool/smoke.dart [file.mf4]
import 'dart:io';
import 'package:trace_overlay/bridge.dart';

Future<void> main(List<String> args) async {
  final path = args.isEmpty ? 'assets/sample/sample.mf4' : args.first;
  final b = await Bridge.start();
  print('ping -> ${await b.call('ping')}');

  final sw = Stopwatch()..start();
  final sigs = await b.openMf4(path);
  print('open_mf4 -> ${sigs.length} signals in ${sw.elapsedMilliseconds} ms');

  for (final s in sigs.take(3)) {
    sw.reset();
    final c = await b.curve(s.name);
    final mid = (s.t0 + s.t1) / 2;
    print('  ${s.name.padRight(24)} ${c.t.length} pts  '
        '${sw.elapsedMilliseconds} ms  @${mid.toStringAsFixed(2)}s = '
        '${c.at(mid).toStringAsFixed(3)} ${s.unit}');
  }

  sw.reset();
  await b.curve(sigs.first.name);
  print('cached refetch: ${sw.elapsedMicroseconds} us');

  try {
    await b.curve('does_not_exist');
    print('FAIL: missing signal did not raise');
    exit(1);
  } on BridgeError catch (e) {
    print('missing signal -> $e');
  }
  print('ping after error -> ${await b.call('ping')}');

  await b.dispose();
}
