import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  /// First-run setup: add a provider first, then pick the default
  /// model in the model picker. Two separate steps, no terminal.
  Future<void> _setupDefault() async {
    if (_busy.contains('model')) return;
    final provider = await showAddProviderFlow(context, widget.api);
    if (provider == null || !mounted) return;
    final picked = await showModelPickerSheet(
      context,
      widget.api,
      title: 'Pick a default model',
      currentProvider: provider,
    );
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
    return Container(
      decoration: BoxDecoration(gradient: P.wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: const Text('Models'),
          actions: [
            IconButton(
              icon: Icon(Icons.refresh_rounded,
                  color: P.inkSecondary, weight: 1.6),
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
                padding: const EdgeInsets.fromLTRB(
                    P.pagePadding, 4, P.pagePadding, 24),
                children: [
                  const Overline('Default'),
                  if (!slots.any((s) => s.section == 'model'))
                    PCard(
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
                    )
                  else
                    _slotsCard(
                        slots.where((s) => s.section == 'model').toList(),
                        snap.data!),
                  const Overline('Auxiliary'),
                  if (slots.any((s) => s.section != 'model'))
                    _slotsCard(
                        slots.where((s) => s.section != 'model').toList(),
                        snap.data!)
                  else
                    PCard(
                      child: Text(
                        'Auxiliary slots inherit the default provider when left blank.',
                        style: PT.small.copyWith(color: P.inkMuted),
                      ),
                    ),
                  const Overline('Safety and order'),
                  _navCard(snap.data!),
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
      ),
    );
  }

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

  /// Fallbacks and approval mode are their own pages (designs 63
  /// and 64), not cards embedded in this list. The rows carry the
  /// current state so the list still reads at a glance.
  Widget _navCard(ConfigDoc doc) {
    final fallbacks = _serverFallbacks(doc);
    final mode = doc.values['permission_mode']?.toString() ?? 'ask';
    final modeLabel = switch (mode) {
      'smart' => 'Smart',
      'allow_all' => 'Full access',
      _ => 'Ask first',
    };
    Widget row(String title, String subtitle, String value, Widget page) {
      return InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => page))
            .then((_) {
          if (mounted) _load();
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: PT.rowTitle.copyWith(
                            fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: PT.small.copyWith(color: P.inkMuted)),
                  ],
                ),
              ),
              Text(value,
                  style: PT.label.copyWith(
                      fontSize: 15,
                      color: mode == 'allow_all' && title == 'Approval mode'
                          ? P.err
                          : P.accent)),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: P.inkMuted),
            ],
          ),
        ),
      );
    }

    return PCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          row(
            'Model fallbacks',
            fallbacks.isEmpty
                ? 'No fallback order set'
                : 'Tried in order when a model is down',
            fallbacks.isEmpty ? 'None' : '${fallbacks.length} set',
            _FallbacksScreen(api: widget.api),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _hairline(),
          ),
          row(
            'Approval mode',
            'How much agents may do alone',
            modeLabel,
            _ApprovalModeScreen(api: widget.api),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------- provider keys --

  /// Key pools from `GET /api/auth`: masked previews, add/remove keys,
  /// rotation. Keys are saved on the server, never shown back.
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
        return Column(
          children: [
            PCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pools.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child:
                          Text('No provider keys saved yet.', style: PT.small),
                    ),
                  for (var p = 0; p < pools.length; p++) ...[
                    if (p > 0) _hairline(),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(pools[p].provider, style: PT.rowTitle),
                                const SizedBox(height: 2),
                                Text(
                                  pools[p].count == 1
                                      ? 'Key 1 · saved'
                                      : '${pools[p].count} keys · saved',
                                  style: PT.small.copyWith(color: P.inkMuted),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: P.ok.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text('Active',
                                style: PT.label
                                    .copyWith(fontSize: 11, color: P.ok)),
                          ),
                          IconButton(
                            icon: Icon(Icons.add_rounded,
                                size: 20, color: P.accent),
                            tooltip: 'Add a key for ${pools[p].provider}',
                            onPressed: () => _addKey(pools[p].provider),
                          ),
                        ],
                      ),
                    ),
                    for (var i = 0; i < pools[p].previews.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Expanded(
                                child: Text('Key ${i + 1} · saved',
                                    style: PT.monoSm)),
                            GestureDetector(
                              onTap: () => _removeKey(pools[p], i),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: P.err.withValues(alpha: 0.09),
                                ),
                                child: Icon(Icons.delete_outline_rounded,
                                    size: 17, color: P.err),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  _hairline(),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Key rotation', style: PT.rowTitle),
                              const SizedBox(height: 2),
                              Text('How stacked keys are picked.',
                                  style: PT.small.copyWith(color: P.inkMuted)),
                            ],
                          ),
                        ),
                        DropdownButton<String>(
                          style:
                              PT.label.copyWith(fontSize: 14, color: P.accent),
                          iconEnabledColor: P.accent,
                          value: const ['fill_first', 'round_robin', 'random']
                                  .contains(rotation)
                              ? rotation
                              : 'fill_first',
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                                value: 'fill_first', child: Text('Fill first')),
                            DropdownMenuItem(
                                value: 'round_robin',
                                child: Text('Round robin')),
                            DropdownMenuItem(
                                value: 'random', child: Text('Random')),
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
                  ),
                ],
              ),
            ),
            const SizedBox(height: 11),
            GestureDetector(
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
              child: Container(
                height: 50,
                decoration: BoxDecoration(
                  color: P.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_rounded, size: 17, color: P.accent),
                    const SizedBox(width: 8),
                    Text('Add a key for a provider',
                        style:
                            PT.label.copyWith(fontSize: 14.5, color: P.accent)),
                  ],
                ),
              ),
            ),
          ],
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
        padding: const EdgeInsets.symmetric(vertical: 10),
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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
          _hairline(),
          stepperRow('swarm.max_depth', 'Max depth',
              'How deep subagents may nest.', intVal('max_depth', 2), 1, 5),
          _hairline(),
          stepperRow('swarm.max_concurrent', 'Max concurrent',
              'How many run at once.', intVal('max_concurrent', 4), 1, 16),
          _hairline(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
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
                  activeTrackColor: P.accentFill,
                  onChanged: spawnBusy ? null : (v) => _saveSwarm(spawnKey, v),
                ),
              ],
            ),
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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

  /// One card per section: slot rows divided by hairlines, never a
  /// card per slot.
  Widget _slotsCard(List<ModelSlot> slots, ConfigDoc doc) {
    final auxiliary = slots.any((s) => s.section != 'model');
    return PCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Column(
        children: [
          for (var i = 0; i < slots.length; i++) ...[
            if (i > 0) _hairline(),
            _slotRow(slots[i], doc),
          ],
          if (auxiliary) ...[
            _hairline(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Auxiliary slots inherit the default provider when left blank.',
                  style: PT.meta.copyWith(color: P.inkFaint),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _hairline() => Divider(
        height: 1,
        thickness: 1,
        color: P.accentSoft.withValues(alpha: 0.7),
      );

  /// Provider mark well. No logo assets ship with the app, so the
  /// provider's initial stands in until they do.
  Widget _providerWell(String? provider, String? model) {
    final source = (provider ?? model ?? '?').trim();
    final letter = source.isEmpty ? '?' : source[0].toUpperCase();
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.tileRadius),
        border: Border.all(color: P.border),
      ),
      alignment: Alignment.center,
      child:
          Text(letter, style: PT.label.copyWith(fontSize: 16, color: P.accent)),
    );
  }

  Widget _slotRow(ModelSlot s, ConfigDoc doc) {
    final busy = _busy.contains(s.section);
    // The compression row carries its own slider: the edit sheet opens
    // from the header row only, so slider taps/drags never trigger it.
    final isCompression = s.section == 'compression';
    final isDefault = s.section == 'model';
    final header = Row(
      children: [
        _providerWell(s.provider, s.model),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isDefault ? (s.model ?? s.title) : s.title,
                  style: PT.rowTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(
                isDefault
                    ? [
                        s.provider,
                        if (s.apiKeyEnv != null) 'key · ${s.apiKeyEnv}'
                      ]
                        .whereType<String>()
                        .join(' · ')
                        .ifEmpty('inherits default')
                    : [
                        if (s.provider != null) s.provider!,
                        if (s.model != null) s.model!,
                      ].join(' · ').ifEmpty('inherits default'),
                style: PT.small.copyWith(color: P.inkMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (!isDefault && s.apiKeyEnv != null) ...[
                const SizedBox(height: 2),
                Text('key · ${s.apiKeyEnv}',
                    style: PT.faint.copyWith(fontSize: 10)),
              ],
            ],
          ),
        ),
        if (busy)
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
                strokeWidth: 2.5, color: P.accentFill),
          )
        else
          Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 20),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: busy ? null : () => _edit(s),
              borderRadius: BorderRadius.circular(P.r12),
              splashColor: P.accentSoft,
              highlightColor: P.accentSoft,
              child: header,
            ),
          ),
          if (isCompression) _compressionControl(doc),
        ],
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
      padding: const EdgeInsets.fromLTRB(P.pagePadding, 12, P.pagePadding, 24),
      itemCount: 5,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child:
            Shimmer(width: double.infinity, height: 72, radius: P.cardRadius),
      ),
    );
  }
}

/// Model fallbacks (design 63): its own page, ordered list with
/// Move up / Move down / Remove as text actions, Add a fallback,
/// and Save pinned at the bottom, off until something changed.
class _FallbacksScreen extends StatefulWidget {
  final PantheonApi api;
  const _FallbacksScreen({required this.api});

  @override
  State<_FallbacksScreen> createState() => _FallbacksScreenState();
}

class _FallbacksScreenState extends State<_FallbacksScreen> {
  Future<ConfigDoc>? _future;
  List<Map<String, dynamic>>? _draft;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _future = widget.api.getConfig();
  }

  List<Map<String, dynamic>> _server(ConfigDoc doc) {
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

  bool _dirty(ConfigDoc doc) {
    final draft = _draft;
    if (draft == null) return false;
    final server = _server(doc);
    if (draft.length != server.length) return true;
    for (var i = 0; i < draft.length; i++) {
      if (draft[i]['provider'] != server[i]['provider'] ||
          draft[i]['model'] != server[i]['model']) {
        return true;
      }
    }
    return false;
  }

  Future<void> _save(List<Map<String, dynamic>> list) async {
    setState(() => _saving = true);
    try {
      await widget.api.putConfig({
        'model.fallbacks': [
          for (final f in list)
            {
              'provider': f['provider'],
              'model': f['model'],
              if (f['key_env'] != null) 'key_env': f['key_env'],
            },
        ],
      });
      if (!mounted) return;
      toast(context, 'Fallbacks saved.');
      setState(() {
        _draft = null;
        _future = widget.api.getConfig();
      });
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
      ),
      body: FutureBuilder<ConfigDoc>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(child: CircularProgressIndicator(color: P.accent));
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load config',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: () => setState(() => _future = widget.api.getConfig()),
            );
          }
          final doc = snap.data!;
          final list = _draft ?? _server(doc);
          final dirty = _dirty(doc);
          final agent = doc.activeAgent;
          void mutate(void Function(List<Map<String, dynamic>>) fn) {
            setState(() {
              final draft = List<Map<String, dynamic>>.from(
                  (_draft ?? _server(doc))
                      .map((e) => Map<String, dynamic>.from(e)));
              fn(draft);
              _draft = draft;
            });
          }

          Widget action(String label, Color color, VoidCallback? onTap) {
            return InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Text(label,
                    style: PT.label.copyWith(fontSize: 15, color: color)),
              ),
            );
          }

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  children: [
                    Text('Model fallbacks',
                        style: PT.sectionTitle.copyWith(fontSize: 24)),
                    const SizedBox(height: 2),
                    Text(
                      agent == null
                          ? 'In order tried'
                          : '$agent, in order tried',
                      style: PT.small.copyWith(color: P.inkMuted),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'If a model is down or rate limited, '
                      '${agent ?? 'Pantheon'} moves to the next one '
                      'and says so in the chat.',
                      style: PT.body.copyWith(color: P.inkMuted),
                    ),
                    const SizedBox(height: 20),
                    if (list.isEmpty)
                      PCard(
                        padding: const EdgeInsets.all(18),
                        child: Text('No fallbacks configured yet.',
                            style: PT.small),
                      )
                    else
                      PCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            for (var i = 0; i < list.length; i++) ...[
                              if (i > 0)
                                const Divider(
                                    height: 1, indent: 18, endIndent: 18),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 15),
                                child: Row(
                                  children: [
                                    Text('${i + 1}',
                                        style: PT.sectionTitle.copyWith(
                                            fontSize: 20, color: P.accent)),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                              list[i]['model']?.toString() ??
                                                  '',
                                              style: PT.rowTitle.copyWith(
                                                  fontSize: 17,
                                                  fontWeight: FontWeight.w700),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis),
                                          const SizedBox(height: 2),
                                          Text(
                                              list[i]['provider']?.toString() ??
                                                  '',
                                              style: PT.small
                                                  .copyWith(color: P.inkMuted)),
                                        ],
                                      ),
                                    ),
                                    if (i > 0)
                                      action('Move up', P.inkSecondary, () {
                                        mutate((d) {
                                          final item = d.removeAt(i);
                                          d.insert(i - 1, item);
                                        });
                                      }),
                                    if (i == 0 && list.length > 1)
                                      action('Move down', P.inkSecondary, () {
                                        mutate((d) {
                                          final item = d.removeAt(i);
                                          d.insert(i + 1, item);
                                        });
                                      }),
                                    if (i > 0)
                                      action('Remove', P.err,
                                          () => mutate((d) => d.removeAt(i))),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),
                    TonalButton(
                      label: 'Add a fallback',
                      onTap: _saving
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
                    if (!dirty) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Save is off because nothing changed yet. '
                        'Reorder or add a model and it turns on.',
                        style: PT.small.copyWith(color: P.inkMuted),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: GradientButton(
                  label: _saving ? 'Saving...' : 'Save fallbacks',
                  onTap: (!dirty || _saving) ? null : () => _save(list),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Approval mode (design 64): its own page. Ask first is the
/// default, Full access is the pink card and never the default.
class _ApprovalModeScreen extends StatefulWidget {
  final PantheonApi api;
  const _ApprovalModeScreen({required this.api});

  @override
  State<_ApprovalModeScreen> createState() => _ApprovalModeScreenState();
}

class _ApprovalModeScreenState extends State<_ApprovalModeScreen> {
  Future<ConfigDoc>? _future;
  String? _draft;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = widget.api.getConfig();
  }

  Future<void> _set(String value, String label) async {
    if (value == 'allow_all') {
      final ok = await confirmAction(
        context,
        title: 'Full access?',
        body: 'Agents will act without asking, including shell '
            'commands, sends, and spend. Approval parks go away until '
            'you change this back.',
        confirmLabel: 'Use full access',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _busy = true;
      _draft = value;
    });
    try {
      await widget.api.putConfig({'permission_mode': value});
      if (mounted) {
        toast(context, 'Approval mode: $label.');
        setState(() => _future = widget.api.getConfig());
      }
    } catch (e) {
      if (mounted) {
        setState(() => _draft = null);
        toastError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: FutureBuilder<ConfigDoc>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(child: CircularProgressIndicator(color: P.accent));
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load config',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: () => setState(() => _future = widget.api.getConfig()),
            );
          }
          final current = _draft ??
              snap.data!.values['permission_mode']?.toString() ??
              'ask';
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            children: [
              Text('Approval mode',
                  style: PT.sectionTitle.copyWith(fontSize: 24)),
              const SizedBox(height: 2),
              Text('How much agents may do alone',
                  style: PT.small.copyWith(color: P.inkMuted)),
              const SizedBox(height: 24),
              for (final (value, label, desc) in modes) ...[
                InkWell(
                  onTap: (_busy || value == current)
                      ? null
                      : () => _set(value, label),
                  borderRadius: BorderRadius.circular(P.r16),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: value == 'allow_all'
                          ? P.err.withValues(alpha: 0.06)
                          : P.surface,
                      borderRadius: BorderRadius.circular(P.r16),
                      border: Border.all(
                        color: value == current
                            ? P.accent
                            : value == 'allow_all'
                                ? P.err.withValues(alpha: 0.25)
                                : P.border,
                        width: value == current ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(label,
                                  style: PT.rowTitle.copyWith(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: value == 'allow_all'
                                          ? P.err
                                          : P.ink)),
                            ),
                            if (value == current)
                              Text('Current',
                                  style: PT.label
                                      .copyWith(fontSize: 15, color: P.accent)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(desc,
                            style: PT.body.copyWith(
                                color: value == 'allow_all'
                                    ? P.err.withValues(alpha: 0.85)
                                    : P.inkMuted,
                                height: 1.5)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              const SizedBox(height: 6),
              Text(
                'Per agent overrides live on each agent page. Basic '
                'operations never ask in any mode.',
                style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
              ),
            ],
          );
        },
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
/// appear as provider rows in the Add a provider flow. Adding a
/// provider and picking a model are separate steps. Returns the picked pair, or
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
  bool _manual = false;
  String _query = '';
  String _filter = 'all'; // all | favourites | provider id
  int _limit = 50;
  Set<String> _favourites = {};

  @override
  void initState() {
    super.initState();
    _manualProvider.text = widget.currentProvider;
    _manualModel.text = widget.currentModel;
    _load();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _favourites =
            (prefs.getStringList('models.favourites') ?? []).toSet());
      }
    });
  }

  Future<void> _toggleFavourite(String pair) async {
    setState(() {
      if (!_favourites.remove(pair)) _favourites.add(pair);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        'models.favourites', _favourites.toList()..sort());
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
                  IconButton(
                    icon: Icon(Icons.close_rounded,
                        color: P.inkSecondary, size: 22),
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Search models',
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                ),
                onChanged: (v) => setState(() {
                  _query = v.trim().toLowerCase();
                  _limit = 50;
                }),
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
                        final provider =
                            await showAddProviderFlow(context, widget.api);
                        if (provider != null && mounted) _load();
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

  /// Flat model list (design 47): provider filter tabs, favourites
  /// starred and pinned first, Current in purple on the running
  /// model. Only providers with a saved key expose models, plus the
  /// current selection (see [pickerModelsFor]).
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
        final withModels = [
          for (final provider in providers)
            if (pickerModelsFor(provider,
                    currentProvider: widget.currentProvider,
                    currentModel: widget.currentModel)
                .isNotEmpty)
              provider,
        ];
        var rows = <(CatalogProvider, CatalogModel)>[
          for (final provider in withModels)
            for (final model in pickerModelsFor(provider,
                currentProvider: widget.currentProvider,
                currentModel: widget.currentModel))
              (provider, model),
        ];
        if (_filter == 'favourites') {
          rows = rows
              .where((r) => _favourites.contains('${r.$1.id}/${r.$2.id}'))
              .toList();
        } else if (_filter != 'all') {
          rows = rows.where((r) => r.$1.id == _filter).toList();
        }
        if (_query.isNotEmpty) {
          rows = rows
              .where((r) =>
                  r.$2.id.toLowerCase().contains(_query) ||
                  r.$1.label.toLowerCase().contains(_query) ||
                  r.$1.id.toLowerCase().contains(_query))
              .toList();
        }
        // Favourites first, then the current model, catalog order
        // otherwise (stable sort via index).
        final indexed = rows.indexed.toList()
          ..sort((a, b) {
            int rank((CatalogProvider, CatalogModel) r) {
              if (_favourites.contains('${r.$1.id}/${r.$2.id}')) return 0;
              if (r.$1.id == widget.currentProvider &&
                  r.$2.id == widget.currentModel) {
                return 1;
              }
              return 2;
            }

            final byRank = rank(a.$2).compareTo(rank(b.$2));
            return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
          });
        rows = [for (final e in indexed) e.$2];
        final shown = rows.take(_limit).toList();

        Widget tab(String id, String label) {
          final selected = _filter == id;
          return InkWell(
            onTap: () => setState(() {
              _filter = id;
              _limit = 50;
            }),
            child: Padding(
              padding: const EdgeInsets.only(right: 22, top: 4, bottom: 4),
              child: Text(label,
                  style: PT.label.copyWith(
                      fontSize: 15, color: selected ? P.accent : P.inkMuted)),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  tab('all', 'All'),
                  if (_favourites.isNotEmpty) tab('favourites', 'Favourites'),
                  for (final provider in withModels)
                    tab(provider.id, provider.label),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        _filter == 'favourites'
                            ? 'No favourites yet. Star a model to pin it here.'
                            : _query.isEmpty
                                ? 'No provider is set up yet. Add one '
                                    'below, then pick a model here.'
                                : 'Nothing matches "$_query".',
                        style: PT.small,
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (var i = 0; i < shown.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _modelRow(shown[i].$1, shown[i].$2),
                        ],
                        if (rows.length > shown.length)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: InkWell(
                              onTap: () => setState(() => _limit += 50),
                              child: Text(
                                'Show ${rows.length - shown.length} more models',
                                style: PT.label.copyWith(color: P.accent),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        Text(
                          'Switching applies from the next message. '
                          'The conversation and its context carry over.',
                          style: PT.small.copyWith(color: P.inkMuted),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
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
    final pair = '${provider.id}/${model.id}';
    final selected = provider.id == widget.currentProvider &&
        model.id == widget.currentModel;
    final marked = widget.markedPairs.contains(pair);
    final favourite = _favourites.contains(pair);
    final subtitle = [
      provider.label,
      if (model.contextLimit != null)
        '${fmtTokens(model.contextLimit!)} context',
      if (model.reasoning) 'reasoning',
      if (model.vision) 'vision',
      if (model.video) 'video',
      if (provider.recommended) 'recommended',
    ].join(', ');
    return InkWell(
      onTap: marked ? null : () => _pick(provider.id, model.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(model.id,
                      style: PT.rowTitle
                          .copyWith(fontSize: 17, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: PT.small.copyWith(color: P.inkMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (marked) ...[
              _tag('Added', P.accent),
              const SizedBox(width: 8),
            ] else if (selected) ...[
              Text('Current',
                  style: PT.label.copyWith(fontSize: 15, color: P.accent)),
              const SizedBox(width: 8),
            ],
            IconButton(
              icon: Icon(
                favourite ? Icons.star_rounded : Icons.star_border_rounded,
                size: 22,
                color: favourite ? P.accent : P.inkFaint,
              ),
              tooltip: favourite ? 'Remove favourite' : 'Favourite',
              visualDensity: VisualDensity.compact,
              onPressed: () => _toggleFavourite(pair),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom provider: id, base URL, wire protocol, optional key, saved
/// to `[custom_providers.<id>]` in config (key via `/api/auth/add`).
/// Adding a provider only adds the provider; model selection lives
/// in the model picker. The endpoint's model list is registered
/// silently on save so the picker can show it later.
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
  String _protocol = 'openai';
  bool _saving = false;

  @override
  void dispose() {
    _id.dispose();
    _label.dispose();
    _baseUrl.dispose();
    _key.dispose();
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

  Future<void> _save() async {
    if (!_idOk) {
      toast(context, 'Provider id: lowercase letters, numbers, - and _.');
      return;
    }
    if (!_urlOk) {
      toast(context, 'Enter a valid http(s) base URL.');
      return;
    }
    setState(() => _saving = true);
    try {
      final id = _providerId;
      // Best effort: register the endpoint's models so the model
      // picker can list them later. No selection happens here, and
      // a failed probe never blocks adding the provider.
      var models = const <CatalogModel>[];
      try {
        models = await widget.api.fetchCustomModels(
          baseUrl: _baseUrl.text.trim(),
          protocol: _protocol,
          apiKey: _key.text.trim(),
        );
      } catch (_) {}
      await widget.api.putConfig({
        'custom_providers.$id.base_url': _baseUrl.text.trim(),
        'custom_providers.$id.api_mode':
            _protocol == 'anthropic' ? 'anthropic' : 'openai',
        if (_label.text.trim().isNotEmpty)
          'custom_providers.$id.label': _label.text.trim(),
        if (models.isNotEmpty)
          'custom_providers.$id.models': [
            for (final m in models)
              {
                'id': m.id,
                if (m.contextLimit != null) 'context_limit': m.contextLimit,
              },
          ],
      });
      if (_key.text.trim().isNotEmpty) {
        await widget.api.authAddKey(id, _key.text.trim());
      }
      if (mounted) Navigator.pop(context, id);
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
              const SizedBox(height: 16),
              Text('Protocol / link type', style: PT.label),
              const SizedBox(height: 10),
              SegmentedPill<String>(
                options: const [
                  ('openai', 'OpenAI-compat'),
                  ('anthropic', 'Anthropic'),
                  ('gemini', 'Gemini'),
                  ('custom', 'Custom path'),
                ],
                value: _protocol,
                onChanged: (v) => setState(() => _protocol = v),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _key,
                obscureText: true,
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                    labelText: 'API key (optional)',
                    hintText: 'Sent to your server and this endpoint only'),
              ),
              const SizedBox(height: 16),
              GradientButton(
                label: _saving ? 'Saving...' : 'Save provider',
                onTap: _saving ? null : _save,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Add-a-provider flow: two steps, Provider then Endpoint. Adding a
/// provider only adds the provider (and its key); picking a model
/// is a separate step in the model picker. Provider list is
/// Pantheon's own catalog from `GET /api/models`; Popular pins Nous
/// Portal first, then the other shortlist providers it carries.
/// Returns the added provider id, or null on cancel.
Future<String?> showAddProviderFlow(
  BuildContext context,
  PantheonApi api,
) {
  return showPSheet<String>(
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
                      _step == 1 ? 'Add a provider' : 'Endpoint and key',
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
                _step == 1
                    ? 'Step 1 of 2, pick who runs your models'
                    : 'Step 2 of 2, endpoint and authentication',
                style: PT.meta,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final (n, label) in [
                    (1, '1. Provider'),
                    (2, '2. Endpoint'),
                  ]) ...[
                    Expanded(child: _stepChip(n, label)),
                    if (n < 2) const SizedBox(width: 8),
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
    return _step == 1 ? _providerStep() : _endpointStep();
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
              onTap: () async {
                final provider = list[i];
                if (provider.id == 'openai' || provider.id == 'nous') {
                  final method = await _methodSheet(provider);
                  if (method != 'api_key' || !mounted) return;
                }
                setState(() {
                  _picked = provider;
                  _step = 2;
                });
              },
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

  /// Provider method sheet (design 52): choose how to connect
  /// before the endpoint step. Sign-in runs on the server host
  /// (`pantheon oauth login`), the phone never attempts the dance;
  /// API key continues to the endpoint step here. The legacy Codex
  /// device code stays listed, greyed, for older setups.
  Future<String?> _methodSheet(CatalogProvider provider) {
    var showSignInNote = false;
    final signInLabel = provider.id == 'openai'
        ? 'Sign in with ChatGPT'
        : 'Sign in with ${provider.label}';
    final signInSub = provider.id == 'openai'
        ? 'Uses your existing plan, browser sign-in'
        : 'Uses your existing account, browser sign-in';
    return showPSheet<String>(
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
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Choose how to connect ${provider.label}',
                        style: PT.sectionTitle.copyWith(fontSize: 21),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded,
                          size: 22, color: P.inkSecondary),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _methodRow(
                  signInLabel,
                  signInSub,
                  trailing: Icon(Icons.chevron_right_rounded,
                      size: 20, color: P.inkMuted),
                  onTap: () => setSheet(() => showSignInNote = true),
                ),
                if (showSignInNote) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Sign-in runs on your server host with '
                    '`pantheon oauth login`. This phone never sees '
                    'the credential. Once it is connected there, '
                    'the provider shows up here. Or use an API key '
                    'below.',
                    style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
                  ),
                ],
                const Divider(height: 25),
                _methodRow(
                  'API key',
                  'Pay per token, key stored on your server',
                  trailing: Icon(Icons.chevron_right_rounded,
                      size: 20, color: P.inkMuted),
                  onTap: () => Navigator.pop(ctx, 'api_key'),
                ),
                if (provider.id == 'openai') ...[
                  const Divider(height: 25),
                  _methodRow(
                    'Codex device code',
                    'Legacy, kept for older setups',
                    muted: true,
                    trailing: Text('Legacy',
                        style: PT.label.copyWith(color: P.inkMuted)),
                    onTap: null,
                  ),
                ],
                const SizedBox(height: 20),
                Text(
                  'Whichever you pick, the credential is sent to your '
                  'Pantheon server and saved there, not on this phone.',
                  style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _methodRow(
    String title,
    String subtitle, {
    required Widget trailing,
    required VoidCallback? onTap,
    bool muted = false,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: PT.rowTitle.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: muted ? P.inkMuted : P.ink)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: PT.small.copyWith(color: P.inkMuted)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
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
          SegmentedPill<String>(
            options: const [
              ('openai', 'OpenAI-compat'),
              ('anthropic', 'Anthropic'),
              ('gemini', 'Gemini'),
              ('custom', 'Custom path'),
            ],
            value: p.apiMode,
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
          child: _step == 1
              ? GradientButton(
                  label: '+ Custom provider',
                  onTap: () async {
                    final provider = await showPSheet<String>(
                      context,
                      _CustomProviderSheet(api: widget.api),
                    );
                    if (provider != null && mounted) {
                      Navigator.pop(context, provider);
                    }
                  },
                )
              : GradientButton(
                  label: _busy ? 'Saving...' : 'Save provider',
                  onTap: _busy ? null : _saveProvider,
                ),
        ),
      ],
    );
  }

  Future<void> _saveProvider() async {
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
      if (mounted) Navigator.pop(context, p.id);
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
