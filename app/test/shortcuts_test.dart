import 'package:trace_overlay/app_icons.dart';
import 'package:trace_overlay/main.dart';
import 'package:trace_overlay/menus.dart';
import 'package:trace_overlay/screens/dash_screen.dart';
import 'package:trace_overlay/screens/sync_screen.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/shortcuts.dart';
import 'package:trace_overlay/theme.dart';
import 'package:trace_overlay/video.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_icons_test.dart' show byGlyph;

import 'screens_test.dart' show stateWith, textWidget;

/// Drives the shortcut handler the way the window does, without needing a
/// native player behind it.
Future<({AppState state, VideoPlayback playback})> pumpWindow(
    WidgetTester tester,
    {Duration duration = const Duration(seconds: 60),
    Duration at = const Duration(seconds: 30)}) async {
  final state = stateWith(signalCount: 2, widgets: [textWidget('a')]);
  final playback = VideoPlayback.detached(state)
    ..duration = duration
    ..position = at;
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: darkAppTheme,
    home: MainWindow(state: state, playback: playback),
  ));
  await tester.pump();
  return (state: state, playback: playback);
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  group('Playback keys, as VideoPlayerWidget.keyPressEvent binds them', () {
    testWidgets('right arrow scrubs ten seconds forward', (tester) async {
      final w = await pumpWindow(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(w.playback.position, const Duration(seconds: 40));
    });

    testWidgets('left arrow scrubs ten seconds back', (tester) async {
      final w = await pumpWindow(tester);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(w.playback.position, const Duration(seconds: 20));
    });

    testWidgets('up and down step exactly one frame', (tester) async {
      final w = await pumpWindow(tester);
      w.playback.frameRate = 25;
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(w.playback.position, const Duration(milliseconds: 30040));
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(w.playback.position, const Duration(seconds: 30));
    });

    testWidgets('M sets a marker once; click jumps, right-click removes',
        (tester) async {
      final w = await pumpWindow(tester);
      await press(tester, LogicalKeyboardKey.keyM);
      await press(tester, LogicalKeyboardKey.keyM);
      expect(w.state.markers, [30.0]);

      await press(tester, LogicalKeyboardKey.arrowRight);
      final marker = find.byTooltip('00:30.00 · Rechtsklick entfernt').first;
      await tester.tap(marker);
      await tester.pumpAndSettle();
      expect(w.playback.position, const Duration(seconds: 30));

      await tester.tap(marker, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(w.state.markers, isEmpty);
    });

    testWidgets('scrubbing back from the start stops at zero', (tester) async {
      final w = await pumpWindow(tester, at: const Duration(seconds: 3));
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(w.playback.position, Duration.zero);
    });

    testWidgets('scrubbing past the end stops at the end', (tester) async {
      final w = await pumpWindow(tester, at: const Duration(seconds: 57));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(w.playback.position, const Duration(seconds: 60));
    });

    testWidgets('stepping back from the first frame stops at zero',
        (tester) async {
      final w = await pumpWindow(tester, at: Duration.zero);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(w.playback.position, Duration.zero);
    });

    testWidgets('seeking moves the data clock with the video', (tester) async {
      // Overlays read the data clock, so a scrub that does not update it would
      // show values from wherever playback last happened to be.
      final w = await pumpWindow(tester);
      w.state.timestampOffset = 5;
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(w.state.videoTime, 40.0);
      expect(w.state.dataTime, 45.0);
    });

    testWidgets('control toggles the dash move mode', (tester) async {
      final w = await pumpWindow(tester);
      expect(w.state.moveMode, isFalse);
      await press(tester, LogicalKeyboardKey.controlLeft);
      expect(w.state.moveMode, isTrue);
      await press(tester, LogicalKeyboardKey.controlLeft);
      expect(w.state.moveMode, isFalse);
    });

    // DashScreen.keyPressEvent watches Qt.Key_Control, which Qt maps to
    // Command on macOS -- the same source line means a different physical key
    // depending on the platform, so both have to work.
    testWidgets('left command toggles move mode', (tester) async {
      final w = await pumpWindow(tester);
      await press(tester, LogicalKeyboardKey.metaLeft);
      expect(w.state.moveMode, isTrue);
    });

    testWidgets('right command toggles move mode', (tester) async {
      final w = await pumpWindow(tester);
      await press(tester, LogicalKeyboardKey.metaRight);
      expect(w.state.moveMode, isTrue);
    });

    testWidgets('a modifier combination does not toggle move mode',
        (tester) async {
      // Cmd-S saves the config; it must not rearrange the dash on the way.
      final w = await pumpWindow(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(w.state.moveMode, isFalse);
    });

    testWidgets('a modified arrow key does not scrub', (tester) async {
      final w = await pumpWindow(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(w.playback.position, const Duration(seconds: 30));
    });

    testWidgets('an unbound key is left alone', (tester) async {
      final w = await pumpWindow(tester);
      await press(tester, LogicalKeyboardKey.keyQ);
      expect(w.playback.position, const Duration(seconds: 30));
      expect(w.state.moveMode, isFalse);
    });

    testWidgets('keys still work after switching to the dash screen',
        (tester) async {
      // The PyQt build calls setFocus() on every screen change to keep this
      // working; holding the handler at the window means there is nothing to
      // lose focus in the first place.
      final w = await pumpWindow(tester);
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      menus.menus['Ansicht']!
          .firstWhere((a) => a.label == 'Dash Screen')
          .run!();
      await tester.pumpAndSettle();
      expect(find.text('Dash'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(w.playback.position, const Duration(seconds: 40));
    });
  });

  group('Typing must not trigger playback keys', () {
    testWidgets('space in a text field types instead of toggling playback',
        (tester) async {
      // Otherwise naming a widget "top speed" pauses the video mid-word.
      final state = AppState();
      final playback = VideoPlayback.detached(state);
      final controller = TextEditingController();
      await tester.pumpWidget(MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(
          body: PlaybackShortcuts(
            state: state,
            playback: playback,
            child: TextField(controller: controller, autofocus: true),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'top speed');
      await tester.pumpAndSettle();
      expect(controller.text, 'top speed');
      expect(PlaybackShortcuts.typing(), isTrue);
    });

    testWidgets('with nothing focused, keys are handled', (tester) async {
      final w = await pumpWindow(tester);
      expect(PlaybackShortcuts.typing(), isFalse);
      await press(tester, LogicalKeyboardKey.space);
      expect(w.state.moveMode, isFalse); // space did not fall through to Ctrl
    });
  });

  group('Move mode toggle button', () {
    Future<AppState> onDash(WidgetTester tester) async {
      final w = await pumpWindow(tester);
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      menus.menus['Ansicht']!
          .firstWhere((a) => a.label == 'Dash Screen')
          .run!();
      await tester.pumpAndSettle();
      return w.state;
    }

    testWidgets('the dash offers a visible toggle', (tester) async {
      // A bare modifier key is not discoverable; this is how you find move
      // mode without reading the menu.
      final state = await onDash(tester);
      expect(byGlyph(AppIcons.move), findsOneWidget);
      expect(state.moveMode, isFalse);
      await tester.tap(byGlyph(AppIcons.move));
      await tester.pumpAndSettle();
      expect(state.moveMode, isTrue);
    });

    testWidgets('the toggle reflects the state set from the keyboard',
        (tester) async {
      final state = await onDash(tester);
      await press(tester, LogicalKeyboardKey.metaLeft);
      expect(state.moveMode, isTrue);
      final button = tester.widget<IconButton>(
          find.ancestor(
              of: byGlyph(AppIcons.move),
              matching: find.byType(IconButton)));
      expect(button.isSelected, isTrue);
    });
  });

  group('Clicking the picture', () {
    /// The video area's own tap handler, on whichever screen is showing.
    GestureDetector videoTap(WidgetTester tester, Type screen) =>
        tester.widget<GestureDetector>(find
            .descendant(
                of: find.byType(screen), matching: find.byType(GestureDetector))
            .first);

    testWidgets('the sync video toggles playback on click', (tester) async {
      await pumpWindow(tester);
      expect(videoTap(tester, SyncScreen).onTap, isNotNull,
          reason: 'handle_mouse_press has no equivalent');
    });

    testWidgets('the dash video toggles playback on click', (tester) async {
      final w = await pumpWindow(tester);
      final menus = tester.widget<AppMenuBar>(find.byType(AppMenuBar));
      menus.menus['Ansicht']!
          .firstWhere((a) => a.label == 'Dash Screen')
          .run!();
      await tester.pumpAndSettle();
      expect(videoTap(tester, DashScreen).onTap, isNotNull);
      expect(w.state.widgets, isNotEmpty);
    });
  });

  group('Enter confirms the highlighted dialog button', () {
    /// An app with the root Enter handler and a button that opens [dialog].
    Future<void> pumpApp(WidgetTester tester, WidgetBuilder dialog) async {
      await tester.pumpWidget(MaterialApp(
        builder: (_, child) => ConfirmOnEnter(child: child!),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog(context: context, builder: dialog),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    AlertDialog dialog(BuildContext context, List<String> log, String name,
            {Widget? content, VoidCallback? onOpen}) =>
        AlertDialog(
          title: Text(name),
          content: content,
          actions: [
            if (onOpen != null)
              TextButton(onPressed: onOpen, child: Text('open $name')),
            TextButton(
                onPressed: () => log.add('$name cancel'),
                child: const Text('Abbrechen')),
            FilledButton(
              onPressed: () {
                log.add('$name ok');
                Navigator.pop(context);
              },
              child: const Text('OK'),
            ),
          ],
        );

    testWidgets('from a text field, and again on the dialog underneath',
        (tester) async {
      // Widgets verwalten -> Bearbeiten -> Enter (Übernehmen) -> Enter
      // (Schließen), without the mouse between them.
      final log = <String>[];
      await pumpApp(
        tester,
        (outer) => dialog(outer, log, 'manage', onOpen: () {
          showDialog(
            context: outer,
            builder: (inner) => dialog(inner, log, 'config',
                content: const TextField(autofocus: true)),
          );
        }),
      );
      await tester.tap(find.text('open manage'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(log, ['config ok']);
      expect(find.text('config'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(log, ['config ok', 'manage ok']);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a multi-line field keeps Enter for its newline',
        (tester) async {
      final log = <String>[];
      await pumpApp(
        tester,
        (c) => dialog(c, log, 'code',
            content: const TextField(autofocus: true, maxLines: null)),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(log, isEmpty);
    });

    testWidgets('a disabled highlighted button is not pressed',
        (tester) async {
      await pumpApp(
        tester,
        (c) => const AlertDialog(
            actions: [FilledButton(onPressed: null, child: Text('OK'))]),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });
}
