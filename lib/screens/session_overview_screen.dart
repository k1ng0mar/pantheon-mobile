import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/task_list.dart';
import '../widgets/team_run_view.dart';

/// Session details, reached from the conversation's actions menu.
///
/// Holds everything that used to compete with the chat for space on the
/// conversation screen: run metadata, execution stats (turns / tools /
/// tokens / cost), the Timeline task list, and the Team view for swarm
/// sessions. The conversation screen itself stays a pure chat.
class SessionOverviewScreen extends StatelessWidget {
  final PantheonApi api;
  final PantheonRun run;
  final String? swarmId;

  const SessionOverviewScreen({
    super.key,
    required this.api,
    required this.run,
    this.swarmId,
  });

  Color _statusColor(String status) {
    switch (status) {
      case 'running':
      case 'awaiting_approval':
        return P.live;
      case 'failed':
      case 'canceled':
        return P.err;
      case 'completed':
        return P.ok;
      default:
        return P.inkMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Session details'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _detailsCard(context),
          if (run.status == 'failed')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: RunFailureCard(api: api, run: run),
            ),
          if (swarmId != null) _teamRow(context),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Overline('Timeline'),
          ),
          Expanded(child: SessionTaskList(run: run, api: api)),
        ],
      ),
    );
  }

  Widget _detailsCard(BuildContext context) {
    final modelLine = [
      if (run.provider != null && run.provider!.isNotEmpty) run.provider!,
      if (run.model != null && run.model!.isNotEmpty) run.model!,
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.r16),
        border: Border.all(color: P.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(run.displayTitle,
              style: PT.cardTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          Row(
            children: [
              StatusChip(
                label: run.status.replaceAll('_', ' ').toUpperCase(),
                color: _statusColor(run.status),
              ),
              if (run.mode == 'plan') ...[
                const SizedBox(width: 8),
                StatusChip(label: 'PLAN', color: P.info),
              ],
              const Spacer(),
              Text(timeAgo(run.createdMs),
                  style: PT.small.copyWith(color: P.inkFaint)),
            ],
          ),
          if (modelLine.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(modelLine,
                style: PT.small.copyWith(color: P.inkSecondary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              _stat('${run.turns}', 'turns'),
              _stat('${run.toolCalls}', 'tools'),
              _stat(compactNum(run.totalTokens), 'tokens'),
              _stat(money(run.costUsd), 'cost'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: PT.label.copyWith(fontSize: 16)),
          Text(label, style: PT.faint.copyWith(color: P.inkFaint)),
        ],
      ),
    );
  }

  Widget _teamRow(BuildContext context) {
    final swarmId = this.swarmId;
    if (swarmId == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  icon: Icon(Icons.chevron_left_rounded,
                      size: 30, color: P.ink, weight: 1.6),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                title: const Text('Team'),
              ),
              body: TeamRunView(api: api, swarmId: swarmId, leadRunId: run.id),
            ),
          ),
        ),
        icon: const Icon(Icons.groups_outlined, size: 18),
        label: const Text('Open team view'),
      ),
    );
  }
}

/// What went wrong, from the run's own record: the timeline's failure
/// detail first, then the last activity the server reported, else an
/// honest "not recorded". Rerun replays the last user message through
/// the retry endpoint; rerun with a note sends the note as a new turn.
class RunFailureCard extends StatefulWidget {
  final PantheonApi api;
  final PantheonRun run;
  const RunFailureCard({super.key, required this.api, required this.run});

  @override
  State<RunFailureCard> createState() => _RunFailureCardState();
}

class _RunFailureCardState extends State<RunFailureCard> {
  bool _busy = false;

  String get _reason {
    for (final t in widget.run.timeline.reversed) {
      final kind = t.kind.toLowerCase();
      if ((kind.contains('fail') || kind.contains('error')) &&
          (t.detail ?? '').trim().isNotEmpty) {
        return t.detail!.trim();
      }
    }
    final activity = (widget.run.lastActivity ?? '').trim();
    if (activity.isNotEmpty) return activity;
    for (final item in widget.run.transcript.reversed) {
      final text = item.content.trim();
      if (text.toLowerCase().contains('error') && text.isNotEmpty) {
        return text.length > 300 ? '${text.substring(0, 300)}…' : text;
      }
    }
    return 'The server did not record a reason for this failure. '
        'The timeline below is everything it kept.';
  }

  Future<void> _rerun() async {
    setState(() => _busy = true);
    try {
      await widget.api.retryRun(widget.run.id);
      if (mounted) toast(context, 'Rerun started.');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rerunWithNote() async {
    final note = await promptText(
      context,
      title: 'Rerun with a note',
      label: 'What should change this time?',
      maxLines: 3,
      confirmLabel: 'Send and rerun',
    );
    if (note == null || note.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.sendRunMessage(widget.run.id, note.trim());
      if (mounted) toast(context, 'Note sent. The run is going again.');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final durationMs =
        run.updatedMs > run.createdMs ? run.updatedMs - run.createdMs : null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: P.err.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(P.r16),
        border: Border.all(color: P.err.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, color: P.err, size: 20),
              const SizedBox(width: 8),
              Text('What went wrong', style: PT.rowTitle),
            ],
          ),
          const SizedBox(height: 8),
          Text(_reason, style: PT.small.copyWith(height: 1.5)),
          const SizedBox(height: 8),
          Text(
            [
              if (durationMs != null)
                'ran ${(durationMs / 1000).round()}s before failing',
              '${run.turns} turns',
              money(run.costUsd),
            ].join(' · '),
            style: PT.meta,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  label: _busy ? 'Working...' : 'Just rerun',
                  filled: false,
                  color: P.err,
                  onTap: _busy ? null : _rerun,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PillButton(
                  label: 'Rerun with a note',
                  filled: false,
                  onTap: _busy ? null : _rerunWithNote,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
