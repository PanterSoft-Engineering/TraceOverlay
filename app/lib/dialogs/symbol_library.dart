import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../overlays/painters.dart';

/// One shipped symbol, as listed in assets/icons/symbols.json
/// (written by scripts/symbols_index.py with source and license).
class LibrarySymbol {
  const LibrarySymbol(this.name, this.path, this.source, this.license);

  factory LibrarySymbol.fromJson(Map<String, dynamic> j) => LibrarySymbol(
        j['name'] as String,
        j['path'] as String,
        j['source'] as String,
        j['license'] as String,
      );

  final String name;

  /// Relative to the bridge root, the form configs store.
  final String path;
  final String source, license;
}

/// The shipped symbols; empty when the index is missing.
List<LibrarySymbol> loadSymbols() {
  final index = resolveAsset('assets/icons/symbols.json');
  if (index == null) return const [];
  return [
    for (final j in jsonDecode(index.readAsStringSync()) as List)
      LibrarySymbol.fromJson((j as Map).cast<String, dynamic>()),
  ];
}

/// Lets the user pick a shipped symbol; returns its path, or null.
Future<String?> pickSymbol(BuildContext context,
    {List<LibrarySymbol>? symbols}) {
  final all = symbols ?? loadSymbols();
  final sources = {for (final s in all) '${s.source} (${s.license})'};
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Symbol library')),
      content: SizedBox(
        width: 480,
        height: 360,
        child: Column(
          children: [
            Expanded(
              child: GridView.extent(
                maxCrossAxisExtent: 88,
                children: [
                  for (final s in all)
                    Tooltip(
                      message: s.name,
                      child: InkWell(
                        key: ValueKey(s.path),
                        onTap: () => Navigator.pop(context, s.path),
                        child: Container(
                          margin: const EdgeInsets.all(4),
                          padding: const EdgeInsets.all(10),
                          // Dark tile: the symbols are drawn light for video.
                          color: const Color(0xFF1B1D22),
                          child: _thumb(s.path),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${tr('Sources')}: ${sources.join(', ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
}

Widget _thumb(String path) {
  final file = resolveAsset(path);
  return file == null ? const SizedBox() : Image.file(file);
}
