import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Usage and cost (design 39): the big number first, then the real
/// token split the server reports (input, output, total, calls),
/// what each model used, and a purple cost line over the picked
/// window. The server reports no reasoning or cache split here, so
/// none is shown.
class StatsScreen extends StatefulWidget {
  final PantheonApi api;

  const StatsScreen({super.key, required this.api});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  int _days = 7;
  Future<UsageStats>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() => _future = widget.api.stats(days: _days));
  }

  static String _grouped(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<UsageStats>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return _skeleton();
            }
            if (snap.hasError) {
              return EmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn\'t load usage',
                body: snap.error.toString(),
                ctaLabel: 'Retry',
                onCta: _load,
              );
            }
            final s = snap.data!;
            return RefreshIndicator(
              onRefresh: () async => _load(),
              color: P.accent,
              backgroundColor: P.surface,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text('Usage and cost',
                            style: PT.screenTitle.copyWith(fontSize: 34)),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded,
                            size: 24, color: P.inkSecondary),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('Last $_days days, this server',
                      style: PT.body.copyWith(color: P.inkMuted)),
                  const SizedBox(height: 24),
                  Text(money(s.totals.costUsd),
                      style: PT.screenTitle.copyWith(fontSize: 56)),
                  const SizedBox(height: 6),
                  Text(
                    '${compactNum(s.totals.totalTokens)} tokens, '
                    '${s.totals.calls} model calls',
                    style: PT.body.copyWith(color: P.inkMuted),
                  ),
                  const SizedBox(height: 24),
                  PCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        _kv('Input', _grouped(s.totals.inputTokens)),
                        const Divider(height: 1, indent: 18, endIndent: 18),
                        _kv('Output', _grouped(s.totals.outputTokens)),
                        const Divider(height: 1, indent: 18, endIndent: 18),
                        _kv('Total tokens', _grouped(s.totals.totalTokens)),
                        const Divider(height: 1, indent: 18, endIndent: 18),
                        _kv('Model calls', _grouped(s.totals.calls)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),
                  Text('What used it',
                      style: PT.sectionTitle.copyWith(fontSize: 23)),
                  const SizedBox(height: 12),
                  _modelCard(s),
                  const SizedBox(height: 28),
                  SegmentedPill<int>(
                    options: const [
                      (7, '7 days'),
                      (30, '30 days'),
                      (90, '90 days'),
                    ],
                    value: _days,
                    onChanged: (d) {
                      setState(() => _days = d);
                      _load();
                    },
                  ),
                  const SizedBox(height: 20),
                  _costLine(s),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _kv(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                style: PT.body.copyWith(color: P.inkMuted, fontSize: 16)),
          ),
          Text(value,
              style:
                  PT.label.copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Widget _modelCard(UsageStats s) {
    final models = s.byModel.entries.toList()
      ..sort((a, b) => b.value.costUsd.compareTo(a.value.costUsd));
    if (models.isEmpty) {
      return PCard(
        padding: const EdgeInsets.all(18),
        child: Text('No model usage in this window.', style: PT.small),
      );
    }
    const dots = [0xFF7223FF, 0xFF111111, 0xFFB8B8B8];
    return PCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < models.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(dots[i % dots.length]),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(models[i].key,
                            style: PT.body.copyWith(fontSize: 16),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        Text(
                          '${models[i].value.calls} calls · '
                          '${money(models[i].value.costUsd)}',
                          style: PT.meta,
                        ),
                      ],
                    ),
                  ),
                  Text(compactNum(models[i].value.totalTokens),
                      style: PT.label
                          .copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _costLine(UsageStats s) {
    final days = s.byDay.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    if (days.isEmpty) {
      return Text('No daily data in this window.',
          style: PT.small.copyWith(color: P.inkMuted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 110,
          width: double.infinity,
          child: CustomPaint(
            painter: _LinePainter(
              [for (final e in days) e.value.costUsd],
              P.accent,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(days.first.key, style: PT.meta),
            Text('cost per day', style: PT.meta),
            Text(days.last.key, style: PT.meta),
          ],
        ),
      ],
    );
  }

  Widget _skeleton() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      children: const [
        Shimmer(width: 220, height: 40, radius: 12),
        SizedBox(height: 20),
        Shimmer(width: 180, height: 64, radius: 12),
        SizedBox(height: 24),
        Shimmer(width: double.infinity, height: 220, radius: 24),
        SizedBox(height: 20),
        Shimmer(width: double.infinity, height: 160, radius: 24),
      ],
    );
  }
}

/// The purple cost line: one point per reported day, scaled to the
/// dearest day. A single day draws a flat line at its height.
class _LinePainter extends CustomPainter {
  final List<double> values;
  final Color color;
  const _LinePainter(this.values, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final maxV = values.fold<double>(0, (a, b) => a > b ? a : b);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    double y(double v) => maxV == 0
        ? size.height - 2
        : size.height - 2 - (v / maxV) * (size.height - 8);
    final path = Path();
    if (values.length == 1) {
      path.moveTo(0, y(values.first));
      path.lineTo(size.width, y(values.first));
    } else {
      for (var i = 0; i < values.length; i++) {
        final x = size.width * i / (values.length - 1);
        if (i == 0) {
          path.moveTo(x, y(values[i]));
        } else {
          path.lineTo(x, y(values[i]));
        }
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.values != values || old.color != color;
}
