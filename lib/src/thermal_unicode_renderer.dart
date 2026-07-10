import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import 'thermal_cell.dart';

/// Renders Unicode text (Bangla, Arabic, Devanagari, any complex script)
/// straight to a raster image using `dart:ui`, without ever building a
/// Flutter widget tree, showing a dialog, or screenshotting a
/// `RepaintBoundary`.
///
/// Most ESC/POS thermal printers only understand a handful of Latin
/// codepages, so text in scripts they don't support has to travel as a
/// bitmap. The common workaround is to render an on-screen widget and
/// screenshot it — but that ties printing to the widget tree/BuildContext,
/// and screenshotting a whole multi-item receipt as one image means the
/// bitmap (and the memory `toImage()` needs) grows unbounded with content
/// length, which can crash the app on large receipts.
///
/// This renderer avoids both problems: each call renders exactly one bounded
/// unit (a text line or a single row) directly onto a `Canvas` sized to the
/// printer's dot width, with no dependency on anything being on screen. Emit
/// a receipt by calling [textLine]/[row] once per line, same as you'd call
/// `Generator.text`/`Generator.row` for Latin text — output size per call
/// stays constant no matter how many lines the whole receipt has.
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
  }) async {
    final double maxWidth = dotsWidth - padding.horizontal;
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: maxWidth <= 0 ? dotsWidth.toDouble() : maxWidth);

    final double height = painter.height + padding.vertical;
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, dotsWidth.toDouble(), height),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, dotsWidth.toDouble(), height),
      _whitePaint,
    );
    painter.paint(canvas, Offset(padding.left, padding.top));

    return _finish(recorder, height.ceil());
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
  }) async {
    if (cells.isEmpty) {
      final ui.PictureRecorder emptyRecorder = ui.PictureRecorder();
      Canvas(
        emptyRecorder,
        Rect.fromLTWH(0, 0, dotsWidth.toDouble(), 1),
      ).drawRect(Rect.fromLTWH(0, 0, dotsWidth.toDouble(), 1), _whitePaint);
      return _finish(emptyRecorder, 1);
    }

    final int totalFlex = cells.fold(0, (sum, c) => sum + c.flex);
    final double totalGap = columnGap * (cells.length - 1);
    final double usableWidth = dotsWidth - totalGap;

    // Lay every cell out first so we know the tallest one before painting.
    final List<TextPainter> painters = [];
    final List<double> widths = [];
    double x = 0;
    for (int i = 0; i < cells.length; i++) {
      final ThermalCell cell = cells[i];
      final bool isLast = i == cells.length - 1;
      final double cellWidth = isLast
          ? (dotsWidth - x)
          : (usableWidth * cell.flex / totalFlex);
      final TextStyle cellStyle = cell.bold
          ? style.copyWith(fontWeight: FontWeight.bold)
          : style;
      final TextPainter painter = TextPainter(
        text: TextSpan(text: cell.text, style: cellStyle),
        textAlign: cell.align,
        textDirection: TextDirection.ltr,
        maxLines: null,
      )..layout(maxWidth: cellWidth <= 0 ? 1 : cellWidth);
      painters.add(painter);
      widths.add(cellWidth);
      x += cellWidth + columnGap;
    }

    final double rowHeight = painters
        .map((p) => p.height)
        .fold<double>(0, (max, h) => h > max ? h : max);

    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, dotsWidth.toDouble(), rowHeight),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, dotsWidth.toDouble(), rowHeight),
      _whitePaint,
    );

    double cellX = 0;
    for (int i = 0; i < painters.length; i++) {
      painters[i].paint(canvas, Offset(cellX, 0));
      cellX += widths[i] + columnGap;
    }

    return _finish(recorder, rowHeight.ceil());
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
  }) async {
    final double height = thickness + verticalPadding * 2;
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, dotsWidth.toDouble(), height),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, dotsWidth.toDouble(), height),
      _whitePaint,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, verticalPadding, dotsWidth.toDouble(), thickness),
      _blackPaint,
    );
    return _finish(recorder, height.ceil());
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

  Future<img.Image> _finish(ui.PictureRecorder recorder, int height) async {
    final int safeHeight = height < 1 ? 1 : height;
    final ui.Image uiImage = await recorder.endRecording().toImage(
      dotsWidth,
      safeHeight,
    );
    final ByteData? rgba = await uiImage.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    uiImage.dispose();
    if (rgba == null) {
      return img.Image(width: dotsWidth, height: safeHeight);
    }
    return img.Image.fromBytes(
      width: dotsWidth,
      height: safeHeight,
      bytes: rgba.buffer,
      numChannels: 4,
      order: img.ChannelOrder.rgba,
    );
  }
}

const Color _black = Color(0xFF000000);
final Paint _whitePaint = Paint()..color = const Color(0xFFFFFFFF);
final Paint _blackPaint = Paint()..color = _black;
