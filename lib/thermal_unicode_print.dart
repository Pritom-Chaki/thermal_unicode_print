/// Prints any Unicode script (Bangla, Arabic, Devanagari, ...) on ESC/POS
/// thermal printers by rendering one bounded line/row at a time, instead of
/// screenshotting an entire on-screen receipt. See [ThermalUnicodeRenderer]
/// for the entry point.
library;

export 'src/thermal_cell.dart';
export 'src/thermal_unicode_renderer.dart';
