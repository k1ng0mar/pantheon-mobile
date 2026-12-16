import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// All settings (design 42): every flattened schema field from
/// `GET /api/config/schema`, searchable, grouped by its top-level
/// section with a real count per group. Booleans toggle in place,
/// other values edit through a prompt; both save via
/// `PUT /api/config`. The raw config file stays one tap away as the
/// escape hatch, guarded and diffed server-side on save.
class ConfigScreen extends StatefulWidget {
  final PantheonApi api;

  const ConfigScreen({super.key, required this.api});

  @override
  State<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends State<ConfigScreen> {
  Future<List<ConfigField>>? _schemaFuture;
  String _query = '';
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() => _schemaFuture = widget.api.configSchema());
  }

  Future<void> _save(ConfigField f, dynamic value) async {
    if (_busy.contains(f.path)) return;
    setState(() => _busy.add(f.path));
    try {
      await widget.api.putConfig({f.path: value});
      if (mounted) {
        toast(context, '${_title(f)} saved.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(f.path));
    }
  }

  Future<void> _editValue(ConfigField f) async {
    final current = f.value ?? f.defaultValue;
    if (f.enumValues != null && f.enumValues!.isNotEmpty) {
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
                const SizedBox(height: 8),
                Text(_title(f), style: PT.sectionTitle),
                const SizedBox(height: 4),
                Text(f.path, style: PT.monoSm),
                const SizedBox(height: 12),
                for (final v in f.enumValues!)
                  InkWell(
                    onTap: () => Navigator.pop(context, v),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(v,
                                style: PT.rowTitle.copyWith(fontSize: 17)),
                          ),
                          if ('$current' == v)
                            Text('Current',
                                style: PT.label.copyWith(color: P.accent)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      if (picked != null && mounted) await _save(f, picked);
      return;
    }
    final text = await promptText(
      context,
      title: _title(f),
      hint: f.path,
      initial: current?.toString() ?? '',
      confirmLabel: 'Save',
    );
    if (text == null || !mounted) return;
    final trimmed = text.trim();
    dynamic value = trimmed;
    if (f.type.contains('int')) {
      value = int.tryParse(trimmed);
      if (value == null) {
        toastError(context, 'Enter a whole number.');
        return;
      }
    } else if (f.type.contains('float') || f.type.contains('double')) {
      value = double.tryParse(trimmed);
      if (value == null) {
        toastError(context, 'Enter a number.');
        return;
      }
    }
    await _save(f, value);
  }

  static String _humanize(String s) {
    final words = s.replaceAll('_', ' ').replaceAll('-', ' ').trim();
    if (words.isEmpty) return s;
    return words[0].toUpperCase() + words.substring(1);
  }

  static String _group(ConfigField f) {
    final dot = f.path.indexOf('.');
    return dot < 0 ? 'General' : _humanize(f.path.substring(0, dot));
  }

  static String _title(ConfigField f) {
    final dot = f.path.lastIndexOf('.');
    return _humanize(dot < 0 ? f.path : f.path.substring(dot + 1));
  }

  bool _matches(ConfigField f, String q) =>
      q.isEmpty ||
      f.path.toLowerCase().contains(q) ||
      _title(f).toLowerCase().contains(q) ||
      _group(f).toLowerCase().contains(q) ||
      (f.description?.toLowerCase().contains(q) ?? false);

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
      body: FutureBuilder<List<ConfigField>>(
        future: _schemaFuture,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return _skeleton();
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load settings',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: _load,
            );
          }
          final fields = snap.data!;
          final q = _query.trim().toLowerCase();
          final shown = fields.where((f) => _matches(f, q)).toList();
          final groups = <String, List<ConfigField>>{};
          for (final f in shown) {
            groups.putIfAbsent(_group(f), () => []).add(f);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('All settings',
                        style: PT.sectionTitle.copyWith(fontSize: 24)),
                    const SizedBox(height: 2),
                    Text('Changes save to this server',
                        style: PT.small.copyWith(color: P.inkMuted)),
                    const SizedBox(height: 16),
                    TextField(
                      style: PT.body,
                      decoration: InputDecoration(
                        hintText: 'Search ${fields.length} settings',
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 18),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                  children: [
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 32),
                        child: EmptyState(
                          icon: Icons.search_off_rounded,
                          title: 'Nothing matches',
                          body: 'No setting matches “$_query”.',
                        ),
                      ),
                    for (final entry in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 26, 0, 12),
                        child: Text('${entry.key}, ${entry.value.length}',
                            style: PT.sectionTitle.copyWith(fontSize: 23)),
                      ),
                      PCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            for (var i = 0; i < entry.value.length; i++) ...[
                              if (i > 0)
                                const Divider(
                                    height: 1, indent: 18, endIndent: 18),
                              _row(entry.value[i]),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    Text(
                      'Escape hatch: edit the raw config file, guarded '
                      'and diffed on save.',
                      style: PT.small.copyWith(color: P.inkMuted),
                    ),
                    const SizedBox(height: 12),
                    TonalButton(
                      label: 'Edit raw config',
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) =>
                                  _RawConfigScreen(api: widget.api)))
                          .then((_) {
                        if (mounted) _load();
                      }),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(ConfigField f) {
    final value = f.value ?? f.defaultValue;
    final isBool = f.type.contains('bool') || value is bool;
    final busy = _busy.contains(f.path);
    final subtitle =
        (f.description?.isNotEmpty ?? false) ? f.description! : f.path;
    return InkWell(
      onTap: (isBool || busy) ? null : () => _editValue(f),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_title(f),
                      style: PT.rowTitle
                          .copyWith(fontSize: 17, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: PT.small.copyWith(color: P.inkMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (isBool)
              Switch(
                value: value == true,
                activeTrackColor: P.accent,
                onChanged: busy ? null : (v) => _save(f, v),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(
                  value == null ? 'Not set' : '$value',
                  style: PT.label.copyWith(
                    fontSize: 16,
                    color: f.enumValues != null ? P.accent : P.ink,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      itemCount: 8,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Shimmer(width: double.infinity, height: 72, radius: 20),
      ),
    );
  }
}

/// The raw config file: view it, copy it, edit it (validated
/// server-side on save).
class _RawConfigScreen extends StatefulWidget {
  final PantheonApi api;
  const _RawConfigScreen({required this.api});

  @override
  State<_RawConfigScreen> createState() => _RawConfigScreenState();
}

class _RawConfigScreenState extends State<_RawConfigScreen> {
  Future<ConfigDoc>? _docFuture;
  final _editor = TextEditingController();
  bool _editing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _load() {
    setState(() {
      _docFuture = widget.api.getConfig().then((d) {
        if (!_editing) _editor.text = d.raw;
        return d;
      });
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.api.importConfig(_editor.text);
      if (!mounted) return;
      toast(context, 'Config saved.');
      setState(() => _editing = false);
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
        title: const Text('Raw config'),
        actions: [
          if (!_editing)
            IconButton(
              tooltip: 'Copy',
              icon:
                  Icon(Icons.copy_rounded, color: P.inkSecondary, weight: 1.6),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _editor.text));
                toast(context, 'Config copied.');
              },
            ),
          IconButton(
            icon:
                Icon(Icons.refresh_rounded, color: P.inkSecondary, weight: 1.6),
            onPressed: _load,
          ),
        ],
      ),
      body: FutureBuilder<ConfigDoc>(
        future: _docFuture,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting &&
              _editor.text.isEmpty) {
            return Center(child: CircularProgressIndicator(color: P.accent));
          }
          if (snap.hasError && _editor.text.isEmpty) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load config',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: _load,
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (snap.data != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Text(snap.data!.path,
                      style: PT.monoSm,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Container(
                    decoration: BoxDecoration(
                      color: P.surface,
                      borderRadius: BorderRadius.circular(P.r16),
                      border: Border.all(color: P.border),
                    ),
                    child: _editing
                        ? TextField(
                            controller: _editor,
                            expands: true,
                            maxLines: null,
                            style: PT.mono.copyWith(fontSize: 12, color: P.ink),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.all(14),
                              filled: false,
                            ),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.all(14),
                            child: SelectableText(
                              _editor.text,
                              style: PT.mono.copyWith(
                                  fontSize: 12, color: P.inkSecondary),
                            ),
                          ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: _editing
                    ? Row(
                        children: [
                          Expanded(
                            child: TonalButton(
                              label: 'Cancel',
                              onTap: _saving
                                  ? null
                                  : () => setState(() {
                                        _editing = false;
                                        _editor.text =
                                            snap.data?.raw ?? _editor.text;
                                      }),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: GradientButton(
                              label: _saving ? 'Saving...' : 'Save',
                              onTap: _saving ? null : _save,
                            ),
                          ),
                        ],
                      )
                    : GradientButton(
                        label: 'Edit config',
                        icon: Icons.edit_rounded,
                        onTap: () => setState(() => _editing = true),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
