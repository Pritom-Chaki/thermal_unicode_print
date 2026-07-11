import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import 'thermal_cell.dart';

/// Renders Unicode text (Bangla, Arabic, Devanagari, any complex script)
/// straight to a raster image using real `Text`/`Row` widgets — without ever
/// showing a dialog or putting anything the user can see on screen.
///
/// Most ESC/POS thermal printers only understand a handful of Latin
/// codepages, so text in scripts they don't support has to travel as a
/// bitmap. The common workaround is to screenshot a whole multi-item receipt
/// as one on-screen widget — but that means the bitmap (and the memory
/// `toImage()` needs) grows unbounded with content length, which can crash
/// the app on large receipts.
///
/// This renderer avoids that: each call renders exactly one bounded unit (a
/// text line or a single row) sized to the printer's dot width. Emit a
/// receipt by calling [textLine]/[row] once per line, same as you'd call
/// `Generator.text`/`Generator.row` for Latin text — output size per call
/// stays constant no matter how many lines the whole receipt has.
///
/// Text is painted through a real `Text` widget (`RenderParagraph`), not a
/// manually-managed `TextPainter`/`Canvas.drawParagraph` call. On some
/// Android devices' Impeller implementations, a `TextPainter` painted
/// outside of `RenderParagraph`'s own code path produces a correctly *laid
/// out* (non-zero height) but completely blank image — no exception, no
/// error, just zero ink — even when it runs inside a real, on-screen,
/// composited frame. A `Text` widget in the same spot renders fine. So each
/// call briefly mounts real widgets in the nearest `Overlay`, positioned
/// outside the viewport, captures them via `RenderRepaintBoundary`, then
/// removes them. This needs a `MaterialApp`/`CupertinoApp`/`WidgetsApp` (or
/// any ancestor `Overlay`) already mounted — call these after `runApp`, not
/// from `main()` itself.
///
/// Each render method comes in three forms:
///  * `...Image()` — the raw [img.Image], if you want to compose it further.
///  * `...Png()` — PNG bytes, handy for an on-screen preview without a printer.
///  * plain (e.g. [textLine]) — ESC/POS bytes ready to send via
///    `PrintBluetoothThermal.writeBytes`.
class ThermalUnicodeRenderer {
  /// Printer's printable width in dots. Common values: 384 for 58mm paper,
  /// 576 for 80mm paper, both at the typical 203dpi.
  final int dotsWidth;

  const ThermalUnicodeRenderer({required this.dotsWidth});

  /// Renders [text] as a single (possibly word-wrapped) block.
  Future<img.Image> textLineImage(
    String text, {
    TextStyle style = const TextStyle(fontSize: 28, color: _black),
    TextAlign align = TextAlign.left,
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    return _captureWidget(
      Container(
        width: dotsWidth.toDouble(),
        padding: padding,
        color: _white,
        child: Text(text, style: style, textAlign: align),
      ),
    );
  }

  /// Same as [textLineImage], encoded as PNG bytes for an on-screen preview.
  Future<Uint8List> textLinePng(
    String text, {
    TextStyle style = const TextStyle(fontSize: 28, color: _black),
    TextAlign align = TextAlign.left,
    EdgeInsets padding = EdgeInsets.zero,
  }) async {
    final img.Image image = await textLineImage(
      text,
      style: style,
      align: align,
      padding: padding,
    );
    return Uint8List.fromList(img.encodePng(image));
  }

  /// Renders [text] and returns ready-to-send ESC/POS raster bytes for it.
  Future<List<int>> textLine(
    Generator generator,
    String text, {
    TextStyle style = const TextStyle(fontSize: 28, color: _black),
    TextAlign align = TextAlign.left,
    EdgeInsets padding = EdgeInsets.zero,
  }) async {
    final img.Image raster = await textLineImage(
      text,
      style: style,
      align: align,
      padding: padding,
    );
    return generator.imageRaster(raster, align: PosAlign.left);
  }

  /// Renders a single tabular row (e.g. `Item | Price | Qty | Amount`).
  /// Column widths are proportional to [ThermalCell.flex], mirroring
  /// `Expanded(flex: ...)` inside a `Row`.
  Future<img.Image> rowImage(
    List<ThermalCell> cells, {
    TextStyle style = const TextStyle(fontSize: 24, color: _black),
    double columnGap = 6,
  }) {
    if (cells.isEmpty) {
      return _captureWidget(
        Container(width: dotsWidth.toDouble(), height: 1, color: _white),
      );
    }

    return _captureWidget(
      Container(
        width: dotsWidth.toDouble(),
        color: _white,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int i = 0; i < cells.length; i++) ...[
              if (i > 0) SizedBox(width: columnGap),
              Expanded(
                flex: cells[i].flex,
                child: Text(
                  cells[i].text,
                  style: cells[i].bold
                      ? style.copyWith(fontWeight: FontWeight.bold)
                      : style,
                  textAlign: cells[i].align,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Same as [rowImage], encoded as PNG bytes for an on-screen preview.
  Future<Uint8List> rowPng(
    List<ThermalCell> cells, {
    TextStyle style = const TextStyle(fontSize: 24, color: _black),
    double columnGap = 6,
  }) async {
    final img.Image image = await rowImage(
      cells,
      style: style,
      columnGap: columnGap,
    );
    return Uint8List.fromList(img.encodePng(image));
  }

  /// Renders a single tabular row and returns ready-to-send ESC/POS raster
  /// bytes for it.
  Future<List<int>> row(
    Generator generator,
    List<ThermalCell> cells, {
    TextStyle style = const TextStyle(fontSize: 24, color: _black),
    double columnGap = 6,
  }) async {
    final img.Image raster = await rowImage(
      cells,
      style: style,
      columnGap: columnGap,
    );
    return generator.imageRaster(raster, align: PosAlign.left);
  }

  /// A full-width horizontal rule — the raster equivalent of `generator.hr()`,
  /// useful because a plain dashed-text line won't reliably align to the
  /// printer's dot width across fonts.
  Future<img.Image> dividerImage({
    double thickness = 2,
    double verticalPadding = 6,
  }) {
    return _captureWidget(
      Container(
        width: dotsWidth.toDouble(),
        color: _white,
        padding: EdgeInsets.symmetric(vertical: verticalPadding),
        child: Container(height: thickness, color: _black),
      ),
    );
  }

  /// Same as [dividerImage], encoded as PNG bytes for an on-screen preview.
  Future<Uint8List> dividerPng({
    double thickness = 2,
    double verticalPadding = 6,
  }) async {
    final img.Image image = await dividerImage(
      thickness: thickness,
      verticalPadding: verticalPadding,
    );
    return Uint8List.fromList(img.encodePng(image));
  }

  /// Renders a full-width horizontal rule and returns ready-to-send ESC/POS
  /// raster bytes for it.
  Future<List<int>> divider(
    Generator generator, {
    double thickness = 2,
    double verticalPadding = 6,
  }) async {
    final img.Image raster = await dividerImage(
      thickness: thickness,
      verticalPadding: verticalPadding,
    );
    return generator.imageRaster(raster, align: PosAlign.left);
  }

  /// Mounts [child] in the nearest `Overlay`, lets it go through one real
  /// frame, captures it via `RenderRepaintBoundary`, then unmounts it. See
  /// the class doc for why this — not a detached `TextPainter`/`Canvas` — is
  /// what reliably renders complex-script text on Android.
  Future<img.Image> _captureWidget(Widget child) async {
    // Dart executes an async function body synchronously up to its first
    // `await`. Callers typically invoke this from inside a widget's build
    // method (e.g. FutureBuilder.future), so yield first — inserting an
    // OverlayEntry mid-build throws.
    await Future<void>.delayed(Duration.zero);

    final OverlayState overlay = _findOverlay();
    final GlobalKey boundaryKey = GlobalKey();
    final Completer<void> painted = Completer<void>();
    late final OverlayEntry entry;

    entry = OverlayEntry(
      builder: (context) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (!painted.isCompleted) painted.complete();
        });
        return Positioned(
          left: -dotsWidth - 10000,
          top: 0,
          width: dotsWidth.toDouble(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            // A style with no explicit color (the common case — callers
            // rarely repeat `color: Colors.black` on every TextStyle)
            // inherits from the nearest DefaultTextStyle. With no
            // MaterialApp/theme ancestor here, that would otherwise fall
            // back to Flutter's placeholder debug style (red text, yellow
            // underline) instead of sane black-on-white receipt text.
            child: DefaultTextStyle(
              style: const TextStyle(color: _black),
              child: RepaintBoundary(key: boundaryKey, child: child),
            ),
          ),
        );
      },
    );

    overlay.insert(entry);
    try {
      await painted.future;
      // One extra frame so the glyph atlas from this frame's on-screen
      // submission is available before we read the boundary back.
      await SchedulerBinding.instance.endOfFrame;

      final RenderRepaintBoundary boundary =
          boundaryKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final ui.Image uiImage = await boundary.toImage(pixelRatio: 1.0);
      final int width = uiImage.width;
      final int height = uiImage.height < 1 ? 1 : uiImage.height;
      final ByteData? rgba = await uiImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      uiImage.dispose();
      if (rgba == null) {
        return img.Image(width: width, height: height);
      }
      return img.Image.fromBytes(
        width: width,
        height: height,
        bytes: rgba.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      );
    } finally {
      entry.remove();
    }
  }

  OverlayState _findOverlay() {
    final Element? root = WidgetsBinding.instance.rootElement;
    if (root == null) {
      throw StateError(
        'ThermalUnicodeRenderer needs a running app — call this after '
        'runApp(), not from main() before it.',
      );
    }
    OverlayState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement && element.state is OverlayState) {
        found = element.state as OverlayState;
        return;
      }
      element.visitChildren(visit);
    }

    visit(root);
    final OverlayState? result = found;
    if (result == null) {
      throw StateError(
        'ThermalUnicodeRenderer could not find an Overlay in the widget '
        'tree. Wrap the app in a MaterialApp/CupertinoApp/WidgetsApp (or '
        'add an explicit Overlay) before rendering.',
      );
    }
    return result;
  }
}

const Color _black = Color(0xFF000000);
const Color _white = Color(0xFFFFFFFF);
