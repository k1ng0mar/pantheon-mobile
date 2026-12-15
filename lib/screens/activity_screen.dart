import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import '../widgets/temple_mark.dart';
import 'nightly_screen.dart';
import 'session_detail_screen.dart';

Color runStatusColor(String s) => switch (s) {
      'running' => P.accent,
      'awaiting_approval' || 'awaiting_input' => P.warn,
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

  @override
  void initState() {
    super.initState();
    _load();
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

  void _openRun(String id) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SessionDetailScreen(
          api: widget.api,
          runId: id,
          pendingApprovals: widget.pendingApprovals),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity'),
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
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                if (NightShiftCard.show(nightly)) ...[
                  NightShiftCard(
                    status: nightly!,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => NightlyScreen(api: widget.api))),
                  ),
                  const SizedBox(height: 8),
                ],
                if (feed.needsYou.isNotEmpty) ...[
                  Overline('Needs you, ${feed.needsYou.length}'),
                  PRowCard(rows: [
                    for (final r in feed.needsYou)
                      PRow(
                        title: r.displayTitle,
                        subtitle: runStatusLabel(r.status),
                        supporting: timeAgo(r.createdMs),
                        dotColor: runStatusColor(r.status),
                        onTap: () => _openRun(r.id),
                      ),
                  ]),
                ],
                if (feed.running.isNotEmpty) ...[
                  Overline('Now'),
                  PRowCard(rows: [
                    for (final r in feed.running)
                      PRow(
                        title: r.displayTitle,
                        subtitle: runStatusLabel(r.status),
                        supporting: timeAgo(r.createdMs),
                        dotColor: runStatusColor(r.status),
                        onTap: () => _openRun(r.id),
                      ),
                  ]),
                ],
                if (feed.finished.isNotEmpty) ...[
                  const Overline('Earlier'),
                  PRowCard(rows: [
                    for (final r in feed.finished)
                      PRow(
                        title: r.displayTitle,
                        subtitle: runStatusLabel(r.status),
                        supporting: timeAgo(r.createdMs),
                        dotColor: runStatusColor(r.status),
                        onTap: () => _openRun(r.id),
                      ),
                  ]),
                ],
                if (feed.upcoming.isNotEmpty) ...[
                  const Overline('Coming up'),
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
  Future<BackgroundWork>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.backgroundWork();
    });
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
      body: FutureBuilder<BackgroundWork>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Checking what is running…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final work = snap.data!;
          if (work.isQuiet) {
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
                      ),
                  ]),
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
