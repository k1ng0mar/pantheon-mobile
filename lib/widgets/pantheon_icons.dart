import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The Lucide-line icons from the home mockup that Material's set does
/// not draw the same way. Each is a 24dp box with 2dp rounded strokes,
/// matching the other outlined icons in the design.
class HamburgerIcon extends StatelessWidget {
  final Color color;
  final double size;
  const HamburgerIcon({super.key, this.color = Colors.black, this.size = 24});

  @override
  Widget build(BuildContext context) => SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _HamburgerPainter(color)));
}

class _HamburgerPainter extends CustomPainter {
  final Color color;
  const _HamburgerPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round;
    for (final y in [6.75, 12.0, 17.25]) {
      canvas.drawLine(Offset(4 * s, y * s), Offset(20 * s, y * s), paint);
    }
  }

  @override
  bool shouldRepaint(_HamburgerPainter old) => old.color != color;
}

class WaveformIcon extends StatelessWidget {
  final Color color;
  final double size;
  const WaveformIcon({super.key, this.color = Colors.black, this.size = 24});

  @override
  Widget build(BuildContext context) => SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _WaveformPainter(color)));
}

class _WaveformPainter extends CustomPainter {
  final Color color;
  const _WaveformPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round;
    const bars = [
      (4.4, 1.6),
      (8.2, 4.6),
      (12.0, 7.1),
      (15.8, 4.6),
      (19.6, 1.6),
    ];
    for (final (x, half) in bars) {
      canvas.drawLine(Offset(x * s, (12 - half) * s),
          Offset(x * s, (12 + half) * s), paint);
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) => old.color != color;
}

class BellIcon extends StatelessWidget {
  final Color color;
  final double size;
  const BellIcon({super.key, this.color = Colors.black, this.size = 24});

  @override
  Widget build(BuildContext context) => SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _BellPainter(color)));
}

class _BellPainter extends CustomPainter {
  final Color color;
  const _BellPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(18.2 * s, 17.4 * s)
      ..lineTo(16.4 * s, 15.4 * s)
      ..lineTo(16.4 * s, 10.6 * s)
      ..arcToPoint(Offset(12 * s, 4.4 * s),
          radius: Radius.circular(4.4 * s), clockwise: false)
      ..arcToPoint(Offset(7.6 * s, 10.6 * s),
          radius: Radius.circular(4.4 * s), clockwise: false)
      ..lineTo(7.6 * s, 15.4 * s)
      ..lineTo(5.8 * s, 17.4 * s)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawArc(
      Rect.fromCircle(center: Offset(12 * s, 17.4 * s), radius: 2.1 * s),
      0,
      3.14159,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_BellPainter old) => old.color != color;
}

/// The three-node merge mark used for Agents in the home mockup.
class AgentsHubIcon extends StatelessWidget {
  final Color color;
  final double size;
  const AgentsHubIcon({super.key, this.color = Colors.white, this.size = 24});

  @override
  Widget build(BuildContext context) => SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _HubPainter(color)));
}

class _HubPainter extends CustomPainter {
  final Color color;
  const _HubPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(9.6 * s, 6.5 * s), Offset(14.4 * s, 6.5 * s), paint);
    canvas.drawLine(Offset(12 * s, 9.1 * s), Offset(12 * s, 16.4 * s), paint);
    for (final c in [
      Offset(7 * s, 6.5 * s),
      Offset(17 * s, 6.5 * s),
      Offset(12 * s, 19 * s),
    ]) {
      canvas.drawCircle(c, 2.5 * s, paint);
    }
  }

  @override
  bool shouldRepaint(_HubPainter old) => old.color != color;
}

/// The sun/gear mark used for Settings in the home mockup.
class SettingsSunIcon extends StatelessWidget {
  final Color color;
  final double size;
  const SettingsSunIcon({super.key, this.color = Colors.white, this.size = 24});

  @override
  Widget build(BuildContext context) => SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SunPainter(color)));
}

class _SunPainter extends CustomPainter {
  final Color color;
  const _SunPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round;
    final c = Offset(12 * s, 12 * s);
    canvas.drawCircle(c, 3.0 * s, paint);
    canvas.drawCircle(c, 6.1 * s, paint);
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * (8.1 * s), c + dir * (10.6 * s), paint);
    }
  }

  @override
  bool shouldRepaint(_SunPainter old) => old.color != color;
}
