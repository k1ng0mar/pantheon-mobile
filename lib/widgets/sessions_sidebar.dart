import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import 'buttons.dart';
import 'pantheon_icons.dart';
import 'chips.dart';
import 'states.dart';

/// The sessions sidebar from the mockup, opened from Home's top-left
/// button: the wordmark and connection line, a project filter with
/// new-chat, pinned/today/yesterday session rows, and a foot bar with
/// Sessions, Agents and the compose button.
class SessionsSidebar extends StatefulWidget {
  final PantheonApi api;

  /// Badge notifier threaded through so inline decisions made from a
  /// session opened here refresh the shell.
  final ValueNotifier<int>? pendingApprovals;

  /// Open a session's detail view (the caller closes the drawer first).
  final void Function(String runId) onOpenRun;

  /// Start a new chat; carries the active agent name for the sheet.
  final void Function(String agentName) onNewChat;

  /// Switch to the Agents destination.
  final VoidCallback? onOpenAgents;

  const SessionsSidebar({
    super.key,
    required this.api,
    this.pendingApprovals,
    required this.onOpenRun,
    required this.onNewChat,
    this.onOpenAgents,
  });

  @override
  State<SessionsSidebar> createState() => SessionsSidebarState();
}

class SessionsSidebarState extends State<SessionsSidebar> {
  final _searchCtrl = TextEditingController();
  List<PantheonRun> _runs = const [];
  List<RunProject> _projects = const [];
  String _agentName = 'Pantheon';
  bool _loading = true;
  bool _failed = false;
  bool _searchOpen = false;
  String? _project;
  String? _status;
  String _sort = 'newest';

  static const _green = Color(0xFF22C55E);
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
    ProfileScope.instance.scope.addListener(reload);
    reload();
  }

  @override
  void dispose() {
    ProfileScope.instance.scope.removeListener(reload);
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Fetch the list, projects and active agent name. Safe to call on
  /// every drawer open so the list never shows a stale session.
  Future<void> reload() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final runs = await widget.api
          .runs(agent: ProfileScope.instance.scope.value, limit: 60);
      List<RunProject> projects = const [];
      try {
        projects = await widget.api.getProjects();
      } catch (_) {}
      var agentName = _agentName;
      try {
        final doc = await widget.api.getConfig();
        final name = doc.activeAgent;
        if (name != null && name.isNotEmpty) agentName = name;
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _runs = runs;
        _projects = projects;
        _agentName = agentName;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  String get _host {
    final uri = Uri.tryParse(widget.api.baseUrl);
    if (uri == null || uri.host.isEmpty) return widget.api.baseUrl;
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.host}$port';
  }

  /// Runs matching the search text, status and project filters.
  List<PantheonRun> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    final projectRuns = <String>{};
    if (_project != null) {
      for (final p in _projects) {
        if (p.name == _project) projectRuns.addAll(p.runs);
      }
    }
    return _runs.where((r) {
      if (_status != null && r.status != _status) return false;
      if (_project != null &&
          r.project != _project &&
          !projectRuns.contains(r.id)) {
        return false;
      }
      if (q.isNotEmpty && !r.displayTitle.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();
  }

  void _openProjectSheet() async {
    final picked = await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 12),
              Text('Filter by project', style: PT.sectionTitle),
              const SizedBox(height: 12),
              _sheetOption(null, 'All projects', _project == null),
              for (final p in _projects)
                _sheetOption(p.name, p.name, _project == p.name),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _project = picked == '__all__' ? null : picked);
  }

  Widget _sheetOption(String? value, String label, bool selected) {
    return InkWell(
      onTap: () => Navigator.pop(context, value ?? '__all__'),
      borderRadius: BorderRadius.circular(P.r12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(label,
                  style: PT.rowTitle.copyWith(
                      fontSize: 15, color: selected ? P.accent : P.ink)),
            ),
            if (selected) Icon(Icons.check_rounded, color: P.accent, size: 20),
          ],
        ),
      ),
    );
  }

  void _openFilterSheet() async {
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
                Text('Status', style: PT.label),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PillChip(
                      label: 'any',
                      selected: _status == null,
                      onTap: () => setSheet(() => _status = null)),
                  for (final s in _statuses)
                    PillChip(
                        label: s.replaceAll('_', ' '),
                        selected: _status == s,
                        onTap: () => setSheet(() => _status = s)),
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
                        onTap: () => setSheet(() => _sort = value)),
                ]),
                const SizedBox(height: 20),
                GradientButton(
                    label: 'Done',
                    onTap: () {
                      Navigator.pop(ctx);
                      if (mounted) setState(() {});
                    }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      left: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(),
                const SizedBox(height: 6),
                _connectionLine(),
                const SizedBox(height: 18),
                _projectRow(),
                const SizedBox(height: 18),
                Divider(height: 1, thickness: 1, color: P.divider),
                if (_searchOpen) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      style: PT.body.copyWith(fontSize: 15),
                      decoration: InputDecoration(
                        hintText: 'Search sessions…',
                        prefixIcon: Icon(Icons.search_rounded,
                            color: P.inkFaint, size: 20, weight: 1.6),
                        suffixIcon: _searchCtrl.text.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(Icons.clear_rounded,
                                    color: P.inkFaint),
                                onPressed: () =>
                                    setState(() => _searchCtrl.clear()),
                              ),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(child: _body()),
          _footer(),
        ],
      ),
    );
  }

  Widget _header() {
    final iconColor = P.isDark ? P.ink : const Color(0xFF14101E);
    return Row(
      children: [
        Expanded(
          child: Text(
            'Pantheon',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: PT.displayFamily,
              fontSize: 28,
              fontWeight: FontWeight.w600,
              color: P.ink,
              letterSpacing: -0.5,
              height: 1.15,
            ),
          ),
        ),
        _iconButton(
            icon: Icons.search_rounded,
            tooltip: 'Search sessions',
            color: iconColor,
            onTap: () => setState(() {
                  _searchOpen = !_searchOpen;
                  if (!_searchOpen) _searchCtrl.clear();
                })),
        _iconButton(
            icon: Icons.tune_rounded,
            tooltip: 'Filter sessions',
            color: iconColor,
            onTap: _openFilterSheet),
      ],
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 22, color: color, weight: 1.8),
          ),
        ),
      ),
    );
  }

  Widget _connectionLine() {
    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: _green,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            _host,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PT.small.copyWith(fontSize: 13, color: P.inkMuted),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Text('·',
              style: PT.small.copyWith(fontSize: 13, color: P.inkMuted)),
        ),
        Flexible(
          child: Text(
            _agentName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PT.small.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: P.ink,
            ),
          ),
        ),
        const SizedBox(width: 2),
        Icon(Icons.expand_more_rounded, size: 17, color: P.inkMuted),
      ],
    );
  }

  Widget _projectRow() {
    final projectLabel = _project ?? 'All projects';
    return Row(
      children: [
        ConstrainedBox(
          constraints:
              BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.55),
          child: Semantics(
            button: true,
            label: 'Project filter',
            child: GestureDetector(
              onTap: _openProjectSheet,
              child: Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: P.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.folder_outlined,
                        size: 18, color: P.accent, weight: 1.8),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        projectLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PT.label.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: P.ink),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.expand_more_rounded,
                        size: 18, color: P.inkMuted),
                  ],
                ),
              ),
            ),
          ),
        ),
        const Spacer(),
        Semantics(
          button: true,
          label: 'New chat',
          child: Tooltip(
            message: 'New chat',
            child: InkWell(
              onTap: () => widget.onNewChat(_agentName),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color:
                          P.isDark ? P.borderStrong : const Color(0xFF14101E),
                      width: 1.5),
                ),
                child: Icon(Icons.add_rounded,
                    size: 22,
                    color: P.isDark ? P.ink : const Color(0xFF14101E),
                    weight: 2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _body() {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2.2, color: P.accent),
        ),
      );
    }
    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Sessions cannot load right now.',
                  style: PT.small, textAlign: TextAlign.center),
              const SizedBox(height: 10),
              TextButton(onPressed: reload, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    final runs = _filtered;
    if (runs.isEmpty) {
      final narrowed = _project != null ||
          _status != null ||
          _searchCtrl.text.trim().isNotEmpty;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            narrowed ? 'No sessions match that filter.' : 'No sessions yet.',
            style: PT.small,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final sections = _group(runs);
    return RefreshIndicator(
      onRefresh: reload,
      color: P.accent,
      backgroundColor: P.surface,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 4, 16, 16),
        children: [
          for (final (label, rows) in sections) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 18, 0, 6),
              child: Text(
                label.toUpperCase(),
                style: PT.overline.copyWith(
                  fontSize: 11,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w700,
                  color: P.inkMuted,
                ),
              ),
            ),
            for (final r in rows) _row(r),
          ],
        ],
      ),
    );
  }

  static int _recency(PantheonRun s) =>
      s.updatedMs > 0 ? s.updatedMs : s.createdMs;

  /// Pinned first, then day groups newest activity first.
  List<(String, List<PantheonRun>)> _group(List<PantheonRun> runs) {
    int cmp(PantheonRun a, PantheonRun b) => switch (_sort) {
          'oldest' => _recency(a).compareTo(_recency(b)),
          'title' => a.displayTitle
              .toLowerCase()
              .compareTo(b.displayTitle.toLowerCase()),
          _ => _recency(b).compareTo(_recency(a)),
        };
    final pinned = runs.where((s) => s.pinned).toList()..sort(cmp);
    final rest = runs.where((s) => !s.pinned).toList()..sort(cmp);
    final groups = <(String, List<PantheonRun>)>[];
    if (pinned.isNotEmpty) groups.add(('Pinned', pinned));
    for (final s in rest) {
      final day = _dayLabel(_recency(s));
      if (groups.isEmpty || groups.last.$1 != day) {
        groups.add((day, [s]));
      } else {
        groups.last.$2.add(s);
      }
    }
    return groups;
  }

  Widget _row(PantheonRun s) {
    final isHome = s.id == 'home';
    final title = s.displayTitle;
    final active = s.status == 'running' || s.status == 'awaiting_approval';
    final dot = active || s.approvalsPending > 0;
    final (icon, highlighted) = _rowIcon(s, isHome, active);
    final circleBg = highlighted ? P.accentSoft : P.tonal;
    final iconColor = highlighted ? P.accent : P.inkSecondary;
    return InkWell(
      onTap: () => widget.onOpenRun(s.id),
      borderRadius: BorderRadius.circular(P.r12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: circleBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: iconColor, size: 21, weight: 1.7),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PT.rowTitle.copyWith(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                  color: P.ink,
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (dot)
              Container(
                width: 7,
                height: 7,
                margin: const EdgeInsets.only(right: 7),
                decoration: const BoxDecoration(
                  color: P.accentFill,
                  shape: BoxShape.circle,
                ),
              ),
            Text(
              _ago(_recency(s)),
              style: PT.small.copyWith(
                fontSize: 12.5,
                color: P.inkMuted,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  (IconData, bool) _rowIcon(PantheonRun s, bool isHome, bool active) {
    if (s.pinned || isHome) {
      return (Icons.push_pin_outlined, true);
    }
    if (s.status == 'running' || s.status == 'awaiting_approval') {
      return (Icons.rocket_launch_outlined, true);
    }
    final agent = s.agent;
    if (agent != null && agent.isNotEmpty) {
      return (Icons.smart_toy_outlined, true);
    }
    if (s.id.startsWith('sw_') || s.displayTitle == 'Team session') {
      return (Icons.smart_toy_outlined, true);
    }
    return (Icons.chat_bubble_outline_rounded, active);
  }

  Widget _footer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: _footerDest(
              label: 'Sessions',
              selected: true,
              icon: Icon(Icons.chat_bubble_outline_rounded,
                  size: 20, color: P.accent, weight: 1.8),
              onTap: () {},
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _footerDest(
              label: 'Agents',
              selected: false,
              icon: AgentsHubIcon(size: 20, color: P.inkMuted),
              onTap: widget.onOpenAgents,
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label: 'New chat',
            child: Tooltip(
              message: 'New chat',
              child: GestureDetector(
                onTap: () => widget.onNewChat(_agentName),
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(
                    color: P.accentFill,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x337223FF),
                        blurRadius: 18,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.edit_rounded,
                      color: Colors.white, size: 24),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footerDest({
    required String label,
    required bool selected,
    required Widget icon,
    VoidCallback? onTap,
  }) {
    final content = Container(
      height: 50,
      decoration: BoxDecoration(
        color: selected ? P.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          const SizedBox(width: 8),
          Text(
            label,
            style: PT.label.copyWith(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: selected ? P.accent : P.inkMuted,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: content,
      ),
    );
  }
}

const _months = [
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

String _dayLabel(int tsMs) {
  final now = DateTime.now();
  final d = DateTime.fromMillisecondsSinceEpoch(tsMs);
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  final m = _months[d.month - 1];
  return d.year == now.year ? '$m ${d.day}' : '$m ${d.day}, ${d.year}';
}

/// Compact relative time for the row's right edge: 4m, 1h, 16h, 1d.
String _ago(int tsMs) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final diff = now - tsMs;
  if (diff <= 0) return 'now';
  final minutes = diff ~/ 60000;
  if (minutes < 1) return 'now';
  if (minutes < 60) return '${minutes}m';
  final hours = minutes ~/ 60;
  if (hours < 24) return '${hours}h';
  final days = hours ~/ 24;
  if (days < 7) return '${days}d';
  final d = DateTime.fromMillisecondsSinceEpoch(tsMs);
  return '${_months[d.month - 1]} ${d.day}';
}
