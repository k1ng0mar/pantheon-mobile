import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import 'buttons.dart';
import 'chips.dart';
import 'forms.dart';
import 'states.dart';

/// Whether the commit action may fire: a message and at least one
/// kept file. Pure for tests.
bool commitGateOpen(String message, int keptFiles) =>
    message.trim().isNotEmpty && keptFiles > 0;

/// The chat message that asks the agent to commit. Git itself stays an
/// approval-gated tool call on the server; this sheet never pretends
/// a commit happened.
String commitRequestMessage(String message, List<String> keptFiles) {
  final files = keptFiles.map((f) => '- $f').join('\n');
  return 'Commit the kept checkpoint files below with exactly this '
      'commit message:\n\n${message.trim()}\n\nFiles to include:\n$files\n\n'
      'Stage only those files, show me the diff summary first, and '
      'wait for my approval on the git tool call as usual. Do not '
      'push.';
}

/// Commit sheet over the file checkpoints: keep/revert per file, the
/// diff when the transcript actually contains one for that file, a
/// commit-message gate, then the request goes out as a chat message.
Future<void> showCommitSheet(
  BuildContext context, {
  required PantheonApi api,
  required Future<void> Function(String message) onSendMessage,
  List<String> transcriptTexts = const [],
}) {
  return showPSheet<void>(
    context,
    _CommitSheet(
      api: api,
      onSendMessage: onSendMessage,
      transcriptTexts: transcriptTexts,
    ),
  );
}

class _CommitSheet extends StatefulWidget {
  final PantheonApi api;
  final Future<void> Function(String message) onSendMessage;
  final List<String> transcriptTexts;

  const _CommitSheet({
    required this.api,
    required this.onSendMessage,
    required this.transcriptTexts,
  });

  @override
  State<_CommitSheet> createState() => _CommitSheetState();
}

class _CommitSheetState extends State<_CommitSheet> {
  Future<List<FileCheckpoint>>? _future;
  final _message = TextEditingController();
  final Set<String> _busy = {};
  bool _sending = false;
  String? _openDiff;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _load() {
    setState(() => _future = widget.api.fileCheckpoints());
  }

  /// A unified-diff chunk for [path] found in the transcript, if the
  /// agent actually showed one. The checkpoints API carries no diff
  /// text, so absence is stated, never filled in.
  String? _diffFor(String path) {
    final base = path.split('/').last;
    for (final text in widget.transcriptTexts) {
      if (!text.contains('@@') || !text.contains(base)) continue;
      final lines = text.split('\n');
      final start = lines.indexWhere(
          (l) => l.startsWith('diff --git') && l.contains(base));
      if (start < 0) continue;
      final chunk = <String>[];
      for (var i = start; i < lines.length && chunk.length < 60; i++) {
        if (i > start && lines[i].startsWith('diff --git')) break;
        chunk.add(lines[i]);
      }
      if (chunk.isNotEmpty) return chunk.join('\n');
    }
    return null;
  }

  Future<void> _keep(FileCheckpoint cp, CheckpointFile f) async {
    setState(() => _busy.add('${cp.id}:${f.path}'));
    try {
      await widget.api.keepCheckpointFile(cp.id, f.path);
      if (mounted) _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove('${cp.id}:${f.path}'));
    }
  }

  Future<void> _revert(FileCheckpoint cp, CheckpointFile f) async {
    final ok = await confirmAction(
      context,
      title: 'Revert this file?',
      body: f.existed
          ? '${f.path} goes back to how it was at the checkpoint. '
              'Changes since are lost.'
          : '${f.path} did not exist at the checkpoint, so reverting '
              'removes it.',
      confirmLabel: 'Revert file',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy.add('${cp.id}:${f.path}'));
    try {
      await widget.api.revertCheckpointFile(cp.id, f.path);
      if (mounted) {
        toast(context, 'Reverted ${f.path}.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove('${cp.id}:${f.path}'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 8, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
          child: FutureBuilder<List<FileCheckpoint>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const SizedBox(
                  height: 200,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snap.hasError) {
                return SizedBox(
                  height: 200,
                  child: EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: "Couldn't load checkpoints",
                    body: snap.error.toString(),
                    ctaLabel: 'Retry',
                    onCta: _load,
                  ),
                );
              }
              final checkpoints = snap.data!;
              final kept = <String>[
                for (final cp in checkpoints)
                  for (final f in cp.files)
                    if (f.kept) f.path,
              ];
              final gate = commitGateOpen(_message.text, kept.length);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 8),
                  Text('Review and commit', style: PT.sectionTitle),
                  const SizedBox(height: 4),
                  Text(
                    'Keep or revert each changed file, write the '
                    'message, and the commit request goes to the agent '
                    'as a chat message. Git still waits for your '
                    'approval there.',
                    style: PT.meta,
                  ),
                  const SizedBox(height: 14),
                  Flexible(
                    child: checkpoints.isEmpty
                        ? const EmptyState(
                            icon: Icons.history_rounded,
                            title: 'No checkpoints yet',
                            body: 'When the agent writes files, a '
                                'checkpoint is saved first and its '
                                'files show up here.',
                          )
                        : ListView(
                            shrinkWrap: true,
                            children: [
                              for (final cp in checkpoints) ...[
                                Overline(
                                    '${cp.files.length} file${cp.files.length == 1 ? '' : 's'} · ${cp.unreviewed} to review'),
                                for (final f in cp.files) _fileRow(cp, f),
                              ],
                            ],
                          ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _message,
                    style: PT.body.copyWith(fontSize: 14),
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      labelText: 'Commit message',
                      hintText: 'What changed, in your words',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    kept.isEmpty
                        ? 'Keep at least one file to open the gate.'
                        : '${kept.length} kept file${kept.length == 1 ? '' : 's'} will be staged.',
                    style: PT.meta.copyWith(color: P.inkFaint),
                  ),
                  const SizedBox(height: 12),
                  GradientButton(
                    label: _sending
                        ? 'Sending...'
                        : 'Ask agent to commit',
                    onTap: (!gate || _sending)
                        ? null
                        : () async {
                            setState(() => _sending = true);
                            try {
                              await widget.onSendMessage(
                                  commitRequestMessage(_message.text, kept));
                              if (context.mounted) {
                                Navigator.pop(context);
                                toast(context,
                                    'Commit request sent. Approve the git call when it parks.');
                              }
                            } catch (e) {
                              if (context.mounted) toastError(context, e);
                            } finally {
                              if (mounted) {
                                setState(() => _sending = false);
                              }
                            }
                          },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _fileRow(FileCheckpoint cp, CheckpointFile f) {
    final key = '${cp.id}:${f.path}';
    final busy = _busy.contains(key);
    final diff = _diffFor(f.path);
    final open = _openDiff == key;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(P.r12),
          border: Border.all(color: P.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.path,
                          style: PT.monoSm,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      Text(
                        f.kept
                            ? 'kept'
                            : (f.existed ? 'changed' : 'new file'),
                        style: PT.meta.copyWith(
                            color: f.kept ? P.ok : P.inkFaint),
                      ),
                    ],
                  ),
                ),
                if (!f.kept) ...[
                  TextButton(
                    onPressed: busy ? null : () => _keep(cp, f),
                    child: const Text('Keep'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _revert(cp, f),
                    child:
                        Text('Revert', style: TextStyle(color: P.err)),
                  ),
                ] else
                  Icon(Icons.check_circle_rounded, size: 19, color: P.ok),
              ],
            ),
            GestureDetector(
              onTap: () =>
                  setState(() => _openDiff = open ? null : key),
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                        open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 16,
                        color: P.accent),
                    const SizedBox(width: 4),
                    Text('Diff', style: PT.meta.copyWith(color: P.accent)),
                  ],
                ),
              ),
            ),
            if (open) ...[
              const SizedBox(height: 8),
              if (diff != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: P.tonal,
                    borderRadius: BorderRadius.circular(P.r8),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text(diff, style: PT.monoSm),
                  ),
                )
              else
                Text(
                  'The server does not expose diff text for '
                  'checkpoint files, and this chat has not shown one '
                  'for this file. Ask the agent to show the git diff '
                  'before approving the commit.',
                  style: PT.small.copyWith(color: P.inkSecondary),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
