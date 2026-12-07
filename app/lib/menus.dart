import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n.dart';

/// One menu entry: label, optional shortcut, and what it does.
typedef MenuAction = ({String label, SingleActivator? key, VoidCallback? run});

MenuAction item(String label, VoidCallback? run, {SingleActivator? key}) =>
    (label: label, key: key, run: run);

/// Marks a separator; `run` is null and the label is empty.
const MenuAction separator = (label: '', key: null, run: null);

bool get isMac => defaultTargetPlatform == TargetPlatform.macOS;

/// The platform's command modifier plus [key]: ⌘ on macOS, Ctrl elsewhere --
/// meta on Windows is the Windows key, which the shell keeps for itself.
SingleActivator cmd(LogicalKeyboardKey key) =>
    SingleActivator(key, meta: isMac, control: !isMac);

/// Name of the Ctrl key as printed on the keyboard: Strg on German ones.
String get ctrlName => tr('Strg', 'Ctrl');

/// The bare modifier whose tap toggles move mode (see PlaybackShortcuts):
/// either Control or Command on macOS, Ctrl elsewhere.
String get moveModeKey => isMac ? '⌃ / ⌘' : ctrlName;

/// Renders an activator the way the platform's menus do: `⌘O` on macOS,
/// `Strg+O` / `Ctrl+O` elsewhere.
String shortcutLabel(SingleActivator a) {
  final key = a.trigger.keyLabel.toUpperCase();
  if (isMac) {
    return [
      if (a.control) '⌃',
      if (a.alt) '⌥',
      if (a.shift) '⇧',
      if (a.meta) '⌘',
      key,
    ].join();
  }
  return [
    if (a.control) ctrlName,
    if (a.alt) 'Alt',
    if (a.shift) tr('Umschalt', 'Shift'),
    if (a.meta) 'Win',
    key,
  ].join('+');
}

/// The application menu bar, mirroring the PyQt build:
/// Datei · Bearbeiten · Ansicht · Widgets · Wiedergabe.
///
/// Uses [PlatformMenuBar] so macOS gets the real system menu bar at the top of
/// the screen rather than an in-window imitation; on Windows and Linux the
/// child is shown with an in-window [MenuBar] instead.
///
/// Accelerators are bound in Dart with [CallbackShortcuts] and are *not*
/// handed to `PlatformMenuItem.shortcut`. When NSMenu owns a key equivalent it
/// swallows the key-up, so Flutter's HardwareKeyboard keeps believing the key
/// is held; every later press of it then throws "physical key is already
/// pressed" and key handling stops working for the rest of the session. The
/// key equivalent is written into the menu label instead so it stays visible.
class AppMenuBar extends StatelessWidget {
  const AppMenuBar({super.key, required this.menus, required this.child});

  final Map<String, List<MenuAction>> menus;
  final Widget child;

  /// Every accelerator in the menus, bound to its action.
  Map<ShortcutActivator, VoidCallback> get bindings => {
    for (final entries in menus.values)
      for (final a in entries)
        if (a.key != null && a.run != null) a.key!: a.run!,
  };

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return CallbackShortcuts(
        bindings: bindings,
        child: PlatformMenuBar(
          menus: [
            for (final e in menus.entries)
              PlatformMenu(label: e.key, menus: platformItems(e.value)),
          ],
          child: child,
        ),
      );
    }
    return CallbackShortcuts(
      bindings: bindings,
      child: Column(
        children: [
          MenuBar(
            children: [
              for (final e in menus.entries)
                SubmenuButton(
                  menuChildren: [
                    for (final a in e.value)
                      if (identical(a, separator) || a.label.isEmpty)
                        const Divider(height: 1)
                      else
                        MenuItemButton(
                          onPressed: a.run,
                          shortcut: a.key,
                          child: Text(a.label),
                        ),
                  ],
                  child: Text(e.key),
                ),
            ],
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  /// Consecutive entries are grouped into [PlatformMenuItemGroup]s at each
  /// separator -- the macOS menu API expresses dividers as grouping, not as an
  /// item you can insert.
  List<PlatformMenuItem> platformItems(List<MenuAction> actions) {
    final groups = <List<PlatformMenuItem>>[[]];
    for (final a in actions) {
      if (identical(a, separator) || a.label.isEmpty) {
        if (groups.last.isNotEmpty) groups.add([]);
        continue;
      }
      groups.last.add(
        PlatformMenuItem(
          label: a.key == null
              ? a.label
              : '${a.label}  ${shortcutLabel(a.key!)}',
          onSelected: a.run,
        ),
      );
    }
    groups.removeWhere((g) => g.isEmpty);
    if (groups.length == 1) return groups.first;
    return [for (final g in groups) PlatformMenuItemGroup(members: g)];
  }
}
