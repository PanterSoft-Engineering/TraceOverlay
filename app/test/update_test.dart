import 'package:trace_overlay/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isNewer compares dotted versions numerically', () {
    expect(isNewer('1.10.0', '1.9.3'), isTrue);
    expect(isNewer('v1.2.0', '1.2'), isFalse);
    expect(isNewer('1.2.1', 'v1.2'), isTrue);
    expect(isNewer('1.0.0', '1.0.1'), isFalse);
  });

  const a = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const b = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
  const sums = '$a  TraceOverlay-macos-arm64.dmg\n'
      '$b *TraceOverlay-windows-x64-setup.exe\n';

  test('expectedSha256 finds the asset in sha256sum output', () {
    expect(expectedSha256(sums, 'TraceOverlay-macos-arm64.dmg'), a);
    expect(expectedSha256(sums, 'TraceOverlay-windows-x64-setup.exe'), b.toLowerCase());
  });

  test('expectedSha256 is null for an asset the sums do not list', () {
    expect(expectedSha256(sums, 'TraceOverlay-linux-x86_64.AppImage'), isNull);
    expect(expectedSha256('', 'TraceOverlay-macos-arm64.dmg'), isNull);
    expect(expectedSha256('nothex  TraceOverlay-macos-arm64.dmg', 'TraceOverlay-macos-arm64.dmg'), isNull);
  });
}
