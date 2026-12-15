import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import 'config_screen.dart';
import 'memory_screen.dart';
import 'session_detail_screen.dart';

/// One settings destination the palette can jump to. The caller owns
/// the list (it knows which screens exist); the palette only searches.
class PaletteSetting {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  const PaletteSetting({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });
}

/// Pure palette filter: case-insensitive substring over title+subtitle.
List<PaletteSetting> filterPaletteSettings(
    List<PaletteSetting> items, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return items;
  return items
      .where((i) =>
          i.title.toLowerCase().contains(q) ||
          i.subtitle.toLowerCase().contains(q))
      .toList();
}

/// Global search across sessions, slash commands, memory, and
/// settings (destinations plus config schema fields).
///
/// Commands run through [onRunCommand] when the caller is a chat;
/// from elsewhere, picking a command opens the most recent session
/// with the command ready in the composer, never a fake execution.
class CommandPaletteScreen extends StatefulWidget {
  final PantheonApi api;
  final List<PaletteSetting> settings;
  final void Function(String command)? onRunCommand;
  final ValueNotifier<int>? pendingApprovals;

  const CommandPaletteScreen({
    super.key,
    required this.api,
    this.settings = const [],
    this.onRunCommand,
    this.pendingApprovals,
  });

  @override
  State<CommandPaletteScreen> createState() => _CommandPaletteScreenState();
}

class _CommandPaletteScreenState extends State<CommandPaletteScreen> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  String _query = '';
  List<PantheonRun> _sessions = const [];
  List<ChatCommand> _commands = const [];
  List<MemoryEntry> _memory = const [];
  List<ConfigField> _fields = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQuery(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _load(v.trim());
    });
  }

  Future<void> _load(String q) async {
    setState(() {
      _query = q;
      _loading = true;
      _error = null;
    });
    Future<T> safe<T>(Future<T> f, T fallback) async {
      try {
        return await f;
      } catch (_) {
        return fallback;
      }
    }

    final sessions =
        await safe(widget.api.runs(q: q, limit: 30), const <PantheonRun>[]);
    final commands =
        await safe(widget.api.chatCommands(), ChatCommand.fallbackChatCommands);
    final memory = await safe(
        widget.api.memoryEntries(q: q.isEmpty ? null : q, limit: 20),
        const <MemoryEntry>[]);
    final fields = _fields.isNotEmpty
        ? _fields
        : await safe(widget.api.configSchema(), const <ConfigField>[]);
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _commands = ChatCommand.mergeWithMobile(commands)
          .where((c) =>
              q.isEmpty ||
              c.name.toLowerCase().contains(q.toLowerCase()) ||
              c.desc.toLowerCase().contains(q.toLowerCase()))
          .toList();
      _memory = memory;
      _fields = fields;
      _loading = false;
      if (sessions.isEmpty && commands.isEmpty && memory.isEmpty && q.isEmpty) {
        _error = 'Nothing came back from the server. It may be down; '
            'settings below still work.';
      }
    });
  }

  List<ConfigField> get _visibleFields {
    final q = _query.toLowerCase();
    if (q.isEmpty) return const [];
    return _fields
        .where((f) => f.path.toLowerCase().contains(q))
        .take(12)
        .toList();
  }

  void _openSession(PantheonRun run) {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => SessionDetailScreen(
        api: widget.api,
        runId: run.id,
        pendingApprovals: widget.pendingApprovals,
      ),
    ));
  }

  void _pickCommand(ChatCommand cmd) {
    final run = widget.onRunCommand;
    if (run != null) {
      Navigator.of(context).pop();
      run('/${cmd.name}');
      return;
    }
    if (_sessions.isEmpty) {
      toast(context, 'Open a session first, then run /${cmd.name} there.');
      return;
    }
    final target = _sessions.first;
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => SessionDetailScreen(
        api: widget.api,
        runId: target.id,
        pendingApprovals: widget.pendingApprovals,
        initialDraft: '/${cmd.name} ',
      ),
    ));
    toast(context, '/${cmd.name} is ready in "${target.displayTitle}".');
  }

  @override
  Widget build(BuildContext context) {
    final settings = filterPaletteSettings(widget.settings, _query);
    final fields = _visibleFields;
    final empty = !_loading &&
        _sessions.isEmpty &&
        _commands.isEmpty &&
        _memory.isEmpty &&
        settings.isEmpty &&
        fields.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              style: PT.body.copyWith(fontSize: 15),
              decoration: const InputDecoration(
                hintText: 'Sessions, commands, memory, settings…',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              ),
              onChanged: _onQuery,
            ),
          ),
          if (_loading) LinearProgressIndicator(color: P.accent, minHeight: 2),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                if (_error != null) ...[
                  Text(_error!, style: PT.small.copyWith(color: P.warn)),
                  const SizedBox(height: 12),
                ],
                if (empty)
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: Center(
                      child:
                          Text('Nothing matches "$_query".', style: PT.small),
                    ),
                  ),
                if (_sessions.isNotEmpty) ...[
                  const Overline('Sessions'),
                  for (final run in _sessions.take(12))
                    _row(
                      icon: Icons.forum_outlined,
                      title: run.displayTitle,
                      subtitle: [
                        run.status,
                        if (run.model != null) run.model!,
                      ].join(' · '),
                      onTap: () => _openSession(run),
                    ),
                ],
                if (_commands.isNotEmpty) ...[
                  const Overline('Commands'),
                  for (final cmd in _commands.take(12))
                    _row(
                      icon: Icons.terminal_rounded,
                      title: '/${cmd.name}',
                      subtitle: cmd.desc,
                      mono: true,
                      onTap: () => _pickCommand(cmd),
                    ),
                ],
                if (_memory.isNotEmpty) ...[
                  const Overline('Memory'),
                  for (final entry in _memory.take(10))
                    _row(
                      icon: Icons.psychology_outlined,
                      title: entry.key,
                      subtitle: entry.value,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => MemoryScreen(api: widget.api)),
                      ),
                    ),
                ],
                if (settings.isNotEmpty) ...[
                  const Overline('Settings'),
                  for (final s in settings)
                    _row(
                      icon: s.icon,
                      title: s.title,
                      subtitle: s.subtitle,
                      onTap: () {
                        Navigator.of(context).pop();
                        s.onTap();
                      },
                    ),
                ],
                if (fields.isNotEmpty) ...[
                  const Overline('Config fields'),
                  for (final f in fields)
                    _row(
                      icon: Icons.tune_rounded,
                      title: f.path,
                      subtitle: '${f.type} · opens Configs',
                      mono: true,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => ConfigScreen(api: widget.api)),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool mono = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(P.r12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: P.accentSoft,
                  borderRadius: BorderRadius.circular(P.r12)),
              child: Icon(icon, color: P.accent, size: 19, weight: 1.6),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: mono ? PT.mono : PT.rowTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  if (subtitle.isNotEmpty)
                    Text(subtitle,
                        style: PT.meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 20),
          ],
        ),
      ),
    );
  }
}
