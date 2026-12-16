import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/surface_api.dart';
import '../theme.dart';
import 'buttons.dart';
import 'states.dart';

/// Context window sheet, per design 30: percent ring, token count,
/// auto-compact threshold, breakdown card (Conversation / Tool
/// results / System and memory), keep-in-focus field, Compact now.
/// Breakdown is estimated from transcript length; totals are the
/// server-reported input/output.
Future<void> showContextSheet(
  BuildContext context, {
  required PantheonRun run,
  required int? contextLimit,
  required bool compacting,
  required Future<void> Function(String? focus) onCompact,
}) {
  return showPSheet<void>(
    context,
    _ContextSheet(
      run: run,
      contextLimit: contextLimit,
      compacting: compacting,
      onCompact: onCompact,
    ),
  );
}

class _ContextSheet extends StatefulWidget {
  final PantheonRun run;
  final int? contextLimit;
  final bool compacting;
  final Future<void> Function(String? focus) onCompact;

  const _ContextSheet({
    required this.run,
    required this.contextLimit,
    required this.compacting,
    required this.onCompact,
  });

  @override
  State<_ContextSheet> createState() => _ContextSheetState();
}

class _ContextSheetState extends State<_ContextSheet> {
  bool _busy = false;
  final _focus = TextEditingController();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final breakdown = contextBreakdownFor(run);
    final limit = widget.contextLimit;
    final used = breakdown.reportedTotal > 0
        ? breakdown.reportedTotal
        : breakdown.estimatedTotal;
    final fraction =
        (limit != null && limit > 0) ? (used / limit).clamp(0.0, 1.0) : null;
    // System and memory: reported input beyond the estimated
    // conversation and tool share, floored at the reasoning estimate.
    final system = math.max(
      breakdown.reasoning,
      breakdown.reportedInput -
          breakdown.conversation -
          breakdown.toolResults,
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            20, 8, 20, 24 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 16),
            Row(
              children: [
                _Ring(fraction: fraction),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Context window', style: PT.sectionTitle),
                      const SizedBox(height: 4),
                      Text(
                        limit != null
                            ? '${fmtTokens(used)} of ${fmtTokens(limit)} tokens'
                            : '${fmtTokens(used)} tokens, model limit unknown',
                        style: PT.small.copyWith(color: P.inkSecondary),
                      ),
                      if (limit != null)
                        Text(
                          'Compacts on its own at ${fmtTokens((limit * 0.8).round())}',
                          style: PT.small.copyWith(color: P.inkSecondary),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'This is the model\'s working memory for this chat. When '
              'it fills, older messages are replaced with a summary. '
              'The agent keeps going, but may forget small details.',
              style: PT.body.copyWith(height: 1.5),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              decoration: BoxDecoration(
                border: Border.all(color: P.border),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  _row('Conversation', breakdown.conversation),
                  const Divider(height: 1),
                  _row('Tool results', breakdown.toolResults),
                  const Divider(height: 1),
                  _row('System and memory', system),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Text('Keep in focus through compaction', style: PT.label),
            const SizedBox(height: 10),
            TextField(
              controller: _focus,
              style: PT.body.copyWith(fontSize: 15),
              decoration: const InputDecoration(
                hintText: 'e.g. desktop compile verdict',
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              ),
            ),
            const SizedBox(height: 16),
            GradientButton(
              label: (_busy || widget.compacting)
                  ? 'Compacting…'
                  : 'Compact now',
              onTap: (_busy || widget.compacting)
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        final focus = _focus.text.trim();
                        await widget.onCompact(focus.isEmpty ? null : focus);
                        if (context.mounted) Navigator.pop(context);
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, int tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          Expanded(
              child: Text(label,
                  style: PT.body.copyWith(color: P.inkSecondary))),
          Text(fmtTokens(tokens),
              style: PT.label.copyWith(fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  final double? fraction;
  const _Ring({required this.fraction});

  @override
  Widget build(BuildContext context) {
    final f = fraction;
    return SizedBox(
      width: 104,
      height: 104,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: const Size(104, 104),
            painter: _RingPainter(f ?? 0),
          ),
          Text(
            f == null ? '—' : '${(f * 100).round()}%',
            style: PT.screenTitle.copyWith(fontSize: 28),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;
  const _RingPainter(this.fraction);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..color = P.tonal;
    canvas.drawArc(rect.deflate(6), 0, math.pi * 2, false, track);
    if (fraction <= 0) return;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round
      ..color = fraction > 0.85 ? P.warn : P.accent;
    canvas.drawArc(
        rect.deflate(6), -math.pi / 2, math.pi * 2 * fraction, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction;
}
