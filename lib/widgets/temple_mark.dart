import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme.dart';

/// The temple mark from the approved design: flat, no gradient.
/// Drawn from the design's own path coordinates (viewBox 110 65 280 310)
/// so the splash, the app icon, and any in-app use stay the same mark.
class TempleMark extends StatelessWidget {
  final double size;
  final Color? color;

  const TempleMark({super.key, this.size = 72, this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _TemplePainter(color ?? P.accent),
      ),
    );
  }
}

/// The app icon from the design: flat purple squircle, white mark at
/// 72% of the tile, corner radius 24% of the tile. Used where the
/// design shows the icon itself (quiet home, About), never as a
/// generic avatar.
class TempleAppIcon extends StatelessWidget {
  final double size;

  const TempleAppIcon({super.key, this.size = 64});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: P.accentFill,
        borderRadius: BorderRadius.circular(size * 0.242),
      ),
      child: Center(
        child: TempleMark(size: size * 0.72, color: Colors.white),
      ),
    );
  }
}

class _TemplePainter extends CustomPainter {
  final Color color;
  const _TemplePainter(this.color);

  // Design coordinates, viewBox x 110..390, y 65..375.
  static const _path = <Offset>[
    Offset(243.7, 164.4),
    Offset(251.6, 163.7),
    Offset(277.9, 169.6),
    Offset(278.9, 174.3),
    Offset(290.6, 185.9),
    Offset(290.9, 278.6),
    Offset(290.5, 281.9),
    Offset(287.8, 283.9),
    Offset(254.9, 303.9),
    Offset(247.9, 306.7),
    Offset(247.9, 280.2),
    Offset(260.6, 273.6),
    Offset(260.9, 194.2),
    Offset(259.2, 190.9),
    Offset(248.4, 182.3),
    Offset(237.6, 192.5),
    Offset(237.4, 356.3),
    Offset(235.0, 356.3),
    Offset(207.2, 334.8),
    Offset(207.3, 187.6),
    Offset(208.5, 184.3),
    Offset(219.5, 174.3),
    Offset(220.4, 169.6),
  ];
  static const _polys = <List<Offset>>[
    [
      Offset(245.7, 85.0),
      Offset(254.9, 85.9),
      Offset(368.4, 134.4),
      Offset(368.4, 152.1),
      Offset(250.0, 108.4),
      Offset(130.0, 152.1),
      Offset(130.0, 134.3),
    ],
    [
      Offset(312.4, 177.7),
      Offset(314.1, 176.3),
      Offset(319.0, 177.1),
      Offset(342.1, 182.6),
      Offset(342.1, 288.5),
      Offset(352.2, 301.7),
      Offset(314.1, 319.0),
      Offset(312.5, 318.9),
      Offset(311.9, 316.6),
    ],
    [
      Offset(177.2, 177.7),
      Offset(184.2, 176.3),
      Offset(185.3, 177.7),
      Offset(185.3, 318.3),
      Offset(184.2, 319.2),
      Offset(145.7, 301.7),
      Offset(155.4, 290.2),
      Offset(155.5, 182.6),
    ],
    [
      Offset(247.5, 128.0),
      Offset(355.2, 154.9),
      Offset(356.3, 156.1),
      Offset(355.7, 171.0),
      Offset(248.4, 149.4),
      Offset(143.2, 171.5),
      Offset(142.1, 169.4),
      Offset(142.1, 156.1),
      Offset(143.2, 154.9),
    ],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    // Preserve the 280x310 viewBox aspect inside the square box, as
    // the design's SVG does. Stretching to fill made the mark 11%
    // too wide.
    final scale = (size.width / 280 < size.height / 310)
        ? size.width / 280
        : size.height / 310;
    final ox = (size.width - 280 * scale) / 2;
    final oy = (size.height - 310 * scale) / 2;
    Offset map(Offset o) => Offset(
          ox + (o.dx - 110) * scale,
          oy + (o.dy - 65) * scale,
        );
    for (final points in [_path, ..._polys]) {
      final path = Path()..moveTo(map(points.first).dx, map(points.first).dy);
      for (final o in points.skip(1)) {
        final m = map(o);
        path.lineTo(m.dx, m.dy);
      }
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_TemplePainter old) => old.color != color;
}

/// The night-shift card. Consistency ruling: it appears only in
/// Activity and the home needs-you queue, only when nightly actually
/// ran or needs a decision, and never on quiet days. [show] encodes
/// that ruling so both call sites agree.
class NightShiftCard extends StatelessWidget {
  final NightlyStatus status;
  final VoidCallback? onTap;

  const NightShiftCard({super.key, required this.status, this.onTap});

  /// Ran recently (inside a day) or has something to say that needs a
  /// decision. A summary with no run behind it does not count.
  static bool show(NightlyStatus? s) {
    if (s == null || s.lastRunMs <= 0) return false;
    final age = DateTime.now().millisecondsSinceEpoch - s.lastRunMs;
    return age < const Duration(hours: 24).inMilliseconds;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(P.r16),
        child: Container(
          padding: const EdgeInsets.all(P.cardPadding),
          decoration: BoxDecoration(
            color: P.handled,
            borderRadius: BorderRadius.circular(P.r16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'The night shift, handled.',
                style: PT.cardTitle.copyWith(color: P.onHandled, fontSize: 20),
              ),
              const SizedBox(height: 6),
              Text(
                status.lastSummary.isEmpty
                    ? 'Nightly ran ${timeAgo(status.lastRunMs)}.'
                    : status.lastSummary,
                style: PT.small.copyWith(
                    color: P.onHandled.withValues(alpha: 0.8), height: 1.5),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Text(
                'ran ${timeAgo(status.lastRunMs)}',
                style: PT.faint
                    .copyWith(color: P.onHandled.withValues(alpha: 0.6)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
