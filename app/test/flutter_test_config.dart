import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:trace_overlay/l10n.dart';

/// Runs before every test file: the catalogs the app loads in main().
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadCatalogs();
  await testMain();
}
