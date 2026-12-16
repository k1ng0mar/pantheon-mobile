import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import '../widgets/temple_mark.dart';
import 'nightly_screen.dart';
import 'session_detail_screen.dart';

Color runStatusColor(String s) => switch (s) {
      // Design 13: everything live or waiting on you is the purple
      // dot; green is done, red is failed.
      'running' || 'awaiting_approval' || 'awaiting_input' => P.accent,
      'completed' => P.ok,
      'failed' => P.err,
      _ => P.inkFaint,
    };

String runStatusLabel(String s) => switch (s) {
      'awaiting_approval' => 'waiting for approval',
      'awaiting_input' => 'waiting for your answer',
      _ => s.replaceAll('_', ' '),
    };

/// Activity: the catch-up feed from `GET /api/activity`. Needs you
/// first, then running, finished, and what is scheduled next. The
/// night-shift card sits here only when nightly ran or needs a
/// decision; quiet days get no card.
class ActivityScreen extends StatefulWidget {
  final PantheonApi api;
  final ValueNotifier<int> pendingApprovals;

  const ActivityScreen(
      {super.key, required this.api, required this.pendingApprovals});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  Future<(ActivityFeed, NightlyStatus?)>? _future;

  /// All | Running | Needs you | Failed, as the design has it.
  String _filter = 'All';

  /// Local catch-up read state. The server has no read marker, so
  /// this lives on the device and only dims finished work; anything
  /// that needs you stays until it is actually resolved.
  Set<String> _readIds = {};
  final Set<String> _busy = {};

  static const _readKey = 'activity.read_ids';

  @override
  void initState() {
    super.initState();
    _loadRead();
    _load();
  }

  Future<void> _loadRead() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _readIds = (prefs.getStringList(_readKey) ?? []).toSet());
  }

  Future<void> _markAllRead(ActivityFeed feed) async {
    final ids = {
      ..._readIds,
      for (final r in [...feed.needsYou, ...feed.running, ...feed.finished])
        r.id,
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_readKey, ids.toList());
    if (mounted) setState(() => _readIds = ids);
  }

  Future<void> _rerun(ActivityRun r) async {
    if (_busy.contains(r.id)) return;
    setState(() => _busy.add(r.id));
    try {
      await widget.api.retryRun(r.id);
      if (mounted) {
        toast(context, 'Rerun started.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(r.id));
    }
  }

  void _load() {
    setState(() {
      _future = () async {
        final feed = await widget.api.activity();
        NightlyStatus? nightly;
        try {
          nightly = await widget.api.nightlyStatus();
        } catch (_) {
          nightly = null;
        }
        return (feed, nightly);
      }();
    });
  }

  bool _isToday(int ms) {
    if (ms <= 0) return false;
    final then = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    return then.year == now.year &&
        then.month == now.month &&
        then.day == now.day;
  }

  void _openRun(String id) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SessionDetailScreen(
          api: widget.api,
          runId: id,
          pendingApprovals: widget.pendingApprovals),
    ));
  }

  PRow _failedRow(ActivityRun r) {
    return PRow(
      title: r.displayTitle,
      subtitle: 'Failed. Open it for what went wrong.',
      dotColor: P.err,
      trailing: _textAction(
        _busy.contains(r.id) ? 'Rerunning...' : 'Fix',
        _busy.contains(r.id) ? null : () => _rerun(r),
      ),
      onTap: () => _openRun(r.id),
    );
  }

  /// Review / Fix in design 13 are purple words, not pills.
  Widget _textAction(String label, VoidCallback? onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
        child: Text(
          label,
          style: PT.label.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: onTap == null ? P.inkFaint : P.accent,
          ),
        ),
      ),
    );
  }

  Widget _sectionHeading(String label) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 10),
        child: Text(label, style: PT.sectionTitle.copyWith(fontSize: 24)),
      );

  /// Segmented filter, design 13: grey track, white selected segment.
  Widget _segmented() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: P.tonal,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (final f in const ['All', 'Running', 'Needs you', 'Failed'])
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _filter = f),
                child: Container(
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _filter == f ? P.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: _filter == f
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    f,
                    maxLines: 1,
                    style: PT.label.copyWith(
                      fontSize: 14,
                      fontWeight:
                          _filter == f ? FontWeight.w600 : FontWeight.w500,
                      color: _filter == f ? P.ink : P.inkMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: P.inkSecondary),
            onPressed: _load,
          ),
        ],
      ),
      body: FutureBuilder<(ActivityFeed, NightlyStatus?)>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Catching up…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final (feed, nightly) = snap.data!;
          if (feed.isQuiet && !NightShiftCard.show(nightly)) {
            return const EmptyState(
              icon: Icons.check_circle_outline_rounded,
              title: 'Connected. Quiet in here.',
              body: 'Nothing running, nothing waiting on you. '
                  'Finished work and scheduled jobs land here.',
            );
          }
          final failed =
              feed.finished.where((r) => r.status == 'failed').toList();
          final unread =
              feed.finished.where((r) => !_readIds.contains(r.id)).length;
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                Text('Activity', style: PT.screenTitle.copyWith(fontSize: 34)),
                const SizedBox(height: 6),
                Text(
                  'Runs, jobs, gateways and errors, one feed.',
                  style: PT.body.copyWith(fontSize: 16, color: P.inkSecondary),
                ),
                const SizedBox(height: 20),
                _segmented(),
                if (unread > 0) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Catch up · $unread unread',
                          style: PT.rowTitle,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _markAllRead(feed),
                        child: const Text('Mark all read'),
                      ),
                    ],
                  ),
                ],
                if (NightShiftCard.show(nightly) && _filter == 'All') ...[
                  const SizedBox(height: 16),
                  NightShiftCard(
                    status: nightly!,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => NightlyScreen(api: widget.api))),
                  ),
                ],
                // Design 13 groups needs-you and running under one
                // "Now" card; the filters narrow it, they do not
                // rename the world.
                if ((_filter == 'All' ||
                        _filter == 'Running' ||
                        _filter == 'Needs you') &&
                    (feed.needsYou.isNotEmpty || feed.running.isNotEmpty) &&
                    !(_filter == 'Running' && feed.running.isEmpty) &&
                    !(_filter == 'Needs you' && feed.needsYou.isEmpty)) ...[
                  _sectionHeading('Now'),
                  PRowCard(rows: [
                    if (_filter != 'Running')
                      for (final r in feed.needsYou)
                        PRow(
                          title: r.displayTitle,
                          subtitle: runStatusLabel(r.status),
                          dotColor: runStatusColor(r.status),
                          trailing: _textAction('Review', () => _openRun(r.id)),
                          onTap: () => _openRun(r.id),
                        ),
                    if (_filter != 'Needs you')
                      for (final r in feed.running)
                        PRow(
                          title: r.displayTitle,
                          subtitle: runStatusLabel(r.status),
                          supporting: clockTime(r.createdMs),
                          dotColor: runStatusColor(r.status),
                          onTap: () => _openRun(r.id),
                        ),
                  ]),
                ],
                if (_filter == 'Failed') ...[
                  _sectionHeading('Failed'),
                  if (failed.isEmpty)
                    PCard(
                        child:
                            Text('Nothing failed recently.', style: PT.small))
                  else
                    PRowCard(rows: [
                      for (final r in failed) _failedRow(r),
                    ]),
                ] else if (_filter == 'All' && feed.finished.isNotEmpty) ...[
                  _sectionHeading(
                      feed.finished.every((r) => _isToday(r.createdMs))
                          ? 'Earlier today'
                          : 'Earlier'),
                  PRowCard(rows: [
                    for (final r in feed.finished)
                      if (r.status == 'failed')
                        _failedRow(r)
                      else
                        PRow(
                          title: r.displayTitle,
                          subtitle: _readIds.contains(r.id)
                              ? '${runStatusLabel(r.status)} · read'
                              : runStatusLabel(r.status),
                          supporting: clockTime(r.createdMs),
                          dotColor: runStatusColor(r.status),
                          dotHollow: _readIds.contains(r.id),
                          onTap: () => _openRun(r.id),
                        ),
                  ]),
                ],
                if (_filter == 'All' && feed.upcoming.isNotEmpty) ...[
                  _sectionHeading('Coming up'),
                  PRowCard(rows: [
                    for (final j in feed.upcoming)
                      PRow(
                        title: j.task.isEmpty ? j.id : j.task,
                        subtitle: j.agent.isEmpty
                            ? 'scheduled'
                            : 'scheduled for ${j.agent}',
                        supporting: j.lastRunMs == null
                            ? 'not run yet'
                            : 'last ${timeAgo(j.lastRunMs!)}',
                        dotColor: P.inkFaint,
                        dotHollow: true,
                      ),
                  ]),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Background work: everything running outside a chat, from
/// `GET /api/background`. Live runs, the turn processes this dashboard
/// spawned, and scheduled jobs with their paused state said plainly.
class BackgroundScreen extends StatefulWidget {
  final PantheonApi api;
  final ValueNotifier<int> pendingApprovals;

  const BackgroundScreen(
      {super.key, required this.api, required this.pendingApprovals});

  @override
  State<BackgroundScreen> createState() => _BackgroundScreenState();
}

class _BackgroundScreenState extends State<BackgroundScreen> {
  Future<(BackgroundWork, List<BackgroundTask>)>? _future;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = () async {
        final work = await widget.api.backgroundWork();
        // Delegates are the background tasks hanging off live runs.
        final delegates = <BackgroundTask>[];
        for (final r in work.runs) {
          try {
            delegates.addAll(await widget.api.backgroundTasks(r.id));
          } catch (_) {}
        }
        return (work, delegates);
      }();
    });
  }

  Future<void> _stopProcess(String runId, int pid) async {
    final ok = await confirmAction(
      context,
      title: 'Stop this process?',
      body: 'pid $pid is the turn process for $runId. Stopping '
          'force-terminates that turn. Nothing else is touched.',
      confirmLabel: 'Stop process',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy.add(runId));
    try {
      await widget.api.killRun(runId);
      if (mounted) {
        toast(context, 'Process stopped.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(runId));
    }
  }

  Future<void> _steerDelegate(BackgroundTask t) async {
    final runId = t.runId;
    if (runId == null || runId.isEmpty) return;
    final text = await promptText(
      context,
      title: 'Steer delegate',
      label: 'Direction',
      hint: 'e.g. Narrow it to Kaduna only',
      maxLines: 3,
      confirmLabel: 'Steer',
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      await widget.api.sendRunMessage(runId, text.trim(), steer: true);
      if (mounted) toast(context, 'Steering sent.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _readDelegate(BackgroundTask t) async {
    BackgroundTask full = t;
    try {
      full = await widget.api.backgroundTask(t.id);
    } catch (_) {}
    if (!mounted) return;
    await showPSheet<void>(
      context,
      SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text(full.label.isEmpty ? 'Delegate' : full.label,
                  style: PT.sectionTitle),
              const SizedBox(height: 6),
              Text(
                '${full.status.replaceAll('_', ' ')}'
                '${full.elapsedS == null ? '' : ' · ${full.elapsedS}s'}',
                style: PT.meta,
              ),
              const SizedBox(height: 12),
              SelectableText(
                (full.output ?? '').isEmpty
                    ? 'No output yet. It is still working, or the '
                        'server has not recorded a result.'
                    : full.output!,
                style: PT.body.copyWith(height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Background work'),
        actions: [
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: P.inkSecondary),
            onPressed: _load,
          ),
        ],
      ),
      body: FutureBuilder<(BackgroundWork, List<BackgroundTask>)>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Checking what is running…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final (work, delegates) = snap.data!;
          if (work.isQuiet && delegates.isEmpty) {
            return const EmptyState(
              icon: Icons.bedtime_outlined,
              title: 'Nothing in the background',
              body: 'Live runs, spawned processes, and scheduled jobs '
                  'show here while they work.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                if (work.runs.isNotEmpty) ...[
                  Overline('Live runs, ${work.runs.length}'),
                  PRowCard(rows: [
                    for (final r in work.runs)
                      PRow(
                        title: r.displayTitle,
                        subtitle: runStatusLabel(r.status),
                        supporting: timeAgo(r.createdMs),
                        dotColor: runStatusColor(r.status),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => SessionDetailScreen(
                                api: widget.api,
                                runId: r.id,
                                pendingApprovals: widget.pendingApprovals),
                          ),
                        ),
                      ),
                  ]),
                ],
                if (work.processes.isNotEmpty) ...[
                  Overline('Processes, ${work.processes.length}'),
                  PRowCard(rows: [
                    for (final p in work.processes)
                      PRow(
                        title: 'pid ${p.pid}',
                        subtitle: 'turn process for ${p.runId}',
                        dotColor: P.accent,
                        trailing: PillButton(
                          label:
                              _busy.contains(p.runId) ? 'Stopping...' : 'Stop',
                          filled: false,
                          color: P.err,
                          onTap: _busy.contains(p.runId)
                              ? null
                              : () => _stopProcess(p.runId, p.pid),
                        ),
                      ),
                  ]),
                ],
                if (delegates.isNotEmpty) ...[
                  Overline('Delegates, ${delegates.length}'),
                  PRowCard(rows: [
                    for (final t in delegates)
                      PRow(
                        title: t.label.isEmpty ? 'Delegate' : t.label,
                        subtitle: [
                          t.status.replaceAll('_', ' '),
                          if (t.elapsedS != null) '${t.elapsedS}s',
                        ].join(' · '),
                        dotColor: t.status == 'running'
                            ? P.accent
                            : t.status == 'failed'
                                ? P.err
                                : P.ok,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (t.status == 'running' &&
                                (t.runId ?? '').isNotEmpty)
                              PillButton(
                                label: 'Steer',
                                filled: false,
                                onTap: () => _steerDelegate(t),
                              ),
                            const SizedBox(width: 6),
                            PillButton(
                              label: 'Read',
                              filled: false,
                              onTap: () => _readDelegate(t),
                            ),
                          ],
                        ),
                        onTap: () => _readDelegate(t),
                      ),
                  ]),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: Text(
                      'Stopping asks first. Nothing dies from a stray tap. '
                      'A delegate has no stop of its own on the server; '
                      'steer it, or stop its run above.',
                      style: PT.meta.copyWith(color: P.inkFaint),
                    ),
                  ),
                ],
                if (work.scheduled.isNotEmpty) ...[
                  Overline('Scheduled, ${work.scheduled.length}'),
                  PRowCard(rows: [
                    for (final j in work.scheduled)
                      PRow(
                        title: j.task.isEmpty ? j.id : j.task,
                        subtitle: j.paused
                            ? 'paused'
                            : (j.agent.isEmpty
                                ? 'scheduled'
                                : 'scheduled for ${j.agent}'),
                        supporting: j.lastRunMs == null
                            ? 'not run yet'
                            : 'last ${timeAgo(j.lastRunMs!)}',
                        dotColor: j.paused ? P.inkFaint : P.ok,
                        dotHollow: j.paused,
                      ),
                  ]),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Session extras: the deep link, in-session search, and the files,
/// links, and media the session actually named. All three read the
/// ledger through the new run routes; nothing is invented client-side.
class SessionExtrasScreen extends StatefulWidget {
  final PantheonApi api;
  final String runId;
  final String title;

  const SessionExtrasScreen({
    super.key,
    required this.api,
    required this.runId,
    required this.title,
  });

  @override
  State<SessionExtrasScreen> createState() => _SessionExtrasScreenState();
}

class _SessionExtrasScreenState extends State<SessionExtrasScreen> {
  Future<RunMedia>? _media;
  final _query = TextEditingController();
  Future<List<RunSearchMatch>>? _matches;
  String? _searchedFor;

  @override
  void initState() {
    super.initState();
    _media = widget.api.runMedia(widget.runId);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _searchedFor = q;
      _matches = widget.api.runSearch(widget.runId, q);
    });
  }

  void _clearSearch() {
    setState(() {
      _query.clear();
      _searchedFor = null;
      _matches = null;
    });
  }

  Future<void> _copyLink() async {
    try {
      final link = await widget.api.runLink(widget.runId);
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) toast(context, 'Session link copied.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Files, links, search')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          Text(widget.title,
              style: PT.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 12),
          PCard(
            onTap: _copyLink,
            child: Row(
              children: [
                Icon(Icons.link_rounded, color: P.accent, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Copy session link', style: PT.rowTitle),
                      Text('pantheon://session/${widget.runId}',
                          style: PT.monoSm,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                Icon(Icons.copy_rounded, color: P.inkFaint, size: 20),
              ],
            ),
          ),
          const Overline('Search in this session'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  style: PT.body,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Find in this session…',
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : IconButton(
                            icon: Icon(Icons.clear_rounded, color: P.inkFaint),
                            tooltip: 'Clear search',
                            onPressed: _clearSearch,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IconButton.filled(
                onPressed: _search,
                icon: const Icon(Icons.search_rounded),
                style: IconButton.styleFrom(
                    backgroundColor: P.accent, foregroundColor: Colors.white),
              ),
            ],
          ),
          if (_matches != null)
            FutureBuilder<List<RunSearchMatch>>(
              future: _matches,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(20),
                    child: LoadingState(label: 'Searching…'),
                  );
                }
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(snap.error.toString(), style: PT.small),
                  );
                }
                final matches = snap.data!;
                if (matches.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('No matches for "$_searchedFor".',
                              style: PT.small),
                        ),
                        TextButton(
                          onPressed: _clearSearch,
                          child: const Text('Clear search'),
                        ),
                      ],
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Overline('${matches.length} matches'),
                    PRowCard(rows: [
                      for (final m in matches)
                        PRow(
                          title: m.text,
                          subtitle: timeAgo(m.tsMs),
                          dotColor: P.accent,
                        ),
                    ]),
                  ],
                );
              },
            ),
          const Overline('Named in this session'),
          FutureBuilder<RunMedia>(
            future: _media,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: LoadingState(label: 'Reading the ledger…'),
                );
              }
              if (snap.hasError) {
                return ErrorState(
                  message: snap.error.toString(),
                  onRetry: () => setState(
                      () => _media = widget.api.runMedia(widget.runId)),
                );
              }
              final media = snap.data!;
              if (media.isEmpty) {
                return Text(
                  'No files, links, or media named in this session yet.',
                  style: PT.small,
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (media.links.isNotEmpty) ...[
                    Overline('Links, ${media.links.length}'),
                    PRowCard(rows: [
                      for (final l in media.links)
                        PRow(
                          title: l.url,
                          subtitle: timeAgo(l.tsMs),
                          dotColor: P.accent,
                          onTap: () async {
                            await Clipboard.setData(ClipboardData(text: l.url));
                            if (context.mounted) {
                              toast(context, 'Link copied.');
                            }
                          },
                        ),
                    ]),
                  ],
                  if (media.files.isNotEmpty) ...[
                    Overline('Files, ${media.files.length}'),
                    PRowCard(rows: [
                      for (final f in media.files)
                        PRow(
                          title: f.path,
                          subtitle: timeAgo(f.tsMs),
                          dotColor: P.inkFaint,
                        ),
                    ]),
                  ],
                  if (media.media.isNotEmpty) ...[
                    Overline('Media, ${media.media.length}'),
                    PRowCard(rows: [
                      for (final m in media.media)
                        PRow(
                          title: m.path,
                          subtitle: timeAgo(m.tsMs),
                          dotColor: P.ok,
                        ),
                    ]),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
