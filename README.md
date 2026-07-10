# thermal_unicode_print

Print Bangla — or any Unicode script an ESC/POS printer can't render
natively (Devanagari, Arabic, Thai, ...) — on cheap thermal receipt
printers, without screenshotting a Flutter widget.

## The problem

Most ESC/POS thermal printers only understand a handful of built-in Latin
codepages. Anything outside that (Bangla, Hindi, Arabic, ...) has to travel
to the printer as a bitmap, because the printer itself cannot render the
glyphs.

The common workaround: build the receipt as a real on-screen Flutter widget
(often inside an invisible `AlertDialog`), wrap it in a `RepaintBoundary`,
and screenshot the whole thing with `RenderRepaintBoundary.toImage()`.
It works, but it has two problems that get worse as the receipt gets
longer:

- **It's tied to the widget tree.** You need a `BuildContext`, a mounted
  widget, and (usually) an actual dialog on screen to screenshot.
- **Memory scales with the whole receipt.** A large order means a very
  tall widget, which means `toImage()` has to rasterize one huge canvas —
  on a big enough receipt this can crash the app on lower-RAM devices.

## The approach

This package renders text directly with `dart:ui` (`TextPainter` +
`Canvas` + `PictureRecorder`) at exactly the printer's dot width — no
widget tree, no `BuildContext`, no dialog. You call one render per receipt
line (a text block, or a tabular row), same as you'd call
`Generator.text()` / `Generator.row()` from
[esc_pos_utils_plus](https://pub.dev/packages/esc_pos_utils_plus) for
Latin text — output size per call stays constant no matter how many lines
the whole receipt has, because you never rasterize more than one line's
worth of content at a time.

## Usage

```dart
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:thermal_unicode_print/thermal_unicode_print.dart';

final profile = await CapabilityProfile.load();
final generator = Generator(PaperSize.mm58, profile);
const renderer = ThermalUnicodeRenderer(dotsWidth: 384); // 58mm @ 203dpi

final bytes = <int>[];
bytes.addAll(await renderer.textLine(
  generator,
  'ফ্রেশো শপ',
  align: TextAlign.center,
  style: const TextStyle(fontFamily: 'NotoSansBengali', fontSize: 32, fontWeight: FontWeight.bold),
));
bytes.addAll(await renderer.divider(generator));
bytes.addAll(await renderer.row(generator, const [
  ThermalCell('চাল (মিনিকেট)', flex: 5),
  ThermalCell('২', flex: 2, align: TextAlign.center),
  ThermalCell('১৩০.০০', flex: 3, align: TextAlign.right),
]));
bytes.addAll(generator.feed(1));
bytes.addAll(generator.cut());

await PrintBluetoothThermal.writeBytes(bytes);
```

For a full multi-item receipt, build a `List` of steps (text lines,
rows, dividers) and loop over it, appending each step's bytes — see
`example/lib/main.dart` for a complete worked example, including a live
on-screen preview via the `...Png()` variants (`textLinePng`, `rowPng`,
`dividerPng`) so you can see what will print without a physical printer.

## Bring your own font

The renderer is script-agnostic — it just needs a `TextStyle` whose
`fontFamily` actually covers the script you're printing (e.g. Noto Sans
Bengali for Bangla). **Bundle the font file in your app instead of
fetching it at runtime** (e.g. via `google_fonts`'s network download):
a POS device at the counter has to be able to print with no internet
connection. The example app bundles Noto Sans Bengali locally — copy its
`pubspec.yaml` `fonts:` section and `assets/fonts/` as a starting point.

## API

- `ThermalUnicodeRenderer(dotsWidth: ...)` — `dotsWidth` is the printer's
  printable width in dots (384 for 58mm paper, 576 for 80mm, both at the
  typical 203dpi).
- `textLine(generator, text, {style, align, padding})` — one (optionally
  word-wrapped) text block.
- `row(generator, cells, {style, columnGap})` — one tabular row;
  `ThermalCell(text, flex: ..., align: ..., bold: ...)` mirrors
  `Expanded(flex: ...)` inside a `Row`.
- `divider(generator, {thickness, verticalPadding})` — a full-width
  horizontal rule.
- Each of the above has an `...Image()` variant (raw `image` package
  `img.Image`) and a `...Png()` variant (PNG bytes) for previewing or
  further composition without a printer.

## Testing

`toImage()` is a real engine-driven `Future` — it doesn't resolve inside
`pumpAndSettle`'s fake-async zone. If you write widget tests that call the
renderer, wrap the call in `tester.runAsync(...)` (see
`test/thermal_unicode_print_test.dart` and
`example/test/widget_test.dart`).
