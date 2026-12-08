import 'package:trace_overlay/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const glyphs = [
  AppIcons.play, AppIcons.pause, AppIcons.skipPrevious, AppIcons.skipNext,
  AppIcons.firstPage, AppIcons.lastPage, AppIcons.bookmarkAdd,
  AppIcons.zoomIn, AppIcons.zoomOut, AppIcons.fit, AppIcons.link,
  AppIcons.move, AppIcons.dashboardAdd, AppIcons.file, AppIcons.clearAll,
  AppIcons.deleteAll, AppIcons.tune, AppIcons.duplicate, AppIcons.delete,
  AppIcons.imageMissing, AppIcons.add, AppIcons.folderOpen, AppIcons.formula,
  AppIcons.check, AppIcons.search, AppIcons.symbols,
];

/// Finds a [AppIcon] by glyph, as `find.byIcon` does for [Icon].
Finder byGlyph(AppGlyph g) =>
    find.byWidgetPredicate((w) => w is AppIcon && w.glyph == g);

void main() {
  testWidgets('AppIcon takes size from IconTheme like Icon', (tester) async {
    await tester.pumpWidget(
      const IconTheme(
        data: IconThemeData(size: 18, color: Colors.orange),
        child: Center(child: AppIcon(AppIcons.play)),
      ),
    );
    expect(tester.getSize(find.byType(AppIcon)), const Size(18, 18));
  });

  testWidgets('every glyph paints', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Wrap(children: [for (final g in glyphs) AppIcon(g, size: 48)]),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(AppIcon), findsNWidgets(glyphs.length));
  });
}
