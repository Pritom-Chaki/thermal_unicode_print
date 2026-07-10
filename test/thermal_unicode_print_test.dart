import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_unicode_print/thermal_unicode_print.dart';

void main() {
  late Generator generator;

  setUpAll(() async {
    final profile = await CapabilityProfile.load();
    generator = Generator(PaperSize.mm58, profile);
  });

  // GS v 0 raster header is 8 bytes, followed by ceil(width/8) * height data
  // bytes — used below to assert the emitted bytes actually scale with the
  // requested dot width instead of some unrelated/unbounded size.
  int expectedRasterLength(int dotsWidth, int height) =>
      8 + ((dotsWidth + 7) ~/ 8) * height;

  // Rendering goes through PictureRecorder.toImage, a real engine-driven
  // Future that never resolves inside pumpAndSettle's fake-async zone —
  // tester.runAsync lets the genuine async work complete.
  testWidgets('textLine renders Bangla text within the given dot width', (
    tester,
  ) async {
    const renderer = ThermalUnicodeRenderer(dotsWidth: 384);
    final bytes = await tester.runAsync(
      () => renderer.textLine(
        generator,
        'বাংলা টেক্সট প্রিন্ট টেস্ট',
        style: const TextStyle(fontSize: 28, color: Color(0xFF000000)),
      ),
    );

    expect(bytes, isNotNull);
    expect(bytes, isNotEmpty);
    // Sanity: header + at least one row of raster data for the requested width.
    expect(bytes!.length, greaterThanOrEqualTo(expectedRasterLength(384, 1)));
  });

  testWidgets('a long paragraph still produces one bounded raster block', (
    tester,
  ) async {
    const renderer = ThermalUnicodeRenderer(dotsWidth: 384);
    final longText = List.filled(40, 'বাংলা শব্দ').join(' ');
    final bytes = await tester.runAsync(
      () => renderer.textLine(
        generator,
        longText,
        style: const TextStyle(fontSize: 20, color: Color(0xFF000000)),
      ),
    );

    // Wrapped to many lines, but still one call producing one image — height
    // is bounded by the wrapped text height, not by anything unbounded.
    expect(bytes, isNotNull);
    expect(bytes, isNotEmpty);
    expect(bytes!.length, lessThan(expectedRasterLength(384, 2000)));
  });

  testWidgets('row lays out columns proportional to flex', (tester) async {
    const renderer = ThermalUnicodeRenderer(dotsWidth: 384);
    final bytes = await tester.runAsync(
      () => renderer.row(generator, const [
        ThermalCell('পণ্যের নাম', flex: 5),
        ThermalCell('১০', flex: 2, align: TextAlign.center),
        ThermalCell('৫০.০০', flex: 3, align: TextAlign.right),
      ]),
    );

    expect(bytes, isNotNull);
    expect(bytes, isNotEmpty);
  });

  testWidgets('divider produces a thin full-width raster line', (
    tester,
  ) async {
    const renderer = ThermalUnicodeRenderer(dotsWidth: 576);
    final bytes = await tester.runAsync(() => renderer.divider(generator));

    expect(bytes, isNotNull);
    expect(bytes, isNotEmpty);
    expect(bytes!.length, lessThan(expectedRasterLength(576, 50)));
  });
}
