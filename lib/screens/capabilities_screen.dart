import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import 'mcp_screen.dart';
import 'plugins_screen.dart';
import 'skills_screen.dart';

/// One capability row in the unified list.
class CapabilityEntry {
  final String kind; // Skill | Tool plugin | Hook plugin | MCP server
  final String name;
  final String detail;
  final bool enabled;
  final String state;

  const CapabilityEntry({
    required this.kind,
    required this.name,
    required this.detail,
    required this.enabled,
    required this.state,
  });

  bool matches(String q) =>
      q.isEmpty ||
      name.toLowerCase().contains(q) ||
      detail.toLowerCase().contains(q) ||
      kind.toLowerCase().contains(q);
}

/// Flatten the three real sources into one searchable list. Tool
/// plugins are the tools the runtime can call (there is no separate
/// tools endpoint); MCP servers carry their readiness.
List<CapabilityEntry> capabilityEntries({
  required List<Skill> skills,
  required List<Plugin> plugins,
  required List<McpServerGroup> mcpGroups,
}) {
  return [
    for (final s in skills)
      CapabilityEntry(
        kind: 'Skill',
        name: s.name,
        detail: s.description ?? s.origin ?? s.scope,
        enabled: s.enabled,
        state: s.enabled ? 'enabled' : 'disabled',
      ),
    for (final p in plugins)
      CapabilityEntry(
        kind: p.kind == 'hook' ? 'Hook plugin' : 'Tool plugin',
        name: p.name,
        detail: p.description ?? p.version ?? '',
        enabled: p.enabled && p.approved,
        state: !p.approved
            ? 'needs approval'
            : p.enabled
                ? 'enabled'
                : 'disabled',
      ),
    for (final g in mcpGroups)
      for (final s in g.servers)
        CapabilityEntry(
          kind: 'MCP server',
          name: s.name,
          detail: s.describe,
          enabled: s.enabled && s.approved,
          state: !s.approved ? 'needs approval' : s.readiness,
        ),
  ];
}

typedef _Caps = ({
  List<Skill> skills,
  List<Plugin> plugins,
  List<McpServerGroup> mcpGroups,
});

/// Capabilities (design 66): a pinned search over a summary card
/// (Skills / Toolsets / MCP servers, real counts, each row opens the
/// screen that manages that kind), then the skills on this server
/// with working toggles. Searching swaps the skills list for grouped
/// matches across all three kinds. Toolsets are the tool plugins,
/// the grouped tools the runtime can call; hook plugins ride along
/// in search results under their own heading.
class CapabilitiesScreen extends StatefulWidget {
  final PantheonApi api;
  const CapabilitiesScreen({super.key, required this.api});

  @override
  State<CapabilitiesScreen> createState() => _CapabilitiesScreenState();
}

class _CapabilitiesScreenState extends State<CapabilitiesScreen> {
  Future<_Caps>? _future;
  String _query = '';
  final Set<String> _busySkills = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = () async {
        Future<T> safe<T>(Future<T> f, T fallback) async {
          try {
            return await f;
          } catch (_) {
            return fallback;
          }
        }

        final skills = await safe(widget.api.skills(), <Skill>[]);
        final plugins = await safe(widget.api.plugins(), <Plugin>[]);
        final mcp = await safe(
          widget.api.mcpServers(),
          (groups: <McpServerGroup>[], pending: <String>[], note: null),
        );
        return (skills: skills, plugins: plugins, mcpGroups: mcp.groups);
      }();
    });
  }

  Future<void> _toggleSkill(Skill s) async {
    if (_busySkills.contains(s.name)) return;
    setState(() => _busySkills.add(s.name));
    try {
      final enabled = await widget.api.toggleSkill(s.name);
      if (!mounted) return;
      toast(
          context, enabled ? '“${s.name}” enabled.' : '“${s.name}” disabled.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busySkills.remove(s.name));
    }
  }

  void _open(Widget screen) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => screen))
        .then((_) {
      if (mounted) _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          IconButton(
            icon:
                Icon(Icons.refresh_rounded, color: P.inkSecondary, weight: 1.6),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Capabilities',
                    style: PT.screenTitle.copyWith(fontSize: 34)),
                const SizedBox(height: 16),
                TextField(
                  style: PT.body,
                  decoration: const InputDecoration(
                    hintText: 'Search skills, toolsets, servers',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 18, vertical: 18),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<_Caps>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const LoadingState(stage: 'Reading capabilities');
                }
                if (snap.hasError) {
                  return ErrorState(
                      message: snap.error.toString(), onRetry: _load);
                }
                return _list(snap.data!);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(_Caps caps) {
    final q = _query.trim().toLowerCase();
    final toolsets = caps.plugins.where((p) => p.kind != 'hook').length;
    final mcpCount =
        caps.mcpGroups.fold<int>(0, (n, g) => n + g.servers.length);
    return RefreshIndicator(
      onRefresh: () async => _load(),
      color: P.accent,
      backgroundColor: P.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        children: [
          PCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _summaryRow(
                    'Skills',
                    'Learned and installed know-how',
                    caps.skills.length,
                    () => _open(SkillsScreen(api: widget.api))),
                const Divider(height: 1, indent: 18, endIndent: 18),
                _summaryRow('Toolsets', 'Grouped tools per job', toolsets,
                    () => _open(PluginsScreen(api: widget.api))),
                const Divider(height: 1, indent: 18, endIndent: 18),
                _summaryRow('MCP servers', 'External tool providers', mcpCount,
                    () => _open(McpScreen(api: widget.api))),
              ],
            ),
          ),
          if (q.isEmpty) ...[
            _sectionHead('Skills, ${caps.skills.length} on this server'),
            if (caps.skills.isEmpty)
              PCard(
                child: Text(
                  'No skills on this server yet. Add one from the '
                  'Skills screen.',
                  style: PT.small,
                ),
              )
            else
              PCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var i = 0; i < caps.skills.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 18, endIndent: 18),
                      _skillRow(caps.skills[i]),
                    ],
                  ],
                ),
              ),
          ] else
            ..._searchResults(caps, q),
        ],
      ),
    );
  }

  List<Widget> _searchResults(_Caps caps, String q) {
    final entries = capabilityEntries(
      skills: caps.skills,
      plugins: caps.plugins,
      mcpGroups: caps.mcpGroups,
    ).where((e) => e.matches(q)).toList();
    if (entries.isEmpty) {
      return [
        const SizedBox(height: 24),
        EmptyState(
          icon: Icons.extension_off_outlined,
          title: 'Nothing matches',
          body: 'No skill, toolset or server matches “$_query”.',
        ),
      ];
    }
    const headings = {
      'Skill': 'Skills',
      'Tool plugin': 'Toolsets',
      'Hook plugin': 'Hook plugins',
      'MCP server': 'MCP servers',
    };
    final out = <Widget>[];
    for (final kind in headings.keys) {
      final group = entries.where((e) => e.kind == kind).toList();
      if (group.isEmpty) continue;
      out.add(_sectionHead('${headings[kind]}, ${group.length}'));
      out.add(PCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (var i = 0; i < group.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18),
              _entryRow(group[i], caps),
            ],
          ],
        ),
      ));
    }
    return out;
  }

  Widget _sectionHead(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 28, 0, 12),
        child: Text(text, style: PT.sectionTitle.copyWith(fontSize: 23)),
      );

  Widget _summaryRow(
      String title, String subtitle, int count, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(P.r16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: PT.rowTitle
                          .copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: PT.small.copyWith(color: P.inkMuted)),
                ],
              ),
            ),
            Text('$count', style: PT.screenTitle.copyWith(fontSize: 24)),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 20, color: P.inkMuted),
          ],
        ),
      ),
    );
  }

  Widget _skillRow(Skill s) {
    final busy = _busySkills.contains(s.name);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.name,
                    style: PT.rowTitle
                        .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  s.description ?? s.origin ?? s.scope,
                  style: PT.small.copyWith(color: P.inkMuted),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
            value: s.enabled,
            activeTrackColor: P.accent,
            onChanged: busy ? null : (_) => _toggleSkill(s),
          ),
        ],
      ),
    );
  }

  Widget _entryRow(CapabilityEntry e, _Caps caps) {
    if (e.kind == 'Skill') {
      for (final s in caps.skills) {
        if (s.name == e.name) return _skillRow(s);
      }
    }
    return InkWell(
      onTap: () => _open(e.kind == 'MCP server'
          ? McpScreen(api: widget.api)
          : PluginsScreen(api: widget.api)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.name,
                      style: PT.rowTitle
                          .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    e.detail.isEmpty ? e.state : '${e.state} · ${e.detail}',
                    style: PT.small.copyWith(color: P.inkMuted),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: P.inkMuted),
          ],
        ),
      ),
    );
  }
}
