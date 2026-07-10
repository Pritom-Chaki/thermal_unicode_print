import 'package:flutter_test/flutter_test.dart';

import 'package:thermal_unicode_print_example/main.dart';

void main() {
  testWidgets('Demo app renders the receipt preview', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const DemoApp());

    // The receipt preview images are rasterized via PictureRecorder.toImage,
    // a real engine-driven Future — it never resolves inside pumpAndSettle's
    // fake-async zone, so let real async work run via runAsync instead.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();

    expect(find.text('thermal_unicode_print demo'), findsOneWidget);
    expect(find.text('Print demo receipt'), findsOneWidget);
  });
}
