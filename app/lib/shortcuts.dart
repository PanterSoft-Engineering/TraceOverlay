import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'model.dart';
import 'video.dart';

/// Playback keys, matching `VideoPlayerWidget.keyPressEvent`:
/// space toggles, left/right scrub ten seconds, up/down step one frame.
/// M sets a timeline marker at the current position (this build only).
/// I / O set the export window's In / Out point at the current position.
///
/// Move mode answers to Control *and* Command. `DashScreen.keyPressEvent`
/// watches `Qt.Key_Control`, which Qt maps to Command on macOS, so the key
/// under the user's finger differs by platform for the same source line.
///
/// Held at the window rather than on the video so the keys work on both
/// screens without either having to hold focus, which is what the PyQt build
/// spends `setFocus()` calls achieving.
class PlaybackShortcuts extends StatefulWidget {
  const PlaybackShortcuts({
    super.key,
    required this.state,
    required this.playback,
    required this.child,
  });

  final AppState state;
  final VideoPlayback playback;
  final Widget child;

  /// Seconds per left/right press.
  static const scrubSeconds = 10.0;

  /// True when a text field has focus, so typing "e" in a widget name does not
  /// also toggle move mode.
  static bool typing() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  static final _moveModeKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.meta,
  };

  @override
  State<PlaybackShortcuts> createState() => _PlaybackShortcutsState();
}

class _PlaybackShortcutsState extends State<PlaybackShortcuts> {
  /// The move-mode modifier currently held, if any, and whether anything else
  /// was pressed while it was down.
  LogicalKeyboardKey? _heldModifier;
  bool _modifierUsed = false;

  KeyEventResult handle(FocusNode node, KeyEvent event) {
    if (PlaybackShortcuts.typing()) return KeyEventResult.ignored;
    final key = event.logicalKey;

    // Move mode toggles when the modifier is tapped *alone*. Toggling on the
    // key-down would fire on every Cmd shortcut too, so Cmd-S would save and
    // rearrange the dash at the same time.
    if (PlaybackShortcuts._moveModeKeys.contains(key)) {
      if (event is KeyDownEvent) {
        _heldModifier = key;
        _modifierUsed = false;
      } else if (event is KeyUpEvent && _heldModifier == key) {
        _heldModifier = null;
        if (!_modifierUsed) {
          widget.state.setMoveMode(!widget.state.moveMode);
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }

    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    _modifierUsed = true;

    // A combination belongs to the menu accelerators, not to playback.
    if (_heldModifier != null) return KeyEventResult.ignored;

    switch (key) {
      case LogicalKeyboardKey.space:
        widget.playback.togglePlay();
      case LogicalKeyboardKey.arrowRight:
        widget.playback.scrub(PlaybackShortcuts.scrubSeconds);
      case LogicalKeyboardKey.arrowLeft:
        widget.playback.scrub(-PlaybackShortcuts.scrubSeconds);
      case LogicalKeyboardKey.arrowUp:
        widget.playback.step(1);
      case LogicalKeyboardKey.arrowDown:
        widget.playback.step(-1);
      case LogicalKeyboardKey.keyM:
        widget.state
            .addMarker(widget.playback.position.inMicroseconds / 1e6);
      case LogicalKeyboardKey.keyI:
        widget.state.setExportPoint(
            inAt: widget.playback.position.inMicroseconds / 1e6);
      case LogicalKeyboardKey.keyO:
        widget.state.setExportPoint(
            outAt: widget.playback.position.inMicroseconds / 1e6);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
        autofocus: true,
        onKeyEvent: handle,
        child: widget.child,
      );
}

/// Enter presses the highlighted (filled) button of the dialog on top, from
/// anywhere in it, text fields included -- e.g. Übernehmen in the widget
/// editor, then Schließen in Widgets verwalten. Multi-line fields keep Enter
/// for their newline.
///
/// Sits above the Navigator (MaterialApp.builder), so every dialog gets this
/// without opting in, and it runs before the app-wide Enter-activates-focused-
/// button shortcut.
class ConfirmOnEnter extends StatelessWidget {
  const ConfirmOnEnter({super.key, required this.child});

  final Widget child;

  static KeyEventResult handle(KeyEvent event) {
    if (event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    if (context == null) return KeyEventResult.ignored;
    final field = context.findAncestorWidgetOfExactType<EditableText>();
    if (field != null && field.maxLines != 1) return KeyEventResult.ignored;

    // Focus is inside the dialog, or -- when nothing in it has been focused
    // yet -- on the dialog route's scope, which lies above the dialog.
    Element? dialog;
    context.visitAncestorElements((e) {
      if (e.widget is Dialog || e.widget is AlertDialog) dialog = e;
      return dialog == null;
    });
    if (dialog == null && focus is FocusScopeNode) {
      dialog = _find(context as Element, (w) => w is AlertDialog);
    }
    final button = dialog == null
        ? null
        : _find(dialog!, (w) => w is FilledButton && w.onPressed != null);
    if (button == null) return KeyEventResult.ignored;
    (button.widget as FilledButton).onPressed!();
    return KeyEventResult.handled;
  }

  /// First element under [root], depth first, whose widget matches.
  static Element? _find(Element root, bool Function(Widget) match) {
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (match(e.widget)) {
        found = e;
      } else {
        e.visitChildElements(visit);
      }
    }
    root.visitChildElements(visit);
    return found;
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => handle(event),
        child: child,
      );
}
