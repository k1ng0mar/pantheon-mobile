import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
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

/// Capabilities: skills, plugins (tools and hooks) and MCP servers in
/// one searchable list, with counts. Tapping a row opens the screen
/// that manages that kind; this screen only reads.
class CapabilitiesScreen extends StatefulWidget {
  final PantheonApi api;
  const CapabilitiesScreen({super.key, required this.api});

  @override
  State<CapabilitiesScreen> createState() => _CapabilitiesScreenState();
}

class _CapabilitiesScreenState extends State<CapabilitiesScreen> {
  Future<List<CapabilityEntry>>? _future;
  String _query = '';
  String _filter = 'All';

  static const _filters = [
    'All',
    'Skill',
    'Tool plugin',
    'Hook plugin',
    'MCP server'
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = () async {
        // Each source fails independently: a stale backend without
        // one endpoint should not blank the rest.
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
        return capabilityEntries(
            skills: skills, plugins: plugins, mcpGroups: mcp.groups);
      }();
    });
  }

  void _open(CapabilityEntry e) {
    final screen = switch (e.kind) {
      'Skill' => SkillsScreen(api: widget.api),
      'MCP server' => McpScreen(api: widget.api),
      _ => PluginsScreen(api: widget.api),
    };
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Capabilities')),
      body: FutureBuilder<List<CapabilityEntry>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(stage: 'Reading capabilities');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final all = snap.data ?? const <CapabilityEntry>[];
          final q = _query.trim().toLowerCase();
          final shown = [
            for (final e in all)
              if ((_filter == 'All' || e.kind == _filter) && e.matches(q)) e,
          ];
          final enabled = all.where((e) => e.enabled).length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Text(
                '${all.length} capabilities, $enabled enabled. '
                'Skills, tool and hook plugins, and MCP servers, '
                'searched together.',
                style: PT.meta,
              ),
              const SizedBox(height: 12),
              TextField(
                style: PT.body,
                decoration: const InputDecoration(
                  hintText: 'Search capabilities...',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final f in _filters)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: PillChip(
                          label: f,
                          selected: _filter == f,
                          onTap: () => setState(() => _filter = f),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (shown.isEmpty)
                EmptyState(
                  icon: Icons.extension_off_outlined,
                  title: 'Nothing matches',
                  body: all.isEmpty
                      ? 'No skills, plugins or MCP servers reported yet.'
                      : 'Try a different search or filter.',
                )
              else
                PRowCard(rows: [
                  for (final e in shown)
                    PRow(
                      title: e.name,
                      subtitle:
                          '${e.kind} · ${e.state}${e.detail.isEmpty ? '' : ' · ${e.detail}'}',
                      dotColor: e.enabled ? P.ok : P.inkFaint,
                      dotHollow: !e.enabled,
                      onTap: () => _open(e),
                      trailing:
                          Icon(Icons.chevron_right_rounded, color: P.inkFaint),
                    ),
                ]),
            ],
          );
        },
      ),
    );
  }
}
