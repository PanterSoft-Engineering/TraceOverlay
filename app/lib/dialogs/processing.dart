import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../bridge.dart';
import '../app_icons.dart';
import '../model.dart';
import '../l10n.dart';

/// Python highlighting, in the colours `PythonSyntaxHighlighter` uses in the
/// PyQt dialog this replaces.
///
/// Rules are tried in order and the first one to claim a character keeps it,
/// so a keyword inside a comment or a string stays the colour of its
/// surroundings.
class CodeController extends TextEditingController {
  CodeController({super.text});

  static const _keyword = Color(0xFF569CD6);
  static const _builtin = Color(0xFFDCDCAA);
  static const _number = Color(0xFFB5CEA8);
  static const _string = Color(0xFFCE9178);
  static const _comment = Color(0xFF6A9955);

  static const _keywords =
      'and|as|assert|break|class|continue|def|del|elif|'
      'else|except|finally|for|from|global|if|import|in|is|lambda|not|or|pass|'
      'raise|return|try|while|with|yield|None|True|False';
  static const _builtins =
      'abs|all|any|bool|dict|enumerate|float|int|len|list|'
      'max|min|range|round|set|sorted|str|sum|tuple|zip|np|math';

  static final _rules = <(RegExp, Color)>[
    (RegExp(r'#[^\n]*'), _comment),
    (
      RegExp(
        r'"[^"\n]*"'
        r"|'[^'\n]*'",
      ),
      _string,
    ),
    (RegExp(r'\b\d+\.?\d*\b'), _number),
    (RegExp('\\b(?:$_keywords)\\b'), _keyword),
    (RegExp('\\b(?:$_builtins)\\b'), _builtin),
  ];

  /// Colour of every character, null where the base style applies.
  static List<Color?> colours(String text) {
    final marks = List<Color?>.filled(text.length, null);
    for (final (re, colour) in _rules) {
      for (final m in re.allMatches(text)) {
        if (marks.getRange(m.start, m.end).any((c) => c != null)) continue;
        marks.fillRange(m.start, m.end, colour);
      }
    }
    return marks;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final marks = colours(text);
    final spans = <TextSpan>[];
    var start = 0;
    for (var i = 1; i <= text.length; i++) {
      if (i < text.length && marks[i] == marks[start]) continue;
      spans.add(
        TextSpan(
          text: text.substring(start, i),
          style: marks[start] == null ? style : TextStyle(color: marks[start]),
        ),
      );
      start = i;
    }
    return TextSpan(style: style, children: spans);
  }
}

/// The editing a code field needs and a plain [TextField] does not do: Tab
/// indents instead of leaving the field, and a new line keeps the indentation
/// of the one above -- Python is unreadable, and unrunnable, without it.
///
/// Pure functions over [TextEditingValue] so the behaviour can be checked
/// without pumping a widget.
class CodeEdits {
  static const indent = '    ';

  /// Tab: one level in. A selection spanning lines shifts the whole block, as
  /// every editor does; anything else just inserts.
  static TextEditingValue tab(TextEditingValue v) {
    final s = v.selection;
    if (!s.isValid) return v;
    if (!v.text.substring(s.start, s.end).contains('\n')) {
      return _replace(v, s.start, s.end, indent, s.start + indent.length);
    }
    final (from, to) = _lines(v.text, s.start, s.end);
    final block = v.text
        .substring(from, to)
        .split('\n')
        .map((l) => l.isEmpty ? l : indent + l)
        .join('\n');
    return _block(v, from, to, block);
  }

  /// Shift-Tab: one level out, up to [indent] spaces per touched line.
  static TextEditingValue unTab(TextEditingValue v) {
    final s = v.selection;
    if (!s.isValid) return v;
    final (from, to) = _lines(v.text, s.start, s.end);
    var firstCut = 0;
    final lines = v.text.substring(from, to).split('\n');
    final out = <String>[];
    for (final line in lines) {
      var cut = 0;
      while (cut < indent.length && cut < line.length && line[cut] == ' ') {
        cut++;
      }
      if (out.isEmpty) firstCut = cut;
      out.add(line.substring(cut));
    }
    final block = out.join('\n');
    if (block == v.text.substring(from, to)) return v;
    return s.isCollapsed
        ? _replace(
            v,
            from,
            to,
            block,
            (s.start - firstCut).clamp(from, from + block.length),
          )
        : _block(v, from, to, block);
  }

  /// Enter: keep the current indentation, and add a level after a `:` -- the
  /// line that opens an `if` or a `for`.
  static TextEditingValue newline(TextEditingValue v) {
    final s = v.selection;
    if (!s.isValid) return v;
    final (from, _) = _lines(v.text, s.start, s.start);
    final line = v.text.substring(from, s.start);
    var lead = '';
    for (final c in line.split('')) {
      if (c != ' ' && c != '\t') break;
      lead += c;
    }
    if (line.trimRight().endsWith(':')) lead += indent;
    final insert = '\n$lead';
    return _replace(v, s.start, s.end, insert, s.start + insert.length);
  }

  /// Start of the line [start] is on, end of the line [end] is on.
  static (int, int) _lines(String t, int start, int end) {
    final from = (start == 0 ? -1 : t.lastIndexOf('\n', start - 1)) + 1;
    final to = t.indexOf('\n', end);
    return (from, to < 0 ? t.length : to);
  }

  static TextEditingValue _replace(
    TextEditingValue v,
    int start,
    int end,
    String text,
    int caret,
  ) => TextEditingValue(
    text: v.text.replaceRange(start, end, text),
    selection: TextSelection.collapsed(offset: caret),
  );

  /// Replaces whole lines and keeps them selected, so Tab can be pressed twice.
  static TextEditingValue _block(
    TextEditingValue v,
    int from,
    int to,
    String block,
  ) => TextEditingValue(
    text: v.text.replaceRange(from, to, block),
    selection: TextSelection(
      baseOffset: from,
      extentOffset: from + block.length,
    ),
  );
}

/// Editor for one signal field's data-processing code.
///
/// The snippet belongs to the field it was opened from: it computes that
/// field's channel and nothing else, so editing one field's code cannot
/// change what another field shows.
///
/// Usually it is just the expression for the field -- `vehicle_speed * 3.6`.
/// A multi-step calculation can assign as it goes; the last assignment is the
/// result. Either way `bridge.process` runs it once over the whole recording.
class ProcessingDialog extends StatefulWidget {
  const ProcessingDialog({
    super.key,
    required this.state,
    required this.code,
    required this.output,
    required this.field,
  });

  final AppState state;
  final String code;

  /// Variable currently feeding the field, if one was picked before.
  final String? output;

  /// Label of the field this code feeds, for the title.
  final String field;

  @override
  State<ProcessingDialog> createState() => ProcessingDialogState();
}

class ProcessingDialogState extends State<ProcessingDialog> {
  late final _code = CodeController(text: widget.code);
  late String _out = candidates(widget.code).contains(widget.output)
      ? widget.output!
      : candidates(widget.code).last;
  final _filter = TextEditingController();
  final _scroll = ScrollController();
  String? _error;

  /// What the last run produced, for the result line under the editor.
  ({int count, double min, double max})? _result;
  bool _running = false;

  static const _style = TextStyle(
    fontFamily: 'monospace',
    fontSize: 13,
    height: 1.5,
  );

  @override
  void dispose() {
    _code.dispose();
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Variables the snippet assigns, which are what the field can be fed
  /// from. A bare expression assigns nothing and is `output` itself.
  static List<String> candidates(String code) {
    final named = {
      for (final m in RegExp(
        r'^\s*([A-Za-z_]\w*)\s*=[^=]',
        multiLine: true,
      ).allMatches(code))
        m.group(1)!,
    }.toList();
    return named.isEmpty ? const ['output'] : named;
  }

  /// Variable name `bridge.process` binds a channel under. Mirrors
  /// `data_processor.signal_to_variable_name`, which is what actually runs.
  static String varName(String signal) {
    var v = signal
        .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')
        .toLowerCase()
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (v.isNotEmpty && RegExp(r'[0-9]').hasMatch(v[0])) v = '_$v';
    return v.isEmpty ? 'signal_value' : v;
  }

  /// Runs the snippet without publishing anything: this is the editor's
  /// preview, and the field only takes the result when the dialog is accepted.
  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final outs = await widget.state.bridge!.process(_code.text);
      setState(() => _result = _describe(outs[_out] ?? outs.values.last));
    } catch (e) {
      setState(() {
        _result = null;
        // The wrapper name is noise here; what Python said is the message.
        _error = '$e'.replaceFirst('BridgeError: ', '');
      });
    } finally {
      setState(() => _running = false);
    }
  }

  /// Range of a computed channel, which is what tells the user at a glance
  /// whether the formula did what they meant.
  static ({int count, double min, double max}) _describe(SignalCurve c) {
    final r = c.rangeIn(double.negativeInfinity, double.infinity);
    return (
      count: c.v.length,
      min: r?.min ?? double.infinity,
      max: r?.max ?? -double.infinity,
    );
  }

  /// Puts a channel into the code, as the whole expression when the editor is
  /// still empty.
  void _use(String signal) => _insert(varName(signal));

  /// Applies one of the [CodeEdits] to the field the user is typing in.
  void _edit(TextEditingValue Function(TextEditingValue) op) {
    _code.value = op(_code.value);
    setState(() {});
  }

  void _insert(String text) {
    final sel = _code.selection;
    final at = sel.isValid ? sel.start : _code.text.length;
    _code.text = _code.text.replaceRange(at, sel.isValid ? sel.end : at, text);
    _code.selection = TextSelection.collapsed(offset: at + text.length);
    setState(() {});
  }

  /// Width of the longest line, so the editor scrolls sideways instead of
  /// wrapping -- a wrapped line would put the gutter numbers out of step with
  /// the code they belong to.
  double _widest() {
    var widest = 0.0;
    final painter = TextPainter(textDirection: TextDirection.ltr);
    for (final line in _code.text.split('\n')) {
      painter.text = TextSpan(text: line, style: _style);
      painter.layout();
      widest = math.max(widest, painter.width);
    }
    return widest;
  }

  Widget _editor(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lines = _code.text.split('\n').length;
    final gutter = _style.copyWith(
      color: dark ? const Color(0xFF6E7681) : const Color(0xFF9AA0A6),
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1E1E1E) : const Color(0xFFF7F7F7),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: math.max(box.maxWidth, _widest() + 64),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
                      alignment: Alignment.topRight,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 1; i <= lines; i++)
                            Text('$i', style: gutter),
                        ],
                      ),
                    ),
                    Expanded(
                      child: CallbackShortcuts(
                        // Shortcuts resolve from the focused field upwards, so
                        // these win over Tab traversal without disabling it
                        // anywhere else in the dialog.
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.tab): () =>
                              _edit(CodeEdits.tab),
                          const SingleActivator(
                            LogicalKeyboardKey.tab,
                            shift: true,
                          ): () =>
                              _edit(CodeEdits.unTab),
                          const SingleActivator(LogicalKeyboardKey.enter): () =>
                              _edit(CodeEdits.newline),
                          const SingleActivator(
                            LogicalKeyboardKey.numpadEnter,
                          ): () =>
                              _edit(CodeEdits.newline),
                        },
                        child: TextField(
                          controller: _code,
                          autofocus: true,
                          maxLines: null,
                          cursorWidth: 1.5,
                          style: _style,
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.fromLTRB(0, 10, 12, 10),
                            hintText: 'vehicle_speed * 3.6',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Which variable of the snippet the field shows. With a single assignment
  /// there is nothing to choose, but naming it is still what the widget screen
  /// prints beside the field.
  Widget _outputPicker(BuildContext context) {
    final options = candidates(_code.text);
    if (!options.contains(_out)) _out = options.last;
    return Row(
      children: [
        Text(
          tr('Ausgabe:', 'Output:'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(width: 8),
        DropdownButton<String>(
          value: _out,
          isDense: true,
          underline: const SizedBox.shrink(),
          style: _style.copyWith(color: Theme.of(context).colorScheme.primary),
          items: [
            for (final o in options) DropdownMenuItem(value: o, child: Text(o)),
          ],
          onChanged: (v) => setState(() {
            _out = v!;
            _result = null; // the range on screen belongs to the old variable
          }),
        ),
      ],
    );
  }

  /// What the last run said: the range of the computed channel, or the Python
  /// error, or the hint that there has been no run yet.
  Widget _resultLine(BuildContext context) {
    final theme = Theme.of(context);
    if (_error != null) {
      return Text(
        _error!,
        style: _style.copyWith(color: theme.colorScheme.error),
      );
    }
    final r = _result;
    if (r == null) {
      return Text(
        tr(
          'Python auf ganzen Kanälen (numpy als np). Bedingungen: '
              'np.where(a > 0, a, 0).',
          'Python on whole channels (numpy as np). Conditions: '
              'np.where(a > 0, a, 0).',
        ),
        style: theme.textTheme.bodySmall,
      );
    }
    return Row(
      children: [
        AppIcon(AppIcons.check, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 6),
        Text(
          '${r.min.toStringAsFixed(2)} … ${r.max.toStringAsFixed(2)}'
          '  ·  ${r.count} ${tr('Werte', 'values')}',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _filter.text.toLowerCase();
    final channels = [
      for (final s in widget.state.signals)
        if (q.isEmpty || s.name.toLowerCase().contains(q)) s.name,
    ];
    return AlertDialog(
      title: Text(
        tr(
          'Datenverarbeitung – ${widget.field}',
          'Data processing – ${widget.field}',
        ),
      ),
      content: SizedBox(
        width: 820,
        height: 520,
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _editor(context)),
                  const SizedBox(height: 10),
                  _outputPicker(context),
                  const SizedBox(height: 8),
                  _resultLine(context),
                ],
              ),
            ),
            const VerticalDivider(),
            Expanded(
              flex: 2,
              child: Column(
                children: [
                  TextField(
                    controller: _filter,
                    decoration: InputDecoration(
                      labelText: tr('Kanäle suchen', 'Search channels'),
                      isDense: true,
                      prefixIcon: const AppIcon(AppIcons.search, size: 18),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: channels.length,
                      itemBuilder: (_, i) {
                        final name = channels[i];
                        return ListTile(
                          dense: true,
                          title: Text(
                            varName(name),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                          subtitle: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _use(name),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.code.trim().isNotEmpty)
          TextButton(
            onPressed: () => Navigator.pop(context, (code: '', output: '')),
            child: Text(tr('Entfernen', 'Remove')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Abbrechen', 'Cancel')),
        ),
        TextButton(
          onPressed: _running ? null : _run,
          child: Text(
            _running ? tr('Läuft…', 'Running…') : tr('Prüfen', 'Check'),
          ),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (code: _code.text, output: _out)),
          child: Text(tr('Übernehmen', 'Apply')),
        ),
      ],
    );
  }
}
