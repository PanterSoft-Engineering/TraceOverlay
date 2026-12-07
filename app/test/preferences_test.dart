import 'package:trace_overlay/dialogs/preferences.dart';
import 'package:trace_overlay/l10n.dart';
import 'package:trace_overlay/main.dart';
import 'package:trace_overlay/model.dart';
import 'package:trace_overlay/theme.dart';
import 'package:trace_overlay/video.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Map<String, dynamic>?> openPrefs(
  WidgetTester tester, {
  String? tab,
  Map<String, dynamic>? settings,
  required Future<void> Function(WidgetTester) edit,
}) async {
  final state = AppState()..settings = {...defaultSettings, ...?settings};
  Map<String, dynamic>? saved;
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: darkAppTheme,
    home: Builder(builder: (context) {
      return Scaffold(
        body: ElevatedButton(
          onPressed: () async {
            saved = await showDialog<Map<String, dynamic>>(
              context: context,
              builder: (_) => PreferencesDialog(state: state, initialTab: tab),
            );
          },
          child: const Text('open'),
        ),
      );
    }),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await edit(tester);
  return saved;
}

void main() {
  group('PreferencesDialog', () {
    testWidgets('has the PyQt build\'s four tabs', (tester) async {
      await openPrefs(tester, edit: (t) async {});
      for (final tab in PreferencesDialog.tabs) {
        expect(find.text(tab), findsOneWidget);
      }
    });

    testWidgets('Export-Einstellungen opens straight on the Export tab',
        (tester) async {
      await openPrefs(tester, tab: 'Export', edit: (t) async {});
      // Controls only present on that tab.
      expect(find.text('Video Export'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Screenshot Export'), 200,
          scrollable: find.byType(Scrollable).last);
      expect(find.text('Screenshot Export'), findsOneWidget);
    });

    testWidgets('an unknown initial tab falls back rather than crashing',
        (tester) async {
      await openPrefs(tester, tab: 'Nonexistent', edit: (t) async {});
      expect(tester.takeException(), isNull);
      expect(find.text('Darstellung'), findsOneWidget);
    });

    testWidgets('cancel returns nothing, so nothing is saved', (tester) async {
      final saved = await openPrefs(tester, edit: (t) async {
        await t.tap(find.text('Abbrechen'));
        await t.pumpAndSettle();
      });
      expect(saved, isNull);
    });

    testWidgets('changing the theme is returned on Übernehmen', (tester) async {
      final saved = await openPrefs(tester, edit: (t) async {
        await t.tap(find.byType(DropdownButtonFormField<String>).first);
        await t.pumpAndSettle();
        await t.tap(find.text('Hell').last);
        await t.pumpAndSettle();
        await t.tap(find.text('Übernehmen'));
        await t.pumpAndSettle();
      });
      expect(saved!['theme'], 'light');
      // Untouched keys must survive: the dialog returns the whole settings map.
      expect(saved['codec'], 'h264');
      expect(saved['use_gpu'], true);
    });

    testWidgets('the interface language is chosen under Allgemein',
        (tester) async {
      final saved = await openPrefs(tester, tab: 'Allgemein', edit: (t) async {
        await t.tap(find.text('Deutsch'));
        await t.pumpAndSettle();
        await t.tap(find.text('English').last);
        await t.pumpAndSettle();
        await t.tap(find.text('Übernehmen'));
        await t.pumpAndSettle();
      });
      expect(saved!['language'], 'en');
    });

    testWidgets('the English UI labels the dialog in English', (tester) async {
      uiLanguage = 'en';
      addTearDown(() => uiLanguage = 'de');
      await openPrefs(tester, edit: (t) async {});
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Apply'), findsOneWidget);
    });

    testWidgets('the bitrate slider is inert until custom bitrate is on',
        (tester) async {
      await openPrefs(tester, tab: 'Export', edit: (t) async {});
      await tester.scrollUntilVisible(find.text('Bitrate:'), 200,
          scrollable: find.byType(Scrollable).last);
      final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(sliders.any((s) => s.onChanged == null), isTrue,
          reason: 'bitrate slider should be disabled by default');
    });

    testWidgets('turning custom bitrate on enables the slider', (tester) async {
      await openPrefs(tester,
          tab: 'Export',
          settings: {'custom_bitrate_enabled': true},
          edit: (t) async {});
      await tester.scrollUntilVisible(find.text('Bitrate:'), 200,
          scrollable: find.byType(Scrollable).last);
      final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(sliders.every((s) => s.onChanged != null), isTrue);
    });

    testWidgets('Zurücksetzen restores every default', (tester) async {
      final saved = await openPrefs(
        tester,
        settings: {'theme': 'light', 'codec': 'h265', 'max_recent_files': 3},
        edit: (t) async {
          await t.tap(find.text('Zurücksetzen'));
          await t.pumpAndSettle();
          await t.tap(find.text('Übernehmen'));
          await t.pumpAndSettle();
        },
      );
      expect(saved, defaultSettings);
    });

    testWidgets('recent lists show entries and can be emptied', (tester) async {
      final saved = await openPrefs(
        tester,
        tab: 'Zuletzt verwendet',
        settings: {
          'recent_video': ['/a.mp4', '/b.mp4'],
          'recent_mf4': ['/d.mf4'],
        },
        edit: (t) async {
          expect(find.text('/a.mp4'), findsOneWidget);
          expect(find.text('/d.mf4'), findsOneWidget);
          await t.tap(find.widgetWithText(TextButton, 'Liste leeren').first);
          await t.pumpAndSettle();
          await t.tap(find.text('Übernehmen'));
          await t.pumpAndSettle();
        },
      );
      expect(saved!['recent_video'], isEmpty);
      expect(saved['recent_mf4'], ['/d.mf4']); // other lists untouched
    });

    testWidgets('an empty recent list disables its clear button',
        (tester) async {
      await openPrefs(tester, tab: 'Zuletzt verwendet', edit: (t) async {});
      expect(find.text('Keine Einträge'), findsWidgets);
      final buttons = tester.widgetList<TextButton>(
          find.widgetWithText(TextButton, 'Liste leeren'));
      expect(buttons, isNotEmpty);
      expect(buttons.every((b) => b.onPressed == null), isTrue);
    });

    testWidgets('a settings map missing keys still renders', (tester) async {
      // An older settings.json will not have every key the UI reads.
      final state = AppState()..settings = {'theme': 'dark'};
      await tester.pumpWidget(MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(body: PreferencesDialog(state: state)),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('themeFor', () {
    test('picks light or dark and defaults to dark', () {
      expect(themeFor('light').brightness, Brightness.light);
      expect(themeFor('dark').brightness, Brightness.dark);
      expect(themeFor('nonsense').brightness, Brightness.dark);
    });

    test('both themes define the surfaces the UI paints on', () {
      for (final t in [darkAppTheme, lightAppTheme]) {
        expect(t.scaffoldBackgroundColor.a, 1.0);
        expect(t.dividerColor.a, 1.0);
        expect(t.colorScheme.primary, isNotNull);
      }
    });
  });

  group('AppState settings', () {
    test('starts from the same defaults as bridge.py', () {
      expect(AppState().settings, defaultSettings);
      expect(AppState().lightTheme, isFalse);
    });

    test('lightTheme follows the stored preference', () {
      final s = AppState()..settings = {...defaultSettings, 'theme': 'light'};
      expect(s.lightTheme, isTrue);
    });
  });

  group('Applied settings reach the whole app', () {
    Future<AppState> pumpApp(WidgetTester tester) async {
      final state = AppState()..settings = {...defaultSettings};
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      addTearDown(() => uiLanguage = 'de');
      await tester.pumpWidget(TraceOverlayApp(
          state: state, playback: VideoPlayback.detached(state)));
      await tester.pump();
      return state;
    }

    Brightness brightness(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(Scaffold).first)).brightness;

    testWidgets('Farbschema switches the theme', (tester) async {
      final state = await pumpApp(tester);
      expect(brightness(tester), Brightness.dark);
      await state.applySettings({...state.settings, 'theme': 'light'});
      await tester.pumpAndSettle(); // MaterialApp animates theme changes
      expect(brightness(tester), Brightness.light);
    });

    testWidgets('a status set before the switch is re-translated',
        (tester) async {
      final state = await pumpApp(tester);
      state.setStatus(() => tr('Konfiguration geladen: a.cfg',
          'Configuration loaded: a.cfg'));
      await tester.pump();
      expect(find.text('Konfiguration geladen: a.cfg'), findsOneWidget);
      await state.applySettings({...state.settings, 'language': 'en'});
      await tester.pump();
      expect(find.text('Configuration loaded: a.cfg'), findsOneWidget);
    });

    testWidgets('Sprache switches app text and Flutter\'s own strings',
        (tester) async {
      final state = await pumpApp(tester);
      expect(find.text('Keine Datei geladen'), findsOneWidget);
      await state.applySettings({...state.settings, 'language': 'en'});
      await tester.pump();
      expect(find.text('No file loaded'), findsOneWidget);
      final context = tester.element(find.byType(Scaffold).first);
      expect(MaterialLocalizations.of(context).copyButtonLabel, 'Copy');
      await state.applySettings({...state.settings, 'language': 'de'});
      await tester.pump();
      expect(MaterialLocalizations.of(context).copyButtonLabel, 'Kopieren');
    });
  });
}
