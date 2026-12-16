import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../services/error_messages.dart';
import '../services/profile_scope.dart';
import '../widgets/profile_scope_chip.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/export_sheet.dart';
import '../widgets/forms.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/states.dart';
import 'session_detail_screen.dart';

/// Sessions: one row per conversation,, title, last activity,
/// time, grouped by day. A session's runs (turns, tool calls, timeline)
/// live inside the detail view.
class SessionsScreen extends StatefulWidget {
  final PantheonApi api;

  /// Optional badge notifier, threaded through to detail screens opened
  /// from here so inline approval decisions refresh the Approvals tab.
  /// Wired from main.dart's `_pendingApprovals`.
  final ValueNotifier<int>? pendingApprovals;

  const SessionsScreen({super.key, required this.api, this.pendingApprovals});

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  final _search = TextEditingController();
  String? _statusFilter;
  String? _profileFilter;
  String _sort = 'newest';
  List<String> _profiles = [];
  Future<List<PantheonRun>>? _future;

  /// Active agent/profile name for the pinned home row; 'Pantheon'
  /// until the config resolves.
  String _agentName = 'Pantheon';

  static const _statuses = [
    'running',
    'awaiting_approval',
    'completed',
    'failed',
    'canceled',
  ];

  @override
  void initState() {
    super.initState();
    ProfileScope.instance.load();
    ProfileScope.instance.scope.addListener(_load);
    _load();
    _resolveAgentName();
  }

  /// Best-effort active-agent name for the pinned home row.
  Future<void> _resolveAgentName() async {
    try {
      final doc = await widget.api.getConfig();
      final name = doc.activeAgent;
      if (!mounted) return;
      setState(() {
        if (name != null && name.isNotEmpty) _agentName = name;
        _profiles = doc.agents.keys.toList()..sort();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    ProfileScope.instance.scope.removeListener(_load);
    _search.dispose();
    super.dispose();
  }

  void _load() {
    setState(() {
      _future = widget.api.runs(
        q: _search.text.trim().isEmpty ? null : _search.text.trim(),
        status: _statusFilter,
        agent: ProfileScope.instance.scope.value,
      );
    });
  }

  /// Start a new chat via the shared sheet, then refresh the list once
  /// the created session's detail view is closed.
  Future<void> _newChat() async {
    await showNewChatSheet(context, widget.api, agentName: _agentName);
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sessions'),
        actions: [
          ProfileScopeChip(api: widget.api),
          IconButton(
            icon: Icon(
                _sort != 'newest'
                    ? Icons.filter_alt_rounded
                    : Icons.filter_alt_outlined,
                color: _sort != 'newest' ? P.accent : P.inkSecondary,
                weight: 1.6),
            tooltip: 'Filter sessions',
            onPressed: _openFilterSheet,
          ),
          IconButton(
            icon:
                Icon(Icons.refresh_rounded, color: P.inkSecondary, weight: 1.6),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              onChanged: (_) => setState(() {}),
              style: PT.body,
              decoration: InputDecoration(
                hintText: 'Search sessions…',
                prefixIcon:
                    Icon(Icons.search_rounded, color: P.inkFaint, weight: 1.6),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        icon: Icon(Icons.clear_rounded, color: P.inkFaint),
                        onPressed: () {
                          _search.clear();
                          _load();
                        },
                      ),
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              children: [
                _filterChip(null, 'all'),
                for (final s in _statuses)
                  _filterChip(s, s.replaceAll('_', ' ')),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<PantheonRun>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return _skeleton();
                }
                if (snap.hasError) {
                  return EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: 'Couldn\'t load sessions',
                    body: snap.error.toString(),
                    ctaLabel: 'Retry',
                    onCta: _load,
                  );
                }
                final sessions = snap.data!;
                if (sessions.isEmpty) {
                  final searching =
                      _search.text.trim().isNotEmpty || _statusFilter != null;
                  if (searching) {
                    return EmptyState(
                      icon: Icons.search_off_rounded,
                      title: 'No matches',
                      body: 'No sessions match that search and filter.',
                      ctaLabel: 'Clear search',
                      onCta: () {
                        _search.clear();
                        setState(() => _statusFilter = null);
                        _load();
                      },
                    );
                  }
                  return EmptyState(
                    icon: Icons.forum_outlined,
                    title: 'No sessions yet',
                    body: 'Start your first conversation here, or in '
                        'the TUI, and it will show up in this list.',
                    ctaLabel: 'New chat',
                    onCta: _newChat,
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async => _load(),
                  color: P.accent,
                  backgroundColor: P.surface,
                  child: _groupedList(sessions),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String? value, String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: PillChip(
        label: label,
        selected: _statusFilter == value,
        onTap: () {
          setState(() => _statusFilter = value);
          _load();
        },
      ),
    );
  }

  /// Newest activity first, grouped under day headers. Pinned sessions
  /// (the backend's permanent `home` session) stay above everything:
  /// hoisted under their own header, outside the day grouping, so new
  /// sessions arriving never push them out of view.
  Widget _groupedList(List<PantheonRun> all) {
    final sessions = _profileFilter == null
        ? all
        : all
            .where((s) => _profileFilter == '__default__'
                ? (s.agent == null || s.agent!.isEmpty)
                : s.agent == _profileFilter)
            .toList();
    int cmp(PantheonRun a, PantheonRun b) => switch (_sort) {
          'oldest' => _recency(a).compareTo(_recency(b)),
          'title' => a.displayTitle
              .toLowerCase()
              .compareTo(b.displayTitle.toLowerCase()),
          _ => _recency(b).compareTo(_recency(a)),
        };
    final pinned = sessions.where((s) => s.pinned).toList()..sort(cmp);
    final rest = sessions.where((s) => !s.pinned).toList()..sort(cmp);
    final items = <Widget>[];
    var index = 0;
    if (pinned.isNotEmpty) {
      items.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Row(
          children: [
            Icon(Icons.push_pin_rounded, size: 13, color: P.accent, weight: 2),
            const SizedBox(width: 6),
            Text('PINNED', style: PT.overline.copyWith(color: P.accent)),
          ],
        ),
      ));
      for (final s in pinned) {
        items.add(StaggerItem(index: index++, child: _sessionRow(s)));
      }
    }
    String? lastDay;
    for (final s in rest) {
      final day = _dayLabel(_recency(s));
      if (day != lastDay) {
        lastDay = day;
        items.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Text(day, style: PT.sectionTitle),
        ));
      }
      items.add(StaggerItem(index: index++, child: _sessionRow(s)));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 120),
      children: items,
    );
  }

  static int _recency(PantheonRun s) =>
      s.updatedMs > 0 ? s.updatedMs : s.createdMs;

  Widget _sessionRow(PantheonRun s) {
    final live = s.status == 'running';
    // The backend's permanent home session renders with the agent name
    // as its title and no PINNED chip; other pinned sessions (if any)
    // keep the badge.
    final isHome = s.id == 'home';
    final title = isHome ? _agentName : s.displayTitle;
    final subtitle = _humanActivity(s);
    return InkWell(
      onTap: () => Navigator.of(context).push(buildDetailRoute(
          SessionDetailScreen(
              api: widget.api,
              runId: s.id,
              pendingApprovals: widget.pendingApprovals))),
      onLongPress: () => _sessionActions(s),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Stack(
              children: [
                _sessionAvatar(s, isHome),
                if (live)
                  const Positioned(
                    right: 2,
                    bottom: 2,
                    child: LiveDot(size: 10),
                  ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: PT.rowTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (s.pinned && !isHome) _pinnedBadge(),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: PT.meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _timeLabel(_recency(s)),
                    style: PT.meta.copyWith(color: P.inkFaint),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _humanActivity(PantheonRun s) {
    final raw = s.lastActivity?.trim() ?? '';
    if (raw.isEmpty) {
      return '${s.turns} turns · ${s.toolCalls} tool calls';
    }
    if (raw.startsWith('Failed')) {
      return describeError(raw).title;
    }
    return raw;
  }

  /// Avatar by session kind: home, team, failed, awaiting, profile
  /// initial, else a plain chat glyph. Colour follows status.
  Widget _sessionAvatar(PantheonRun s, bool isHome) {
    final (icon, color, bg) = switch (s.status) {
      'failed' => (
          Icons.error_outline_rounded,
          P.err,
          P.err.withValues(alpha: 0.1)
        ),
      'awaiting_approval' => (
          Icons.hourglass_top_rounded,
          P.warn,
          P.warn.withValues(alpha: 0.12)
        ),
      'running' => (Icons.bolt_rounded, P.accent, P.accentSoft),
      _ when isHome => (Icons.home_rounded, P.accent, P.accentSoft),
      _ when s.id.startsWith('sw_') || s.displayTitle == 'Team session' => (
          Icons.groups_outlined,
          P.accent,
          P.accentSoft
        ),
      _ => (Icons.forum_outlined, P.inkSecondary, P.tonal),
    };
    final initial = (s.agent != null && s.agent!.isNotEmpty)
        ? s.agent![0].toUpperCase()
        : null;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg,
        border: Border.all(color: P.borderStrong),
      ),
      child: initial != null && s.status == 'completed'
          ? Center(
              child: Text(initial,
                  style: PT.label
                      .copyWith(color: P.accent, fontSize: 18, height: 1.2)))
          : Icon(icon, color: color, size: 24, weight: 1.6),
    );
  }

  Future<void> _openFilterSheet() async {
    await showPSheet<void>(
      context,
      StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                const SizedBox(height: 12),
                Text('Filter sessions', style: PT.sectionTitle),
                const SizedBox(height: 16),
                Text('Profile', style: PT.label),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PillChip(
                      label: 'All',
                      selected: ProfileScope.instance.scope.value == null,
                      onTap: () =>
                          setSheet(() => ProfileScope.instance.set(null))),
                  PillChip(
                      label: 'Default',
                      selected:
                          ProfileScope.instance.scope.value == '__default__',
                      onTap: () => setSheet(
                          () => ProfileScope.instance.set('__default__'))),
                  for (final name in _profiles)
                    PillChip(
                        label: name,
                        selected: ProfileScope.instance.scope.value == name,
                        onTap: () =>
                            setSheet(() => ProfileScope.instance.set(name))),
                ]),
                const SizedBox(height: 16),
                Text('Sort', style: PT.label),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (value, label) in [
                    ('newest', 'Newest first'),
                    ('oldest', 'Oldest first'),
                    ('title', 'Title A to Z'),
                  ])
                    PillChip(
                        label: label,
                        selected: _sort == value,
                        onTap: () =>
                            setSheet(() => setState(() => _sort = value))),
                ]),
                const SizedBox(height: 20),
                GradientButton(label: 'Done', onTap: () => Navigator.pop(ctx)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Accent-washed "PINNED" pill shown next to a pinned session's title.
  Widget _pinnedBadge() {
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: P.accentSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: P.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.push_pin_rounded, size: 11, color: P.accent, weight: 2),
          const SizedBox(width: 3),
          Text(
            'PINNED',
            style: PT.faint.copyWith(
              color: P.accent,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }

  /// Long-press actions on a session row: rename, export, fork, delete.
  Future<void> _sessionActions(PantheonRun s) async {
    final action = await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text(s.displayTitle,
                  style: PT.rowTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 12),
              _actionRow(Icons.edit_outlined, 'Rename',
                  () => Navigator.pop(context, 'rename')),
              _actionRow(Icons.ios_share_rounded, 'Export transcript',
                  () => Navigator.pop(context, 'export')),
              _actionRow(Icons.call_split_rounded, 'Fork session',
                  () => Navigator.pop(context, 'fork')),
              _actionRow(Icons.delete_outline_rounded, 'Delete',
                  () => Navigator.pop(context, 'delete'),
                  destructive: true),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'rename':
        final title = await promptText(context,
            title: 'Rename session', initial: s.title);
        if (title == null || title.isEmpty || !mounted) return;
        try {
          await widget.api.renameRun(s.id, title);
          if (!mounted) return;
          toast(context, 'Renamed.');
          _load();
        } catch (e) {
          if (mounted) toastError(context, e);
        }
        break;
      case 'export':
        try {
          final bytes = await widget.api.exportRun(s.id);
          if (!mounted) return;
          await showExportSheet(context, s.displayTitle, bytes);
        } catch (e) {
          if (mounted) toastError(context, e);
        }
        break;
      case 'fork':
        try {
          final forked = await widget.api.forkRun(s.id);
          if (!mounted) return;
          toast(context, 'Forked.');
          await Navigator.of(context).push(buildDetailRoute(SessionDetailScreen(
              api: widget.api,
              runId: forked.id,
              pendingApprovals: widget.pendingApprovals)));
          _load();
        } catch (e) {
          if (mounted) toastError(context, e);
        }
        break;
      case 'delete':
        final ok = await confirmAction(
          context,
          title: 'Delete session?',
          body: '"${s.displayTitle}" will be deleted. This cannot be undone.',
          confirmLabel: 'Delete',
          destructive: true,
        );
        if (ok && mounted) {
          try {
            await widget.api.deleteRun(s.id);
            if (!mounted) return;
            toast(context, 'Deleted.');
            _load();
          } catch (e) {
            if (mounted) toastError(context, e);
          }
        }
        break;
    }
  }

  Widget _actionRow(IconData icon, String label, VoidCallback onTap,
      {bool destructive = false}) {
    final color = destructive ? P.err : P.ink;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(P.r12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 14),
            Text(label,
                style: PT.rowTitle.copyWith(fontSize: 15, color: color)),
          ],
        ),
      ),
    );
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 6,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Shimmer(width: double.infinity, height: 72, radius: 16),
      ),
    );
  }
}

String _dayLabel(int tsMs) {
  final now = DateTime.now();
  final d = DateTime.fromMillisecondsSinceEpoch(tsMs);
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  final m = months[d.month - 1];
  return d.year == now.year ? '$m ${d.day}' : '$m ${d.day}, ${d.year}';
}

String _timeLabel(int tsMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(tsMs);
  var h = d.hour % 12;
  if (h == 0) h = 12;
  final mm = d.minute.toString().padLeft(2, '0');
  final ap = d.hour < 12 ? 'am' : 'pm';
  return '$h:$mm$ap';
}
