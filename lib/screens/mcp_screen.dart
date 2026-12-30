import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Tools & MCP: server groups, enable/disable, test, add, delete, reload.
class McpScreen extends StatefulWidget {
  final PantheonApi api;

  const McpScreen({super.key, required this.api});

  @override
  State<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends State<McpScreen> {
  Future<({List<McpServerGroup> groups, List<String> pending, String? note})>?
      _future;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.mcpServers();
    });
  }

  Future<void> _toggle(McpServer s) async {
    setState(() => _busy.add(s.name));
    try {
      await widget.api.setMcpServerEnabled(s.name, !s.enabled);
      if (!mounted) return;
      toast(context, '"${s.name}" ${s.enabled ? 'disabled' : 'enabled'}.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(s.name));
    }
  }

  Future<void> _test(McpServer s) async {
    setState(() => _busy.add(s.name));
    try {
      final res = await widget.api.testMcpServer(s.name);
      if (!mounted) return;
      final ok = res['ok'] == true;
      toast(context,
          ok ? '“${s.name}” reachable.' : 'Test: ${res['error'] ?? res}');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(s.name));
    }
  }

  Future<void> _delete(McpServer s) async {
    final ok = await confirmAction(
      context,
      title: 'Delete server?',
      body: '"${s.name}" will be removed from its declaration file.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteMcpServer(s.name);
      if (!mounted) return;
      toast(context, 'Server deleted.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _reload() async {
    try {
      await widget.api.reloadMcp();
      if (!mounted) return;
      toast(context, 'MCP reloaded.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _approve(String name) async {
    setState(() => _busy.add(name));
    try {
      await widget.api.approveMcpServer(name);
      if (!mounted) return;
      toast(context, '"$name" approved.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(name));
    }
  }

  Future<void> _add() async {
    final nameCtrl = TextEditingController();
    final cmdCtrl = TextEditingController();
    final argsCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    String transport = 'stdio';
    try {
      final created = await showPSheet<bool>(
        context,
        StatefulBuilder(
          builder: (ctx, setSheet) => SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                  20, 8, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text('Add MCP server', style: PT.sectionTitle),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.pop(ctx, false),
                        child: Icon(Icons.close_rounded,
                            color: P.inkFaint, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _sheetLabel('Name'),
                  TextField(
                    controller: nameCtrl,
                    style: PT.mono.copyWith(color: P.ink),
                    decoration: const InputDecoration(hintText: 'my-server'),
                  ),
                  const SizedBox(height: 16),
                  _sheetLabel('Transport'),
                  Row(
                    children: [
                      for (final t in ['stdio', 'http', 'sse']) ...[
                        _transportPill(t, transport == t,
                            () => setSheet(() => transport = t)),
                        if (t != 'sse') const SizedBox(width: 8),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (transport == 'stdio') ...[
                    _sheetLabel('Command'),
                    TextField(
                      controller: cmdCtrl,
                      style: PT.mono.copyWith(color: P.ink),
                      decoration: const InputDecoration(hintText: 'npx'),
                    ),
                    const SizedBox(height: 16),
                    _sheetLabel('Args (optional, space-separated)'),
                    TextField(
                      controller: argsCtrl,
                      style: PT.mono.copyWith(color: P.ink),
                      decoration: const InputDecoration(
                          hintText: '-y @modelcontextprotocol/server-fs'),
                    ),
                  ] else ...[
                    _sheetLabel('URL'),
                    TextField(
                      controller: urlCtrl,
                      style: PT.mono.copyWith(color: P.ink),
                      keyboardType: TextInputType.url,
                      decoration:
                          const InputDecoration(hintText: 'https://...'),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: TonalButton(
                            label: 'Cancel',
                            onTap: () => Navigator.pop(ctx, false)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: GradientButton(
                          label: 'Add server',
                          onTap: () async {
                            final name = nameCtrl.text.trim();
                            if (name.isEmpty) {
                              toast(ctx, 'Name is required.');
                              return;
                            }
                            final server = <String, dynamic>{
                              'name': name,
                              'transport': transport,
                              if (transport == 'stdio') ...{
                                'command': cmdCtrl.text.trim(),
                                if (argsCtrl.text.trim().isNotEmpty)
                                  'args': argsCtrl.text
                                      .trim()
                                      .split(RegExp(r'\s+')),
                              } else
                                'url': urlCtrl.text.trim(),
                            };
                            try {
                              await widget.api.addMcpServer(server);
                              if (ctx.mounted) Navigator.pop(ctx, true);
                            } catch (e) {
                              if (ctx.mounted) toastError(ctx, e);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (created == true && mounted) {
        toast(context, 'Server added.');
        _load();
      }
    } finally {
      nameCtrl.dispose();
      cmdCtrl.dispose();
      argsCtrl.dispose();
      urlCtrl.dispose();
    }
  }

  Widget _sheetLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text,
            style: PT.label.copyWith(fontSize: 13, color: P.inkSecondary)),
      );

  Widget _transportPill(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 17),
        decoration: BoxDecoration(
          color: selected ? P.accentFill : P.tonal,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              const Icon(Icons.check_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 6),
            ],
            Text(label,
                style: PT.mono.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : P.inkSecondary,
                )),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: P.wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: const Text('Tools and MCP'),
          actions: [
            IconButton(
              tooltip: 'Reload MCP',
              icon: Icon(Icons.refresh_rounded,
                  color: P.inkSecondary, weight: 1.6),
              onPressed: _reload,
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _add,
          backgroundColor: P.accentFill,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_rounded, weight: 2),
          label:
              const Text('Add', style: TextStyle(fontWeight: FontWeight.w600)),
        ),
        body: FutureBuilder<
            ({
              List<McpServerGroup> groups,
              List<String> pending,
              String? note
            })>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return _skeleton();
            }
            if (snap.hasError) {
              return EmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn\'t load MCP servers',
                body: snap.error.toString(),
                ctaLabel: 'Retry',
                onCta: _load,
              );
            }
            final data = snap.data!;
            final groups =
                data.groups.where((g) => g.servers.isNotEmpty).toList();
            return RefreshIndicator(
              onRefresh: () async => _load(),
              color: P.accent,
              backgroundColor: P.surface,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
                children: [
                  if (data.pending.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: PCard(
                        color: P.warn.withValues(alpha: 0.08),
                        borderColor: P.warn.withValues(alpha: 0.45),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('PENDING APPROVAL',
                                style: PT.overline.copyWith(color: P.warn)),
                            const SizedBox(height: 8),
                            for (final name in data.pending) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(name, style: PT.mono),
                                  ),
                                  if (_busy.contains(name))
                                    SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.5, color: P.accent),
                                    )
                                  else
                                    PillButton(
                                      label: 'Approve',
                                      filled: true,
                                      color: P.accentFill,
                                      onTap: () => _approve(name),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                            ],
                            Text(
                              'Approved servers can run. Unapproved ones stay inert.',
                              style: PT.meta,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (groups.isEmpty)
                    const EmptyState(
                      icon: Icons.hub_outlined,
                      title: 'No MCP servers',
                      body: 'Add one with the button below.',
                    )
                  else
                    for (final g in groups) ...[
                      Overline(g.origin.isNotEmpty ? g.origin : g.source),
                      for (var i = 0; i < g.servers.length; i++)
                        StaggerItem(index: i, child: _card(g.servers[i])),
                    ],
                  if (data.note != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: Text(data.note!,
                          style: PT.meta.copyWith(color: P.inkFaint)),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _card(McpServer s) {
    final busy = _busy.contains(s.name);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(s.name,
                      style: PT.mono.copyWith(
                          color: P.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                if (busy)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: P.accent),
                  )
                else
                  Switch(
                    value: s.enabled,
                    activeTrackColor: P.accentFill,
                    onChanged: (_) => _toggle(s),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(s.describe,
                style: PT.monoSm, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (s.enabled && s.readiness != 'ready') ...[
              const SizedBox(height: 6),
              Text(s.readiness, style: PT.meta.copyWith(color: P.warn)),
            ],
            if (s.requiresEnv.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: s.requiresEnv
                    .map((e) => PillChip(label: 'env · $e', selected: false))
                    .toList(),
              ),
            ],
            const SizedBox(height: 10),
            Divider(height: 1, color: P.divider),
            Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: busy ? null : () => _test(s),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text('Test',
                        style:
                            PT.label.copyWith(fontSize: 14, color: P.accent)),
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: busy ? null : () => _delete(s),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: P.err.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.delete_outline_rounded,
                        size: 17, color: P.err),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 4,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Shimmer(width: double.infinity, height: 130, radius: 16),
      ),
    );
  }
}
