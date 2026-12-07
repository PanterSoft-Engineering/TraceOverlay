/// UI language, from the 'language' preference ('de' or 'en'). TraceOverlayApp sets it
/// on every rebuild, which every settings change triggers.
String uiLanguage = 'de';

/// The UI string in the current language. Both texts sit at the call site, so
/// interpolation works as usual and no key can go stale.
// ponytail: two languages inline; move to ARB files if a third one is needed.
String tr(String de, String en) => uiLanguage == 'en' ? en : de;

/// A widget schema string (label, group, description or combo option) from
/// src/widget_schemas.py, which declares them in German only.
String trSchema(String de) => uiLanguage == 'en' ? (_schemaEn[de] ?? de) : de;

// ponytail: keyed by the German text; a schema label renamed in Python shows
// in German until it is added here.
final _schemaEn = {
  // Groups
  'Allgemein': 'General', 'Abmessungen': 'Dimensions', 'Achsen': 'Axes',
  'Darstellung': 'Display', 'Erweitert': 'Advanced', 'Farben': 'Colors',
  'Signale': 'Signals', 'Skala': 'Scale', 'Werte': 'Values',
  // Labels
  'Absolutwert anzeigen': 'Show absolute value', 'Abstand': 'Spacing',
  'An-Farbe': 'On color', 'Anzahl LEDs': 'LED count', 'Aus-Farbe': 'Off color',
  'Balken-Breite': 'Bar width', 'Balken-Höhe': 'Bar height',
  'Beschriftung': 'Caption', 'Beschriftung zeigen': 'Show caption',
  'Bestzeit': 'Best time', 'Bild-Pfad': 'Image path',
  'Bogenfarbe': 'Arc color', 'Breite': 'Width',
  'Delta zur Bestzeit': 'Delta to best', 'Dezimalstellen': 'Decimals',
  'Durchmesser': 'Diameter', 'Einheit': 'Unit',
  'Farb-Signal (optional)': 'Color signal (optional)', 'Farbe': 'Color',
  'Farbe Max': 'Color max', 'Farbe Min': 'Color min',
  'Farbe Mitte': 'Color middle', 'Farbe sonst': 'Color otherwise',
  for (var i = 1; i <= 8; i++) 'Farbe Signal $i': 'Signal $i color',
  'Filter-Fenster': 'Filter window', 'GPS Breitengrad': 'GPS latitude',
  'GPS Längengrad': 'GPS longitude', 'Gelbe LEDs': 'Yellow LEDs',
  'Gradient invertiert': 'Gradient inverted', 'Größe (px)': 'Size (px)',
  'Grüne LEDs': 'Green LEDs', 'Haltezeit (ms)': 'Hold time (ms)',
  'Hauptstriche': 'Major ticks', 'Hinten links': 'Rear left',
  'Hinten rechts': 'Rear right', 'Hintergrund': 'Background',
  'Horizontaler Abstand': 'Horizontal spacing', 'Höhe': 'Height',
  'In G umwandeln': 'Convert to G', 'Invertieren': 'Invert',
  'LED-Größe': 'LED size', 'Lap-Trigger aktiv': 'Lap trigger enabled',
  'Letzte Runde': 'Last lap', 'Linienbreite': 'Line width',
  'Markergröße': 'Marker size', 'Max G-Wert': 'Max G value',
  'Max Wert': 'Max value', 'Max Wert 1': 'Max value 1',
  'Max Wert 2': 'Max value 2', 'Max Wert 3': 'Max value 3',
  'Max Winkel links': 'Max angle left', 'Max Winkel rechts': 'Max angle right',
  'Max-Wert Historie': 'Max value history', 'Max. Punkte': 'Max points',
  'Millisekunden': 'Milliseconds', 'Min Wert': 'Min value',
  'Min Wert 1': 'Min value 1', 'Min Wert 2': 'Min value 2',
  'Min Wert 3': 'Min value 3', 'Min. Rundenzeit (s)': 'Min lap time (s)',
  'Mittelungs-Auflösung': 'Averaging resolution',
  'Motor hinten links': 'Motor rear left',
  'Motor hinten rechts': 'Motor rear right',
  'Motor vorne links': 'Motor front left',
  'Motor vorne rechts': 'Motor front right',
  'Nachkommastellen': 'Decimals', 'Nadelfarbe': 'Needle color',
  'Nur jeden n-ten Wert': 'Only every nth value',
  'Nur positive Werte': 'Positive values only', 'Präfix': 'Prefix',
  'Punktfarbe': 'Dot color', 'Rahmen': 'Border', 'Rahmenfarbe': 'Border color',
  'Reset-Zeit (s)': 'Reset time (s)',
  'Richtung invertieren': 'Invert direction', 'Runden mitteln': 'Average laps',
  'Rundennummer': 'Lap number', 'Rundenzeiten X (%)': 'Lap times X (%)',
  'Rundenzeiten Y (%)': 'Lap times Y (%)',
  'Rundenzeiten anzeigen': 'Show lap times', 'Schwellwert': 'Threshold',
  'Signal 3 (optional)': 'Signal 3 (optional)', 'Spur (s)': 'Trail (s)',
  'Stil': 'Style', 'Text-Größe': 'Text size', 'Textfarbe': 'Text color',
  'Trigger Breitengrad': 'Trigger latitude',
  'Trigger Längengrad': 'Trigger longitude',
  'Trigger Radius (m)': 'Trigger radius (m)', 'Vergrößerung': 'Magnification',
  'Vertikaler Abstand': 'Vertical spacing', 'Vorne links': 'Front left',
  'Vorne rechts': 'Front right', 'Wert anzeigen': 'Show value',
  'Werte anzeigen': 'Show values', 'Zeilenhöhe': 'Row height', 'Zeit': 'Time',
  'Zeitfenster (s)': 'Time window (s)',
  'Ziel-Position (%)': 'Finish position (%)', 'Zustände': 'States',
  // Combo options (display only; the German value is what gets stored)
  'Datenzeit': 'Data time', 'Dreiviertel': 'Three-quarter',
  'Halbbogen': 'Half arc', 'Uhrzeit (MF4)': 'Clock time (MF4)',
  'Videozeit': 'Video time', 'Voll': 'Full',
  // Descriptions
  '0 = links, 50 = mittig, 100 = rechts.':
      '0 = left, 50 = centre, 100 = right.',
  '0 = nutze max_points statt Zeitfenster – auf schnellen Kanälen ein sehr breites Fenster und entsprechend teuer':
      '0 = use max_points instead of a time window – on fast channels a very wide window and correspondingly expensive',
  '0 = oben, 50 = mittig, 100 = unten.': '0 = top, 50 = centre, 100 = bottom.',
  '1 = alle Werte. Bei sehr schnellen Kanälen (z. B. 200 Hz IMU) reduziert z. B. 4 den Rechenaufwand auf ein Viertel.':
      '1 = all values. On very fast channels (e.g. 200 Hz IMU), 4 for example cuts the work to a quarter.',
  '100 = ganzer Kurs im Fenster, kleiner zoomt auf die Mitte.':
      '100 = whole course in view, smaller zooms into the centre.',
  'Anzahl der großen Teilstriche': 'Number of major tick marks',
  'Balken wachsen über die volle Höhe von unten, keine negative Hälfte.':
      'Bars grow over the full height from the bottom, no negative half.',
  'Der Rest der Leiste wird rot': 'The rest of the strip turns red',
  'Einzel-Hotlap: Ziel bei x % der Strecke. -1 = Rundkurs (Start = Ziel).':
      'Single hotlap: finish at x % of the track. -1 = circuit (start = finish).',
  'Für Werte ohne Eintrag; angezeigt wird dann der Wert selbst.':
      'For values without an entry; the value itself is shown then.',
  'Konvertiert Werte von m/s² nach G': 'Converts values from m/s² to G',
  'Leer = Einheit aus dem MF4-Signal': 'Empty = unit from the MF4 signal',
  'Leer = feststehendes Bild, z. B. ein Logo.':
      'Empty = fixed image, e.g. a logo.',
  'Runden kommen aus dem Lap-Trigger dieses Course Widgets. Leer = das erste Course Widget.':
      "Laps come from this Course Widget's lap trigger. Empty = the first Course Widget.",
  'Uhrzeit = Aufnahmestart aus dem MF4-Header plus Datenzeit.':
      'Clock time = recording start from the MF4 header plus data time.',
  'Zeigt den Betrag der G-Kraft als Text an':
      'Shows the magnitude of the G-force as text',
  'wert=Text[:#Farbe], getrennt durch ";". Der Wert wird auf die nächste Ganzzahl gerundet.':
      'value=Text[:#color], separated by ";". The value is rounded to the nearest integer.',
};
