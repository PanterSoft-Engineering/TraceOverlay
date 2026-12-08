import 'dart:convert';

import 'package:flutter/services.dart';

/// Translation layer. English is the source language: every UI string is
/// written in English at its call site, `tr('Load Video')`, and that text is
/// the key into the other languages' catalogs.
///
/// A language is one file, `assets/l10n/<code>.json`, mapping English to the
/// translation plus `"_language"`, its own name for the settings menu. Files
/// there are found at start; nothing else needs registering. A missing entry
/// shows the English text, so a half-done catalog still works.
/// `test/l10n_test.dart` lists what a catalog is missing.

/// UI language code, from the 'language' preference. TraceOverlayApp sets it
/// on every rebuild, which every settings change triggers.
String uiLanguage = 'en';

/// Loaded catalogs by language code. English has none: it is the source.
final Map<String, Map<String, String>> catalogs = {};

/// Language code -> its own name, for the language setting.
Map<String, String> get languages => {
      'en': 'English',
      for (final e in catalogs.entries) e.key: e.value['_language'] ?? e.key,
    };

/// [en] in the current language, with `{name}` placeholders filled from [args].
String tr(String en, [Map<String, Object?> args = const {}]) {
  var s = catalogs[uiLanguage]?[en] ?? en;
  for (final e in args.entries) {
    s = s.replaceAll('{${e.key}}', '${e.value}');
  }
  return s;
}

/// Reads every `assets/l10n/*.json` bundled with the app.
Future<void> loadCatalogs([AssetBundle? bundle]) async {
  bundle ??= rootBundle;
  final manifest = await AssetManifest.loadFromAssetBundle(bundle);
  for (final path in manifest.listAssets()) {
    final m = RegExp(r'^assets/l10n/([\w-]+)\.json$').firstMatch(path);
    if (m == null) continue;
    final json = jsonDecode(await bundle.loadString(path)) as Map;
    catalogs[m[1]!] = json.cast<String, String>();
  }
}
