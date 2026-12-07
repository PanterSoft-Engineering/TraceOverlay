import 'package:trace_overlay/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isNewer compares dotted versions numerically', () {
    expect(isNewer('1.10.0', '1.9.3'), isTrue);
    expect(isNewer('v1.2.0', '1.2'), isFalse);
    expect(isNewer('1.2.1', 'v1.2'), isTrue);
    expect(isNewer('1.0.0', '1.0.1'), isFalse);
  });
}
