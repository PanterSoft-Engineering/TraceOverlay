"""
Configuration schema of every overlay widget type.

The Flutter UI draws the widgets and builds their config dialogs from what
``bridge.widget_types`` returns from here, so this is the one place a widget's
parameters are declared.
"""
from __future__ import annotations

from legacy_labels import GERMAN_LABELS

from widgets.course_gradient import GRADIENT_PRESETS
from widgets.field_types import (
    FieldDef, bool_field, color_field, combo_field, file_field, float_field,
    int_field, signal_field, text_field,
)

CHART_TRACE_COLORS = ['#00FF00', '#FF0000', '#0088FF', '#FFD700',
                      '#FF8800', '#00AAFF', '#FF00FF', '#00FFFF']
TABLE_ROWS = 6


def _chart() -> list[FieldDef]:
    fields = [
        int_field('width', 'Width', default=400, min_val=100, max_val=2000, group='Dimensions'),
        int_field('height', 'Height', default=200, min_val=50, max_val=1000, group='Dimensions'),
        int_field('max_points', 'Max points', default=100, min_val=10, max_val=10000, group='Display'),
        float_field('y_min', 'Y-Minimum', default=0, group='Axes'),
        float_field('y_max', 'Y-Maximum', default=1, group='Axes'),
        float_field('time_window', 'Time window (s)', default=10, min_val=0, max_val=300,
                    description='0 = use max_points instead of a time window – on fast '
                                'channels a very wide window and correspondingly expensive',
                    group='Axes'),
        bool_field('show_border', 'Border', default=True, group='Display'),
        int_field('sample_step', 'Only every nth value', default=1,
                  min_val=1, max_val=1000,
                  description='1 = all values. On very fast channels (e.g. 200 Hz IMU), '
                              '4 for example cuts the work to a quarter.',
                  group='Display'),
    ]
    for i, color in enumerate(CHART_TRACE_COLORS, start=1):
        fields.append(signal_field(f'signal{i}_name', f'Signal {i}',
                                   required=(i == 1), group='Signals'))
        fields.append(color_field(f'signal{i}_color', f'Signal {i} color',
                                  default=color, group='Signals'))
    return fields


def _signal_table() -> list[FieldDef]:
    fields = [
        int_field('width', 'Width', default=220, min_val=80, max_val=1200, group='Dimensions'),
        int_field('row_height', 'Row height', default=22, min_val=10, max_val=80, group='Dimensions'),
        int_field('decimals', 'Decimals', default=1, min_val=0, max_val=6, group='Display'),
        bool_field('show_background', 'Background', default=True, group='Display'),
        color_field('text_color', 'Text color', default='#FFFFFF', group='Display'),
    ]
    for i in range(1, TABLE_ROWS + 1):
        fields.append(signal_field(f'signal{i}_name', f'Signal {i}',
                                   required=(i == 1), group='Signals'))
        fields.append(text_field(f'label{i}', f'Label {i}', group='Signals'))
    return fields


SCHEMAS: dict[str, list[FieldDef]] = {
    'AWD Distribution Widget': [
        signal_field('fl_signal', 'Motor front left', required=True, group='Signals'),
        signal_field('fr_signal', 'Motor front right', required=True, group='Signals'),
        signal_field('rl_signal', 'Motor rear left', required=True, group='Signals'),
        signal_field('rr_signal', 'Motor rear right', required=True, group='Signals'),
        int_field('bar_width', 'Width', default=50, min_val=10, max_val=500, group='Dimensions'),
        int_field('bar_height', 'Height', default=100, min_val=20, max_val=500, group='Dimensions'),
        int_field('H_spacing', 'Horizontal spacing', default=16, min_val=0, max_val=200, group='Dimensions'),
        int_field('V_spacing', 'Vertical spacing', default=8, min_val=0, max_val=200, group='Dimensions'),
        float_field('max_val', 'Max value', default=100, group='Values'),
        float_field('reset_time_s', 'Reset time (s)', default=1, min_val=0, max_val=60, group='Values'),
        bool_field('unipolar', 'Positive values only', default=False, group='Values',
                   description='Bars grow over the full height from the bottom, no negative half.'),
    ],
    'Chart Widget': _chart(),
    'Course Widget': [
        signal_field('gps_lat_signal', 'GPS latitude', required=True, group='GPS'),
        signal_field('gps_lon_signal', 'GPS longitude', required=True, group='GPS'),
        signal_field('color_signal', 'Color signal (optional)', required=False, group='Gradient'),
        int_field('width', 'Width', default=500, min_val=100, max_val=2000, group='Dimensions'),
        int_field('height', 'Height', default=500, min_val=100, max_val=2000, group='Dimensions'),
        int_field('marker_size', 'Marker size', default=5, min_val=2, max_val=50, group='Display'),
        int_field('downsample_factor', 'Downsampling', default=5, min_val=1, max_val=100, group='Display'),
        int_field('zoom_percent', 'Zoom (%)', default=100, min_val=1, max_val=100, group='Display',
                  description='100 = whole course in view, smaller zooms into the centre.'),
        int_field('line_width', 'Line width', default=2, min_val=1, max_val=10, group='Display'),
        bool_field('lap_trigger_enabled', 'Lap trigger enabled', default=False, group='Lap-Trigger'),
        float_field('lap_trigger_latitude', 'Trigger latitude', default=0, group='Lap-Trigger'),
        float_field('lap_trigger_longitude', 'Trigger longitude', default=0, group='Lap-Trigger'),
        float_field('lap_trigger_radius_m', 'Trigger radius (m)', default=5.0, min_val=0.5, max_val=100, group='Lap-Trigger'),
        float_field('lap_finish_track_percent', 'Finish position (%)', default=-1.0,
                    min_val=-1.0, max_val=100.0, group='Lap-Trigger',
                    description='Single hotlap: finish at x % of the track. -1 = circuit (start = finish).'),
        float_field('lap_min_time_s', 'Min lap time (s)', default=1.0, min_val=0, max_val=600, group='Lap-Trigger'),
        bool_field('show_lap_overlay', 'Show lap times', default=True, group='Lap-Trigger'),
        float_field('lap_overlay_pos_x_percent', 'Lap times X (%)', default=50.0,
                    min_val=0.0, max_val=100.0, group='Lap-Trigger',
                    description='0 = left, 50 = centre, 100 = right.'),
        float_field('lap_overlay_pos_y_percent', 'Lap times Y (%)', default=50.0,
                    min_val=0.0, max_val=100.0, group='Lap-Trigger',
                    description='0 = top, 50 = centre, 100 = bottom.'),
        float_field('gradient_min', 'Gradient Min', default=0, group='Gradient'),
        float_field('gradient_max', 'Gradient Max', default=0, group='Gradient'),
        combo_field('gradient_palette', 'Gradient Palette',
                    options=list(GRADIENT_PRESETS.keys()), default='Turbo', group='Gradient'),
        bool_field('gradient_inverted', 'Gradient inverted', default=False, group='Gradient'),
        bool_field('auto_gradient_limits', 'Auto Gradient Limits', default=False, group='Gradient'),
        bool_field('average_laps', 'Average laps', default=False, group='Advanced'),
        int_field('average_resolution', 'Averaging resolution', default=0, min_val=0, max_val=10000, group='Advanced'),
    ],
    'Dual Bar Widget': [
        signal_field('signal1_name', 'Signal 1', required=True),
        signal_field('signal2_name', 'Signal 2', required=True),
        signal_field('signal3_name', 'Signal 3 (optional)', required=False),
        int_field('bar_width', 'Bar width', default=50, min_val=10, max_val=500),
        int_field('bar_height', 'Bar height', default=100, min_val=20, max_val=500),
        int_field('spacing', 'Spacing', default=8, min_val=0, max_val=100),
        float_field('green_min_val', 'Min value 1', default=0),
        float_field('green_max_val', 'Max value 1', default=100),
        float_field('red_min_val', 'Min value 2', default=0),
        float_field('red_max_val', 'Max value 2', default=100),
        float_field('secondary_red_min_val', 'Min value 3', default=0),
        float_field('secondary_red_max_val', 'Max value 3', default=100),
        float_field('reset_time_s', 'Reset time (s)', default=1, min_val=0, max_val=60),
    ],
    'G-Force Widget': [
        signal_field('gforce_x_signal', 'G-Force X', required=True),
        signal_field('gforce_y_signal', 'G-Force Y', required=True),
        int_field('diameter', 'Diameter', default=100, min_val=50, max_val=500),
        float_field('max_value', 'Max G value', default=1, min_val=0.1, max_val=20),
        bool_field('invert', 'Invert', default=False),
        int_field('filter_window', 'Filter window', default=1, min_val=1, max_val=100),
        bool_field('convert_to_g', 'Convert to G', default=False,
                   description='Converts values from m/s² to G'),
        int_field('retention_time', 'Hold time (ms)', default=1000, min_val=0, max_val=10000),
        bool_field('show_absolute', 'Show absolute value', default=False,
                   description='Shows the magnitude of the G-force as text'),
    ],
    'Gauge Widget': [
        signal_field('signal_name', 'Signal', required=True),
        text_field('label', 'Caption', default='Speed'),
        text_field('unit', 'Unit', default='',
                   description='Empty = unit from the MF4 signal'),
        int_field('size', 'Size (px)', default=160, min_val=80, max_val=500),
        float_field('min_value', 'Min value', default=0),
        float_field('max_value', 'Max value', default=200),
        int_field('tick_count', 'Major ticks', default=10, min_val=2, max_val=50,
                  description='Number of major tick marks'),
        int_field('decimals', 'Decimals', default=0, min_val=0, max_val=3),
        bool_field('show_label', 'Show caption', default=True),
        color_field('arc_color', 'Arc color', default='#00AAFF'),
        color_field('needle_color', 'Needle color', default='#FF3333'),
        color_field('text_color', 'Text color', default='#FFFFFF'),
        color_field('bg_color', 'Background', default='#1A1A1A'),
        combo_field('style', 'Style', ['Voll', 'Halbbogen', 'Dreiviertel'], default='Dreiviertel',
                    option_labels=['Full', 'Half arc', 'Three-quarter']),
    ],
    'Indicator Widget': [
        signal_field('signal_name', 'Signal', required=True),
        int_field('diameter', 'Diameter', default=50, min_val=10, max_val=500),
        float_field('threshold', 'Threshold', default=0),
        text_field('text', 'Text', default=''),
        color_field('on_color', 'On color', default='#00FF00'),
        color_field('off_color', 'Off color', default='#CCCCCC'),
    ],
    'Clock Widget': [
        combo_field('mode', 'Time', ['Videozeit', 'Datenzeit', 'Uhrzeit (MF4)'],
                    option_labels=['Video time', 'Data time', 'Clock time (MF4)'],
                    default='Videozeit',
                    description='Clock time = recording start from the MF4 header plus data time.'),
        text_field('prefix', 'Prefix', default=''),
        bool_field('show_millis', 'Milliseconds', default=False),
        int_field('text_size', 'Text size', default=16, min_val=6, max_val=96),
        color_field('text_color', 'Text color', default='#FFFFFF'),
        bool_field('show_background', 'Background', default=True),
    ],
    'Corner Widget': [
        signal_field('fl_signal', 'Front left', required=True, group='Signals'),
        signal_field('fr_signal', 'Front right', required=True, group='Signals'),
        signal_field('rl_signal', 'Rear left', required=True, group='Signals'),
        signal_field('rr_signal', 'Rear right', required=True, group='Signals'),
        text_field('label', 'Caption', default='', group='Display'),
        int_field('size', 'Width', default=160, min_val=60, max_val=800, group='Display'),
        int_field('decimals', 'Decimals', default=0, min_val=0, max_val=3, group='Display'),
        bool_field('show_values', 'Show values', default=True, group='Display'),
        float_field('min_value', 'Min value', default=20, group='Scale'),
        float_field('max_value', 'Max value', default=120, group='Scale'),
        color_field('cold_color', 'Color min', default='#0088FF', group='Scale'),
        color_field('ok_color', 'Color middle', default='#00FF00', group='Scale'),
        color_field('hot_color', 'Color max', default='#FF3333', group='Scale'),
    ],
    'Lap Timer Widget': [
        text_field('course_widget', 'Course-Widget-ID', default='',
                   description="Laps come from this Course Widget's lap trigger. "
                               'Empty = the first Course Widget.'),
        bool_field('show_delta', 'Delta to best', default=True),
        bool_field('show_last', 'Last lap', default=True),
        bool_field('show_best', 'Best time', default=True),
        bool_field('show_lap_number', 'Lap number', default=True),
        int_field('text_size', 'Text size', default=22, min_val=8, max_val=96),
        color_field('text_color', 'Text color', default='#FFFFFF'),
        bool_field('show_background', 'Background', default=True),
    ],
    'Rotation Widget': [
        signal_field('signal_name', 'Signal', required=False,
                     description='Empty = fixed image, e.g. a logo.'),
        file_field('image_path', 'Image path', file_filter='Images (*.png *.jpg *.jpeg *.webp)'),
        int_field('width', 'Width', default=100, min_val=20, max_val=1000),
        int_field('height', 'Height', default=100, min_val=20, max_val=1000),
        float_field('max_angle_left', 'Max angle left', default=-90, min_val=-360, max_val=0),
        float_field('max_angle_right', 'Max angle right', default=90, min_val=0, max_val=360),
        bool_field('invert_direction', 'Invert direction', default=False),
    ],
    'Shift Light Widget': [
        signal_field('signal_name', 'Signal', required=True),
        int_field('led_count', 'LED count', default=10, min_val=3, max_val=30, group='Dimensions'),
        int_field('led_size', 'LED size', default=18, min_val=6, max_val=80, group='Dimensions'),
        int_field('spacing', 'Spacing', default=4, min_val=0, max_val=40, group='Dimensions'),
        float_field('min_value', 'Min value', default=0, group='Scale'),
        float_field('max_value', 'Max value', default=12000, group='Scale'),
        int_field('green_leds', 'Green LEDs', default=4, min_val=0, max_val=30, group='Colors'),
        int_field('yellow_leds', 'Yellow LEDs', default=3, min_val=0, max_val=30, group='Colors',
                  description='The rest of the strip turns red'),
        color_field('off_color', 'Off color', default='#1A1A1A', group='Colors'),
        bool_field('show_value', 'Show value', default=True, group='Display'),
    ],
    'Signal Table Widget': _signal_table(),
    'Single Bar Widget': [
        signal_field('signal_name', 'Signal', required=True),
        int_field('bar_width', 'Width', default=50, min_val=10, max_val=500),
        int_field('bar_height', 'Height', default=100, min_val=20, max_val=500),
        float_field('min_value', 'Min value', default=0),
        float_field('max_value', 'Max value', default=100),
        float_field('reset_time_s', 'Reset time (s)', default=1, min_val=0, max_val=60),
        bool_field('max_history', 'Max value history', default=False),
        color_field('color', 'Color', default='#00FF00'),
    ],
    'State Widget': [
        signal_field('signal_name', 'Signal', required=True),
        text_field('states', 'States', default='0=AUS:#888888; 1=AN:#00FF00',
                   description='value=Text[:#color], separated by ";". '
                               'The value is rounded to the nearest integer.'),
        text_field('label', 'Caption', default=''),
        color_field('default_color', 'Color otherwise', default='#FFFFFF',
                    description='For values without an entry; the value itself is shown then.'),
        int_field('text_size', 'Text size', default=24, min_val=6, max_val=160),
        bool_field('show_background', 'Background', default=True),
    ],
    'Text Widget': [
        signal_field('signal_name', 'Signal', required=True),
        text_field('text', 'Text', default='Value'),
        int_field('text_size', 'Text size', default=12, min_val=6, max_val=72),
        color_field('text_color', 'Text color', default='#FFFFFF'),
    ],
    'XY Widget': [
        signal_field('x_signal', 'Signal X', required=True, group='Signals'),
        signal_field('y_signal', 'Signal Y', required=True, group='Signals'),
        int_field('width', 'Width', default=200, min_val=60, max_val=2000, group='Dimensions'),
        int_field('height', 'Height', default=200, min_val=60, max_val=2000, group='Dimensions'),
        float_field('x_min', 'X Min', default=0, group='Scale'),
        float_field('x_max', 'X Max', default=100, group='Scale'),
        float_field('y_min', 'Y Min', default=0, group='Scale'),
        float_field('y_max', 'Y Max', default=100, group='Scale'),
        float_field('retention_time', 'Trail (s)', default=5.0, min_val=0, max_val=600,
                    group='Display'),
        color_field('dot_color', 'Dot color', default='#FF6B1A', group='Display'),
    ],
    'Zoom Widget': [
        int_field('width', 'Width', default=240, min_val=40, max_val=2000),
        int_field('height', 'Height', default=180, min_val=40, max_val=2000),
        float_field('magnification', 'Magnification', default=2.0,
                    min_val=1.0, max_val=20.0, step=0.5),
        color_field('border_color', 'Border color', default='#FFFFFF'),
    ],
}

# Labels used by .cfg files written before the schema rename.
# Value = candidate internal names, resolved against the widget's own
# schema so ambiguous labels ("Max value", "Width") land on the right field.
# ponytail: flat map, no per-widget nesting – ambiguity is resolved by
# schema lookup. Nest by widget type only if two widgets ever claim the
# same legacy label for different fields.
LEGACY_LABELS = {
    # AWD Distribution
    'Motor 1 Drehmoment': ('fl_signal',),
    'Motor 2 Drehmoment': ('fr_signal',),
    'Motor 3 Drehmoment': ('rl_signal',),
    'Motor 4 Drehmoment': ('rr_signal',),
    'H-Abstand': ('H_spacing',),
    'V-Abstand': ('V_spacing',),
    'Reset Zeit (s)': ('reset_time_s',),
    'Balken-Breite': ('bar_width',),
    'Balken-Höhe': ('bar_height',),
    'Breite': ('width', 'bar_width'),
    'Höhe': ('height', 'bar_height'),
    'Max Wert': ('max_val', 'max_value'),
    'Min Wert': ('min_value',),
    # G-Force
    'Größe': ('diameter', 'size'),
    # Rotation
    'Min Winkel': ('max_angle_left',),
    'Max Winkel': ('max_angle_right',),
    # Chart
    'Y-Min': ('y_min',),
    'Y-Max': ('y_max',),
    'Rahmen anzeigen': ('show_border',),
    'Signal 2 (optional)': ('signal2_name',),
    'Signal 3 (optional)': ('signal3_name',),
    'Farbe 1': ('signal1_color',),
    'Farbe 2': ('signal2_color',),
    'Farbe 3': ('signal3_color',),
    # Course
    'GPS Latitude': ('gps_lat_signal',),
    'GPS Longitude': ('gps_lon_signal',),
    'Marker Größe': ('marker_size',),
    'Downsample Faktor': ('downsample_factor',),
    'Zoom-Prozent': ('zoom_percent',),
    'Linienstärke': ('line_width',),
    'Runden Trigger aktivieren': ('lap_trigger_enabled',),
    'Rundenanzeige anzeigen': ('show_lap_overlay',),
    'Trigger Latitude': ('lap_trigger_latitude',),
    'Trigger Longitude': ('lap_trigger_longitude',),
}


def translate_params(widget_type: str, params: dict) -> dict:
    """
    Map a legacy parameter block onto schema field names.

    Checks in order: already a field name, a current dialog label, a legacy
    label; anything else passes through. An unknown type is returned as is.
    """
    schema = SCHEMAS.get(widget_type)
    if schema is None:
        return params
    by_label = {f.label: f.name for f in schema}
    by_label.update({GERMAN_LABELS[f.label]: f.name for f in schema if f.label in GERMAN_LABELS})
    names = {f.name for f in schema}
    out = {}
    for key, value in params.items():
        if key in names:
            out[key] = value
        elif key in by_label:
            out[by_label[key]] = value
        else:
            legacy = next((n for n in LEGACY_LABELS.get(key, ()) if n in names), None)
            out[legacy or key] = value
    return out
