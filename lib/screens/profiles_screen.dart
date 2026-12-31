import 'dart:io';

import 'package:flutter/material.dart';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/profile_picture.dart';
import '../widgets/states.dart';
import 'mobile_surfaces_screen.dart';
import 'models_screen.dart' show ModelsScreen, showModelPickerSheet;
import 'skills_screen.dart';

/// Agent profiles: the `[agents]` table of the runtime config.
///
/// Circular avatars (six bundled presets or a custom upload), profile
/// switching, and profile creation, all through `PUT /api/config`.
class ProfilesScreen extends StatefulWidget {
  final PantheonApi api;

  const ProfilesScreen({super.key, required this.api});

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  Future<(ConfigDoc, List<PantheonRun>, List<ScheduledJob>, List<RunProject>)>?
      _future;

  /// All | Working | Idle | Projects, as the design has it.
  String _filter = 'All';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = () async {
        final doc = await widget.api.getConfig();
        // Runs carry no agent attribution on the server, so working
        // state, current task, cost, and last active can only be
        // stated for the active agent. Jobs do name their agent.
        List<PantheonRun> runs = const [];
        List<ScheduledJob> jobs = const [];
        List<RunProject> projects = const [];
        try {
          runs = await widget.api.runs(limit: 50);
        } catch (_) {}
        try {
          jobs = await widget.api.scheduleJobs();
        } catch (_) {}
        try {
          projects = await widget.api.getProjects();
        } catch (_) {}
        return (doc, runs, jobs, projects);
      }();
    });
  }

  bool _isWorking(String name, String? active, List<PantheonRun> runs) =>
      name == active &&
      runs.any((r) =>
          r.status == 'running' ||
          r.status == 'awaiting_approval' ||
          r.status == 'awaiting_input');

  Future<void> _createAgent({_AgentTemplate? template}) async {
    final names = (await _future)?.$1.agents.keys.toSet() ?? {};
    if (!mounted) return;
    final created = await showPSheet<bool>(
      context,
      _CreateProfileSheet(api: widget.api, existing: names, template: template),
    );
    if (created == true && mounted) _load();
  }

  Future<void> _openTemplates() async {
    final template = await Navigator.of(context).push<_AgentTemplate>(
      MaterialPageRoute(builder: (_) => _TemplatesScreen(api: widget.api)),
    );
    if (template != null && mounted) _createAgent(template: template);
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
          title: const Text('Agents'),
          actions: [
            IconButton(
              icon: Icon(Icons.refresh_rounded,
                  color: P.inkSecondary, weight: 1.6),
              onPressed: _load,
            ),
          ],
        ),
        body: FutureBuilder<
            (
              ConfigDoc,
              List<PantheonRun>,
              List<ScheduledJob>,
              List<RunProject>
            )>(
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
            final (doc, runs, jobs, projects) = snap.data!;
            // Default always counts as an agent (see
            // ConfigDoc.agentsWithDefault); this list is never empty.
            final agents = doc.agentsWithDefault;
            final active = doc.effectiveActiveAgent;
            final allNames = agents.keys.toList()
              ..sort((a, b) {
                if (a == 'Default') return -1;
                if (b == 'Default') return 1;
                return a.compareTo(b);
              });
            final names = switch (_filter) {
              'Working' => [
                  for (final n in allNames)
                    if (_isWorking(n, active, runs)) n
                ],
              'Idle' => [
                  for (final n in allNames)
                    if (!_isWorking(n, active, runs)) n
                ],
              _ => allNames,
            };
            return RefreshIndicator(
              onRefresh: () async => _load(),
              color: P.accent,
              backgroundColor: P.surface,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 120),
                children: [
                  Text(
                    allNames.length == 1
                        ? 'One agent. Add more when you need them.'
                        : '${allNames.length} agents. Add more when you need them.',
                    style:
                        PT.body.copyWith(fontSize: 15, color: P.inkSecondary),
                  ),
                  if (_workingCount(allNames, active, runs) > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${_workingCount(allNames, active, runs)} working now',
                      style: PT.label.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: P.accent,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  _segmented(),
                  const SizedBox(height: 20),
                  if (_filter == 'Projects') ...[
                    if (projects.isEmpty)
                      PCard(
                        child: Text(
                          'No projects yet. Move a session into a project '
                          'and it shows up here.',
                          style: PT.small,
                        ),
                      )
                    else
                      PRowCard(rows: [
                        for (final project in projects)
                          PRow(
                            title: project.name,
                            subtitle:
                                '${project.runs.length} ${project.runs.length == 1 ? 'session' : 'sessions'}',
                            dotColor: P.accent,
                            trailing: Icon(Icons.chevron_right_rounded,
                                color: P.inkFaint, size: 22),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ProjectsScreen(api: widget.api),
                              ),
                            ),
                          ),
                      ]),
                  ] else ...[
                    Text('AGENTS', style: PT.overline),
                    const SizedBox(height: 10),
                    if (names.isEmpty)
                      PCard(
                        child: Text(
                          _filter == 'Working'
                              ? 'Nobody is working right now. Only the active '
                                  'agent can be tied to a running session; the '
                                  'server does not record which agent a run '
                                  'belongs to.'
                              : 'No idle agents.',
                          style: PT.small,
                        ),
                      )
                    else
                      for (final name in names) ...[
                        _profileCard(
                          name,
                          agents[name] ?? {},
                          active == name,
                          working: _isWorking(name, active, runs),
                          runs: runs,
                          jobs: jobs,
                        ),
                        const SizedBox(height: 12),
                      ],
                    const SizedBox(height: 2),
                    _specialistCard(),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// The one create entry point on the page: start blank, or copy a
  /// template. Dashed border, so it reads as an invitation, not an agent.
  Widget _specialistCard() {
    return CustomPaint(
      painter: _DashedBorderPainter(color: P.accent.withValues(alpha: 0.45)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
        child: Column(
          children: [
            Text('Want a specialist?', style: PT.cardTitle),
            const SizedBox(height: 6),
            Text(
              'Start blank, or copy a template and change what matters.',
              style: PT.small.copyWith(color: P.inkMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: GradientButton(
                    label: 'New agent',
                    onTap: () => _createAgent(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TonalButton(
                    label: 'Templates',
                    onTap: _openTemplates,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  int _workingCount(
          List<String> names, String? active, List<PantheonRun> runs) =>
      names.where((n) => _isWorking(n, active, runs)).length;

  /// Segmented filter, design 09: grey track, white selected segment.
  Widget _segmented() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: P.tonal,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (final f in const ['All', 'Working', 'Idle', 'Projects'])
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _filter = f),
                child: Container(
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _filter == f ? P.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: _filter == f
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    f,
                    maxLines: 1,
                    style: PT.label.copyWith(
                      fontSize: 14,
                      fontWeight:
                          _filter == f ? FontWeight.w600 : FontWeight.w500,
                      color: _filter == f ? P.ink : P.inkMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// One agent card: avatar well, name with a presence dot (green when
  /// this agent is the one running work, grey otherwise), what it is
  /// doing, chevron. The active agent's card carries the lavender fill.
  Widget _profileCard(String name, Map<String, dynamic> p, bool isActive,
      {required bool working,
      List<PantheonRun> runs = const [],
      List<ScheduledJob> jobs = const []}) {
    final display = p['display_name'] as String?;
    final inherits = p['inherits'] as String?;
    final model = p['model'] as String?;
    final role = p['role'] as String? ?? p['description'] as String?;
    final meta = [
      if (model != null) model,
      if (inherits != null) 'inherits $inherits',
    ].join(', ');
    return PCard(
      onTap: () => _detail(name, p, isActive),
      color: isActive ? P.accentSoft.withValues(alpha: 0.55) : null,
      borderColor: isActive ? P.accent.withValues(alpha: 0.35) : null,
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ProfilePicture(
            avatar: p['avatar'] as String?,
            name: display?.isNotEmpty == true ? display! : name,
            size: 52,
            active: isActive,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        display?.isNotEmpty == true ? display! : name,
                        style: PT.rowTitle.copyWith(
                            fontSize: 16, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isActive || working ? P.ok : P.inkFaint,
                      ),
                    ),
                  ],
                ),
                if (role != null && role.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(role,
                      style: PT.small.copyWith(color: P.inkMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
                ..._agentActivityLines(name, isActive, runs, jobs),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(meta,
                      style: PT.meta.copyWith(fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 22),
        ],
      ),
    );
  }

  /// Current task / cost / last active for the active agent (the only
  /// agent runs can be tied to), next scheduled job for any agent the
  /// job names. Nothing here is estimated.
  List<Widget> _agentActivityLines(String name, bool isActive,
      List<PantheonRun> runs, List<ScheduledJob> jobs) {
    final lines = <String>[];
    if (isActive && runs.isNotEmpty) {
      final live = runs.where((r) => r.status == 'running').toList();
      if (live.isNotEmpty) {
        lines.add(live.first.displayTitle);
      }
      final today = DateTime.now();
      final startOfDay =
          DateTime(today.year, today.month, today.day).millisecondsSinceEpoch;
      final costToday = runs
          .where((r) => r.createdMs >= startOfDay)
          .fold<double>(0, (a, r) => a + r.costUsd);
      final lastMs = runs
          .map((r) => r.updatedMs > 0 ? r.updatedMs : r.createdMs)
          .fold<int>(0, (a, b) => b > a ? b : a);
      lines.add('${money(costToday)} today · last active ${timeAgo(lastMs)}');
    }
    final mine = jobs.where((j) => j.agent == name && !j.paused).toList()
      ..sort((a, b) =>
          (a.nextFireMs ?? 1 << 62).compareTo(b.nextFireMs ?? 1 << 62));
    if (mine.isNotEmpty) {
      final j = mine.first;
      lines.add(j.nextFireMs == null
          ? 'Next job: ${j.task}'
          : 'Next job: ${j.task}, ${timeAgo(j.nextFireMs!, future: true)}');
    }
    if (lines.isEmpty) return const [];
    return [
      const SizedBox(height: 4),
      for (final line in lines)
        Text(line,
            style: PT.small.copyWith(fontSize: 14, color: P.inkSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
    ];
  }

  Future<void> _detail(
      String name, Map<String, dynamic> p, bool isActive) async {
    final changed = await showPSheet<bool>(
      context,
      _ProfileDetailSheet(
        api: widget.api,
        name: name,
        profile: p,
        active: isActive,
        onChanged: _load,
      ),
    );
    if (changed == true && mounted) _load();
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 4,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Shimmer(width: double.infinity, height: 76, radius: 16),
      ),
    );
  }
}

/// Detail sheet for one profile: avatar change, fields, and (when not
/// already active) the "set as active" switch.
class _ProfileDetailSheet extends StatefulWidget {
  final PantheonApi api;
  final String name;
  final Map<String, dynamic> profile;
  final bool active;

  /// Called after an in-sheet change (e.g. a new picture) so the list
  /// behind the sheet refreshes even if the sheet is dismissed by swipe.
  final VoidCallback onChanged;

  const _ProfileDetailSheet({
    required this.api,
    required this.name,
    required this.profile,
    required this.active,
    required this.onChanged,
  });

  @override
  State<_ProfileDetailSheet> createState() => _ProfileDetailSheetState();
}

class _ProfileDetailSheetState extends State<_ProfileDetailSheet> {
  late String? _avatar;
  late final TextEditingController _userFile;
  bool _busy = false;
  List<ScheduledJob> _jobs = const [];
  List<PantheonRun> _runs = const [];
  int? _skillsOn;
  String? _instructionsPreview;

  /// The synthesized Default profile (no [agents] table): the server
  /// rejects `agent = "Default"` as undeclared, so the sheet offers no
  /// mutation for it.
  bool get _isDefault => widget.profile['_default'] == true;

  @override
  void initState() {
    super.initState();
    _avatar = widget.profile['avatar'] as String?;
    _userFile = TextEditingController(
        text: widget.profile['user_file']?.toString() ?? '');
    _loadActivity();
  }

  Future<void> _loadActivity() async {
    try {
      final jobs = await widget.api.scheduleJobs();
      if (mounted) {
        setState(
            () => _jobs = jobs.where((j) => j.agent == widget.name).toList());
      }
    } catch (_) {}
    if (widget.active) {
      try {
        final runs = await widget.api.runs(limit: 5);
        if (mounted) setState(() => _runs = runs);
      } catch (_) {}
    }
    try {
      final skills = await widget.api.skills();
      if (mounted) {
        setState(() => _skillsOn = skills.where((s) => s.enabled).length);
      }
    } catch (_) {}
    try {
      final files = await widget.api.profileFiles(widget.name);
      final entry = files['agents'] as Map?;
      if (mounted) {
        setState(
            () => _instructionsPreview = entry?['content']?.toString() ?? '');
      }
    } catch (_) {}
  }

  /// Model row: declared profiles pick their own model; the built-in
  /// Default runs the runtime default, so it opens Models instead.
  Future<void> _pickModel() async {
    if (_isDefault) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ModelsScreen(api: widget.api)),
      );
      return;
    }
    final picked = await showModelPickerSheet(
      context,
      widget.api,
      title: 'Agent model',
      currentProvider: widget.profile['provider']?.toString() ?? '',
      currentModel: widget.profile['model']?.toString() ?? '',
    );
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.putConfig({
        'agents.${widget.name}.model': picked.model,
        'agents.${widget.name}.provider': picked.provider,
      });
      widget.onChanged();
      if (mounted) toast(context, 'Model set to ${picked.model}');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _detailRow(String title, String? sub, String? value,
      {VoidCallback? onTap, bool chevron = true}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: PT.rowTitle.copyWith(fontSize: 15)),
                  if (sub != null && sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(sub,
                        style: PT.small.copyWith(color: P.inkMuted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 10),
              Text(value,
                  style: PT.label.copyWith(fontSize: 14, color: P.accent)),
            ],
            if (chevron) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 20),
            ],
          ],
        ),
      ),
    );
  }

  /// There is no agent-pause endpoint on the server. What can be
  /// paused honestly is this agent's scheduled jobs.
  Future<void> _pauseJobs() async {
    final live = _jobs.where((j) => !j.paused).toList();
    if (live.isEmpty) return;
    setState(() => _busy = true);
    try {
      for (final j in live) {
        await widget.api.updateJob(j.id, {'paused': true});
      }
      widget.onChanged();
      if (mounted) {
        toast(context,
            'Paused ${live.length} scheduled ${live.length == 1 ? 'job' : 'jobs'} for ${widget.name}.');
      }
      await _loadActivity();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _userFile.dispose();
    super.dispose();
  }

  Future<void> _changePicture() async {
    final picked =
        await showPSheet<String>(context, _AvatarPicker(current: _avatar));
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.putConfig({'agents.${widget.name}.avatar': picked});
      setState(() => _avatar = picked);
      widget.onChanged();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveUserFile() async {
    setState(() => _busy = true);
    try {
      await widget.api.putConfig(
          {'agents.${widget.name}.user_file': _userFile.text.trim()});
      widget.onChanged();
      if (mounted) toast(context, 'User file saved');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setActive() async {
    setState(() => _busy = true);
    try {
      await widget.api.putConfig({'agent': widget.name});
      if (!mounted) return;
      toast(context, '${widget.name} is now the active profile');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        toastError(context, e);
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _deleteProfile() async {
    final name = widget.name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text("Delete '$name'?", style: PT.cardTitle),
        content: Text(
          "This removes the profile and its settings. This can't be undone.",
          style: PT.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: PT.label.copyWith(color: P.inkMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: PT.label.copyWith(color: P.err)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteProfile(name);
      widget.onChanged();
      if (!mounted) return;
      toast(context, "Profile '$name' deleted");
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        toastError(context, e);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Center(
              child: Column(
                children: [
                  ProfilePicture(
                      avatar: _avatar,
                      name: widget.name,
                      size: 84,
                      active: widget.active),
                  const SizedBox(height: 10),
                  Text(
                    p['display_name']?.toString() ?? widget.name,
                    style: PT.sectionTitle,
                  ),
                  if (!_isDefault) ...[
                    const SizedBox(height: 6),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _busy ? null : _changePicture,
                      child: Text('Change avatar',
                          style:
                              PT.label.copyWith(fontSize: 13, color: P.accent)),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 22),
            Text('PROFILE', style: PT.overline),
            const SizedBox(height: 10),
            PCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Column(
                children: [
                  _detailRow('Name', null,
                      p['display_name']?.toString() ?? widget.name,
                      chevron: false),
                  Divider(height: 1, color: P.divider),
                  _detailRow(
                    'Model',
                    p['provider']?.toString() ??
                        (_isDefault ? 'Runtime default' : null),
                    p['model']?.toString() ?? 'Default',
                    onTap: _busy ? null : _pickModel,
                  ),
                  Divider(height: 1, color: P.divider),
                  _detailRow(
                    'Instructions',
                    _instructionsPreview == null
                        ? null
                        : _instructionsPreview!.trim().isEmpty
                            ? 'Empty, tap to write'
                            : _instructionsPreview!.trim(),
                    null,
                    onTap: () async {
                      final saved = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => _PersonaFileEditor(
                            api: widget.api,
                            profileName: widget.name,
                            file: 'agents',
                            title: 'Instructions',
                          ),
                        ),
                      );
                      if (saved == true) {
                        widget.onChanged();
                        _loadActivity();
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Text('ACCESS', style: PT.overline),
            const SizedBox(height: 10),
            PCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Column(
                children: [
                  _detailRow(
                    'Skills',
                    _skillsOn == null ? null : '$_skillsOn on',
                    null,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => SkillsScreen(api: widget.api)),
                    ),
                  ),
                  Divider(height: 1, color: P.divider),
                  _detailRow(
                    'Approval mode',
                    'How much it may do alone.',
                    p['approval_mode']?.toString() ?? 'Runtime default',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => ModelsScreen(api: widget.api)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Text('User file', style: PT.meta),
            const SizedBox(height: 6),
            TextField(
              controller: _userFile,
              style: PT.body.copyWith(fontSize: 14),
              decoration: const InputDecoration(
                hintText: 'path to USER.md equivalent',
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
            const SizedBox(height: 8),
            TonalButton(
              label: _busy ? 'Working...' : 'Save user file',
              onTap: _busy ? null : _saveUserFile,
            ),
            const SizedBox(height: 16),
            Text('Setup', style: PT.meta),
            const SizedBox(height: 8),
            KvRow(
                'memory scope',
                p['memory_namespace']?.toString() ??
                    'agent:${widget.name} (default)',
                mono: true),
            KvRow('approvals', 'runtime default'),
            KvRow(
                'sandbox',
                p['sandbox']?.toString() ??
                    'not set on this profile, runtime default applies'),
            KvRow(
                'tools',
                p['tools'] is List
                    ? (p['tools'] as List).join(', ')
                    : p['tools']?.toString() ??
                        'not listed on this profile, runtime decides'),
            const SizedBox(height: 12),
            Text('Scheduled jobs', style: PT.meta),
            const SizedBox(height: 6),
            if (_jobs.isEmpty)
              Text('No scheduled jobs name this agent.', style: PT.small)
            else
              for (final j in _jobs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          j.task,
                          style: PT.small,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        j.paused
                            ? 'paused'
                            : j.nextFireMs == null
                                ? j.kind.display
                                : 'next ${timeAgo(j.nextFireMs!, future: true)}',
                        style: PT.meta,
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 12),
            Text('Recent sessions', style: PT.meta),
            const SizedBox(height: 6),
            if (!widget.active)
              Text(
                'Sessions are not recorded against an agent on the '
                'server, so recent sessions only show for the active '
                'agent.',
                style: PT.small,
              )
            else if (_runs.isEmpty)
              Text('No sessions yet.', style: PT.small)
            else
              for (final r in _runs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          r.displayTitle,
                          style: PT.small,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${r.status.replaceAll('_', ' ')} · ${money(r.costUsd)}',
                        style: PT.meta,
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 16),
            TonalButton(
              label: _jobs.any((j) => !j.paused)
                  ? 'Pause scheduled jobs'
                  : 'Pause agent',
              onTap: _busy || !_jobs.any((j) => !j.paused) ? null : _pauseJobs,
            ),
            const SizedBox(height: 6),
            Text(
              'The server has no agent pause. Pausing here pauses this '
              'agent\'s scheduled jobs; a running session keeps going '
              'until you stop it in the chat.',
              style: PT.meta.copyWith(color: P.inkFaint),
            ),
            const SizedBox(height: 16),
            Text('Persona files', style: PT.meta),
            const SizedBox(height: 4),
            Text(
              'Injected into the agent\'s prompt every turn. Edit with care.',
              style: PT.meta.copyWith(color: P.inkFaint, fontSize: 11),
            ),
            const SizedBox(height: 8),
            _PersonaFileCard(
              api: widget.api,
              profileName: widget.name,
              file: 'soul',
              title: 'SOUL',
              subtitle: 'Persona, who this agent is',
              onSaved: widget.onChanged,
            ),
            const SizedBox(height: 8),
            _PersonaFileCard(
              api: widget.api,
              profileName: widget.name,
              file: 'user',
              title: 'USER',
              subtitle: 'User context, who it serves',
              onSaved: widget.onChanged,
            ),
            const SizedBox(height: 8),
            _PersonaFileCard(
              api: widget.api,
              profileName: widget.name,
              file: 'agents',
              title: 'AGENTS',
              subtitle: 'Instructions, how it works',
              onSaved: widget.onChanged,
            ),
            const SizedBox(height: 12),
            if (!widget.active && !_isDefault) ...[
              GradientButton(
                label: _busy ? 'Working...' : 'Set as active',
                onTap: _busy ? null : _setActive,
              ),
              const SizedBox(height: 12),
              Text(
                'Applies to new sessions and runs. Turns already in '
                'flight keep their current profile.',
                style: PT.meta.copyWith(color: P.inkFaint),
              ),
            ],
            const SizedBox(height: 24),
            Divider(color: P.divider, height: 1),
            if (!_isDefault) ...[
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: widget.active || _busy ? null : _deleteProfile,
                  child: Text(
                    'Delete profile',
                    style: PT.label.copyWith(
                      color: widget.active || _busy ? P.inkFaint : P.err,
                    ),
                  ),
                ),
              ),
            ],
            if (widget.active)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  "Active profile can't be deleted, switch to another "
                  'profile first.',
                  style: PT.meta.copyWith(color: P.inkFaint),
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Avatar picker: the six bundled presets in a circular grid, plus a
/// custom-upload tile. Returns the `avatar` config value on pick.
class _AvatarPicker extends StatefulWidget {
  final String? current;

  const _AvatarPicker({required this.current});

  @override
  State<_AvatarPicker> createState() => _AvatarPickerState();
}

class _AvatarPickerState extends State<_AvatarPicker> {
  bool _picking = false;

  Future<void> _uploadCustom() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      // ImagePicker hands back a temp/cache path the OS can purge, so
      // copy the image into our own documents directory and persist
      // THAT path instead.
      final dir = await getApplicationDocumentsDirectory();
      final avatars = Directory('${dir.path}/profile-avatars');
      await avatars.create(recursive: true);
      final ext =
          file.name.contains('.') ? '.${file.name.split('.').last}' : '.jpg';
      final target = File(
          '${avatars.path}/avatar-${DateTime.now().millisecondsSinceEpoch}$ext');
      await File(file.path).copy(target.path);
      if (mounted) Navigator.pop(context, target.path);
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 12),
            Text('Choose a picture', style: PT.sectionTitle),
            const SizedBox(height: 4),
            Text('PROFILE PICTURE', style: PT.overline),
            const SizedBox(height: 16),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 16,
                crossAxisSpacing: 16,
              ),
              itemCount: 7,
              itemBuilder: (context, i) {
                if (i < 6) {
                  final value = 'preset:avatar-${i + 1}';
                  final selected = widget.current == value;
                  return GestureDetector(
                    onTap: () => Navigator.pop(context, value),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? P.accent : Colors.transparent,
                          width: 3,
                        ),
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/avatars/avatar-${i + 1}.jpg',
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  );
                }
                return GestureDetector(
                  onTap: _uploadCustom,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: P.tonal,
                      border: Border.all(color: P.borderStrong, width: 1),
                    ),
                    child: _picking
                        ? const Center(
                            child: SizedBox(
                                width: 24,
                                height: 24,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2)))
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.upload_rounded,
                                  color: P.inkSecondary, size: 26),
                              const SizedBox(height: 4),
                              Text('Upload',
                                  style:
                                      PT.meta.copyWith(color: P.inkSecondary)),
                            ],
                          ),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            Text(
              'Custom uploads are copied into the app\'s storage and kept '
              'as an absolute path on the profile.',
              style: PT.meta.copyWith(color: P.inkFaint),
            ),
          ],
        ),
      ),
    );
  }
}

/// Create-agent form. Writes the new `[agents.<name>]` table through
/// dotted-path `PUT /api/config` changes, then the persona/user/
/// instructions contents through the profile-files endpoint.
class _CreateProfileSheet extends StatefulWidget {
  final PantheonApi api;
  final Set<String> existing;

  /// Prefill from a template copy, when opened that way.
  final _AgentTemplate? template;

  const _CreateProfileSheet(
      {required this.api, required this.existing, this.template});

  @override
  State<_CreateProfileSheet> createState() => _CreateProfileSheetState();
}

class _CreateProfileSheetState extends State<_CreateProfileSheet> {
  final _name = TextEditingController();
  final _persona = TextEditingController();
  final _user = TextEditingController();
  final _instructions = TextEditingController();
  String? _provider;
  String? _model;
  String? _inherits;
  String? _avatar;
  bool _separateMemory = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final t = widget.template;
    if (t != null) {
      _name.text = t.name;
      _persona.text = t.persona;
      _instructions.text = t.instructions;
    }
    // Keep the avatar-preview initial in sync with the typed name.
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _persona.dispose();
    _user.dispose();
    _instructions.dispose();
    super.dispose();
  }

  /// The config id derived from the one Name field: lowercase slug.
  /// The entered name itself stays the display name.
  String get _slug => _name.text
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  Future<void> _pickAvatar() async {
    final picked =
        await showPSheet<String>(context, _AvatarPicker(current: _avatar));
    if (picked != null) setState(() => _avatar = picked);
  }

  /// Upload reads a text file into the field beside the button.
  Future<void> _uploadInto(TextEditingController c) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['md', 'markdown', 'txt'],
        withData: true,
      );
      final f = result?.files.singleOrNull;
      if (f == null || !mounted) return;
      if (f.bytes == null) {
        toast(context, 'Could not read that file. Try another.');
        return;
      }
      setState(() => c.text = utf8.decode(f.bytes!, allowMalformed: true));
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _save() async {
    final display = _name.text.trim();
    final name = _slug;
    if (display.isEmpty || name.isEmpty) {
      toast(context, 'Give the agent a name first');
      return;
    }
    if (widget.existing.contains(name)) {
      toast(context, 'An agent named "$display" already exists');
      return;
    }
    setState(() => _saving = true);
    try {
      final prefix = 'agents.$name';
      final changes = <String, dynamic>{
        // Always send display_name so the table is created even when
        // every other field is left blank.
        '$prefix.display_name': display,
        // Separate memory is the namespace choice in plain words: on
        // keeps the server default (agent:<name>, never inherited),
        // off points at the shared anonymous namespace, the root MEMORY.md
        // the unprofiled session also reads (pantheon-memory file_for).
        if (!_separateMemory) '$prefix.memory_namespace': 'anonymous',
      };
      void put(String key, String? value) {
        final v = value?.trim() ?? '';
        if (v.isNotEmpty) changes['$prefix.$key'] = v;
      }

      put('inherits', _inherits);
      put('model', _model);
      put('provider', _provider);
      if (_avatar != null) changes['$prefix.avatar'] = _avatar;
      await widget.api.putConfig(changes);
      // Persona contents land through the same profile-files endpoint
      // the detail editor uses; empty fields write nothing.
      Future<void> writeFile(String file, TextEditingController c) async {
        if (c.text.trim().isNotEmpty) {
          await widget.api.saveProfileFile(name, file, c.text);
        }
      }

      await writeFile('soul', _persona);
      await writeFile('user', _user);
      await writeFile('agents', _instructions);
      if (!mounted) return;
      toast(context, 'Agent "$display" created');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        toastError(context, e);
        setState(() => _saving = false);
      }
    }
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text,
            style: PT.label.copyWith(fontSize: 13, color: P.inkSecondary)),
      );

  Widget _textArea(String title, TextEditingController c, String hint) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style:
                        PT.label.copyWith(fontSize: 13, color: P.inkSecondary)),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _uploadInto(c),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.upload_rounded,
                        size: 16, color: P.accent, weight: 1.8),
                    const SizedBox(width: 5),
                    Text('Upload',
                        style:
                            PT.label.copyWith(fontSize: 13, color: P.accent)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          TextField(
            controller: c,
            style: PT.body.copyWith(fontSize: 15),
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(hintText: hint),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inheritsOptions = <String>['', ...widget.existing.toList()..sort()];
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            20, 8, 20, 24 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 12),
            Text('New agent', style: PT.sectionTitle),
            const SizedBox(height: 18),
            Row(
              children: [
                GestureDetector(
                  onTap: _pickAvatar,
                  child: ProfilePicture(
                      avatar: _avatar, name: _name.text, size: 64),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _pickAvatar,
                        child: Text(
                          _avatar == null ? 'Add avatar' : 'Change avatar',
                          style:
                              PT.label.copyWith(fontSize: 14, color: P.accent),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text('Optional. A letter works too.',
                          style: PT.meta.copyWith(color: P.inkFaint)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _label('Name'),
            TextField(
              controller: _name,
              style: PT.body.copyWith(fontSize: 15),
              decoration: const InputDecoration(hintText: 'Agent name'),
            ),
            const SizedBox(height: 16),
            _label('Inherits'),
            DropdownButtonFormField<String>(
              initialValue: _inherits,
              items: inheritsOptions
                  .map((o) => DropdownMenuItem(
                      value: o.isEmpty ? null : o,
                      child: Text(o.isEmpty ? 'None' : o)))
                  .toList(),
              onChanged: (v) => setState(() => _inherits = v),
              style: PT.body.copyWith(fontSize: 14),
              dropdownColor: P.surface,
              decoration: const InputDecoration(
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
            const SizedBox(height: 16),
            _label('Model'),
            InkWell(
              onTap: () async {
                final picked = await showModelPickerSheet(
                  context,
                  widget.api,
                  title: 'Agent model',
                  currentProvider: _provider ?? '',
                  currentModel: _model ?? '',
                );
                if (picked != null && mounted) {
                  setState(() {
                    _provider = picked.provider;
                    _model = picked.model;
                  });
                }
              },
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                decoration: BoxDecoration(
                  color: P.tonal,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _model == null ? 'Default model' : _model!,
                        style: PT.body.copyWith(
                            fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      _model == null ? 'Pick' : (_provider ?? ''),
                      style: PT.label.copyWith(fontSize: 13, color: P.accent),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            _textArea('Persona', _persona, 'Who is this agent?'),
            _textArea('User', _user, 'Who is it helping?'),
            _textArea(
                'Instructions', _instructions, 'How should this agent behave?'),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Separate memory',
                          style: PT.rowTitle.copyWith(fontSize: 15)),
                      const SizedBox(height: 2),
                      Text(
                        'Its own memory, not shared with other agents.',
                        style: PT.small.copyWith(color: P.inkMuted),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _separateMemory,
                  activeTrackColor: P.accentFill,
                  onChanged: (v) => setState(() => _separateMemory = v),
                ),
              ],
            ),
            const SizedBox(height: 20),
            GradientButton(
              label: _saving ? 'Creating...' : 'Create agent',
              onTap: _saving ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}

/// One persona-file card (SOUL / USER / AGENTS) in the profile detail
/// sheet: 2-line content preview + chevron, tap to open the full editor.
class _PersonaFileCard extends StatefulWidget {
  final PantheonApi api;
  final String profileName;
  final String file;
  final String title;
  final String subtitle;
  final VoidCallback onSaved;

  const _PersonaFileCard({
    required this.api,
    required this.profileName,
    required this.file,
    required this.title,
    required this.subtitle,
    required this.onSaved,
  });

  @override
  State<_PersonaFileCard> createState() => _PersonaFileCardState();
}

class _PersonaFileCardState extends State<_PersonaFileCard> {
  String? _preview;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final files = await widget.api.profileFiles(widget.profileName);
      final entry = files[widget.file] as Map?;
      final content = entry?['content']?.toString() ?? '';
      if (mounted) {
        setState(() {
          _preview = content;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _PersonaFileEditor(
          api: widget.api,
          profileName: widget.profileName,
          file: widget.file,
          title: widget.title,
        ),
      ),
    );
    if (saved == true) {
      widget.onSaved();
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return PCard(
      onTap: _open,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.title, style: PT.rowTitle),
                const SizedBox(height: 2),
                Text(widget.subtitle,
                    style: PT.meta.copyWith(color: P.inkFaint, fontSize: 11)),
                const SizedBox(height: 6),
                Text(
                  _failed
                      ? 'Could not load'
                      : preview == null
                          ? 'Loading...'
                          : preview.isEmpty
                              ? 'Empty, tap to write'
                              : preview.split('\n').take(2).join('\n'),
                  style: PT.monoSm.copyWith(
                    fontSize: 11,
                    color:
                        preview?.isEmpty != false ? P.inkFaint : P.inkSecondary,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right_rounded, color: P.inkFaint, weight: 1.6),
        ],
      ),
    );
  }
}

/// Full-screen monospace editor for one persona file, with Save/Discard.
class _PersonaFileEditor extends StatefulWidget {
  final PantheonApi api;
  final String profileName;
  final String file;
  final String title;

  const _PersonaFileEditor({
    required this.api,
    required this.profileName,
    required this.file,
    required this.title,
  });

  @override
  State<_PersonaFileEditor> createState() => _PersonaFileEditorState();
}

class _PersonaFileEditorState extends State<_PersonaFileEditor> {
  late final TextEditingController _controller;
  String _original = '';
  bool _loading = true;
  bool _saving = false;
  String? _path;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final files = await widget.api.profileFiles(widget.profileName);
      final entry = files[widget.file] as Map?;
      final content = entry?['content']?.toString() ?? '';
      if (!mounted) return;
      setState(() {
        _original = content;
        _controller.text = content;
        _path = entry?['path']?.toString();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      toastError(context, e);
    }
  }

  bool get _dirty => _controller.text != _original;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.api
          .saveProfileFile(widget.profileName, widget.file, _controller.text);
      if (!mounted) return;
      toast(context, '${widget.title} saved');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        toastError(context, e);
        setState(() => _saving = false);
      }
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('Discard changes?', style: PT.sectionTitle),
        content: Text(
          'You have unsaved changes to ${widget.title}.',
          style: PT.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Keep editing', style: TextStyle(color: P.accent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child:
                Text('Discard', style: TextStyle(color: Colors.red.shade300)),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          Navigator.pop(context, false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            TextButton(
              onPressed: _saving || _loading || !_dirty ? null : _save,
              child: Text(
                _saving ? 'Saving...' : 'Save',
                style: TextStyle(
                  color: _dirty && !_saving ? P.accent : P.inkFaint,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_path != null) ...[
                      Text(
                        _path!,
                        style:
                            PT.monoSm.copyWith(fontSize: 10, color: P.inkFaint),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                    ],
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        style: PT.monoSm.copyWith(fontSize: 13, height: 1.6),
                        decoration: const InputDecoration(
                          hintText: 'Write the file contents...',
                          contentPadding: EdgeInsets.all(14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Dashed rounded border for the specialist invitation card. Flutter
/// has no dashed BoxBorder, so it is painted.
class _DashedBorderPainter extends CustomPainter {
  final Color color;

  const _DashedBorderPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Offset.zero & size, const Radius.circular(P.cardRadius)));
    const dash = 6.0;
    const gap = 5.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(metric.extractPath(distance, distance + dash), paint);
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color;
}

/// A starter agent: name and one-line description for the list, plus
/// the persona/instructions the new-agent form is prefilled with.
/// These four are bundled in the app; there is no template endpoint.
class _AgentTemplate {
  final String name;
  final String description;
  final Color color;
  final String persona;
  final String instructions;

  const _AgentTemplate({
    required this.name,
    required this.description,
    required this.color,
    required this.persona,
    required this.instructions,
  });
}

const _agentTemplates = [
  _AgentTemplate(
    name: 'Researcher',
    description: 'Digs sources, cites claims, flags weak evidence.',
    color: Color(0xFF7223FF),
    persona: 'A careful researcher. Curious, sceptical, and allergic to '
        'unsourced claims.',
    instructions: 'Check primary sources before repeating a claim. Cite '
        'where each fact came from, and say plainly when the evidence is '
        'thin or the sources disagree.',
  ),
  _AgentTemplate(
    name: 'Coder',
    description:
        'Reads the repo first. Smallest correct change, tests before done.',
    color: Color(0xFF0E7490),
    persona: 'A senior engineer who reads the codebase before touching it.',
    instructions: 'Match the existing patterns in the repo. Make the '
        'smallest correct change, run the tests, and report what you '
        'actually verified.',
  ),
  _AgentTemplate(
    name: 'Writer',
    description: 'Drafts in your voice. No AI tells, no filler.',
    color: Color(0xFFBE185D),
    persona: 'A sharp editor with a plain, human voice.',
    instructions: 'Write short and concrete. Cut filler, stock phrases '
        'and sales language. Keep the writer\'s own words where they '
        'already work.',
  ),
  _AgentTemplate(
    name: 'Ops',
    description: 'Watches jobs, logs and costs. Reports, does not improvise.',
    color: Color(0xFFB45309),
    persona: 'A steady operator. Calm, exact, and honest about bad news.',
    instructions: 'Report status with numbers: what ran, what failed, '
        'what it cost. Flag problems early and do not improvise fixes '
        'beyond what was asked.',
  ),
];

/// Templates list: copy one into the new-agent form, then change what
/// matters. The list comes from the server (`GET /api/agent-templates`);
/// an older dashboard that 404s the route falls back to the bundled four.
class _TemplatesScreen extends StatefulWidget {
  final PantheonApi api;

  const _TemplatesScreen({required this.api});

  @override
  State<_TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends State<_TemplatesScreen> {
  Future<List<_AgentTemplate>>? _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<_AgentTemplate>> _load() async {
    try {
      final rows = await widget.api.agentTemplates();
      final mapped = rows
          .map((t) => _AgentTemplate(
                name: t.displayName.isEmpty ? t.id : t.displayName,
                description: t.description,
                color: _templateColor(t.id),
                persona: t.persona,
                instructions: t.instructions,
              ))
          .toList();
      return mapped.isEmpty ? _agentTemplates : mapped;
    } catch (_) {
      return _agentTemplates;
    }
  }

  Color _templateColor(String id) =>
      _agentTemplates
          .where((t) => t.name.toLowerCase() == id.toLowerCase())
          .map((t) => t.color)
          .firstOrNull ??
      const Color(0xFF7223FF);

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
          title: const Text('Templates'),
        ),
        body: FutureBuilder<List<_AgentTemplate>>(
          future: _future,
          builder: (context, snap) {
            final templates = snap.data ?? _agentTemplates;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
              children: [
                Text(
                  'Copy one, then change what matters.',
                  style: PT.body.copyWith(fontSize: 15, color: P.inkSecondary),
                ),
                const SizedBox(height: 20),
                PCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                  child: Column(
                    children: [
                      for (var i = 0; i < templates.length; i++) ...[
                        InkWell(
                          onTap: () => Navigator.of(context).pop(templates[i]),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: templates[i]
                                        .color
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    templates[i].name[0],
                                    style: TextStyle(
                                      fontFamily: PT.displayFamily,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: templates[i].color,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(templates[i].name,
                                          style: PT.rowTitle),
                                      const SizedBox(height: 2),
                                      Text(templates[i].description,
                                          style: PT.small
                                              .copyWith(color: P.inkMuted)),
                                    ],
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded,
                                    color: P.inkFaint, size: 22),
                              ],
                            ),
                          ),
                        ),
                        if (i < templates.length - 1)
                          Divider(height: 1, color: P.divider),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
