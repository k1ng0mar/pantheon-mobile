import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../services/surface_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Models: the default `[model]` slot plus every auxiliary model slot
/// (any config table pinning provider/model). Editable in place via
/// `PUT /api/config`.
class ModelsScreen extends StatefulWidget {
  final PantheonApi api;

  const ModelsScreen({super.key, required this.api});

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  Future<ConfigDoc>? _future;
  final Set<String> _busy = {};

  /// In-flight slider position for `compression.target_percent` while the
  /// user drags. Null = show the server value from the ConfigDoc.
  double? _compressionDraft;

  /// In-flight values for the `[swarm]` knobs while a save is pending.
  /// Null entries = show the server value from the ConfigDoc (or the
  /// documented default when the section is absent).
  final Map<String, dynamic> _swarmDraft = {};

  /// In-flight value for the `[budget]` child-budget knob while a save
  /// is pending. Null = show the server value from the ConfigDoc; an
  /// absent key means no cap is configured.
  int? _childBudgetDraft;

  /// Fallback-chain draft (null = show server value). Save is enabled
  /// only when the draft differs from config.
  List<Map<String, dynamic>>? _fallbackDraft;
  String? _approvalDraft;
  Future<({List<AuthPool> pools, String rotation})>? _authFuture;
  final _childBudgetCtrl = TextEditingController();
  final _childBudgetFocus = FocusNode();

  /// Aux slot labels for the known auxiliary kinds.
  static const _auxTitles = {
    'judge': 'Judge',
    'title_gen': 'Title generator',
    'compression': 'Compression',
    'embeddings': 'Embeddings',
    'extraction': 'Extraction',
    'rerank': 'Rerank',
    'planner': 'Planner',
    'vision': 'Vision',
    'video': 'Video analysis',
    'stt': 'Speech to text',
    'tts': 'Text to speech',
  };

  /// Config tables that are never model slots.
  static const _excluded = {
    'agents',
    'mcp',
    'budget',
    'policy',
    'nightly',
    'consolidation',
    'gateway',
    'tools',
    'permissions',
    'server',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _childBudgetCtrl.dispose();
    _childBudgetFocus.dispose();
    super.dispose();
  }

  void _load() {
    setState(() {
      _future = widget.api.getConfig();
      // The keys card may not build until scrolled to; ignore()
      // keeps a fast failure from going unhandled meanwhile.
      _authFuture = widget.api.authPools()..ignore();
      _fallbackDraft = null;
      _approvalDraft = null;
    });
  }

  List<ModelSlot> _slots(ConfigDoc doc) {
    final out = <ModelSlot>[];
    String? str(Map<String, dynamic> m, String k) {
      final v = m[k];
      return v is String && v.isNotEmpty ? v : null;
    }

    for (final entry in doc.values.entries) {
      final section = entry.key;
      if (entry.value is! Map) continue;
      final m = (entry.value as Map).cast<String, dynamic>();
      final provider = str(m, 'provider');
      final model = str(m, 'model');
      if (provider == null && model == null) continue;
      if (_excluded.contains(section)) continue;
      final isDefault = section == 'model';
      out.add(ModelSlot(
        section: section,
        title: isDefault
            ? 'Default'
            : (_auxTitles[section] ??
                section.replaceAll('_', ' ').toUpperCase()),
        provider: provider,
        model: model,
        apiKeyEnv: str(m, 'api_key_env'),
      ));
    }
    out.sort((a, b) {
      if (a.section == 'model') return -1;
      if (b.section == 'model') return 1;
      return a.section.compareTo(b.section);
    });
    return out;
  }

  /// Edit a slot through the real catalog picker (`GET /api/models`),
  /// with manual entry and custom-provider creation inside the sheet.
  Future<void> _edit(ModelSlot slot) async {
    if (_busy.contains(slot.section)) return;
    final picked = await showModelPickerSheet(
      context,
      widget.api,
      title: 'Edit ${slot.title}',
      currentProvider: slot.provider ?? '',
      currentModel: slot.model ?? '',
    );
    if (picked == null || !mounted) return;
    setState(() => _busy.add(slot.section));
    try {
      await widget.api.putConfig({
        '${slot.section}.provider': picked.provider,
        '${slot.section}.model': picked.model,
      });
      if (mounted) {
        toast(context, '${slot.title} model updated.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(slot.section));
    }
  }

  /// First-run setup: pick a provider/model from the catalog (the
  /// sheet also adds the API key or a custom provider), then write
  /// the default `[model]` slot. No terminal needed.
  Future<void> _setupDefault() async {
    if (_busy.contains('model')) return;
    final picked = await showAddProviderFlow(context, widget.api);
    if (picked == null || !mounted) return;
    setState(() => _busy.add('model'));
    try {
      await widget.api.putConfig({
        'model.provider': picked.provider,
        'model.model': picked.model,
      });
      if (mounted) {
        toast(context, 'Default model set to ${picked.model}.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove('model'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Models'),
        actions: [
          IconButton(
            icon:
                Icon(Icons.refresh_rounded, color: P.inkSecondary, weight: 1.6),
            onPressed: _load,
          ),
        ],
      ),
      body: FutureBuilder<ConfigDoc>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return _skeleton();
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load config',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: _load,
            );
          }
          final slots = _slots(snap.data!);
          if (slots.isEmpty) {
            return EmptyState(
              icon: Icons.smart_toy_outlined,
              title: 'No model yet',
              body: 'Add a provider and pick a model. Your API key is '
                  'saved on your server, not on this phone.',
              ctaLabel: 'Add a provider',
              onCta: _setupDefault,
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                const Overline('Default'),
                if (!slots.any((s) => s.section == 'model'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: PCard(
                      onTap: _setupDefault,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('No default model', style: PT.rowTitle),
                                const SizedBox(height: 3),
                                Text('Add a provider and pick a model.',
                                    style: PT.small),
                              ],
                            ),
                          ),
                          Icon(Icons.add_rounded, color: P.accent, size: 22),
                        ],
                      ),
                    ),
                  ),
                for (final s in slots.where((s) => s.section == 'model'))
                  _slotCard(s, snap.data!),
                const Overline('Auxiliary'),
                for (final s in slots.where((s) => s.section != 'model'))
                  _slotCard(s, snap.data!),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
                  child: Text(
                    'Auxiliary slots inherit the default provider when left blank.',
                    style: PT.meta.copyWith(color: P.inkFaint),
                  ),
                ),
                const Overline('Model fallbacks'),
                _fallbacksCard(snap.data!),
                const Overline('Approval mode'),
                _approvalCard(snap.data!),
                const Overline('Provider keys'),
                _keysCard(),
                const Overline('Swarm'),
                _swarmCard(snap.data!),
                const Overline('Budget'),
                _budgetCard(snap.data!),
              ],
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------- fallbacks --

  List<Map<String, dynamic>> _serverFallbacks(ConfigDoc doc) {
    final m = doc.values['model'];
    final fb = m is Map ? m['fallbacks'] : null;
    return [
      if (fb is List)
        for (final f in fb)
          if (f is Map)
            {
              'provider': f['provider']?.toString() ?? '',
              'model': f['model']?.toString() ?? '',
              if (f['key_env'] != null) 'key_env': f['key_env'].toString(),
            },
    ].where((f) => (f['provider'] as String).isNotEmpty).toList();
  }

  bool _fallbacksDirty(ConfigDoc doc) {
    final draft = _fallbackDraft;
    if (draft == null) return false;
    final server = _serverFallbacks(doc);
    if (draft.length != server.length) return true;
    for (var i = 0; i < draft.length; i++) {
      if (draft[i]['provider'] != server[i]['provider'] ||
          draft[i]['model'] != server[i]['model']) {
        return true;
      }
    }
    return false;
  }

  /// Ordered fallback chain editor: reorder, remove, add from the
  /// catalog picker, save via `PUT /api/config` (`model.fallbacks`).
  /// Save stays off until something actually changed.
  Widget _fallbacksCard(ConfigDoc doc) {
    final list = _fallbackDraft ?? _serverFallbacks(doc);
    final dirty = _fallbacksDirty(doc);
    final busy = _busy.contains('model.fallbacks');
    void mutate(void Function(List<Map<String, dynamic>>) fn) {
      setState(() {
        final draft = List<Map<String, dynamic>>.from(
            (_fallbackDraft ?? _serverFallbacks(doc))
                .map((e) => Map<String, dynamic>.from(e)));
        fn(draft);
        _fallbackDraft = draft;
      });
    }

    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'If the default model is down or rate limited, Pantheon '
            'moves to the next one in this order and says so in chat.',
            style: PT.meta.copyWith(color: P.inkFaint),
          ),
          const SizedBox(height: 12),
          if (list.isEmpty) Text('No fallbacks configured.', style: PT.small),
          for (var i = 0; i < list.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: P.accentSoft, shape: BoxShape.circle),
                    child: Text('${i + 1}',
                        style: PT.meta.copyWith(
                            color: P.accent, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(list[i]['model']?.toString() ?? '',
                            style: PT.rowTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        Text(list[i]['provider']?.toString() ?? '',
                            style: PT.monoSm),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.arrow_upward_rounded,
                        size: 18, color: i == 0 ? P.inkFaint : P.inkSecondary),
                    tooltip: 'Move up',
                    onPressed: i == 0
                        ? null
                        : () => mutate((d) {
                              final item = d.removeAt(i);
                              d.insert(i - 1, item);
                            }),
                  ),
                  IconButton(
                    icon: Icon(Icons.arrow_downward_rounded,
                        size: 18,
                        color:
                            i == list.length - 1 ? P.inkFaint : P.inkSecondary),
                    tooltip: 'Move down',
                    onPressed: i == list.length - 1
                        ? null
                        : () => mutate((d) {
                              final item = d.removeAt(i);
                              d.insert(i + 1, item);
                            }),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, size: 18, color: P.err),
                    tooltip: 'Remove',
                    onPressed: () => mutate((d) => d.removeAt(i)),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              Expanded(
                child: TonalButton(
                  label: 'Add a fallback',
                  onTap: busy
                      ? null
                      : () async {
                          final picked = await showModelPickerSheet(
                            context,
                            widget.api,
                            title: 'Add a fallback',
                            markedPairs: {
                              for (final f in list)
                                '${f['provider']}/${f['model']}',
                            },
                          );
                          if (picked == null || !mounted) return;
                          mutate((d) => d.add({
                                'provider': picked.provider,
                                'model': picked.model,
                              }));
                        },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GradientButton(
                  label: busy ? 'Saving...' : 'Save fallbacks',
                  onTap: (!dirty || busy)
                      ? null
                      : () async {
                          setState(() => _busy.add('model.fallbacks'));
                          try {
                            await widget.api.putConfig({
                              'model.fallbacks': [
                                for (final f in list)
                                  {
                                    'provider': f['provider'],
                                    'model': f['model'],
                                    if (f['key_env'] != null)
                                      'key_env': f['key_env'],
                                  },
                              ],
                            });
                            if (mounted) {
                              toast(context, 'Fallbacks saved.');
                              _load();
                            }
                          } catch (e) {
                            if (mounted) toastError(context, e);
                          } finally {
                            if (mounted) {
                              setState(() => _busy.remove('model.fallbacks'));
                            }
                          }
                        },
                ),
              ),
            ],
          ),
          if (!dirty) ...[
            const SizedBox(height: 8),
            Text('Save is off because nothing changed yet.',
                style: PT.meta.copyWith(color: P.inkFaint)),
          ],
        ],
      ),
    );
  }

  // ------------------------------------------------------- approval mode --

  /// `permission_mode` in config: ask (default) | smart | allow_all.
  Widget _approvalCard(ConfigDoc doc) {
    final server = doc.values['permission_mode']?.toString() ?? 'ask';
    final current = _approvalDraft ?? server;
    final busy = _busy.contains('permission_mode');
    const modes = [
      (
        'ask',
        'Ask first',
        'Anything irreversible, costly, or outward facing waits for '
            'your yes. Reading and drafting never nag.'
      ),
      (
        'smart',
        'Smart',
        'Pantheon judges risk per action. Routine work flows, '
            'dangerous work asks. The judgement can be wrong, and '
            'every call is logged.'
      ),
      (
        'allow_all',
        'Full access',
        'Agents act without asking, including shell, sends, and '
            'spend. Fast, and one bad instruction can do real damage '
            'before you see it. Never the default.'
      ),
    ];
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('How much agents may do alone',
              style: PT.meta.copyWith(color: P.inkFaint)),
          const SizedBox(height: 12),
          for (final (value, label, desc) in modes)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                onTap: (busy || value == current)
                    ? null
                    : () => _setApprovalMode(value, label),
                borderRadius: BorderRadius.circular(P.r12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: value == current ? P.accentSoft : P.tonal,
                    borderRadius: BorderRadius.circular(P.r12),
                    border: Border.all(
                        color: value == current ? P.accent : P.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        value == current
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 20,
                        color: value == current ? P.accent : P.inkFaint,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(label, style: PT.rowTitle),
                                if (value == current) ...[
                                  const SizedBox(width: 8),
                                  Text('Current',
                                      style: PT.meta.copyWith(color: P.accent)),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(desc, style: PT.small),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Text('Basic operations never ask in any mode.',
              style: PT.meta.copyWith(color: P.inkFaint)),
        ],
      ),
    );
  }

  Future<void> _setApprovalMode(String value, String label) async {
    if (value == 'allow_all') {
      final ok = await confirmAction(
        context,
        title: 'Full access?',
        body: 'Agents will act without asking, including shell '
            'commands, sends, and spend. A policy deny still holds, '
            'but approval parks go away until you change this back.',
        confirmLabel: 'Use full access',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _busy.add('permission_mode');
      _approvalDraft = value;
    });
    try {
      await widget.api.putConfig({'permission_mode': value});
      if (mounted) {
        toast(context, 'Approval mode: $label.');
        _load();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _approvalDraft = null);
        toastError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy.remove('permission_mode'));
    }
  }

  // -------------------------------------------------------- provider keys --

  /// Key pools from `GET /api/auth`: masked previews, add/remove keys,
  /// rotation policy. Keys are saved on the server, never shown back.
  Widget _keysCard() {
    return FutureBuilder<({List<AuthPool> pools, String rotation})>(
      future: _authFuture,
      builder: (ctx, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const PCard(
              child: SizedBox(
                  height: 48,
                  child: Center(child: CircularProgressIndicator())));
        }
        if (snap.hasError) {
          return PCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Couldn't load key pools.", style: PT.small),
                const SizedBox(height: 4),
                Text(snap.error.toString(),
                    style: PT.meta.copyWith(color: P.inkFaint)),
              ],
            ),
          );
        }
        final pools = snap.data!.pools;
        final rotation = snap.data!.rotation;
        return PCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pools.isEmpty)
                Text('No provider keys saved yet.', style: PT.small),
              for (final pool in pools) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(pool.provider, style: PT.rowTitle),
                    ),
                    Text('${pool.count} key${pool.count == 1 ? '' : 's'}',
                        style: PT.meta),
                    IconButton(
                      icon: Icon(Icons.add_rounded, size: 19, color: P.accent),
                      tooltip: 'Add a key for ${pool.provider}',
                      onPressed: () => _addKey(pool.provider),
                    ),
                  ],
                ),
                for (var i = 0; i < pool.previews.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 4),
                    child: Row(
                      children: [
                        Expanded(
                            child: Text(pool.previews[i], style: PT.monoSm)),
                        IconButton(
                          icon:
                              Icon(Icons.close_rounded, size: 16, color: P.err),
                          tooltip: 'Remove this key',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _removeKey(pool, i),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
              ],
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Key rotation', style: PT.rowTitle),
                        Text('How stacked keys are picked.',
                            style: PT.meta.copyWith(color: P.inkFaint)),
                      ],
                    ),
                  ),
                  DropdownButton<String>(
                    value: const ['fill_first', 'round_robin', 'random']
                            .contains(rotation)
                        ? rotation
                        : 'fill_first',
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                          value: 'fill_first', child: Text('Fill first')),
                      DropdownMenuItem(
                          value: 'round_robin', child: Text('Round robin')),
                      DropdownMenuItem(value: 'random', child: Text('Random')),
                    ],
                    onChanged: (v) async {
                      if (v == null) return;
                      try {
                        await widget.api.authSetRotation(v);
                        if (mounted) _load();
                      } catch (e) {
                        if (mounted) toastError(context, e);
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TonalButton(
                label: 'Add a key for a provider',
                onTap: () async {
                  final provider = await promptText(context,
                      title: 'Provider id',
                      hint: 'e.g. anthropic, openai, groq',
                      confirmLabel: 'Next');
                  if (provider == null || provider.isEmpty || !mounted) {
                    return;
                  }
                  await _addKey(provider.trim());
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _addKey(String provider) async {
    final key = await promptText(context,
        title: 'API key for $provider',
        hint: 'Saved on your server, not on this phone',
        obscure: true,
        confirmLabel: 'Save key');
    if (key == null || key.isEmpty || !mounted) return;
    try {
      await widget.api.authAddKey(provider, key.trim());
      if (mounted) {
        toast(context, 'Key saved for $provider.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _removeKey(AuthPool pool, int index) async {
    final ok = await confirmAction(
      context,
      title: 'Remove this key?',
      body: '${pool.previews[index]} leaves the ${pool.provider} pool. '
          'Anything using it falls to the next key, or fails.',
      confirmLabel: 'Remove key',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.authRemoveKey(pool.provider, index);
      if (mounted) {
        toast(context, 'Key removed.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// The `[swarm]` coordination knobs: caps for subagent count, spawn
  /// depth, and concurrency, plus whether agents may spawn children.
  /// Saved on change via `PUT /api/config`; the section may be absent
  /// (fresh config), in which case the documented defaults show.
  Widget _swarmCard(ConfigDoc doc) {
    final section = doc.values['swarm'];
    final raw = section is Map ? section.cast<String, dynamic>() : {};
    int intVal(String key, int fallback) {
      if (_swarmDraft[key] is int) return _swarmDraft[key] as int;
      final v = raw[key];
      return v is num ? v.toInt() : fallback;
    }

    bool boolVal(String key, bool fallback) {
      if (_swarmDraft[key] is bool) return _swarmDraft[key] as bool;
      final v = raw[key];
      return v is bool ? v : fallback;
    }

    Widget stepperRow(
        String key, String label, String caption, int value, int min, int max) {
      final busy = _busy.contains(key);
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: PT.rowTitle),
                  const SizedBox(height: 2),
                  Text(caption, style: PT.meta.copyWith(color: P.inkFaint)),
                ],
              ),
            ),
            PStepper(
              value: value,
              min: min,
              max: max,
              onChanged: busy ? null : (v) => _saveSwarm(key, v),
            ),
          ],
        ),
      );
    }

    final spawnKey = 'swarm.allow_child_spawn';
    final spawnBusy = _busy.contains(spawnKey);
    final spawn = boolVal('allow_child_spawn', true);
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          stepperRow(
              'swarm.max_subagents',
              'Max subagents',
              'Hard cap on subagents in one swarm.',
              intVal('max_subagents', 4),
              1,
              16),
          stepperRow('swarm.max_depth', 'Max depth',
              'How deep subagents may nest.', intVal('max_depth', 2), 1, 5),
          stepperRow('swarm.max_concurrent', 'Max concurrent',
              'How many run at once.', intVal('max_concurrent', 4), 1, 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Allow child spawn', style: PT.rowTitle),
                    const SizedBox(height: 2),
                    Text('Subagents may spawn their own helpers.',
                        style: PT.meta.copyWith(color: P.inkFaint)),
                  ],
                ),
              ),
              Switch(
                value: spawn,
                activeTrackColor: P.accent,
                onChanged: spawnBusy ? null : (v) => _saveSwarm(spawnKey, v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Save one `[swarm]` knob on change. The draft keeps the UI stable
  /// while the save is in flight; it is cleared on failure so the row
  /// snaps back to the server value.
  Future<void> _saveSwarm(String key, dynamic value) async {
    if (_busy.contains(key)) return;
    final short = key.substring('swarm.'.length);
    setState(() {
      _busy.add(key);
      _swarmDraft[short] = value;
    });
    try {
      await widget.api.putConfig({key: value});
    } catch (e) {
      setState(() => _swarmDraft.remove(short));
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  /// The `[budget]` child-budget knob: the default max tokens for a
  /// delegated child's generation. A numeric input, saved on submit via
  /// `PUT /api/config`; an absent key means no cap is configured.
  Widget _budgetCard(ConfigDoc doc) {
    final section = doc.values['budget'];
    final raw = section is Map ? section.cast<String, dynamic>() : {};
    int? serverVal;
    final v = raw['delegate_child_max_tokens'];
    if (v is num) serverVal = v.toInt();
    final display = _childBudgetDraft ?? serverVal;
    final text = display?.toString() ?? '';
    if (!_childBudgetFocus.hasFocus && _childBudgetCtrl.text != text) {
      _childBudgetCtrl.text = text;
    }

    const key = 'budget.delegate_child_max_tokens';
    final busy = _busy.contains(key);
    return PCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Default child budget (max tokens)', style: PT.rowTitle),
                const SizedBox(height: 2),
                Text("Default max tokens for a delegated child's generation.",
                    style: PT.meta.copyWith(color: P.inkFaint)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 110,
            child: TextField(
              controller: _childBudgetCtrl,
              focusNode: _childBudgetFocus,
              enabled: !busy,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.right,
              style: PT.mono,
              decoration: const InputDecoration(hintText: 'unset'),
              onSubmitted: (_) => _submitBudget(),
            ),
          ),
        ],
      ),
    );
  }

  /// Parse the child-budget input and save it. Empty = leave unchanged;
  /// a non-positive or unparseable value snaps back to the server value.
  void _submitBudget() {
    final text = _childBudgetCtrl.text.trim();
    if (text.isEmpty) {
      _childBudgetFocus.unfocus();
      toast(context, 'No value entered, budget unchanged.');
      return;
    }
    final value = int.tryParse(text);
    if (value == null || value < 1) {
      toastError(context, 'Enter a positive number of tokens.');
      setState(() => _childBudgetDraft = null);
      _childBudgetFocus.unfocus();
      return;
    }
    _saveBudget('budget.delegate_child_max_tokens', value);
  }

  /// Save the `[budget]` child-budget knob. The draft keeps the UI stable
  /// while the save is in flight; it is cleared on failure so the row
  /// snaps back to the server value.
  Future<void> _saveBudget(String key, int value) async {
    if (_busy.contains(key)) return;
    setState(() {
      _busy.add(key);
      _childBudgetDraft = value;
    });
    _childBudgetFocus.unfocus();
    try {
      await widget.api.putConfig({key: value});
      if (mounted) toast(context, 'Child budget saved.');
    } catch (e) {
      setState(() => _childBudgetDraft = null);
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Widget _slotCard(ModelSlot s, ConfigDoc doc) {
    final busy = _busy.contains(s.section);
    // The compression card carries its own slider: the edit sheet opens
    // from the header row only, so slider taps/drags never trigger it.
    final isCompression = s.section == 'compression';
    final header = Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: P.accentSoft,
            borderRadius: BorderRadius.circular(P.r14),
          ),
          child: Icon(
            s.section == 'model'
                ? Icons.smart_toy_outlined
                : Icons.psychology_outlined,
            color: P.accent,
            size: 22,
            weight: 1.6,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.title, style: PT.rowTitle),
              const SizedBox(height: 3),
              Text(
                [
                  if (s.provider != null) s.provider!,
                  if (s.model != null) s.model!,
                ].join(' · ').ifEmpty('inherits default'),
                style: PT.monoSm,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (s.apiKeyEnv != null) ...[
                const SizedBox(height: 2),
                Text('key · ${s.apiKeyEnv}',
                    style: PT.faint.copyWith(fontSize: 10)),
              ],
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 22),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PCard(
        onTap: (busy || isCompression) ? null : () => _edit(s),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isCompression)
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: busy ? null : () => _edit(s),
                  borderRadius: BorderRadius.circular(P.r12),
                  splashColor: P.accentSoft,
                  highlightColor: P.accentSoft,
                  child: header,
                ),
              )
            else
              header,
            if (isCompression) _compressionControl(doc),
          ],
        ),
      ),
    );
  }

  /// Percentage control for `compression.target_percent`: the summary
  /// target size as a percentage of the absorbed transcript chars.
  /// Higher keeps more detail; lower compresses harder.
  Widget _compressionControl(ConfigDoc doc) {
    final section = doc.values['compression'];
    final raw = section is Map ? section['target_percent'] : null;
    final current = raw is int ? raw.clamp(1, 100) : 12;
    final pct = _compressionDraft ?? current.toDouble();
    final busy = _busy.contains('compression.target_percent');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text('Summary size: ${pct.round()}% of compressed material',
            style: PT.label),
        Slider(
          value: pct,
          min: 1,
          max: 100,
          divisions: 99,
          activeColor: P.accent,
          inactiveColor: P.tonal,
          label: '${pct.round()}%',
          onChanged: busy ? null : (v) => setState(() => _compressionDraft = v),
          onChangeEnd: (v) => _saveCompressionPct(v.round()),
        ),
        Text('Higher keeps more detail; lower compresses harder.',
            style: PT.meta.copyWith(color: P.inkFaint)),
      ],
    );
  }

  Future<void> _saveCompressionPct(int pct) async {
    const key = 'compression.target_percent';
    if (_busy.contains(key)) return;
    setState(() {
      _busy.add(key);
      // Snap back to the server value; _load() refreshes it on success.
      _compressionDraft = null;
    });
    try {
      await widget.api.putConfig({key: pct});
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 5,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Shimmer(width: double.infinity, height: 72, radius: 16),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

/// Provider/model picker over `GET /api/models`. Only providers with
/// a saved key show their models, plus the current selection; unset
/// providers never expose a catalog model list (it goes stale). They
/// appear as provider rows in the Add a provider flow, where models
/// are fetched live after key entry. Returns the picked pair, or
/// null on cancel.
/// Models the picker may show for [provider]: all of them when a key
/// is saved, only the current selection when it is the running
/// provider without a key, and nothing for unset providers. Catalog
/// lists for unset providers go stale, so they never render.
List<CatalogModel> pickerModelsFor(
  CatalogProvider provider, {
  String currentProvider = '',
  String currentModel = '',
}) {
  if (provider.hasKey) return provider.models;
  if (provider.id == currentProvider && currentModel.isNotEmpty) {
    return [
      provider.modelById(currentModel) ?? CatalogModel(id: currentModel),
    ];
  }
  return const [];
}

Future<({String provider, String model})?> showModelPickerSheet(
  BuildContext context,
  PantheonApi api, {
  String title = 'Choose a model',
  String currentProvider = '',
  String currentModel = '',
  Set<String> markedPairs = const {},
}) {
  return showPSheet<({String provider, String model})>(
    context,
    _ModelPickerSheet(
      api: api,
      title: title,
      currentProvider: currentProvider,
      currentModel: currentModel,
      markedPairs: markedPairs,
    ),
  );
}

class _ModelPickerSheet extends StatefulWidget {
  final PantheonApi api;
  final String title;
  final String currentProvider;
  final String currentModel;

  /// `provider/model` pairs already chosen elsewhere (fallbacks);
  /// rendered with an Added state and not pickable again.
  final Set<String> markedPairs;

  const _ModelPickerSheet({
    required this.api,
    required this.title,
    required this.currentProvider,
    required this.currentModel,
    this.markedPairs = const {},
  });

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  Future<List<CatalogProvider>>? _future;
  final _search = TextEditingController();
  final _manualProvider = TextEditingController();
  final _manualModel = TextEditingController();
  final Set<String> _expanded = {};
  bool _manual = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _manualProvider.text = widget.currentProvider;
    _manualModel.text = widget.currentModel;
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _manualProvider.dispose();
    _manualModel.dispose();
    super.dispose();
  }

  void _load() {
    setState(() => _future = widget.api.modelsCatalog());
  }

  void _pick(String provider, String model) {
    Navigator.pop(context, (provider: provider, model: model));
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.86;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 8, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: Text(widget.title, style: PT.sectionTitle)),
                  IconButton(
                    icon: Icon(Icons.refresh_rounded,
                        color: P.inkSecondary, size: 20),
                    tooltip: 'Reload providers',
                    onPressed: _load,
                  ),
                ],
              ),
              if (widget.currentModel.isNotEmpty)
                Text(
                    'Current: ${widget.currentProvider} · ${widget.currentModel}',
                    style: PT.monoSm),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Search models',
                  prefixIcon: Icon(Icons.search_rounded, size: 19),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                onChanged: (v) =>
                    setState(() => _query = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 12),
              Flexible(child: _body()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TonalButton(
                      label: 'Add a provider',
                      onTap: () async {
                        final picked =
                            await showAddProviderFlow(context, widget.api);
                        if (picked != null && context.mounted) {
                          Navigator.pop(context, picked);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TonalButton(
                      label: _manual ? 'Hide manual' : 'Enter manually',
                      onTap: () => setState(() => _manual = !_manual),
                    ),
                  ),
                ],
              ),
              if (_manual) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _manualProvider,
                  style: PT.body.copyWith(fontSize: 14),
                  decoration: const InputDecoration(
                      labelText: 'Provider',
                      hintText: 'e.g. anthropic, or a base URL'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _manualModel,
                  style: PT.body.copyWith(fontSize: 14),
                  decoration: const InputDecoration(
                      labelText: 'Model', hintText: 'e.g. claude-opus-4-6'),
                ),
                const SizedBox(height: 12),
                GradientButton(
                  label: 'Use this model',
                  onTap: () {
                    final p = _manualProvider.text.trim();
                    final m = _manualModel.text.trim();
                    if (p.isEmpty || m.isEmpty) {
                      toast(context, 'Provider and model are both needed.');
                      return;
                    }
                    _pick(p, m);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    return FutureBuilder<List<CatalogProvider>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const SizedBox(
            height: 160,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.hasError) {
          return SizedBox(
            height: 160,
            child: EmptyState(
              icon: Icons.cloud_off_outlined,
              title: "Couldn't load providers",
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: _load,
            ),
          );
        }
        final providers = snap.data!;
        final rows = <Widget>[];
        for (final provider in providers) {
          final models = _visibleModels(provider);
          if (models.isEmpty) continue;
          rows.add(_providerHeader(provider));
          for (final model in models) {
            rows.add(_modelRow(provider, model));
          }
          final hidden = _hiddenCount(provider, models.length);
          if (hidden > 0) {
            rows.add(Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 10),
              child: GestureDetector(
                onTap: () => setState(() => _expanded.add(provider.id)),
                child: Text('Show $hidden more models',
                    style: PT.meta.copyWith(color: P.accent)),
              ),
            ));
          }
        }
        if (rows.isEmpty) {
          return SizedBox(
            height: 120,
            child: Center(
              child: Text(
                _query.isEmpty
                    ? 'No provider is set up yet. Add one below and its '
                        'models are fetched live.'
                    : 'Nothing matches "$_query".',
                style: PT.small,
              ),
            ),
          );
        }
        return ListView(
          shrinkWrap: true,
          children: rows,
        );
      },
    );
  }

  List<CatalogModel> _visibleModels(CatalogProvider provider) {
    final q = _query;
    var models = pickerModelsFor(provider,
        currentProvider: widget.currentProvider,
        currentModel: widget.currentModel);
    if (q.isNotEmpty) {
      final providerHit = provider.label.toLowerCase().contains(q) ||
          provider.id.toLowerCase().contains(q);
      models = providerHit
          ? models
          : models.where((m) => m.id.toLowerCase().contains(q)).toList();
    }
    if (!_expanded.contains(provider.id) && models.length > 8) {
      return models.take(8).toList();
    }
    return models;
  }

  int _hiddenCount(CatalogProvider provider, int shown) {
    if (!provider.hasKey || _expanded.contains(provider.id)) return 0;
    final q = _query;
    var total = provider.models.length;
    if (q.isNotEmpty &&
        !provider.label.toLowerCase().contains(q) &&
        !provider.id.toLowerCase().contains(q)) {
      total =
          provider.models.where((m) => m.id.toLowerCase().contains(q)).length;
    }
    return total > shown ? total - shown : 0;
  }

  Widget _providerHeader(CatalogProvider provider) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: P.accentSoft, borderRadius: BorderRadius.circular(9)),
            child: Text(
              provider.label.isEmpty
                  ? '?'
                  : provider.label.substring(0, 1).toUpperCase(),
              style: PT.label.copyWith(color: P.accent),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(provider.label,
                          style: PT.rowTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    if (provider.recommended) ...[
                      const SizedBox(width: 8),
                      _tag('Recommended', P.ok),
                    ],
                  ],
                ),
                Text(
                  provider.hasKey
                      ? '${provider.keyCount} key${provider.keyCount == 1 ? '' : 's'} saved'
                      : 'Current selection',
                  style: PT.meta.copyWith(color: P.inkFaint),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.key_outlined, size: 18, color: P.accent),
            tooltip: 'Add a key for ${provider.label}',
            onPressed: () async {
              final key = await promptText(context,
                  title: 'API key for ${provider.label}',
                  hint: 'Saved on your server, not on this phone',
                  obscure: true,
                  confirmLabel: 'Save key');
              if (key == null || key.isEmpty || !mounted) return;
              try {
                await widget.api.authAddKey(provider.id, key.trim());
                if (mounted) {
                  toast(context, 'Key saved for ${provider.label}.');
                  _load();
                }
              } catch (e) {
                if (mounted) toastError(context, e);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _tag(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(label, style: PT.meta.copyWith(color: color, fontSize: 10)),
    );
  }

  Widget _modelRow(CatalogProvider provider, CatalogModel model) {
    final selected = provider.id == widget.currentProvider &&
        model.id == widget.currentModel;
    final marked = widget.markedPairs.contains('${provider.id}/${model.id}');
    final tags = [
      if (model.contextLimit != null)
        '${fmtTokens(model.contextLimit!)} context',
      if (model.reasoning) 'reasoning',
      if (model.vision) 'vision',
      if (model.video) 'video',
    ];
    return InkWell(
      onTap: marked ? null : () => _pick(provider.id, model.id),
      borderRadius: BorderRadius.circular(P.r8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(model.id,
                      style: PT.body.copyWith(fontSize: 14),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  if (tags.isNotEmpty)
                    Text(tags.join(' · '),
                        style: PT.meta.copyWith(color: P.inkFaint)),
                ],
              ),
            ),
            if (marked) ...[
              _tag('Added', P.accent),
              const SizedBox(width: 6),
              Icon(Icons.check_rounded, size: 19, color: P.accent),
            ] else if (selected)
              Icon(Icons.check_rounded, size: 19, color: P.accent),
          ],
        ),
      ),
    );
  }
}

/// Custom provider: id, base URL, wire protocol, optional key, fetch
/// the endpoint's own model list, then save to
/// `[custom_providers.<id>]` in config (key via `/api/auth/add`).
/// Fetching goes phone-to-endpoint because the backend has no route
/// for probing an arbitrary URL; manual model entry always works.
class _CustomProviderSheet extends StatefulWidget {
  final PantheonApi api;
  const _CustomProviderSheet({required this.api});

  @override
  State<_CustomProviderSheet> createState() => _CustomProviderSheetState();
}

class _CustomProviderSheetState extends State<_CustomProviderSheet> {
  final _id = TextEditingController();
  final _label = TextEditingController();
  final _baseUrl = TextEditingController();
  final _key = TextEditingController();
  final _manualModel = TextEditingController();
  String _protocol = 'openai';
  bool _fetching = false;
  bool _saving = false;
  String? _fetchError;
  List<CatalogModel> _fetched = const [];
  String? _selectedModel;

  @override
  void dispose() {
    _id.dispose();
    _label.dispose();
    _baseUrl.dispose();
    _key.dispose();
    _manualModel.dispose();
    super.dispose();
  }

  String get _providerId => _id.text.trim().toLowerCase();

  bool get _idOk => RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(_providerId);
  bool get _urlOk {
    final uri = Uri.tryParse(_baseUrl.text.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  String get _model => (_selectedModel ?? _manualModel.text.trim()).trim();

  Future<void> _fetch() async {
    if (!_urlOk) {
      setState(() => _fetchError = 'Enter a valid http(s) base URL first.');
      return;
    }
    setState(() {
      _fetching = true;
      _fetchError = null;
    });
    try {
      final models = await widget.api.fetchCustomModels(
        baseUrl: _baseUrl.text.trim(),
        protocol: _protocol,
        apiKey: _key.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _fetched = models;
        _selectedModel = models.first.id;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _fetchError =
            '${e.toString().replaceFirst('FormatException: ', '')} '
                'You can still type a model id below.');
      }
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _save() async {
    if (!_idOk) {
      toast(context, 'Provider id: lowercase letters, numbers, - and _.');
      return;
    }
    if (!_urlOk) {
      toast(context, 'Enter a valid http(s) base URL.');
      return;
    }
    if (_model.isEmpty) {
      toast(context, 'Pick or type a model first.');
      return;
    }
    setState(() => _saving = true);
    try {
      final id = _providerId;
      await widget.api.putConfig({
        'custom_providers.$id.base_url': _baseUrl.text.trim(),
        'custom_providers.$id.api_mode': _protocol,
        if (_label.text.trim().isNotEmpty)
          'custom_providers.$id.label': _label.text.trim(),
        'custom_providers.$id.models': [
          for (final m in _fetched)
            {
              'id': m.id,
              if (m.contextLimit != null) 'context_limit': m.contextLimit,
            },
          if (!_fetched.any((m) => m.id == _model)) {'id': _model},
        ],
      });
      if (_key.text.trim().isNotEmpty) {
        await widget.api.authAddKey(id, _key.text.trim());
      }
      if (mounted) {
        Navigator.pop(context, (provider: id, model: _model));
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              20, 8, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('Add a provider', style: PT.sectionTitle),
              const SizedBox(height: 4),
              Text(
                'Saved to your server config. The key, if you add one, '
                'is stored on the server, not on this phone.',
                style: PT.meta,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _id,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                    labelText: 'Provider id', hintText: 'e.g. llm-router'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _label,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                    labelText: 'Display name (optional)',
                    hintText: 'e.g. LLM Router'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _baseUrl,
                style: PT.body.copyWith(fontSize: 14),
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'Base URL', hintText: 'https://example.com/v1'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Protocol', style: PT.rowTitle),
                        Text('Wire format the endpoint speaks.',
                            style: PT.meta.copyWith(color: P.inkFaint)),
                      ],
                    ),
                  ),
                  DropdownButton<String>(
                    value: _protocol,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                          value: 'openai', child: Text('OpenAI-compatible')),
                      DropdownMenuItem(
                          value: 'anthropic', child: Text('Anthropic')),
                    ],
                    onChanged: (v) => setState(() => _protocol = v ?? 'openai'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _key,
                obscureText: true,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                    labelText: 'API key (optional)',
                    hintText: 'Sent to your server and this endpoint only'),
              ),
              const SizedBox(height: 14),
              TonalButton(
                label: _fetching ? 'Fetching models...' : 'Fetch models',
                onTap: _fetching ? null : _fetch,
              ),
              if (_fetchError != null) ...[
                const SizedBox(height: 8),
                Text(_fetchError!, style: PT.small.copyWith(color: P.warn)),
              ],
              if (_fetched.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('${_fetched.length} models from the endpoint',
                    style: PT.label),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in _fetched)
                        InkWell(
                          onTap: () => setState(() => _selectedModel = m.id),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Icon(
                                  _selectedModel == m.id
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 19,
                                  color: _selectedModel == m.id
                                      ? P.accent
                                      : P.inkFaint,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(m.id,
                                      style: PT.body.copyWith(fontSize: 14),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ),
                                if (m.contextLimit != null)
                                  Text('${fmtTokens(m.contextLimit!)} context',
                                      style: PT.meta),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _manualModel,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                    labelText: 'Model id (manual)',
                    hintText: 'Used when nothing above is picked'),
                onChanged: (_) => setState(() => _selectedModel = null),
              ),
              const SizedBox(height: 16),
              GradientButton(
                label: _saving ? 'Saving...' : 'Save provider and use model',
                onTap: _saving ? null : _save,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Add-a-provider flow matching the design: three steps, Provider,
/// Endpoint, Models. Provider list is Pantheon's own catalog from
/// `GET /api/models`; Popular pins Nous Portal first, then the other
/// shortlist providers the catalog actually carries.
Future<({String provider, String model})?> showAddProviderFlow(
  BuildContext context,
  PantheonApi api,
) {
  return showPSheet<({String provider, String model})>(
    context,
    _AddProviderFlow(api: api),
  );
}

const _popularIds = [
  'nous',
  'openrouter',
  'anthropic',
  'openai',
  'google',
  'local'
];

String _providerBlurb(CatalogProvider p) {
  if (p.tag.isNotEmpty) return p.tag;
  return switch (p.id) {
    'nous' => 'Hosted models and agent-ready inference',
    'openrouter' => 'Hundreds of models, one key',
    'anthropic' => 'Claude Sonnet, Opus, Haiku',
    'openai' => 'GPT models, API key or sign-in',
    'google' => 'Gemini models',
    'local' => 'Ollama or LM Studio on your network',
    _ => 'Bring your own API key',
  };
}

class _AddProviderFlow extends StatefulWidget {
  final PantheonApi api;
  const _AddProviderFlow({required this.api});

  @override
  State<_AddProviderFlow> createState() => _AddProviderFlowState();
}

class _AddProviderFlowState extends State<_AddProviderFlow> {
  int _step = 1;
  List<CatalogProvider> _providers = const [];
  bool _loading = true;
  String? _error;
  String _query = '';
  CatalogProvider? _picked;
  final _key = TextEditingController();
  bool _busy = false;
  String _modelQuery = '';
  String? _selectedModel;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.api.modelsCatalog();
      if (!mounted) return;
      setState(() {
        _providers = list;
        _loading = false;
        if (_picked != null) {
          for (final p in list) {
            if (p.id == _picked!.id) _picked = p;
          }
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  List<CatalogProvider> get _popular => [
        for (final id in _popularIds)
          for (final p in _providers)
            if (p.id == id) p,
      ];

  List<CatalogProvider> get _rest => [
        for (final p in _providers)
          if (!_popularIds.contains(p.id)) p,
      ];

  bool _matches(CatalogProvider p) =>
      _query.isEmpty ||
      p.label.toLowerCase().contains(_query) ||
      p.id.toLowerCase().contains(_query);

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.92;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 8, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      switch (_step) {
                        1 => 'Add a provider',
                        2 => 'Add model provider',
                        _ => 'Pick a default model',
                      },
                      style: PT.sectionTitle,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Text(
                switch (_step) {
                  1 => 'Step 1 of 3, pick who runs your models',
                  2 => 'Step 2 of 3, endpoint and authentication',
                  _ =>
                    'Step 3 of 3, ${_picked?.models.length ?? 0} models fetched from ${_picked?.label ?? ''}',
                },
                style: PT.meta,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final (n, label) in [
                    (1, '1. Provider'),
                    (2, '2. Endpoint'),
                    (3, '3. Models'),
                  ]) ...[
                    Expanded(child: _stepChip(n, label)),
                    if (n < 3) const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              Flexible(child: _body()),
              const SizedBox(height: 14),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepChip(int n, String label) {
    final active = _step == n;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? P.accentSoft : P.tonal,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        label,
        style: PT.label.copyWith(color: active ? P.accent : P.inkSecondary),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return SizedBox(
        height: 200,
        child: EmptyState(
          icon: Icons.cloud_off_outlined,
          title: "Couldn't load providers",
          body: _error!,
          ctaLabel: 'Retry',
          onCta: _load,
        ),
      );
    }
    return switch (_step) {
      1 => _providerStep(),
      2 => _endpointStep(),
      _ => _modelsStep(),
    };
  }

  Widget _providerStep() {
    final popular = _popular.where(_matches).toList();
    final rest = _rest.where(_matches).toList();
    return ListView(
      shrinkWrap: true,
      children: [
        TextField(
          style: PT.body.copyWith(fontSize: 14),
          decoration: const InputDecoration(
            hintText: 'Search providers',
            prefixIcon: Icon(Icons.search_rounded, size: 19),
            contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
        ),
        if (popular.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('Popular', style: PT.sectionTitle),
          const SizedBox(height: 10),
          _providerCard(popular),
        ],
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('All providers', style: PT.sectionTitle),
          const SizedBox(height: 10),
          _providerCard(rest),
        ],
        if (popular.isEmpty && rest.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('Nothing matches "$_query".', style: PT.small),
            ),
          ),
      ],
    );
  }

  Widget _providerCard(List<CatalogProvider> list) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: P.border),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          for (var i = 0; i < list.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
            InkWell(
              onTap: () => setState(() {
                _picked = list[i];
                _step = 2;
              }),
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: list[i].recommended ? P.handled : P.tonal,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        list[i].label.substring(0, 1).toUpperCase(),
                        style: PT.sectionTitle.copyWith(
                          color: list[i].recommended ? P.onHandled : P.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(list[i].label, style: PT.rowTitle),
                          Text(_providerBlurb(list[i]), style: PT.meta),
                        ],
                      ),
                    ),
                    if (list[i].recommended)
                      Text('Recommended',
                          style: PT.label.copyWith(color: P.accent))
                    else
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: P.inkFaint),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _endpointStep() {
    final p = _picked!;
    final needsKey = p.id != 'local' && p.id != 'lmstudio';
    final https = p.baseUrl.startsWith('https://');
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Base URL', style: PT.label),
          const SizedBox(height: 8),
          TextField(
            controller: TextEditingController(text: p.baseUrl),
            readOnly: true,
            style: PT.body.copyWith(fontSize: 14),
            decoration: const InputDecoration(
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            https ? '✓ Valid HTTPS endpoint' : '✓ Local endpoint',
            style: PT.meta.copyWith(color: P.ok),
          ),
          const SizedBox(height: 20),
          Text('Protocol / link type', style: PT.label),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _protocolChip('openai', 'OpenAI-compat')),
              const SizedBox(width: 10),
              Expanded(child: _protocolChip('anthropic', 'Anthropic')),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _protocolChip('gemini', 'Gemini')),
              const SizedBox(width: 10),
              Expanded(child: _protocolChip('custom', 'Custom path')),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: Text('API key', style: PT.label)),
              if (p.hasKey)
                Text('Key already saved', style: PT.meta.copyWith(color: P.ok)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _key,
                  obscureText: true,
                  style: PT.body.copyWith(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: needsKey
                        ? (p.keyEnv.isEmpty ? 'Paste your key' : p.keyEnv)
                        : 'No key needed',
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              TonalButton(
                label: 'Paste',
                onTap: () async {
                  final data = await Clipboard.getData('text/plain');
                  if (data?.text != null) {
                    setState(() => _key.text = data!.text!.trim());
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            p.id == 'nous'
                ? 'Nous Portal primarily uses OAuth. NOUS_API_KEY covers '
                    'the inference API / evaluation tier. Stored encrypted '
                    'on your Pantheon server, never in cloud.'
                : 'Stored encrypted on your Pantheon server, never in '
                    'cloud. We verify it against the provider before '
                    'saving anything.',
            style: PT.meta,
          ),
        ],
      ),
    );
  }

  Widget _protocolChip(String value, String label) {
    final active = _picked!.apiMode == value;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? P.accentSoft : P.surface,
        border: Border.all(color: active ? P.accent : P.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        label,
        style: PT.label.copyWith(color: active ? P.accent : P.ink),
      ),
    );
  }

  Widget _modelsStep() {
    final p = _picked!;
    final models = p.models
        .where((m) =>
            _modelQuery.isEmpty || m.id.toLowerCase().contains(_modelQuery))
        .toList();
    return ListView(
      shrinkWrap: true,
      children: [
        TextField(
          style: PT.body.copyWith(fontSize: 14),
          decoration: const InputDecoration(
            hintText: 'Search models',
            prefixIcon: Icon(Icons.search_rounded, size: 19),
            contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
          onChanged: (v) =>
              setState(() => _modelQuery = v.trim().toLowerCase()),
        ),
        const SizedBox(height: 16),
        if (models.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                p.models.isEmpty
                    ? 'No models listed for ${p.label} yet. Go back and '
                        'check the key, or add it as a custom provider.'
                    : 'Nothing matches "$_modelQuery".',
                style: PT.small,
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: P.border),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                for (var i = 0; i < models.length; i++) ...[
                  if (i > 0)
                    const Divider(height: 1, indent: 16, endIndent: 16),
                  InkWell(
                    onTap: () => setState(() => _selectedModel = models[i].id),
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(models[i].id, style: PT.rowTitle),
                                Text(
                                  [
                                    models[i].id,
                                    if (models[i].contextLimit != null)
                                      '${fmtTokens(models[i].contextLimit!)} context',
                                    if (models[i].reasoning) 'reasoning',
                                    if (models[i].vision) 'vision',
                                  ].join(', '),
                                  style: PT.meta,
                                ),
                              ],
                            ),
                          ),
                          if (i == 0 && _modelQuery.isEmpty)
                            Text('Recommended',
                                style: PT.label.copyWith(color: P.accent))
                          else if (_selectedModel == models[i].id)
                            Icon(Icons.check_rounded,
                                size: 20, color: P.accent),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 14),
        Text(
          'You can switch models per chat, per agent, or mid-run. '
          'This is only the starting point.',
          style: PT.meta,
        ),
      ],
    );
  }

  Widget _footer() {
    return Row(
      children: [
        if (_step > 1) ...[
          TonalButton(
            label: 'Back',
            onTap: _busy ? null : () => setState(() => _step -= 1),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: switch (_step) {
            1 => GradientButton(
                label: '+ Custom provider',
                onTap: () async {
                  final picked =
                      await showPSheet<({String provider, String model})>(
                    context,
                    _CustomProviderSheet(api: widget.api),
                  );
                  if (picked != null && mounted) {
                    Navigator.pop(context, picked);
                  }
                },
              ),
            2 => GradientButton(
                label: _busy ? 'Fetching models...' : 'Fetch models',
                onTap: _busy ? null : _fetchModels,
              ),
            _ => GradientButton(
                label: _selectedModel == null
                    ? 'Pick a model'
                    : 'Use $_selectedModel',
                onTap: _selectedModel == null
                    ? null
                    : () => Navigator.pop(context,
                        (provider: _picked!.id, model: _selectedModel!)),
              ),
          },
        ),
      ],
    );
  }

  Future<void> _fetchModels() async {
    final p = _picked!;
    final key = _key.text.trim();
    final needsKey = p.id != 'local' && p.id != 'lmstudio';
    if (needsKey && key.isEmpty && !p.hasKey) {
      toast(context, 'Paste an API key for ${p.label} first.');
      return;
    }
    setState(() => _busy = true);
    try {
      if (key.isNotEmpty) {
        await widget.api.authAddKey(p.id, key);
      }
      await _load();
      if (!mounted) return;
      setState(() {
        _step = 3;
        _selectedModel = _picked!.models.firstOrNull?.id;
      });
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
