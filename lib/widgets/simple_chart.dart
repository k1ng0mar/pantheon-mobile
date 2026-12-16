import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// A real, dependency-free chart drawn from the values it is given.
///
/// Bars follow design 57: one horizontal row per value, label left,
/// bar in the middle, value right, so the chart and its table read
/// as the same thing. Line and pie draw via [CustomPaint] with the
/// labels and values as text rows under the plot, so the data stays
/// readable (and screen-reader reachable) even where the plot is small.
class SimpleChart extends StatelessWidget {
  final String type; // bar | line | pie
  final List<String> labels;
  final List<double> values;
  final String? seriesName;

  const SimpleChart({
    super.key,
    required this.type,
    required this.labels,
    required this.values,
    this.seriesName,
  });

  // Design 57 order: purple highlight, black, then greys. The later
  // hues only appear in pie slices past the fourth, where grey
  // slices would be indistinguishable.
  static const _palette = [
    Color(0xFF7223FF),
    Color(0xFF111111),
    Color(0xFFB9B9B9),
    Color(0xFFD4D4D4),
    Color(0xFF1E7A46),
    Color(0xFFB26A00),
    Color(0xFF2563EB),
    Color(0xFFB3261E),
  ];

  static Color colorFor(int i) => _palette[i % _palette.length];

  static String fmtNum(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final n = math.min(labels.length, values.length);
    if (n == 0 || values.every((v) => v == 0)) {
      return Text('No data', style: PT.small.copyWith(color: P.inkFaint));
    }
    final plotLabels = labels.take(n).toList();
    final plotValues = values.take(n).toList();
    if (type == 'bar') return _bars(plotLabels, plotValues);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 180,
          width: double.infinity,
          child: CustomPaint(
            painter: _ChartPainter(
              type: type,
              values: plotValues,
              gridColor: P.border,
              inkColor: P.inkSecondary,
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < n; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: colorFor(i),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(plotLabels[i],
                      style: PT.small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                Text(fmtNum(plotValues[i]), style: PT.monoSm),
              ],
            ),
          ),
      ],
    );
  }

  /// Horizontal bars, design 57: label, bar, value on one row.
  /// The first row carries the purple highlight, the second is
  /// black, the rest grey, exactly as the design ranks them.
  Widget _bars(List<String> labels, List<double> values) {
    final maxV = values.reduce(math.max);
    final minV = math.min(0.0, values.reduce(math.min));
    final range = (maxV - minV) == 0 ? 1.0 : maxV - minV;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < labels.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == labels.length - 1 ? 0 : 14),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    labels[i],
                    style: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final fraction =
                          ((values[i] - minV) / range).clamp(0.0, 1.0);
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          height: 26,
                          width: math.max(6.0, box.maxWidth * fraction),
                          decoration: BoxDecoration(
                            color: i == 0
                                ? P.accent
                                : i == 1
                                    ? P.ink
                                    : P.inkFaint.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 52,
                  child: Text(
                    fmtNum(values[i]),
                    textAlign: TextAlign.right,
                    style: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ChartPainter extends CustomPainter {
  final String type;
  final List<double> values;
  final Color gridColor;
  final Color inkColor;

  _ChartPainter({
    required this.type,
    required this.values,
    required this.gridColor,
    required this.inkColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    switch (type) {
      case 'pie':
        _pie(canvas, size);
      case 'line':
        _line(canvas, size);
      default:
        _bars(canvas, size);
    }
  }

  void _grid(Canvas canvas, Size size, double baseY) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = baseY - (baseY - 8) * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  void _bars(Canvas canvas, Size size) {
    final maxV = values.reduce(math.max);
    final minV = math.min(0.0, values.reduce(math.min));
    final range = (maxV - minV) == 0 ? 1.0 : maxV - minV;
    final baseY = size.height - 4;
    _grid(canvas, size, baseY);
    final slot = size.width / values.length;
    final barW = math.min(slot * 0.62, 56.0);
    final zeroY = baseY - (0 - minV) / range * (baseY - 8);
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final y = baseY - (v - minV) / range * (baseY - 8);
      final rect = Rect.fromLTRB(
        slot * i + (slot - barW) / 2,
        math.min(y, zeroY),
        slot * i + (slot + barW) / 2,
        math.max(y, zeroY),
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(rect,
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4)),
        Paint()..color = SimpleChart.colorFor(i),
      );
    }
  }

  void _line(Canvas canvas, Size size) {
    final maxV = values.reduce(math.max);
    final minV = values.reduce(math.min);
    final range = (maxV - minV) == 0 ? 1.0 : maxV - minV;
    final baseY = size.height - 4;
    _grid(canvas, size, baseY);
    Offset point(int i) {
      final x = values.length == 1
          ? size.width / 2
          : 8 + (size.width - 16) * i / (values.length - 1);
      final y = baseY - (values[i] - minV) / range * (baseY - 16) - 4;
      return Offset(x, y);
    }

    final path = Path()..moveTo(point(0).dx, point(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(point(i).dx, point(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = SimpleChart.colorFor(0)
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(
          point(i), 3.5, Paint()..color = SimpleChart.colorFor(i));
    }
  }

  void _pie(Canvas canvas, Size size) {
    final total = values.where((v) => v > 0).fold(0.0, (a, b) => a + b);
    if (total <= 0) return;
    final side = math.min(size.width, size.height) - 8;
    final rect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: side,
        height: side);
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      if (values[i] <= 0) continue;
      final sweep = values[i] / total * math.pi * 2;
      canvas.drawArc(
          rect, start, sweep, true, Paint()..color = SimpleChart.colorFor(i));
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.type != type || old.values != values;
}
