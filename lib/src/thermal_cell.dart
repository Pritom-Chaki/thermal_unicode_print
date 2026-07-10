import 'package:flutter/widgets.dart';

/// One column of a printed row — e.g. the "price" column of a product line.
///
/// Widths are proportional: a cell's share of the row is
/// `flex / (sum of all flex values in the row)`, mirroring
/// `Expanded(flex: ...)` inside a `Row`, which is the layout most receipt
/// code already thinks in.
class ThermalCell {
  final String text;
  final int flex;
  final TextAlign align;
  final bool bold;

  const ThermalCell(
    this.text, {
    this.flex = 1,
    this.align = TextAlign.left,
    this.bold = false,
  });
}
