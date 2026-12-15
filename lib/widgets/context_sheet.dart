import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/surface_api.dart';
import '../theme.dart';
import 'buttons.dart';
import 'states.dart';

/// Context window sheet: meter against the model's known limit (from
/// the catalog; unknown stays unknown), reported input/output tokens,
/// an estimated split of the transcript, and Compact now through the
/// existing compress route.
Future<void> showContextSheet(
  BuildContext context, {
  required PantheonRun run,
  required int? contextLimit,
  required bool compacting,
  required Future<void> Function() onCompact,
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
  final Future<void> Function() onCompact;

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

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final breakdown = contextBreakdownFor(run);
    final limit = widget.contextLimit;
    final used = breakdown.reportedTotal;
    final fraction =
        (limit != null && limit > 0) ? (used / limit).clamp(0.0, 1.0) : null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                    child: Text('Context window', style: PT.sectionTitle)),
                if (fraction != null)
                  Text('${(fraction * 100).round()}%',
                      style: PT.sectionTitle.copyWith(color: P.accent)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              limit != null
                  ? '${fmtTokens(used)} of ${fmtTokens(limit)} tokens reported'
                  : '${fmtTokens(used)} tokens reported · model limit unknown',
              style: PT.monoSm,
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 10,
                color: fraction != null && fraction > 0.85 ? P.warn : P.accent,
                backgroundColor: P.tonal,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'This is the model\'s working memory for this chat. When '
              'it fills, older messages are replaced with a summary. '
              'The agent keeps going, but may forget small details.',
              style: PT.small,
            ),
            const SizedBox(height: 16),
            _row('Reported input', fmtTokens(breakdown.reportedInput)),
            _row('Reported output', fmtTokens(breakdown.reportedOutput)),
            const Divider(height: 20),
            Text('Estimated split of this transcript',
                style: PT.label),
            const SizedBox(height: 8),
            _bar('Conversation', breakdown.conversation, breakdown),
            _bar('Tool results', breakdown.toolResults, breakdown),
            _bar('Reasoning', breakdown.reasoning, breakdown),
            const SizedBox(height: 6),
            Text(
              'Estimate from transcript length. The server reports '
              'only the input/output totals above.',
              style: PT.meta.copyWith(color: P.inkFaint),
            ),
            const SizedBox(height: 18),
            GradientButton(
              label: (_busy || widget.compacting)
                  ? 'Compacting...'
                  : 'Compact now',
              onTap: (_busy || widget.compacting)
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await widget.onCompact();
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

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: PT.small)),
          Text(value, style: PT.monoSm),
        ],
      ),
    );
  }

  Widget _bar(String label, int tokens, ContextBreakdown breakdown) {
    final total = breakdown.estimatedTotal;
    final frac = total == 0 ? 0.0 : tokens / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: PT.small)),
              Text('~${fmtTokens(tokens)}', style: PT.monoSm),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 6,
              color: P.accent,
              backgroundColor: P.tonal,
            ),
          ),
        ],
      ),
    );
  }
}
