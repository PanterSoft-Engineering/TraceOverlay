"""
Configuration schema of every overlay widget type.

The Flutter UI draws the widgets and builds their config dialogs from what
``bridge.widget_types`` returns from here, so this is the one place a widget's
parameters are declared.
"""
from __future__ import annotations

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
        int_field('width', 'Breite', default=400, min_val=100, max_val=2000, group='Abmessungen'),
        int_field('height', 'Höhe', default=200, min_val=50, max_val=1000, group='Abmessungen'),
        int_field('max_points', 'Max. Punkte', default=100, min_val=10, max_val=10000, group='Darstellung'),
        float_field('y_min', 'Y-Minimum', default=0, group='Achsen'),
        float_field('y_max', 'Y-Maximum', default=1, group='Achsen'),
        float_field('time_window', 'Zeitfenster (s)', default=10, min_val=0, max_val=300,
                    description='0 = nutze max_points statt Zeitfenster – auf schnellen '
                                'Kanälen ein sehr breites Fenster und entsprechend teuer',
                    group='Achsen'),
        bool_field('show_border', 'Rahmen', default=True, group='Darstellung'),
        int_field('sample_step', 'Nur jeden n-ten Wert', default=1,
                  min_val=1, max_val=1000,
                  description='1 = alle Werte. Bei sehr schnellen Kanälen '
                              '(z. B. 200 Hz IMU) reduziert z. B. 4 den '
                              'Rechenaufwand auf ein Viertel.',
                  group='Darstellung'),
    ]
    for i, color in enumerate(CHART_TRACE_COLORS, start=1):
        fields.append(signal_field(f'signal{i}_name', f'Signal {i}',
                                   required=(i == 1), group='Signale'))
        fields.append(color_field(f'signal{i}_color', f'Farbe Signal {i}',
                                  default=color, group='Signale'))
    return fields


def _signal_table() -> list[FieldDef]:
    fields = [
        int_field('width', 'Breite', default=220, min_val=80, max_val=1200, group='Abmessungen'),
        int_field('row_height', 'Zeilenhöhe', default=22, min_val=10, max_val=80, group='Abmessungen'),
        int_field('decimals', 'Nachkommastellen', default=1, min_val=0, max_val=6, group='Darstellung'),
        bool_field('show_background', 'Hintergrund', default=True, group='Darstellung'),
        color_field('text_color', 'Textfarbe', default='#FFFFFF', group='Darstellung'),
    ]
    for i in range(1, TABLE_ROWS + 1):
        fields.append(signal_field(f'signal{i}_name', f'Signal {i}',
                                   required=(i == 1), group='Signale'))
        fields.append(text_field(f'label{i}', f'Label {i}', group='Signale'))
    return fields


SCHEMAS: dict[str, list[FieldDef]] = {
    'AWD Distribution Widget': [
        signal_field('fl_signal', 'Motor vorne links', required=True, group='Signale'),
        signal_field('fr_signal', 'Motor vorne rechts', required=True, group='Signale'),
        signal_field('rl_signal', 'Motor hinten links', required=True, group='Signale'),
        signal_field('rr_signal', 'Motor hinten rechts', required=True, group='Signale'),
        int_field('bar_width', 'Breite', default=50, min_val=10, max_val=500, group='Abmessungen'),
        int_field('bar_height', 'Höhe', default=100, min_val=20, max_val=500, group='Abmessungen'),
        int_field('H_spacing', 'Horizontaler Abstand', default=16, min_val=0, max_val=200, group='Abmessungen'),
        int_field('V_spacing', 'Vertikaler Abstand', default=8, min_val=0, max_val=200, group='Abmessungen'),
        float_field('max_val', 'Max Wert', default=100, group='Werte'),
        float_field('reset_time_s', 'Reset-Zeit (s)', default=1, min_val=0, max_val=60, group='Werte'),
        bool_field('unipolar', 'Nur positive Werte', default=False, group='Werte',
                   description='Balken wachsen über die volle Höhe von unten, keine negative Hälfte.'),
    ],
    'Chart Widget': _chart(),
    'Course Widget': [
        signal_field('gps_lat_signal', 'GPS Breitengrad', required=True, group='GPS'),
        signal_field('gps_lon_signal', 'GPS Längengrad', required=True, group='GPS'),
        signal_field('color_signal', 'Farb-Signal (optional)', required=False, group='Gradient'),
        int_field('width', 'Breite', default=500, min_val=100, max_val=2000, group='Abmessungen'),
        int_field('height', 'Höhe', default=500, min_val=100, max_val=2000, group='Abmessungen'),
        int_field('marker_size', 'Markergröße', default=5, min_val=2, max_val=50, group='Darstellung'),
        int_field('downsample_factor', 'Downsampling', default=5, min_val=1, max_val=100, group='Darstellung'),
        int_field('zoom_percent', 'Zoom (%)', default=100, min_val=1, max_val=100, group='Darstellung',
                  description='100 = ganzer Kurs im Fenster, kleiner zoomt auf die Mitte.'),
        int_field('line_width', 'Linienbreite', default=2, min_val=1, max_val=10, group='Darstellung'),
        bool_field('lap_trigger_enabled', 'Lap-Trigger aktiv', default=False, group='Lap-Trigger'),
        float_field('lap_trigger_latitude', 'Trigger Breitengrad', default=0, group='Lap-Trigger'),
        float_field('lap_trigger_longitude', 'Trigger Längengrad', default=0, group='Lap-Trigger'),
        float_field('lap_trigger_radius_m', 'Trigger Radius (m)', default=5.0, min_val=0.5, max_val=100, group='Lap-Trigger'),
        float_field('lap_finish_track_percent', 'Ziel-Position (%)', default=-1.0,
                    min_val=-1.0, max_val=100.0, group='Lap-Trigger',
                    description='Einzel-Hotlap: Ziel bei x % der Strecke. -1 = Rundkurs (Start = Ziel).'),
        float_field('lap_min_time_s', 'Min. Rundenzeit (s)', default=1.0, min_val=0, max_val=600, group='Lap-Trigger'),
        bool_field('show_lap_overlay', 'Rundenzeiten anzeigen', default=True, group='Lap-Trigger'),
        float_field('lap_overlay_pos_x_percent', 'Rundenzeiten X (%)', default=50.0,
                    min_val=0.0, max_val=100.0, group='Lap-Trigger',
                    description='0 = links, 50 = mittig, 100 = rechts.'),
        float_field('lap_overlay_pos_y_percent', 'Rundenzeiten Y (%)', default=50.0,
                    min_val=0.0, max_val=100.0, group='Lap-Trigger',
                    description='0 = oben, 50 = mittig, 100 = unten.'),
        float_field('gradient_min', 'Gradient Min', default=0, group='Gradient'),
        float_field('gradient_max', 'Gradient Max', default=0, group='Gradient'),
        combo_field('gradient_palette', 'Gradient Palette',
                    options=list(GRADIENT_PRESETS.keys()), default='Turbo', group='Gradient'),
        bool_field('gradient_inverted', 'Gradient invertiert', default=False, group='Gradient'),
        bool_field('auto_gradient_limits', 'Auto Gradient Limits', default=False, group='Gradient'),
        bool_field('average_laps', 'Runden mitteln', default=False, group='Erweitert'),
        int_field('average_resolution', 'Mittelungs-Auflösung', default=0, min_val=0, max_val=10000, group='Erweitert'),
    ],
    'Dual Bar Widget': [
        signal_field('signal1_name', 'Signal 1', required=True),
        signal_field('signal2_name', 'Signal 2', required=True),
        signal_field('signal3_name', 'Signal 3 (optional)', required=False),
        int_field('bar_width', 'Balken-Breite', default=50, min_val=10, max_val=500),
        int_field('bar_height', 'Balken-Höhe', default=100, min_val=20, max_val=500),
        int_field('spacing', 'Abstand', default=8, min_val=0, max_val=100),
        float_field('green_min_val', 'Min Wert 1', default=0),
        float_field('green_max_val', 'Max Wert 1', default=100),
        float_field('red_min_val', 'Min Wert 2', default=0),
        float_field('red_max_val', 'Max Wert 2', default=100),
        float_field('secondary_red_min_val', 'Min Wert 3', default=0),
        float_field('secondary_red_max_val', 'Max Wert 3', default=100),
        float_field('reset_time_s', 'Reset-Zeit (s)', default=1, min_val=0, max_val=60),
    ],
    'G-Force Widget': [
        signal_field('gforce_x_signal', 'G-Force X', required=True),
        signal_field('gforce_y_signal', 'G-Force Y', required=True),
        int_field('diameter', 'Durchmesser', default=100, min_val=50, max_val=500),
        float_field('max_value', 'Max G-Wert', default=1, min_val=0.1, max_val=20),
        bool_field('invert', 'Invertieren', default=False),
        int_field('filter_window', 'Filter-Fenster', default=1, min_val=1, max_val=100),
        bool_field('convert_to_g', 'In G umwandeln', default=False,
                   description='Konvertiert Werte von m/s² nach G'),
        int_field('retention_time', 'Haltezeit (ms)', default=1000, min_val=0, max_val=10000),
        bool_field('show_absolute', 'Absolutwert anzeigen', default=False,
                   description='Zeigt den Betrag der G-Kraft als Text an'),
    ],
    'Gauge Widget': [
        signal_field('signal_name', 'Signal', required=True),
        text_field('label', 'Beschriftung', default='Speed'),
        text_field('unit', 'Einheit', default='',
                   description='Leer = Einheit aus dem MF4-Signal'),
        int_field('size', 'Größe (px)', default=160, min_val=80, max_val=500),
        float_field('min_value', 'Min Wert', default=0),
        float_field('max_value', 'Max Wert', default=200),
        int_field('tick_count', 'Hauptstriche', default=10, min_val=2, max_val=50,
                  description='Anzahl der großen Teilstriche'),
        int_field('decimals', 'Dezimalstellen', default=0, min_val=0, max_val=3),
        bool_field('show_label', 'Beschriftung zeigen', default=True),
        color_field('arc_color', 'Bogenfarbe', default='#00AAFF'),
        color_field('needle_color', 'Nadelfarbe', default='#FF3333'),
        color_field('text_color', 'Textfarbe', default='#FFFFFF'),
        color_field('bg_color', 'Hintergrund', default='#1A1A1A'),
        combo_field('style', 'Stil', ['Voll', 'Halbbogen', 'Dreiviertel'], default='Dreiviertel'),
    ],
    'Indicator Widget': [
        signal_field('signal_name', 'Signal', required=True),
        int_field('diameter', 'Durchmesser', default=50, min_val=10, max_val=500),
        float_field('threshold', 'Schwellwert', default=0),
        text_field('text', 'Text', default=''),
        color_field('on_color', 'An-Farbe', default='#00FF00'),
        color_field('off_color', 'Aus-Farbe', default='#CCCCCC'),
    ],
    'Clock Widget': [
        combo_field('mode', 'Zeit', ['Videozeit', 'Datenzeit', 'Uhrzeit (MF4)'],
                    default='Videozeit',
                    description='Uhrzeit = Aufnahmestart aus dem MF4-Header plus Datenzeit.'),
        text_field('prefix', 'Präfix', default=''),
        bool_field('show_millis', 'Millisekunden', default=False),
        int_field('text_size', 'Text-Größe', default=16, min_val=6, max_val=96),
        color_field('text_color', 'Textfarbe', default='#FFFFFF'),
        bool_field('show_background', 'Hintergrund', default=True),
    ],
    'Corner Widget': [
        signal_field('fl_signal', 'Vorne links', required=True, group='Signale'),
        signal_field('fr_signal', 'Vorne rechts', required=True, group='Signale'),
        signal_field('rl_signal', 'Hinten links', required=True, group='Signale'),
        signal_field('rr_signal', 'Hinten rechts', required=True, group='Signale'),
        text_field('label', 'Beschriftung', default='', group='Darstellung'),
        int_field('size', 'Breite', default=160, min_val=60, max_val=800, group='Darstellung'),
        int_field('decimals', 'Dezimalstellen', default=0, min_val=0, max_val=3, group='Darstellung'),
        bool_field('show_values', 'Werte anzeigen', default=True, group='Darstellung'),
        float_field('min_value', 'Min Wert', default=20, group='Skala'),
        float_field('max_value', 'Max Wert', default=120, group='Skala'),
        color_field('cold_color', 'Farbe Min', default='#0088FF', group='Skala'),
        color_field('ok_color', 'Farbe Mitte', default='#00FF00', group='Skala'),
        color_field('hot_color', 'Farbe Max', default='#FF3333', group='Skala'),
    ],
    'Lap Timer Widget': [
        text_field('course_widget', 'Course-Widget-ID', default='',
                   description='Runden kommen aus dem Lap-Trigger dieses Course Widgets. '
                               'Leer = das erste Course Widget.'),
        bool_field('show_delta', 'Delta zur Bestzeit', default=True),
        bool_field('show_last', 'Letzte Runde', default=True),
        bool_field('show_best', 'Bestzeit', default=True),
        bool_field('show_lap_number', 'Rundennummer', default=True),
        int_field('text_size', 'Text-Größe', default=22, min_val=8, max_val=96),
        color_field('text_color', 'Textfarbe', default='#FFFFFF'),
        bool_field('show_background', 'Hintergrund', default=True),
    ],
    'Rotation Widget': [
        signal_field('signal_name', 'Signal', required=False,
                     description='Leer = feststehendes Bild, z. B. ein Logo.'),
        file_field('image_path', 'Bild-Pfad', file_filter='Images (*.png *.jpg *.jpeg *.svg)'),
        int_field('width', 'Breite', default=100, min_val=20, max_val=1000),
        int_field('height', 'Höhe', default=100, min_val=20, max_val=1000),
        float_field('max_angle_left', 'Max Winkel links', default=-90, min_val=-360, max_val=0),
        float_field('max_angle_right', 'Max Winkel rechts', default=90, min_val=0, max_val=360),
        bool_field('invert_direction', 'Richtung invertieren', default=False),
    ],
    'Shift Light Widget': [
        signal_field('signal_name', 'Signal', required=True),
        int_field('led_count', 'Anzahl LEDs', default=10, min_val=3, max_val=30, group='Abmessungen'),
        int_field('led_size', 'LED-Größe', default=18, min_val=6, max_val=80, group='Abmessungen'),
        int_field('spacing', 'Abstand', default=4, min_val=0, max_val=40, group='Abmessungen'),
        float_field('min_value', 'Min Wert', default=0, group='Skala'),
        float_field('max_value', 'Max Wert', default=12000, group='Skala'),
        int_field('green_leds', 'Grüne LEDs', default=4, min_val=0, max_val=30, group='Farben'),
        int_field('yellow_leds', 'Gelbe LEDs', default=3, min_val=0, max_val=30, group='Farben',
                  description='Der Rest der Leiste wird rot'),
        color_field('off_color', 'Aus-Farbe', default='#1A1A1A', group='Farben'),
        bool_field('show_value', 'Wert anzeigen', default=True, group='Darstellung'),
    ],
    'Signal Table Widget': _signal_table(),
    'Single Bar Widget': [
        signal_field('signal_name', 'Signal', required=True),
        int_field('bar_width', 'Breite', default=50, min_val=10, max_val=500),
        int_field('bar_height', 'Höhe', default=100, min_val=20, max_val=500),
        float_field('min_value', 'Min Wert', default=0),
        float_field('max_value', 'Max Wert', default=100),
        float_field('reset_time_s', 'Reset-Zeit (s)', default=1, min_val=0, max_val=60),
        bool_field('max_history', 'Max-Wert Historie', default=False),
        color_field('color', 'Farbe', default='#00FF00'),
    ],
    'State Widget': [
        signal_field('signal_name', 'Signal', required=True),
        text_field('states', 'Zustände', default='0=AUS:#888888; 1=AN:#00FF00',
                   description='wert=Text[:#Farbe], getrennt durch ";". '
                               'Der Wert wird auf die nächste Ganzzahl gerundet.'),
        text_field('label', 'Beschriftung', default=''),
        color_field('default_color', 'Farbe sonst', default='#FFFFFF',
                    description='Für Werte ohne Eintrag; angezeigt wird dann der Wert selbst.'),
        int_field('text_size', 'Text-Größe', default=24, min_val=6, max_val=160),
        bool_field('show_background', 'Hintergrund', default=True),
    ],
    'Text Widget': [
        signal_field('signal_name', 'Signal', required=True),
        text_field('text', 'Text', default='Value'),
        int_field('text_size', 'Text-Größe', default=12, min_val=6, max_val=72),
        color_field('text_color', 'Textfarbe', default='#FFFFFF'),
    ],
    'XY Widget': [
        signal_field('x_signal', 'Signal X', required=True, group='Signale'),
        signal_field('y_signal', 'Signal Y', required=True, group='Signale'),
        int_field('width', 'Breite', default=200, min_val=60, max_val=2000, group='Abmessungen'),
        int_field('height', 'Höhe', default=200, min_val=60, max_val=2000, group='Abmessungen'),
        float_field('x_min', 'X Min', default=0, group='Skala'),
        float_field('x_max', 'X Max', default=100, group='Skala'),
        float_field('y_min', 'Y Min', default=0, group='Skala'),
        float_field('y_max', 'Y Max', default=100, group='Skala'),
        float_field('retention_time', 'Spur (s)', default=5.0, min_val=0, max_val=600,
                    group='Darstellung'),
        color_field('dot_color', 'Punktfarbe', default='#FF6B1A', group='Darstellung'),
    ],
    'Zoom Widget': [
        int_field('width', 'Breite', default=240, min_val=40, max_val=2000),
        int_field('height', 'Höhe', default=180, min_val=40, max_val=2000),
        float_field('magnification', 'Vergrößerung', default=2.0,
                    min_val=1.0, max_val=20.0, step=0.5),
        color_field('border_color', 'Rahmenfarbe', default='#FFFFFF'),
    ],
}

# Labels used by .cfg files written before the schema rename.
# Value = candidate internal names, resolved against the widget's own
# schema so ambiguous labels ("Max Wert", "Breite") land on the right field.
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
