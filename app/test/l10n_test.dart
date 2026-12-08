import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trace_overlay/l10n.dart';

/// Every English string a `tr('...')` call in lib/ uses literally.
Set<String> uiKeys() {
  final keys = <String>{};
  final call = RegExp(r"""(?<![\w.])tr\(\s*'((?:[^'\\]|\\.)*)'""");
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    for (final m in call.allMatches(f.readAsStringSync())) {
      keys.add(m[1]!
          .replaceAll(r"\'", "'")
          .replaceAll(r'\$', r'$')
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\\', r'\'));
    }
  }
  return keys;
}

Set<String> placeholders(String s) =>
    {for (final m in RegExp(r'\{(\w+)\}').allMatches(s)) m[1]!};

void main() {
  test('catalogs are found and name their language', () {
    expect(catalogs.keys, contains('de'));
    expect(languages['de'], 'Deutsch');
  });

  for (final code in ['de']) {
    test('$code translates every UI string', () {
      expect(uiKeys().length, greaterThan(150)); // the scan still finds calls
      final missing = uiKeys().where((k) => !catalogs[code]!.containsKey(k));
      expect(missing, isEmpty,
          reason: 'add these to assets/l10n/$code.json');
    });

    test('$code keeps every placeholder', () {
      catalogs[code]!.forEach((en, t) {
        if (en.startsWith('_')) return;
        expect(placeholders(t), placeholders(en), reason: en);
      });
    });
  }

  test('a missing entry shows the English text, with its values', () {
    uiLanguage = 'de';
    addTearDown(() => uiLanguage = 'en');
    expect(tr('Not in any catalog {n}', {'n': 3}), 'Not in any catalog 3');
    expect(tr('Configuration loaded: {name}', {'name': 'a.cfg'}),
        'Konfiguration geladen: a.cfg');
  });
}
