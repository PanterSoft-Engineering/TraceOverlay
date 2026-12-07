import 'package:trace_overlay/l10n.dart';
import 'package:trace_overlay/main.dart';
import 'package:trace_overlay/menus.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/theme.dart';
import 'package:trace_overlay/video.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show stateWith, textWidget;

/// Runs a widget test as macOS.
///
/// Widget tests run as [TargetPlatform.android] unless told otherwise, which
/// takes the in-window MenuBar branch -- not the PlatformMenuBar branch the
/// real app actually uses. The override has to be cleared inside the body:
/// the framework checks for leaked debug variables before tearDown runs.
void macTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<AppMenuBar> pumpMenus(WidgetTester tester, AppState state,
    [VideoPlayback? playback]) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: darkAppTheme,
    home: MainWindow(
        state: state, playback: playback ?? VideoPlayback.detached(state)),
  ));
  await tester.pumpAndSettle();
  return tester.widget<AppMenuBar>(find.byType(AppMenuBar));
}

/// Menu entries, with separator groups flattened.
///
/// `platformItems` wraps runs of entries in [PlatformMenuItemGroup]s, whose own
/// label is empty -- checking the top level alone inspects the wrappers and
/// none of the actual items.
List<PlatformMenuItem> flatten(List<PlatformMenuItem> items) => [
      for (final i in items)
        if (i is PlatformMenuItemGroup) ...flatten(i.members) else i,
    ];

void main() {
  group('Menu accelerators are owned by Flutter, not NSMenu', () {
    macTest('no platform menu item declares a key equivalent',
        (tester) async {
      // NSMenu swallows the key-up of a shortcut it owns, so Flutter's
      // HardwareKeyboard keeps thinking the key is held. Every later press of
      // that key then throws "physical key is already pressed" and key
      // handling stops working for the rest of the session -- which is exactly
      // what pressing Cmd-O used to do.
      final bar = await pumpMenus(tester, stateWith(signalCount: 2));
      var checked = 0;
      for (final entries in bar.menus.values) {
        for (final item in flatten(bar.platformItems(entries))) {
          checked++;
          expect(item.shortcut, isNull,
              reason: '${item.label} must not be a native key equivalent');
        }
      }
      // Groups nest the real items; without flattening this loop sees only
      // wrappers and passes having checked nothing.
      expect(checked, greaterThan(20));
    });

    macTest('every accelerator is bound in Dart instead', (tester) async {
      final bar = await pumpMenus(tester, stateWith(signalCount: 2));
      final declared = [
        for (final entries in bar.menus.values)
          for (final a in entries)
            if (a.key != null && a.run != null) a.key!,
      ];
      expect(declared, isNotEmpty);
      expect(bar.bindings.keys.toSet(), declared.toSet());
      expect(find.byType(CallbackShortcuts), findsOneWidget);
    });

    macTest('the key equivalent still shows in the menu label',
        (tester) async {
      // Losing the native shortcut means losing the right-aligned hint, so it
      // goes into the label instead.
      final bar = await pumpMenus(tester, stateWith(signalCount: 2));
      final datei = flatten(bar.platformItems(bar.menus['Datei']!));
      final open = datei.firstWhere((i) => i.label.startsWith('Video laden'));
      expect(open.label, contains('⌘O'));
    });

    macTest('the macOS build shows the system menu bar', (tester) async {
      await pumpMenus(tester, stateWith(signalCount: 2));
      expect(find.byType(PlatformMenuBar), findsOneWidget);
      expect(find.byType(MenuBar), findsNothing);
    });

    macTest('a shortcut invokes its action', (tester) async {
      final state = stateWith(signalCount: 2, widgets: [textWidget('a')]);
      await pumpMenus(tester, state);
      expect(state.moveMode, isFalse);
      // Cmd-E is "Widgets verschieben".
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(state.moveMode, isTrue);
    });
  });

  group('The in-window menu bar, off macOS', () {
    testWidgets('renders a MenuBar and binds the same shortcuts',
        (tester) async {
      final state = stateWith(signalCount: 2, widgets: [textWidget('a')]);
      await pumpMenus(tester, state);
      expect(find.byType(MenuBar), findsOneWidget);
      expect(find.byType(PlatformMenuBar), findsNothing);
      // Ctrl, not the Windows key, is the command modifier here.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(state.moveMode, isTrue);
    });
  });

  group('shortcutLabel', () {
    void onMac() {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }

    test('renders modifiers in the macOS order', () {
      onMac();
      expect(
          shortcutLabel(
              const SingleActivator(LogicalKeyboardKey.keyO, meta: true)),
          '⌘O');
      expect(
          shortcutLabel(const SingleActivator(LogicalKeyboardKey.keyS,
              meta: true, shift: true)),
          '⇧⌘S');
      expect(
          shortcutLabel(const SingleActivator(LogicalKeyboardKey.digit1,
              control: true, alt: true)),
          '⌃⌥1');
    });

    test('handles punctuation triggers', () {
      onMac();
      expect(
          shortcutLabel(
              const SingleActivator(LogicalKeyboardKey.comma, meta: true)),
          '⌘,');
    });

    test('uses Ctrl, spelled out, off macOS', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(shortcutLabel(cmd(LogicalKeyboardKey.keyO)), 'Strg+O');
      uiLanguage = 'en';
      addTearDown(() => uiLanguage = 'de');
      expect(shortcutLabel(cmd(LogicalKeyboardKey.comma)), 'Ctrl+,');
    });

    test('cmd is Command on macOS', () {
      onMac();
      expect(shortcutLabel(cmd(LogicalKeyboardKey.keyO)), '⌘O');
    });
  });

  group('the playback speed indicator', () {
    /// Labels of the Wiedergabe menu, as the menu bar renders them.
    List<String> rates(AppMenuBar bar) =>
        [for (final e in bar.menus['Wiedergabe']!) e.label];

    macTest('ticks the rate that is actually set', (tester) async {
      final state = stateWith(signalCount: 2);
      final playback = VideoPlayback.detached(state);
      var bar = await pumpMenus(tester, state, playback);
      expect(rates(bar).where((l) => l.contains('✓')), ['100 %  ✓']);

      // setRate notifies the playback, not the state; the menus are built
      // from this window, which used to leave the tick where it was.
      await playback.setRate(1.5);
      await tester.pumpAndSettle();
      bar = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      expect(rates(bar).where((l) => l.contains('✓')), ['150 %  ✓']);
    });

    macTest('never ticks two rates at once', (tester) async {
      final state = stateWith(signalCount: 2);
      final playback = VideoPlayback.detached(state);
      await pumpMenus(tester, state, playback);
      for (final r in [0.25, 2.0, 0.75, 1.0]) {
        await playback.setRate(r);
        await tester.pumpAndSettle();
        final bar = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
        expect(rates(bar).where((l) => l.contains('✓')).single,
            '${(r * 100).round()} %  ✓');
      }
    });
  });
}
