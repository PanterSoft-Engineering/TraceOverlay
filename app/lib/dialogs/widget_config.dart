import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../bridge.dart';
import '../app_icons.dart';
import '../model.dart';
import '../overlays/painters.dart';
import 'processing.dart';
import '../l10n.dart';

/// Config form generated from the widget's Python schema.
///
/// Nothing here knows what a gauge or a shift light is: adding a widget type in
/// Python makes its form appear, which is the whole reason the schemas are
/// fetched rather than restated in Dart.
class WidgetConfigDialog extends StatefulWidget {
  const WidgetConfigDialog({
    super.key,
    required this.type,
    required this.state,
    this.existing,
  });

  final WidgetType type;
  final AppState state;
  final WidgetSpec? existing;

  @override
  State<WidgetConfigDialog> createState() => WidgetConfigDialogState();
}

class WidgetConfigDialogState extends State<WidgetConfigDialog> {
  late Map<String, dynamic> _values;
  late String _id;
  late Map<String, String> _fieldCode;
  late Map<String, String> _fieldOutput;
  final Map<String, TextEditingController> _fileCtl = {};

  @override
  void dispose() {
    for (final c in _fileCtl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _values = {...widget.type.defaults, ...?widget.existing?.params};
    _fieldCode = {...?widget.existing?.fieldCode};
    _fieldOutput = {...?widget.existing?.fieldOutput};
    _id =
        widget.existing?.id ??
        widget.state.uniqueId(widget.type.name.split(' ').first.toLowerCase());
  }

  /// Min/max field pairs this widget has, detected by name as
  /// `_build_auto_limits` detects them: `y_min`/`y_max`,
  /// `green_min_val`/`green_max_val`. Unpaired fields like `max_points` or
  /// `max_angle_left` are not signal limits and are left alone.
  List<(String, String)> get autoLimitPairs {
    final numeric = {
      for (final f in widget.type.fields)
        if (f.type == 'int' || f.type == 'float') f.name,
    };
    // A widget with its own automatic limits (the course widget) must not get
    // a second, competing switch.
    if (widget.type.fields.any((f) => f.name.startsWith('auto_'))) {
      return const [];
    }
    if (!widget.type.fields.any((f) => f.type == 'signal')) return const [];
    return [
      for (final n in numeric.toList()..sort())
        if (n.contains('min') && numeric.contains(n.replaceFirst('min', 'max')))
          (n, n.replaceFirst('min', 'max')),
    ];
  }

  bool get autoLimits => _values['auto_min_max'] == true;

  /// Combined range of every signal the widget is pointed at, or null when
  /// none of them is loaded. A field with data-processing code is scanned
  /// from the curve its snippet produced -- the raw channel's range says
  /// nothing about what `speed * 3.6` or a filter left behind.
  (double, double)? signalLimits() {
    var lo = double.infinity, hi = -double.infinity;
    final byName = widget.state.signalsByName;
    for (final f in widget.type.fields) {
      if (f.type != 'signal') continue;
      final name = '${_values[f.name] ?? ''}';
      final info = byName[name];
      final range = info != null && info.min != null && info.max != null
          ? (min: info.min!, max: info.max!)
          : widget.state.curves[name]
              ?.rangeIn(double.negativeInfinity, double.infinity);
      if (range == null) continue;
      if (range.min < lo) lo = range.min;
      if (range.max > hi) hi = range.max;
    }
    return lo > hi ? null : (lo, hi);
  }

  /// Fills every min/max pair from the selected signals.
  void applyAutoLimits() {
    _fillMissingRanges();
    final limits = signalLimits();
    if (limits == null) return;
    final (lo, hi) = limits;
    for (final (min, max) in autoLimitPairs) {
      _values[min] = lo;
      _values[max] = hi;
    }
  }

  /// A channel's range is unknown until it has been decoded. Ask for the ones
  /// this widget points at, then fill the limits again once they arrive.
  Future<void> _fillMissingRanges() async {
    final byName = widget.state.signalsByName;
    var filled = false;
    for (final f in widget.type.fields) {
      if (f.type != 'signal') continue;
      final info = byName['${_values[f.name] ?? ''}'];
      if (info == null || info.min != null) continue;
      if (await widget.state.describe(info.name)) filled = true;
    }
    // Terminates: the second pass finds every range it asked for filled in.
    if (filled && mounted && autoLimits) setState(applyAutoLimits);
  }

  List<String> get _groups {
    final seen = <String>[];
    for (final f in widget.type.fields) {
      final g = f.group ?? 'Allgemein';
      if (!seen.contains(g)) seen.add(g);
    }
    return seen;
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? tr('${widget.type.name} hinzufügen', 'Add ${widget.type.name}')
            : tr(
                '${widget.type.name} bearbeiten',
                'Edit ${widget.type.name}',
              ),
      ),
      content: SizedBox(
        width: 720,
        height: 520,
        child: DefaultTabController(
          length: groups.length,
          child: Column(
            children: [
              TextField(
                controller: TextEditingController(text: _id)
                  ..selection = TextSelection.collapsed(offset: _id.length),
                decoration: InputDecoration(
                  labelText: 'Widget-ID',
                  helperText: tr(
                    'Eindeutig; wird in der Konfiguration gespeichert',
                    'Unique; saved in the configuration',
                  ),
                ),
                onChanged: (v) => _id = v,
              ),
              const SizedBox(height: 8),
              if (groups.length > 1)
                TabBar(
                  isScrollable: true,
                  tabs: [for (final g in groups) Tab(text: trSchema(g))],
                ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: groups.length > 1
                          ? TabBarView(
                              children: [for (final g in groups) _fields(g)],
                            )
                          : _fields(groups.first),
                    ),
                    const VerticalDivider(),
                    Expanded(flex: 2, child: _preview()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Abbrechen', 'Cancel')),
        ),
        FilledButton(
          onPressed: _id.trim().isEmpty ? null : _save,
          child: Text(tr('Übernehmen', 'Apply')),
        ),
      ],
    );
  }

  /// Opens the editor for one field's own code, then runs it and points the
  /// field at the channel it produced. Each field owns its snippet, so this
  /// can never change what another field shows.
  Future<void> _openProcessing(FieldDef f) async {
    final edited = await showDialog<({String code, String output})>(
      context: context,
      builder: (_) => ProcessingDialog(
        state: widget.state,
        code: _fieldCode[f.name] ?? '',
        output: _fieldOutput[f.name],
        field: f.label,
      ),
    );
    if (edited == null) return;
    final channel = AppState.channelName(_id.trim(), f.name);
    if (edited.code.trim().isEmpty) {
      setState(() {
        _fieldCode.remove(f.name);
        _fieldOutput.remove(f.name);
        // Only clear the field if it was showing this snippet's result.
        if (_values[f.name] == channel) _values[f.name] = '';
      });
      return;
    }
    try {
      await widget.state.publishProcessedAs(
        edited.code,
        _id.trim(),
        f.name,
        edited.output,
      );
    } catch (_) {
      return; // the editor already showed why; leave the field as it was
    }
    if (!mounted) return;
    setState(() {
      _fieldCode[f.name] = edited.code;
      _fieldOutput[f.name] = edited.output;
      _values[f.name] = channel;
      if (autoLimits) applyAutoLimits();
    });
  }

  void _save() {
    Navigator.pop(context, result());
  }

  /// The widget as configured right now.
  WidgetSpec result() {
    final spec =
        widget.existing ??
        WidgetSpec(id: _id.trim(), type: widget.type.name, params: {});
    spec.params = Map<String, dynamic>.from(_values);
    spec.fieldCode
      ..clear()
      ..addAll(_fieldCode);
    spec.fieldOutput
      ..clear()
      ..addAll(_fieldOutput);
    return spec;
  }

  /// Slot number of a numbered field: `signal3_name`, `signal3_color` and the
  /// `label3` that goes with them. Null for anything else.
  ///
  /// The label belongs to its signal -- the signal table pairs them -- so
  /// missing it here left all six labels on show under one revealed signal.
  static int? slotOf(String name) {
    final m = RegExp(r'^signal(\d+)_|^label(\d+)$').firstMatch(name);
    return m == null ? null : int.tryParse(m.group(1) ?? m.group(2)!);
  }

  /// Slots revealed by the "+" button, on top of the ones already in use.
  int _revealed = 0;

  /// Slots the form shows: the required ones, the filled ones, and whatever
  /// the "+" button added. A chart offers eight and would otherwise open on
  /// six empty dropdowns.
  int get _visibleSlots {
    var n = _revealed;
    for (final f in widget.type.fields) {
      final slot = slotOf(f.name) ?? 0;
      final filled =
          f.type == 'signal' && '${_values[f.name] ?? ''}'.isNotEmpty;
      if (slot > n && (f.required || filled)) n = slot;
    }
    return n < 1 ? 1 : n;
  }

  Widget _fields(String group) {
    final inGroup = widget.type.fields
        .where((f) => (f.group ?? 'Allgemein') == group)
        .toList();
    final fields = inGroup
        .where((f) => (slotOf(f.name) ?? 0) <= _visibleSlots)
        .toList();
    final canAdd = fields.length < inGroup.length;
    final pairs = autoLimitPairs;
    final showAuto =
        pairs.isNotEmpty &&
        fields.any((f) => pairs.any((p) => p.$1 == f.name || p.$2 == f.name));
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      itemCount: fields.length + (showAuto ? 1 : 0) + (canAdd ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, i) {
        if (canAdd && i == fields.length + (showAuto ? 1 : 0)) {
          return Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _revealed = _visibleSlots + 1),
              icon: const AppIcon(AppIcons.add),
              label: Text(tr('Signal hinzufügen', 'Add signal')),
            ),
          );
        }
        if (showAuto && i == 0) {
          return CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              tr(
                'Min/Max automatisch aus Signaldaten',
                'Min/max automatically from signal data',
              ),
            ),
            subtitle: Text(
              tr(
                'Übernimmt Minimum und Maximum der gewählten Signale.',
                'Takes minimum and maximum from the selected signals.',
              ),
            ),
            value: autoLimits,
            onChanged: (on) => setState(() {
              _values['auto_min_max'] = on ?? false;
              if (on ?? false) applyAutoLimits();
            }),
          );
        }
        return _field(fields[showAuto ? i - 1 : i]);
      },
    );
  }

  /// Course projected for the preview, so a widget that is not placed yet
  /// still shows its track -- and can have its lap trigger clicked on.
  CoursePath? _course;
  String? _courseKey;

  /// Requests the course for [spec] when its parameters changed. Bridge
  /// results are cached per parameter set, so retyping a field is cheap.
  CoursePath? _courseFor(WidgetSpec spec) {
    if (spec.type != 'Course Widget') return widget.state.courseFor(spec);
    final params = courseParams(spec);
    final key = params.toString();
    if (key != _courseKey) {
      _courseKey = key;
      widget.state.bridge
          ?.coursePath(params)
          .then(
            (c) => mounted && key == _courseKey
                ? setState(() => _course = c)
                : null,
          )
          // Signals not picked yet, or pointed at the wrong channels: the
          // preview shows its "no GPS data" state rather than an error.
          .catchError(
            (_) => mounted && key == _courseKey
                ? setState(() => _course = null)
                : null,
          );
    }
    return _course;
  }

  /// Acts on a click in the preview: moves the G-force absolute label, or
  /// places the lap trigger on a course.
  void _previewTap(Offset unit) {
    if (widget.type.name == 'G-Force Widget') {
      setState(() {
        _values['abs_x'] = unit.dx;
        _values['abs_y'] = unit.dy;
      });
      return;
    }
    final geo = _course?.geoAt(unit);
    if (geo == null) return;
    setState(() {
      _values['lap_trigger_latitude'] = geo.$1;
      _values['lap_trigger_longitude'] = geo.$2;
      _values['lap_trigger_enabled'] = true;
    });
  }

  /// Live preview: the same renderer the dash uses, fed the live signal values
  /// so the numbers move while the form is open.
  Widget _preview() {
    final spec = WidgetSpec(
      id: _id,
      type: widget.type.name,
      params: Map.of(_values),
    );
    final course = _courseFor(spec);
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      // Follows the clock directly: video position no longer notifies the
      // whole app, so without this the preview would freeze while playing.
      child: ValueListenableBuilder<double>(
        valueListenable: widget.state.clock,
        builder: (context, _, _) => InteractiveViewer(
          // Scroll to zoom, drag to pan: placing the lap trigger by eye needs
          // more than the ~250px the dialog gives the whole track. Taps still
          // arrive in the child's own coordinates, so the picking maths is
          // unchanged.
          maxScale: 12,
          scaleFactor: 400,
          child: FittedBox(
            child: Padding(
              padding: const EdgeInsets.all(16),
              // Not OverlayRenderer.live: a null course here means "no GPS
              // yet", not "use the saved one".
              child: OverlayRenderer(
                spec: spec,
                read: widget.state.value,
                course: course,
                onPreviewTap: _previewTap,
                dataTime: widget.state.dataTime,
                recordingStart: widget.state.bridge?.mf4Start,
                timestampOffset: widget.state.timestampOffset,
                units: widget.state.units,
                curves: widget.state.curves,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(FieldDef f) {
    switch (f.type) {
      case 'signal':
        return _signalField(f);
      case 'bool':
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(f.label),
          subtitle: f.description.isEmpty ? null : Text(f.description),
          value: _values[f.name] == true,
          onChanged: (v) => setState(() => _values[f.name] = v),
        );
      case 'color':
        return _colorField(f);
      case 'combo':
        return DropdownButtonFormField<String>(
          initialValue: f.options.contains(_values[f.name])
              ? _values[f.name] as String
              : (f.options.isEmpty ? null : f.options.first),
          decoration: InputDecoration(labelText: f.label),
          items: [
            for (final o in f.options)
              DropdownMenuItem(value: o, child: Text(trSchema(o))),
          ],
          onChanged: (v) => setState(() => _values[f.name] = v),
        );
      case 'int':
      case 'float':
        return _numberField(f);
      case 'file':
        return _fileField(f);
      default: // text
        return TextFormField(
          initialValue: '${_values[f.name] ?? ''}',
          decoration: InputDecoration(
            labelText: f.label,
            helperText: f.description.isEmpty ? null : f.description,
          ),
          onChanged: (v) => setState(() => _values[f.name] = v),
        );
    }
  }

  /// Path field with a file picker. The path is still typeable, so a config
  /// written by hand or moved between machines can be fixed without a dialog.
  Widget _fileField(FieldDef f) {
    final ctl = _fileCtl.putIfAbsent(
      f.name,
      () => TextEditingController(text: '${_values[f.name] ?? ''}'),
    );
    return TextFormField(
      controller: ctl,
      decoration: InputDecoration(
        labelText: f.label,
        helperText: f.description.isEmpty ? null : f.description,
        suffixIcon: IconButton(
          icon: const AppIcon(AppIcons.folderOpen),
          tooltip: tr('Datei wählen', 'Choose file'),
          onPressed: () async {
            // ponytail: image extensions, the only file fields shipped are
            // images; widen from f.type's filter when a non-image one appears.
            final file = await openFile(
              acceptedTypeGroups: [
                XTypeGroup(
                  label: tr('Bild', 'Image'),
                  extensions: const ['png', 'jpg', 'jpeg', 'svg', 'webp'],
                ),
              ],
            );
            if (file == null) return;
            ctl.text = file.path;
            setState(() => _values[f.name] = file.path);
          },
        ),
      ),
      onChanged: (v) => setState(() => _values[f.name] = v),
    );
  }

  /// True while this field is being filled from the signal data.
  bool lockedByAutoLimits(String name) =>
      autoLimits && autoLimitPairs.any((p) => p.$1 == name || p.$2 == name);

  Widget _numberField(FieldDef f) {
    final isInt = f.type == 'int';
    final locked = lockedByAutoLimits(f.name);
    return TextFormField(
      // Keyed on the value so a field the checkbox just filled redraws with
      // the new number instead of keeping the one the user last typed.
      key: ValueKey('${f.name}:${locked ? _values[f.name] : "manual"}'),
      enabled: !locked,
      initialValue: '${_values[f.name] ?? (isInt ? 0 : 0.0)}',
      decoration: InputDecoration(
        labelText: f.label,
        helperText: [
          if (locked)
            tr('Automatisch aus den Signaldaten', 'Automatic from signal data'),
          if (f.description.isNotEmpty) f.description,
          if (f.min != null || f.max != null)
            '${f.min ?? "−∞"} … ${f.max ?? "∞"}',
        ].join('  ·  '),
      ),
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      onChanged: (v) {
        final parsed = isInt ? int.tryParse(v) : double.tryParse(v);
        // An unparseable keystroke leaves the last good value in place rather
        // than writing null into the config.
        if (parsed != null) setState(() => _values[f.name] = parsed);
      },
    );
  }

  Widget _signalField(FieldDef f) {
    if (_fieldCode.containsKey(f.name)) return _processedField(f);
    final names = [
      for (final s in widget.state.signals) s.name,
      // Channels from a PyQt config's widget-wide code. A field's own
      // channel is named `= <widget>.<field>` and belongs to that field
      // alone, so it is never offered here.
      ...widget.state.curves.keys.where(
        (k) => k.startsWith(derivedPrefix) && !k.contains('.'),
      ),
    ];
    final current = _values[f.name] as String?;
    return Autocomplete<String>(
      initialValue: TextEditingValue(text: current ?? ''),
      optionsBuilder: (t) => t.text.isEmpty
          ? names.take(50)
          : names
                .where((n) => n.toLowerCase().contains(t.text.toLowerCase()))
                .take(50),
      onSelected: (v) => setState(() {
        _values[f.name] = v;
        // Limits follow the signal: picking a different channel with the
        // checkbox on should refill them, as the PyQt dialog does.
        if (autoLimits) applyAutoLimits();
      }),
      fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
        controller: controller,
        focusNode: focus,
        decoration: InputDecoration(
          labelText: f.label + (f.required ? ' *' : ''),
          helperText: names.isEmpty
              ? tr('Keine MF4-Datei geladen', 'No MF4 file loaded')
              : null,
          // Per field, so a computed channel can be written where it is used
          // instead of being named, produced and wired up separately.
          suffixIcon: IconButton(
            icon: const AppIcon(AppIcons.formula, size: 18),
            tooltip: tr(
              'Datenverarbeitung für dieses Feld',
              'Data processing for this field',
            ),
            onPressed: () => _openProcessing(f),
          ),
        ),
        onChanged: (v) => setState(() {
          _values[f.name] = v;
          if (autoLimits) applyAutoLimits();
        }),
      ),
    );
  }

  /// A field fed by its own code shows the variable that feeds it -- the name
  /// out of the snippet, not the generated channel key behind it, which is
  /// what makes it obvious at a glance where a value comes from.
  Widget _processedField(FieldDef f) {
    final theme = Theme.of(context);
    return InputDecorator(
      decoration: InputDecoration(
        labelText: f.label + (f.required ? ' *' : ''),
        helperText: tr('Berechnet', 'Computed'),
        suffixIcon: IconButton(
          icon: AppIcon(
            AppIcons.formula,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          tooltip: tr('Datenverarbeitung bearbeiten', 'Edit data processing'),
          onPressed: () => _openProcessing(f),
        ),
      ),
      child: Text(
        _fieldOutput[f.name] ?? 'output',
        style: const TextStyle(
          fontFamily: 'monospace',
        ).copyWith(color: theme.colorScheme.primary),
      ),
    );
  }

  Widget _colorField(FieldDef f) {
    const swatches = [
      '#FFFFFF',
      '#000000',
      '#FF3333',
      '#FF6B1A',
      '#F1C40F',
      '#00FF00',
      '#2ECC71',
      '#00AAFF',
      '#0088FF',
      '#8E44AD',
      '#1A1A1A',
    ];
    final current = '${_values[f.name] ?? '#FFFFFF'}';
    return Row(
      children: [
        SizedBox(width: 160, child: Text(f.label)),
        Expanded(
          child: Wrap(
            spacing: 6,
            children: [
              for (final s in swatches)
                InkWell(
                  onTap: () => setState(() => _values[f.name] = s),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: hexColor(s),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: current.toUpperCase() == s
                            ? Theme.of(context).colorScheme.primary
                            : Colors.white24,
                        width: current.toUpperCase() == s ? 3 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Range a preview should exercise: the widget's own min/max pair, else its
/// `max_value` read as symmetric (g-force), else 0..100.
(double, double) _demoRange(WidgetType t) {
  final d = t.defaults;
  for (final k in d.keys) {
    if (!k.contains('min')) continue;
    final lo = d[k], hi = d[k.replaceFirst('min', 'max')];
    if (lo is num && hi is num && hi > lo) {
      return (lo.toDouble(), hi.toDouble());
    }
  }
  final m = d['max_value'];
  if (m is num && m > 0) return (-m.toDouble(), m.toDouble());
  return (0, 100);
}

const double _demoSpan = 10; // seconds of fake recording
const double _demoTime = _demoSpan * 0.7; // where the playhead sits

SignalCurve _demoCurve(String name, double lo, double hi, int phase) {
  const n = 200;
  final t = Float32List(n), v = Float32List(n);
  final mid = (lo + hi) / 2, amp = (hi - lo) / 2 * 0.8;
  for (var i = 0; i < n; i++) {
    t[i] = _demoSpan * i / (n - 1);
    v[i] = mid + amp * math.sin(t[i] * 0.9 + phase * 1.3);
  }
  return SignalCurve(name, t, v);
}

String _f32(Float32List a) => base64Encode(a.buffer.asUint8List());

/// A lap-shaped GPS trace, so the course widget previews as a track rather
/// than as "Keine GPS-Daten".
final CoursePath _demoCourse = () {
  const n = 200;
  final t = Float32List(n), x = Float32List(n), y = Float32List(n);
  for (var i = 0; i < n; i++) {
    final a = 2 * math.pi * i / (n - 1);
    t[i] = _demoSpan * i / (n - 1);
    x[i] = 0.5 + 0.5 * math.cos(a);
    y[i] = 0.5 + 0.5 * math.sin(a) * (0.6 + 0.4 * math.cos(a).abs());
  }
  return CoursePath.fromJson({
    't': _f32(t),
    'x': _f32(x),
    'y': _f32(y),
    'laps': const [],
  });
}();

/// How the type looks with its default parameters, fed fake data: every signal
/// field is pointed at a curve of its own so tables, charts and dials show
/// something, and the rotation widget previews on the steering wheel the
/// checkout ships.
Widget widgetTypePreview(
  WidgetType t, {
  double width = 96,
  double height = 64,
}) {
  final (lo, hi) = _demoRange(t);
  final params = t.defaults;
  final curves = <String, SignalCurve>{};
  for (final f in t.fields) {
    if (f.type != 'signal') continue;
    params[f.name] = f.label;
    curves[f.label] = _demoCurve(f.label, lo, hi, curves.length);
  }
  // The rotation widget has no default image; the checkout ships one.
  if (params.containsKey('image_path') &&
      '${params['image_path'] ?? ''}'.isEmpty) {
    params['image_path'] = 'assets/icons/steeringWheel.png';
  }
  return SizedBox(
    width: width,
    height: height,
    child: FittedBox(
      child: OverlayRenderer(
        spec: WidgetSpec(id: 'preview', type: t.name, params: params),
        read: (n) => curves[n]?.at(_demoTime),
        curves: curves,
        course: _demoCourse,
        dataTime: _demoTime,
        magnifier: (_) => const ColoredBox(color: Color(0xFF2E3B46)),
      ),
    ),
  );
}

/// Type chooser shown before the config form, mirroring "Add Widget".
Future<WidgetType?> pickWidgetType(
  BuildContext context,
  List<WidgetType> types,
) {
  return showDialog<WidgetType>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(tr('Widget hinzufügen', 'Add Widget')),
      children: [
        SizedBox(
          width: 460,
          height: 520,
          child: ListView(
            children: [
              for (final t in types)
                ListTile(
                  leading: widgetTypePreview(t),
                  title: Text(t.name),
                  subtitle: Text(
                    tr(
                      '${t.fields.length} Parameter',
                      '${t.fields.length} parameters',
                    ),
                  ),
                  onTap: () => Navigator.pop(context, t),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
