import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import 'buttons.dart';
import 'forms.dart';
import 'states.dart';

/// Whether the commit action may fire: a message and at least one
/// kept file. Pure for tests.
bool commitGateOpen(String message, int keptFiles) =>
    message.trim().isNotEmpty && keptFiles > 0;

/// Added/removed line totals of a unified [diff]: `+`/`-` body lines,
/// file headers (`+++`/`---`) excluded. Pure for tests.
({int added, int removed}) diffLineTotals(String diff) {
  var added = 0;
  var removed = 0;
  for (final line in diff.split('\n')) {
    if (line.startsWith('+') && !line.startsWith('+++')) added++;
    if (line.startsWith('-') && !line.startsWith('---')) removed++;
  }
  return (added: added, removed: removed);
}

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
/// backend diff of each file against its checkpoint pre-image, a
/// commit-message gate, then the request goes out as a chat message.
Future<void> showCommitSheet(
  BuildContext context, {
  required PantheonApi api,
  required Future<void> Function(String message) onSendMessage,
}) {
  return showPSheet<void>(
    context,
    _CommitSheet(api: api, onSendMessage: onSendMessage),
  );
}

class _CommitSheet extends StatefulWidget {
  final PantheonApi api;
  final Future<void> Function(String message) onSendMessage;

  const _CommitSheet({required this.api, required this.onSendMessage});

  @override
  State<_CommitSheet> createState() => _CommitSheetState();
}

class _CommitSheetState extends State<_CommitSheet> {
  Future<List<FileCheckpoint>>? _future;
  final _message = TextEditingController();
  final Set<String> _busy = {};
  bool _sending = false;
  bool _showAllFiles = false;
  String? _openDiff;

  /// Backend diffs by `checkpointId:path`, fetched on first expand.
  final Map<String, Future<CheckpointDiff>> _diffs = {};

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
    setState(() {
      _future = widget.api.fileCheckpoints();
    });
  }

  Future<CheckpointDiff> _diffFor(FileCheckpoint cp, CheckpointFile f) {
    return _diffs.putIfAbsent('${cp.id}:${f.path}',
        () => widget.api.checkpointFileDiff(cp.id, f.path));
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
          // No viewInsets padding: the modal sheet already rides
          // above the keyboard, adding it here pushes the commit
          // button off-screen.
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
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
              final allFiles = <(FileCheckpoint, CheckpointFile)>[
                for (final cp in checkpoints)
                  for (final f in cp.files) (cp, f),
              ];
              final shownFiles =
                  _showAllFiles ? allFiles : allFiles.take(8).toList();
              final hiddenFiles = allFiles.length - shownFiles.length;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text('Commit changes',
                            style: PT.screenTitle.copyWith(fontSize: 26)),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(Icons.close_rounded, color: P.inkMuted),
                        tooltip: 'Close',
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // Real totals from the backend diffs (design 34):
                  // "30 files, +239 -144 lines. Changes are
                  // uncommitted." Fetched once per file, cached.
                  FutureBuilder<List<CheckpointDiff>>(
                    future: Future.wait([
                      for (final (cp, f) in allFiles) _diffFor(cp, f),
                    ]),
                    builder: (context, diffSnap) {
                      final base =
                          '${allFiles.length} file${allFiles.length == 1 ? '' : 's'}';
                      if (diffSnap.connectionState == ConnectionState.waiting) {
                        return Text('$base. Counting lines...',
                            style: PT.small.copyWith(color: P.inkMuted));
                      }
                      if (diffSnap.hasError || !diffSnap.hasData) {
                        return Text('$base. Changes are uncommitted.',
                            style: PT.small.copyWith(color: P.inkMuted));
                      }
                      var added = 0;
                      var removed = 0;
                      for (final d in diffSnap.data!) {
                        final t = diffLineTotals(d.diff);
                        added += t.added;
                        removed += t.removed;
                      }
                      return Text.rich(
                        TextSpan(
                          style: PT.small.copyWith(color: P.inkMuted),
                          children: [
                            TextSpan(text: '$base, '),
                            TextSpan(
                                text: '+$added',
                                style: TextStyle(
                                    color: P.ok, fontWeight: FontWeight.w700)),
                            const TextSpan(text: ' '),
                            TextSpan(
                                text: '-$removed',
                                style: TextStyle(
                                    color: P.err, fontWeight: FontWeight.w700)),
                            const TextSpan(
                                text: ' lines. Changes are uncommitted.'),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Flexible(
                    child: checkpoints.isEmpty
                        ? const EmptyState(
                            icon: Icons.history_rounded,
                            title: 'No checkpoints yet',
                            body: 'When the agent writes files, a '
                                'checkpoint is saved first and its '
                                'files show up here.',
                          )
                        : SingleChildScrollView(
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              decoration: BoxDecoration(
                                color: P.surface,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: P.border),
                              ),
                              child: Column(
                                children: [
                                  for (var i = 0;
                                      i < shownFiles.length;
                                      i++) ...[
                                    if (i > 0)
                                      Divider(height: 1, color: P.divider),
                                    _fileRow(
                                        shownFiles[i].$1, shownFiles[i].$2),
                                  ],
                                  if (hiddenFiles > 0) ...[
                                    Divider(height: 1, color: P.divider),
                                    InkWell(
                                      onTap: () =>
                                          setState(() => _showAllFiles = true),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 14),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                      '$hiddenFiles more file${hiddenFiles == 1 ? '' : 's'}',
                                                      style: PT.label.copyWith(
                                                          fontSize: 15,
                                                          fontWeight:
                                                              FontWeight.w700)),
                                                  Text('Tap to review each one',
                                                      style: PT.small.copyWith(
                                                          color: P.inkMuted)),
                                                ],
                                              ),
                                            ),
                                            Icon(Icons.chevron_right_rounded,
                                                color: P.inkFaint),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 18),
                  Text('Commit message',
                      style: PT.label
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _message,
                    style: PT.body.copyWith(fontSize: 14),
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      hintText: 'Say what changed, in your words',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    kept.isEmpty
                        ? 'Keep at least one file to open the gate.'
                        : '${kept.length} kept file${kept.length == 1 ? '' : 's'} will be staged.',
                    style: PT.small.copyWith(color: P.inkMuted),
                  ),
                  Text(
                    'Commit stays off until there is a message. '
                    'Nothing pushes without your say.',
                    style: PT.small.copyWith(color: P.inkMuted),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      TonalButton(
                        label: 'Later',
                        onTap: () => Navigator.pop(context),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: GradientButton(
                          label:
                              _sending ? 'Sending...' : 'Ask agent to commit',
                          onTap: (!gate || _sending)
                              ? null
                              : () async {
                                  setState(() => _sending = true);
                                  try {
                                    await widget.onSendMessage(
                                        commitRequestMessage(
                                            _message.text, kept));
                                    if (context.mounted) {
                                      Navigator.pop(context);
                                      toast(context,
                                          'Commit request sent. Approve the git call when it parks.');
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      toastError(context, e);
                                    }
                                  } finally {
                                    if (mounted) {
                                      setState(() => _sending = false);
                                    }
                                  }
                                },
                        ),
                      ),
                    ],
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
    final open = _openDiff == key;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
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
                        style: PT.label.copyWith(
                            fontSize: 15, fontWeight: FontWeight.w700),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    Text(
                      f.kept ? 'kept' : (f.existed ? 'changed' : 'new file'),
                      style:
                          PT.small.copyWith(color: f.kept ? P.ok : P.inkMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              FutureBuilder<CheckpointDiff>(
                future: _diffFor(cp, f),
                builder: (context, snap) {
                  if (!snap.hasData || snap.data!.binary) {
                    return const SizedBox.shrink();
                  }
                  final t = diffLineTotals(snap.data!.diff);
                  if (t.added == 0 && t.removed == 0) {
                    return const SizedBox.shrink();
                  }
                  return Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: '+${t.added} ',
                          style: TextStyle(
                              color: P.ok, fontWeight: FontWeight.w700)),
                      TextSpan(
                          text: '-${t.removed}',
                          style: TextStyle(
                              color: P.err, fontWeight: FontWeight.w700)),
                    ]),
                    style: PT.label.copyWith(fontSize: 14),
                  );
                },
              ),
              const SizedBox(width: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _openDiff = open ? null : key),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Diff', style: PT.small.copyWith(color: P.inkMuted)),
                      AnimatedRotation(
                        turns: open ? 0.25 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(Icons.chevron_right_rounded,
                            size: 18, color: P.inkFaint),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (!f.kept)
            Row(
              children: [
                TextButton(
                  onPressed: busy ? null : () => _keep(cp, f),
                  child: const Text('Keep'),
                ),
                TextButton(
                  onPressed: busy ? null : () => _revert(cp, f),
                  child: Text('Revert', style: TextStyle(color: P.err)),
                ),
              ],
            ),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: !open
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: FutureBuilder<CheckpointDiff>(
                      future: _diffFor(cp, f),
                      builder: (context, snap) {
                        if (snap.connectionState == ConnectionState.waiting) {
                          return Text('Loading diff...', style: PT.small);
                        }
                        if (snap.hasError) {
                          return Text('Could not load the diff: ${snap.error}',
                              style: PT.small.copyWith(color: P.err));
                        }
                        final d = snap.data!;
                        if (d.binary) {
                          return Text(
                            'Binary file, no text diff. Reverting restores '
                            'the checkpoint copy.',
                            style: PT.small.copyWith(color: P.inkSecondary),
                          );
                        }
                        if (d.diff.isEmpty) {
                          return Text(
                            d.currentExists
                                ? 'No changes since the checkpoint.'
                                : 'The file no longer exists.',
                            style: PT.small.copyWith(color: P.inkSecondary),
                          );
                        }
                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SelectableText.rich(
                            TextSpan(children: [
                              for (final line in d.diff.split('\n'))
                                TextSpan(
                                  text: '$line\n',
                                  style: PT.monoSm.copyWith(
                                    fontSize: 12,
                                    height: 1.55,
                                    color: line.startsWith('+') &&
                                            !line.startsWith('+++')
                                        ? P.ok
                                        : line.startsWith('-') &&
                                                !line.startsWith('---')
                                            ? P.err
                                            : line.startsWith('@@')
                                                ? P.inkMuted
                                                : P.inkSecondary,
                                  ),
                                ),
                            ]),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
