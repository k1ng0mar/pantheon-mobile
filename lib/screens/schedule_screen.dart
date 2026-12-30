import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Tasks: scheduled jobs (CRUD + trigger) and templates, wired to
/// `/api/schedule/*`.
class ScheduleScreen extends StatefulWidget {
  final PantheonApi api;

  const ScheduleScreen({super.key, required this.api});

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  Future<List<ScheduledJob>>? _jobsFuture;
  Future<List<ScheduleTemplate>>? _templatesFuture;
  int _tab = 0; // 0 = jobs, 1 = templates
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    ProfileScope.instance.load();
    ProfileScope.instance.scope.addListener(_onScope);
    _loadJobs();
    _loadTemplates();
  }

  void _onScope() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ProfileScope.instance.scope.removeListener(_onScope);
    super.dispose();
  }

  void _loadJobs() {
    setState(() {
      _jobsFuture = widget.api.scheduleJobs();
    });
  }

  void _loadTemplates() {
    setState(() {
      _templatesFuture = widget.api.scheduleTemplates();
    });
  }

  Future<void> _togglePaused(ScheduledJob j) async {
    setState(() => _busy.add(j.id));
    try {
      await widget.api.updateJob(j.id, {'paused': !j.paused});
      if (mounted) {
        toast(context, j.paused ? 'Job resumed.' : 'Job paused.');
        _loadJobs();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(j.id));
    }
  }

  Future<void> _trigger(ScheduledJob j) async {
    final ok = await confirmAction(
      context,
      title: 'Run this job now?',
      body: '"${_short(j.task)}" will fire immediately.',
      confirmLabel: 'Run now',
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.triggerJob(j.id);
      if (mounted) toast(context, 'Job triggered.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _deleteJob(ScheduledJob j) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this job?',
      body: '"${_short(j.task)}" will be removed permanently.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteJob(j.id);
      if (mounted) {
        toast(context, 'Job deleted.');
        _loadJobs();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _deleteTemplate(ScheduleTemplate t) async {
    final ok = await confirmAction(
      context,
      title: 'Delete template?',
      body: '"${t.name}" will be removed permanently.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteTemplate(t.name);
      if (mounted) {
        toast(context, 'Template deleted.');
        _loadTemplates();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  static String _short(String s) =>
      s.length > 60 ? '${s.substring(0, 60)}...' : s;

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
          title: const Text('Tasks'),
          actions: [
            IconButton(
              icon: Icon(Icons.refresh_rounded,
                  color: P.inkSecondary, weight: 1.6),
              onPressed: () {
                _loadJobs();
                _loadTemplates();
              },
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () =>
              _tab == 0 ? _createJobSheet() : _createTemplateSheet(),
          backgroundColor: P.accentFill,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_rounded, weight: 2),
          label: Text(_tab == 0 ? 'New job' : 'New template',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Row(
                children: [
                  Expanded(child: _tabPill('Jobs', 0)),
                  const SizedBox(width: 9),
                  Expanded(child: _tabPill('Templates', 1)),
                ],
              ),
            ),
            if (_tab == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Schedules run in the dashboard server\'s local timezone.',
                    style: PT.small.copyWith(color: P.inkMuted),
                  ),
                ),
              ),
            Expanded(
              child: _tab == 0 ? _jobsList() : _templatesList(),
            ),
          ],
        ),
      ),
    );
  }

  /// Jobs/Templates tab pill: solid purple when active, lavender when not.
  Widget _tabPill(String label, int tab) {
    final selected = _tab == tab;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _tab = tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected ? P.accentFill : P.accentSoft,
        ),
        child: Text(label,
            style: PT.label.copyWith(
                fontSize: 14.5,
                color: selected ? Colors.white : P.inkSecondary)),
      ),
    );
  }

  /// Lavender schedule chip shared by job and template cards.
  Widget _scheduleChip(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: P.accentSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label,
          style: PT.label.copyWith(fontSize: 12.5, color: P.accent),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
    );
  }

  /// Quiet purple text action for card footers.
  Widget _quietAction(String label, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Text(label,
            style: PT.label.copyWith(fontSize: 13.5, color: P.accent)),
      ),
    );
  }

  /// Red trash circle replacing the Delete outline buttons.
  Widget _trashButton(VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: P.err.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.delete_outline_rounded, size: 17, color: P.err),
      ),
    );
  }

  Widget _cardFooter(List<Widget> children) {
    return Column(
      children: [
        const SizedBox(height: 10),
        Divider(height: 1, color: P.divider),
        Row(children: children),
      ],
    );
  }

  // ------------------------------------------------------------- jobs ---

  Widget _jobsList() {
    return FutureBuilder<List<ScheduledJob>>(
      future: _jobsFuture,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return _skeleton(96);
        }
        if (snap.hasError) {
          return EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Couldn\'t load jobs',
            body: snap.error.toString(),
            ctaLabel: 'Retry',
            onCta: _loadJobs,
          );
        }
        final jobs = snap.data!
            .where((j) => ProfileScope.instance.includes(j.agent))
            .toList();
        if (jobs.isEmpty) {
          return const EmptyState(
            icon: Icons.schedule_outlined,
            title: 'No scheduled jobs',
            body: 'Create one with the button below.',
          );
        }
        return RefreshIndicator(
          onRefresh: () async => _loadJobs(),
          color: P.accent,
          backgroundColor: P.surface,
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 150),
            itemCount: jobs.length,
            itemBuilder: (context, i) =>
                StaggerItem(index: i, child: _jobCard(jobs[i])),
          ),
        );
      },
    );
  }

  Widget _jobCard(ScheduledJob j) {
    final busy = _busy.contains(j.id);
    final sub = [
      if (j.paused)
        'Paused'
      else if (j.nextFireMs != null)
        'Next run ${timeAgo(j.nextFireMs!, future: true)}',
      if (j.lastRunMs != null) 'last run ${timeAgo(j.lastRunMs!)}',
      if (j.agent != null) 'agent · ${j.agent}',
      if (j.model != null) '${j.model}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(j.task,
                          style: PT.rowTitle.copyWith(fontSize: 15.5),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(sub,
                            style: PT.small.copyWith(color: P.inkMuted),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (busy)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: P.accent),
                  )
                else
                  Switch(
                    value: !j.paused,
                    activeTrackColor: P.accentFill,
                    onChanged: (_) => _togglePaused(j),
                  ),
              ],
            ),
            _cardFooter([
              Flexible(child: _scheduleChip(_jobScheduleLabel(j))),
              const SizedBox(width: 12),
              _quietAction('Run now', () => _trigger(j)),
              const SizedBox(width: 10),
              _quietAction('Edit', () => _editJob(j)),
              const Spacer(),
              _trashButton(() => _deleteJob(j)),
            ]),
          ],
        ),
      ),
    );
  }

  /// Schedule chip text: plain words where the shape is known
  /// ("Daily at 7:00am", "Every 6h"), the raw trigger otherwise.
  String _jobScheduleLabel(ScheduledJob j) {
    if (j.kind.type == 'cron' && j.kind.expr != null) {
      final human = _humanSchedule('cron', j.kind.expr!);
      if (!human.startsWith('Scheduled')) return human;
    }
    final display = j.kind.display;
    return display.isEmpty
        ? display
        : display[0].toUpperCase() + display.substring(1);
  }

  Future<void> _createJobSheet() => _jobSheet();

  /// Edit an existing job, reusing the creation form. Only every/cron/
  /// once schedules are editable here, other kinds keep their trigger
  /// via the pause toggle alone.
  void _editJob(ScheduledJob j) {
    const editable = {'every', 'cron', 'oneshot'};
    if (!editable.contains(j.kind.type)) {
      toast(context, 'Only every / cron / once schedules can be edited here.');
      return;
    }
    _jobSheet(edit: j);
  }

  /// Open the job creation form prefilled from a template (client-side
  /// prefill only, the backend has no template-instantiate endpoint).
  void _useTemplate(ScheduleTemplate t) {
    setState(() => _tab = 0);
    _jobSheet(template: t);
  }

  /// Format an every_ms duration back into the schedule field's input
  /// syntax (e.g. 3600000 → "1h").
  static String _fmtDurationInput(int ms) {
    final s = ms ~/ 1000;
    if (s % 86400 == 0) return '${s ~/ 86400}d';
    if (s % 3600 == 0) return '${s ~/ 3600}h';
    if (s % 60 == 0) return '${s ~/ 60}m';
    return '${s}s';
  }

  /// Job create/edit sheet. [edit] prefills the form from the existing
  /// job and saves via `updateJob`; [template] prefills the schedule
  /// from a template. Otherwise a blank creation form.
  Future<void> _jobSheet(
      {ScheduledJob? edit, ScheduleTemplate? template}) async {
    final taskCtrl =
        TextEditingController(text: edit?.task ?? template?.description ?? '');
    final everyCtrl = TextEditingController(text: '1h');
    final cronCtrl = TextEditingController();
    final whenCtrl = TextEditingController();
    NaturalWhen? natural;
    final agentCtrl = TextEditingController(text: edit?.agent ?? '');
    final modelCtrl = TextEditingController(text: edit?.model ?? '');
    String kind = 'every';
    DateTime? onceAt;
    if (edit != null) {
      switch (edit.kind.type) {
        case 'every':
          kind = 'every';
          everyCtrl.text = edit.kind.everyMs != null
              ? _fmtDurationInput(edit.kind.everyMs!)
              : '1h';
        case 'cron':
          kind = 'cron';
          cronCtrl.text = edit.kind.expr ?? '';
        case 'oneshot':
          kind = 'once';
          if (edit.kind.atMs != null) {
            onceAt = DateTime.fromMillisecondsSinceEpoch(edit.kind.atMs!);
          }
      }
    } else if (template != null) {
      kind = template.scheduleType == 'cron' ? 'cron' : 'every';
      final detail = template.scheduleDetail;
      if (kind == 'cron') {
        cronCtrl.text = detail;
      } else {
        everyCtrl.text = detail.isNotEmpty ? detail : '1h';
      }
    }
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
                  _sheetTitle(
                      ctx,
                      edit != null
                          ? 'Edit scheduled job'
                          : template != null
                              ? 'New job from template'
                              : 'New scheduled job'),
                  const SizedBox(height: 18),
                  _sheetLabel('Task'),
                  TextField(
                    controller: taskCtrl,
                    minLines: 2,
                    maxLines: 4,
                    style: PT.body,
                    decoration: _sheetField('What should the agent do?'),
                  ),
                  const SizedBox(height: 16),
                  _sheetLabel('When, in your words'),
                  TextField(
                    controller: whenCtrl,
                    style: PT.body,
                    decoration: _sheetField('e.g. every Friday at 5pm'),
                    onChanged: (v) {
                      final parsed = parseNaturalWhen(v);
                      setSheet(() {
                        natural = parsed;
                        if (parsed != null) {
                          kind = parsed.kind;
                          if (parsed.cron != null) {
                            cronCtrl.text = parsed.cron!;
                          }
                          if (parsed.every != null) {
                            everyCtrl.text = parsed.every!;
                          }
                          if (parsed.atMs != null) {
                            onceAt = DateTime.fromMillisecondsSinceEpoch(
                                parsed.atMs!);
                          }
                        }
                      });
                    },
                  ),
                  if (whenCtrl.text.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      natural == null
                          ? 'Could not read that yet. Try "every day at '
                              '06:30", "weekdays at 9am", or "in 2 hours", '
                              'or set the schedule below.'
                          : _nextRunsPreview(natural!),
                      style: PT.meta,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Ask before sending', style: PT.rowTitle),
                            const SizedBox(height: 2),
                            Text(
                              'Not supported by the server yet. The job '
                              'runs and delivers without a hold, so this '
                              'stays off rather than pretending.',
                              style: PT.meta.copyWith(color: P.inkFaint),
                            ),
                          ],
                        ),
                      ),
                      const Switch(value: false, onChanged: null),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _sheetLabel('Schedule'),
                  Row(
                    children: [
                      _kindChip(
                          setSheet, 'every', 'Every', kind, (v) => kind = v),
                      const SizedBox(width: 8),
                      _kindChip(setSheet, 'cron', 'cron', kind, (v) => kind = v,
                          mono: true),
                      const SizedBox(width: 8),
                      _kindChip(
                          setSheet, 'once', 'Once', kind, (v) => kind = v),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (kind == 'every') ...[
                    _sheetLabel('Interval'),
                    TextField(
                      controller: everyCtrl,
                      style: PT.mono.copyWith(color: P.ink, fontSize: 14),
                      decoration: _sheetField('1h', suffix: '30m · 2h · 1d'),
                    ),
                  ],
                  if (kind == 'cron') ...[
                    _sheetLabel('Cron expression'),
                    TextField(
                      controller: cronCtrl,
                      style: PT.mono.copyWith(color: P.ink, fontSize: 14),
                      decoration:
                          _sheetField('0 9 * * *', helper: 'Server time'),
                    ),
                  ],
                  if (kind == 'once')
                    TonalButton(
                      label: onceAt == null
                          ? 'Pick date & time'
                          : '${onceAt!.year}-${onceAt!.month.toString().padLeft(2, '0')}-${onceAt!.day.toString().padLeft(2, '0')} '
                              '${onceAt!.hour.toString().padLeft(2, '0')}:${onceAt!.minute.toString().padLeft(2, '0')}',
                      onTap: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate:
                              DateTime.now().add(const Duration(hours: 1)),
                          firstDate: DateTime.now(),
                          lastDate:
                              DateTime.now().add(const Duration(days: 365)),
                        );
                        if (d == null || !ctx.mounted) return;
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: TimeOfDay.now(),
                        );
                        if (t == null) return;
                        setSheet(() => onceAt =
                            DateTime(d.year, d.month, d.day, t.hour, t.minute));
                      },
                    ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _sheetLabel('Agent', optional: true),
                            TextField(
                              controller: agentCtrl,
                              style: PT.body,
                              decoration: _sheetField('Default agent'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _sheetLabel('Model', optional: true),
                            TextField(
                              controller: modelCtrl,
                              style: PT.body,
                              decoration: _sheetField('Default model'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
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
                          label: edit != null ? 'Save' : 'Create',
                          onTap: () async {
                            final task = taskCtrl.text.trim();
                            if (task.isEmpty) {
                              toast(ctx, 'Describe the task first.');
                              return;
                            }
                            final body = <String, dynamic>{
                              'task': task,
                            };
                            if (kind == 'every') {
                              body['every'] = everyCtrl.text.trim();
                            } else if (kind == 'cron') {
                              body['cron'] = cronCtrl.text.trim();
                            } else {
                              if (onceAt == null) {
                                toast(ctx, 'Pick a date & time first.');
                                return;
                              }
                              body['at_ms'] = onceAt!.millisecondsSinceEpoch;
                            }
                            if (agentCtrl.text.trim().isNotEmpty) {
                              body['agent'] = agentCtrl.text.trim();
                            }
                            if (modelCtrl.text.trim().isNotEmpty) {
                              body['model'] = modelCtrl.text.trim();
                            }
                            try {
                              if (edit != null) {
                                await widget.api.updateJob(edit.id, body);
                              } else {
                                await widget.api.createJob(body);
                              }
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
        toast(context, edit != null ? 'Job updated.' : 'Job created.');
        _loadJobs();
      }
    } finally {
      taskCtrl.dispose();
      whenCtrl.dispose();
      everyCtrl.dispose();
      cronCtrl.dispose();
      agentCtrl.dispose();
      modelCtrl.dispose();
    }
  }

  String _nextRunsPreview(NaturalWhen n) {
    String fmt(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (n.cron != null) {
      final runs = nextCronRuns(n.cron!);
      return '${n.label} · ${n.cron} · next runs: '
          '${runs.map(fmt).join(', ')} (server time)';
    }
    if (n.atMs != null) {
      return '${n.label} · runs ${fmt(DateTime.fromMillisecondsSinceEpoch(n.atMs!))}';
    }
    return '${n.label} · first run one interval after you save it';
  }

  /// Sheet title with a close X on the right.
  Widget _sheetTitle(BuildContext ctx, String title) {
    return Row(
      children: [
        Expanded(child: Text(title, style: PT.sectionTitle)),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.pop(ctx, false),
          child: Icon(Icons.close_rounded, color: P.inkFaint, size: 20),
        ),
      ],
    );
  }

  /// Label above a sheet field; [optional] renders quieter beside it.
  Widget _sheetLabel(String text, {bool optional = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Text(text,
              style: PT.label.copyWith(fontSize: 12.5, color: P.inkSecondary)),
          if (optional)
            Text('  optional',
                style: PT.small.copyWith(fontSize: 12.5, color: P.inkFaint)),
        ],
      ),
    );
  }

  /// Lavender sheet field, purple border on focus.
  InputDecoration _sheetField(String hint, {String? helper, String? suffix}) {
    final radius = BorderRadius.circular(18);
    return InputDecoration(
      hintText: hint,
      helperText: helper,
      suffixText: suffix,
      filled: true,
      fillColor: P.isDark ? P.tonal : P.accentSoft.withValues(alpha: 0.45),
      border:
          OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: P.accent, width: 1.5)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 17),
    );
  }

  /// Schedule kind pill: selected solid purple with a check,
  /// unselected lavender. Cron keeps its mono label.
  Widget _kindChip(StateSetter setSheet, String value, String label,
      String current, ValueChanged<String> onSelect,
      {bool mono = false}) {
    final selected = value == current;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setSheet(() => onSelect(value)),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected ? P.accentFill : P.accentSoft,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                const Icon(Icons.check_rounded, size: 15, color: Colors.white),
                const SizedBox(width: 6),
              ],
              Text(label,
                  style: (mono ? PT.mono : PT.label).copyWith(
                      fontSize: mono ? 13 : 14.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : P.inkSecondary)),
            ],
          ),
        ),
      ),
    );
  }

  /// '0 7 * * *' -> 'Daily at 7:00am'; weekly/monthly basics,
  /// anything else falls back to a plain schedule label.
  String _humanSchedule(String type, String detail) {
    if (type == 'every') return 'Every $detail';
    if (type != 'cron') return detail.isEmpty ? type : detail;
    final f = detail.trim().split(RegExp(r'\s+'));
    if (f.length != 5) return 'Scheduled';
    final minute = int.tryParse(f[0]);
    final hour = int.tryParse(f[1]);
    if (minute == null || hour == null) {
      if (f[0] == '0' && f[1].startsWith('*/')) {
        return 'Every ${f[1].substring(2)} hours';
      }
      return 'Scheduled';
    }
    final h12 = hour % 12 == 0 ? 12 : hour % 12;
    final ampm = hour < 12 ? 'am' : 'pm';
    final time = '$h12:${minute.toString().padLeft(2, '0')}$ampm';
    const days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    if (f[2] == '*' && f[3] == '*' && f[4] == '*') return 'Daily at $time';
    if (f[2] == '*' && f[3] == '*') {
      final d = int.tryParse(f[4]);
      if (d != null && d >= 0 && d <= 7) {
        return '${days[d % 7]}s at $time';
      }
    }
    if (f[3] == '*' && f[4] == '*') return 'Monthly on day ${f[2]} at $time';
    return 'Scheduled at $time';
  }

  String _readableName(String slug) {
    final words = slug.replaceAll(RegExp(r'[-_]+'), ' ').trim();
    if (words.isEmpty) return slug;
    return words[0].toUpperCase() + words.substring(1);
  }

  // -------------------------------------------------------- templates ---

  Widget _templatesList() {
    return FutureBuilder<List<ScheduleTemplate>>(
      future: _templatesFuture,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return _skeleton(80);
        }
        if (snap.hasError) {
          return EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Couldn\'t load templates',
            body: snap.error.toString(),
            ctaLabel: 'Retry',
            onCta: _loadTemplates,
          );
        }
        final templates = snap.data!;
        if (templates.isEmpty) {
          return const EmptyState(
            icon: Icons.description_outlined,
            title: 'No templates',
            body: 'Templates turn prompts into reusable scheduled jobs.',
          );
        }
        return RefreshIndicator(
          onRefresh: () async => _loadTemplates(),
          color: P.accent,
          backgroundColor: P.surface,
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 150),
            itemCount: templates.length,
            itemBuilder: (context, i) =>
                StaggerItem(index: i, child: _templateCard(templates[i])),
          ),
        );
      },
    );
  }

  Widget _templateCard(ScheduleTemplate t) {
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
                  child: Text(_readableName(t.name),
                      style: PT.rowTitle.copyWith(fontSize: 15.5)),
                ),
                const SizedBox(width: 12),
                _scheduleChip(_humanSchedule(t.scheduleType, t.scheduleDetail)),
              ],
            ),
            if (t.description != null && t.description!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                  t.description!.replaceAllMapped(
                      RegExp(r'\{\{\s*([A-Za-z0-9_-]+)\s*\}\}'),
                      (m) => _readableName(m.group(1)!)),
                  style: PT.small.copyWith(color: P.inkMuted)),
            ],
            _cardFooter([
              const Spacer(),
              PillButton(
                label: 'Use',
                filled: true,
                color: P.accentFill,
                onTap: () => _useTemplate(t),
              ),
              const SizedBox(width: 10),
              _trashButton(() => _deleteTemplate(t)),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _createTemplateSheet() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final schedCtrl = TextEditingController(text: '1h');
    String schedKind = 'every'; // every | cron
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
                  _sheetTitle(ctx, 'New template'),
                  const SizedBox(height: 18),
                  _sheetLabel('Name'),
                  TextField(
                    controller: nameCtrl,
                    style: PT.mono.copyWith(color: P.ink, fontSize: 14),
                    decoration: _sheetField('e.g. morning-brief'),
                  ),
                  const SizedBox(height: 16),
                  _sheetLabel('Description', optional: true),
                  TextField(
                    controller: descCtrl,
                    minLines: 2,
                    maxLines: 3,
                    style: PT.body,
                    decoration: _sheetField('What does it do?'),
                  ),
                  const SizedBox(height: 16),
                  _sheetLabel('Schedule'),
                  Row(
                    children: [
                      _kindChip(setSheet, 'every', 'Every', schedKind,
                          (v) => schedKind = v),
                      const SizedBox(width: 9),
                      _kindChip(setSheet, 'cron', 'cron', schedKind,
                          (v) => schedKind = v,
                          mono: true),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _sheetLabel(
                      schedKind == 'every' ? 'Interval' : 'Cron expression'),
                  TextField(
                    controller: schedCtrl,
                    style: PT.mono.copyWith(color: P.ink, fontSize: 14),
                    decoration: schedKind == 'every'
                        ? _sheetField('1h', suffix: '30m · 2h · 1d')
                        : _sheetField('0 9 * * *', helper: 'Server time'),
                  ),
                  const SizedBox(height: 20),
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
                          label: 'Create',
                          onTap: () async {
                            final name = nameCtrl.text.trim();
                            if (name.isEmpty) return;
                            final body = {
                              'name': name,
                              'description': descCtrl.text.trim(),
                              'schedule': {
                                if (schedKind == 'every')
                                  'every': schedCtrl.text.trim()
                                else
                                  'cron': schedCtrl.text.trim(),
                              },
                            };
                            try {
                              await widget.api.createTemplate(body);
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
        toast(context, 'Template created.');
        _loadTemplates();
      }
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
      schedCtrl.dispose();
    }
  }

  Widget _skeleton(double h) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      itemCount: 4,
      itemBuilder: (_, __) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Shimmer(width: double.infinity, height: h, radius: 16),
      ),
    );
  }
}

/// A schedule parsed from plain words ("every Friday at 5pm").
/// Exactly one of [cron], [every], [atMs] is set. Parsing is local and
/// conservative: anything it does not understand returns null and the
/// form keeps its manual fields, rather than guessing a schedule.
class NaturalWhen {
  final String kind; // cron | every | once
  final String? cron;
  final String? every;
  final int? atMs;
  final String label;
  const NaturalWhen(this.kind, this.label, {this.cron, this.every, this.atMs});
}

const _weekdays = {
  'sunday': 0,
  'monday': 1,
  'tuesday': 2,
  'wednesday': 3,
  'thursday': 4,
  'friday': 5,
  'saturday': 6,
};

(int, int)? _parseClock(String s) {
  final m = RegExp(r'(\d{1,2})(?::(\d{2}))?\s*(am|pm)?').firstMatch(s);
  if (m == null) return null;
  var h = int.parse(m.group(1)!);
  final min = int.tryParse(m.group(2) ?? '') ?? 0;
  final ap = m.group(3);
  if (ap == 'pm' && h < 12) h += 12;
  if (ap == 'am' && h == 12) h = 0;
  if (h > 23 || min > 59) return null;
  return (h, min);
}

String _clockLabel(int h, int min) =>
    '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';

NaturalWhen? parseNaturalWhen(String input, {DateTime? now}) {
  final s = input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty) return null;
  final base = now ?? DateTime.now();

  // in 30 minutes / in 2 hours
  var m =
      RegExp(r'^in (\d+) (minute|minutes|hour|hours|day|days)$').firstMatch(s);
  if (m != null) {
    final n = int.parse(m.group(1)!);
    final unit = m.group(2)!;
    final d = unit.startsWith('minute')
        ? Duration(minutes: n)
        : unit.startsWith('hour')
            ? Duration(hours: n)
            : Duration(days: n);
    return NaturalWhen('once', 'once, in $n $unit',
        atMs: base.add(d).millisecondsSinceEpoch);
  }

  // every 30 minutes / every 2 hours / hourly
  m = RegExp(r'^every (\d+) (minute|minutes|hour|hours|day|days)$')
      .firstMatch(s);
  if (m != null) {
    final n = m.group(1)!;
    final suffix = m.group(2)!.startsWith('minute')
        ? 'm'
        : m.group(2)!.startsWith('hour')
            ? 'h'
            : 'd';
    return NaturalWhen('every', 'every $n ${m.group(2)}', every: '$n$suffix');
  }
  if (s == 'hourly') {
    return const NaturalWhen('every', 'every hour', every: '1h');
  }

  // Split "<when part> at <clock>".
  final atParts = s.split(' at ');
  final whenPart = atParts.first.trim();
  final clock = atParts.length > 1 ? _parseClock(atParts[1]) : null;

  String cronFor(String dow) => '${clock!.$2} ${clock.$1} * * $dow';

  if (clock != null) {
    final t = _clockLabel(clock.$1, clock.$2);
    if (whenPart == 'every day' ||
        whenPart == 'daily' ||
        whenPart == 'everyday') {
      return NaturalWhen('cron', 'every day at $t', cron: cronFor('*'));
    }
    if (whenPart == 'weekdays' || whenPart == 'every weekday') {
      return NaturalWhen('cron', 'weekdays at $t', cron: cronFor('1-5'));
    }
    if (whenPart == 'weekends' || whenPart == 'every weekend') {
      return NaturalWhen('cron', 'weekends at $t', cron: cronFor('0,6'));
    }
    for (final e in _weekdays.entries) {
      if (whenPart == 'every ${e.key}' ||
          whenPart == '${e.key}s' ||
          whenPart == e.key) {
        final name = '${e.key[0].toUpperCase()}${e.key.substring(1)}';
        return NaturalWhen('cron', 'every $name at $t',
            cron: cronFor('${e.value}'));
      }
    }
    if (whenPart == 'tomorrow' || whenPart == 'today') {
      var d = DateTime(base.year, base.month, base.day, clock.$1, clock.$2);
      if (whenPart == 'tomorrow') d = d.add(const Duration(days: 1));
      if (whenPart == 'today' && d.isBefore(base)) {
        d = d.add(const Duration(days: 1));
      }
      return NaturalWhen('once',
          '${whenPart == 'today' && d.day != base.day ? 'tomorrow' : whenPart} at $t',
          atMs: d.millisecondsSinceEpoch);
    }
    if (whenPart.isEmpty) {
      var d = DateTime(base.year, base.month, base.day, clock.$1, clock.$2);
      if (d.isBefore(base)) d = d.add(const Duration(days: 1));
      return NaturalWhen('once', 'once at $t', atMs: d.millisecondsSinceEpoch);
    }
  }
  return null;
}

/// Next [count] fire times for the simple cron shapes this app
/// creates (`m h * * dow`). Anything else returns empty: the server
/// owns real cron, and a wrong preview is worse than none.
List<DateTime> nextCronRuns(String expr, {int count = 3, DateTime? now}) {
  final parts = expr.trim().split(RegExp(r'\s+'));
  if (parts.length != 5 || parts[2] != '*' || parts[3] != '*') return const [];
  final min = int.tryParse(parts[0]);
  final hour = int.tryParse(parts[1]);
  if (min == null || hour == null) return const [];
  bool dowOk(int cronDow) {
    final field = parts[4];
    if (field == '*') return true;
    for (final piece in field.split(',')) {
      if (piece.contains('-')) {
        final r = piece.split('-');
        final a = int.tryParse(r[0]), b = int.tryParse(r[1]);
        if (a != null && b != null && cronDow >= a && cronDow <= b) {
          return true;
        }
      } else if (int.tryParse(piece) == cronDow) {
        return true;
      }
    }
    return false;
  }

  final base = now ?? DateTime.now();
  final out = <DateTime>[];
  var d = DateTime(base.year, base.month, base.day, hour, min);
  for (var i = 0; i < 370 && out.length < count; i++) {
    final cronDow = d.weekday % 7; // Mon=1..Sat=6, Sun=0
    if (d.isAfter(base) && dowOk(cronDow)) out.add(d);
    d = d.add(const Duration(days: 1));
  }
  return out;
}

/// Plain-words label for the simple cron shapes, else null.
String? naturalCronLabel(String? expr) {
  if (expr == null) return null;
  final parts = expr.trim().split(RegExp(r'\s+'));
  if (parts.length != 5) return null;
  final min = int.tryParse(parts[0]);
  final hour = int.tryParse(parts[1]);
  if (min == null || hour == null || parts[2] != '*' || parts[3] != '*') {
    return null;
  }
  final t = _clockLabel(hour, min);
  final dow = parts[4];
  if (dow == '*') return 'every day at $t';
  if (dow == '1-5') return 'weekdays at $t';
  if (dow == '0,6' || dow == '6,0') return 'weekends at $t';
  for (final e in _weekdays.entries) {
    if (dow == '${e.value}') {
      final name = '${e.key[0].toUpperCase()}${e.key.substring(1)}';
      return 'every $name at $t';
    }
  }
  return null;
}
