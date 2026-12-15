import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import 'notifications_screen.dart';

/// Commitments: goals and habits from `/api/commitments`, with habit
/// check-ins and streaks counted by the server.
class CommitmentsScreen extends StatefulWidget {
  final PantheonApi api;
  const CommitmentsScreen({super.key, required this.api});

  @override
  State<CommitmentsScreen> createState() => _CommitmentsScreenState();
}

class _CommitmentsScreenState extends State<CommitmentsScreen> {
  Future<List<Commitment>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.commitments();
    });
  }

  Future<void> _add() => _editSheet(null);

  /// Add or edit one commitment. Editing goes through
  /// `PUT /api/commitments/:id` (title, detail, schedule, status);
  /// kind is fixed once created, the API does not change it.
  Future<void> _editSheet(Commitment? existing) async {
    final title = TextEditingController(text: existing?.title ?? '');
    final detail = TextEditingController(text: existing?.detail ?? '');
    final schedule = TextEditingController(text: existing?.schedule ?? '');
    var kind = existing?.kind ?? 'goal';
    var status = existing?.status == 'done' ? 'done' : 'active';
    final ok = await showPSheet<bool>(
      context,
      StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                20, 8, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                const SizedBox(height: 8),
                Text(existing == null ? 'New commitment' : 'Edit commitment',
                    style: PT.sectionTitle),
                const SizedBox(height: 16),
                if (existing == null)
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'goal', label: Text('Goal')),
                      ButtonSegment(value: 'habit', label: Text('Habit')),
                    ],
                    selected: {kind},
                    onSelectionChanged: (s) => setSheet(() => kind = s.first),
                    showSelectedIcon: false,
                  )
                else
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'active', label: Text('Active')),
                      ButtonSegment(value: 'done', label: Text('Done')),
                    ],
                    selected: {status},
                    onSelectionChanged: (s) => setSheet(() => status = s.first),
                    showSelectedIcon: false,
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: title,
                  autofocus: true,
                  style: PT.body,
                  decoration: const InputDecoration(hintText: 'Title'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: detail,
                  style: PT.body,
                  decoration:
                      const InputDecoration(hintText: 'Detail, optional'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: schedule,
                  style: PT.body,
                  decoration: const InputDecoration(
                      hintText: 'Schedule, optional, e.g. weekdays 07:00'),
                ),
                const SizedBox(height: 16),
                GradientButton(
                    label: existing == null ? 'Add' : 'Save',
                    onTap: () => Navigator.pop(ctx, true)),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty || !mounted) return;
    try {
      if (existing == null) {
        await widget.api.createCommitment(
            kind: kind,
            title: title.text.trim(),
            detail: detail.text.trim(),
            schedule: schedule.text.trim());
      } else {
        await widget.api.updateCommitment(existing.id,
            title: title.text.trim(),
            detail: detail.text.trim(),
            schedule: schedule.text.trim(),
            status: status);
      }
      if (mounted) {
        toast(context,
            existing == null ? 'Commitment added.' : 'Commitment saved.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _checkin(Commitment c) async {
    try {
      final updated = await widget.api.checkinCommitment(c.id);
      if (mounted) {
        toast(context,
            'Checked in. Streak ${updated.streak} ${updated.streak == 1 ? 'day' : 'days'}.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _delete(Commitment c) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this commitment?',
      body: '"${c.title}" and its streak go away.',
      confirmLabel: 'Delete',
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteCommitment(c.id);
      if (mounted) {
        toast(context, 'Commitment deleted.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Commitments')),
      floatingActionButton: FloatingActionButton(
        onPressed: _add,
        backgroundColor: P.accent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add_rounded),
      ),
      body: FutureBuilder<List<Commitment>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading commitments…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final all = snap.data!;
          if (all.isEmpty) {
            return EmptyState(
              icon: Icons.flag_outlined,
              title: 'No commitments yet',
              body: 'Goals and habits you set here stay in focus '
                  'for the agent. Habits build a streak when you check in.',
              ctaLabel: 'Add one',
              onCta: _add,
            );
          }
          final goals = all.where((c) => !c.isHabit).toList();
          final habits = all.where((c) => c.isHabit).toList();
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
              children: [
                if (goals.isNotEmpty) ...[
                  Overline('Goals, ${goals.length}'),
                  for (final c in goals) _card(c),
                ],
                if (habits.isNotEmpty) ...[
                  Overline('Habits, ${habits.length}'),
                  for (final c in habits) _card(c),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _card(Commitment c) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PCard(
        onTap: () => _editSheet(c),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(c.title, style: PT.rowTitle)),
                if (c.isHabit)
                  StatusChip(
                    label: c.streak == 0
                        ? 'no streak yet'
                        : '${c.streak} day streak',
                    color: c.checkedInToday ? P.ok : P.warn,
                  ),
                if (c.status == 'done') StatusChip(label: 'done', color: P.ok),
                IconButton(
                  icon: Icon(Icons.edit_outlined, color: P.inkFaint),
                  tooltip: 'Edit',
                  onPressed: () => _editSheet(c),
                ),
                IconButton(
                  icon: Icon(Icons.delete_outline_rounded, color: P.inkFaint),
                  tooltip: 'Delete',
                  onPressed: () => _delete(c),
                ),
              ],
            ),
            if (c.detail.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(c.detail, style: PT.small),
            ],
            if (c.schedule.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(c.schedule, style: PT.meta),
            ],
            if (c.isHabit) ...[
              const SizedBox(height: 12),
              PillButton(
                label: c.checkedInToday ? 'Checked in today' : 'Check in',
                filled: !c.checkedInToday,
                onTap: c.checkedInToday ? null : () => _checkin(c),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Group rooms from `/api/rooms`: purpose, who answers, mentions.
/// Messages and routing are stored; an agent replying is a normal run.
/// There is no poll, so none is shown.
class RoomsScreen extends StatefulWidget {
  final PantheonApi api;
  const RoomsScreen({super.key, required this.api});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  Future<List<Room>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.rooms();
    });
  }

  Future<void> _add() async {
    final title = TextEditingController();
    final purpose = TextEditingController();
    final members = TextEditingController();
    var who = 'lead';
    final ok = await showPSheet<bool>(
      context,
      StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                20, 8, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                const SizedBox(height: 8),
                Text('New room', style: PT.sectionTitle),
                const SizedBox(height: 16),
                TextField(
                  controller: title,
                  autofocus: true,
                  style: PT.body,
                  decoration: const InputDecoration(hintText: 'Title'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: purpose,
                  style: PT.body,
                  decoration:
                      const InputDecoration(hintText: 'Purpose, optional'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: members,
                  style: PT.body,
                  decoration: const InputDecoration(
                      hintText: 'Members, comma separated'),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'lead', label: Text('Lead')),
                    ButtonSegment(value: 'everyone', label: Text('Everyone')),
                    ButtonSegment(value: 'automatic', label: Text('Automatic')),
                  ],
                  selected: {who},
                  onSelectionChanged: (s) => setSheet(() => who = s.first),
                  showSelectedIcon: false,
                ),
                const SizedBox(height: 16),
                GradientButton(
                    label: 'Create room',
                    onTap: () => Navigator.pop(ctx, true)),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty || !mounted) return;
    final names = members.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    try {
      await widget.api.createRoom(
        title: title.text.trim(),
        purpose: purpose.text.trim(),
        members: names,
        lead: names.isEmpty ? '' : names.first,
        whoAnswers: who,
      );
      if (mounted) {
        toast(context, 'Room created.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rooms')),
      floatingActionButton: FloatingActionButton(
        onPressed: _add,
        backgroundColor: P.accent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add_rounded),
      ),
      body: FutureBuilder<List<Room>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading rooms…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final rooms = snap.data!;
          if (rooms.isEmpty) {
            return EmptyState(
              icon: Icons.groups_outlined,
              title: 'No rooms yet',
              body: 'A room is a shared thread several agents sit in. '
                  'Mention one with @name, or @all.',
              ctaLabel: 'Create a room',
              onCta: _add,
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
              children: [
                PRowCard(rows: [
                  for (final r in rooms)
                    PRow(
                      title: r.title,
                      subtitle: [
                        if (r.purpose.isNotEmpty) r.purpose,
                        r.whoAnswersLabel,
                        '${r.messages.length} messages',
                      ].join(' · '),
                      dotColor: P.accent,
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) =>
                                RoomDetailScreen(api: widget.api, room: r)));
                        if (mounted) _load();
                      },
                    ),
                ]),
              ],
            ),
          );
        },
      ),
    );
  }
}

class RoomDetailScreen extends StatefulWidget {
  final PantheonApi api;
  final Room room;
  const RoomDetailScreen({super.key, required this.api, required this.room});

  @override
  State<RoomDetailScreen> createState() => _RoomDetailScreenState();
}

class _RoomDetailScreenState extends State<RoomDetailScreen> {
  late Room _room = widget.room;
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.api.postRoomMessage(_room.id, text);
      final fresh = await widget.api.room(_room.id);
      if (mounted) {
        setState(() {
          _room = fresh;
          _text.clear();
        });
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await confirmAction(
      context,
      title: 'Delete this room?',
      body: '"${_room.title}" and its messages go away.',
      confirmLabel: 'Delete',
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteRoom(_room.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_room.title),
        actions: [
          IconButton(
            icon: Icon(Icons.delete_outline_rounded, color: P.inkSecondary),
            tooltip: 'Delete room',
            onPressed: _delete,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                if (_room.purpose.isNotEmpty)
                  Text(_room.purpose, style: PT.small),
                const SizedBox(height: 6),
                Text(
                  '${_room.whoAnswersLabel}. '
                  '${_room.members.isEmpty ? 'No members yet.' : 'Members: ${_room.members.join(', ')}.'} '
                  'Mention with @name or @all. Replies are normal runs.',
                  style: PT.meta,
                ),
                const SizedBox(height: 16),
                if (_room.messages.isEmpty)
                  Text('No messages yet. Say the first thing.', style: PT.small)
                else
                  for (final m in _room.messages)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: PCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                    child: Text(m.from, style: PT.rowTitle)),
                                Text(timeAgo(m.tsMs), style: PT.faint),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(m.text, style: PT.body),
                            if (m.routedTo.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text('routed to ${m.routedTo.join(', ')}',
                                  style: PT.meta),
                            ],
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      style: PT.body,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration:
                          const InputDecoration(hintText: 'Message the room…'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton.filled(
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.arrow_upward_rounded),
                    style: IconButton.styleFrom(
                        backgroundColor: P.accent,
                        foregroundColor: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Registered devices from `/api/devices`. There is no push relay yet,
/// so every record is labelled registered only. This screen never
/// claims a notification was delivered.
class DevicesScreen extends StatefulWidget {
  final PantheonApi api;
  const DevicesScreen({super.key, required this.api});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  Future<List<RegisteredDevice>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.devices();
    });
  }

  Future<void> _delete(RegisteredDevice d) async {
    final ok = await confirmAction(
      context,
      title: 'Remove this device?',
      body: '"${d.name}" stops being registered on this server.',
      confirmLabel: 'Remove',
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteDevice(d.id);
      if (mounted) {
        toast(context, 'Device removed.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Devices')),
      body: FutureBuilder<List<RegisteredDevice>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading devices…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final devices = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              PCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Push is registered only', style: PT.rowTitle),
                    const SizedBox(height: 4),
                    Text(
                      'This phone registers itself on connect and on '
                      'start, with a local install id where a push '
                      'token will go. Registration is stored on your '
                      'server. There is no push relay yet, so nothing '
                      'here claims delivery. Alerts in this app are '
                      'local notifications while it polls.',
                      style: PT.small,
                    ),
                    const SizedBox(height: 12),
                    PillButton(
                      label: 'Notification preferences',
                      filled: false,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) =>
                              NotificationsScreen(api: widget.api))),
                    ),
                  ],
                ),
              ),
              const Overline('Registered'),
              if (devices.isEmpty)
                Text('No devices registered on this server yet.',
                    style: PT.small)
              else
                PRowCard(rows: [
                  for (final d in devices)
                    PRow(
                      title: d.name,
                      subtitle: [
                        if (d.platform.isNotEmpty) d.platform,
                        d.registeredOnly ? 'registered only' : d.delivery,
                        'updated ${timeAgo(d.updatedMs)}',
                      ].join(' · '),
                      dotColor: P.warn,
                      trailing: IconButton(
                        icon: Icon(Icons.delete_outline_rounded,
                            color: P.inkFaint),
                        tooltip: 'Remove',
                        onPressed: () => _delete(d),
                      ),
                    ),
                ]),
            ],
          );
        },
      ),
    );
  }
}

/// What this device may share with the server, from
/// `/api/device-sharing`. The app has no calendar, contacts, health
/// or location reader yet, so a switch records consent on the server
/// and nothing is sent. The screen says that plainly instead of
/// implying data is flowing. Turning a category off deletes
/// anything stored for it, and the screen says so first.
class DeviceSharingScreen extends StatefulWidget {
  final PantheonApi api;
  const DeviceSharingScreen({super.key, required this.api});

  @override
  State<DeviceSharingScreen> createState() => _DeviceSharingScreenState();
}

class _DeviceSharingScreenState extends State<DeviceSharingScreen> {
  Future<DeviceSharing>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.deviceSharing();
    });
  }

  Future<void> _toggle(SharingCategory c, bool enabled) async {
    if (!enabled) {
      final ok = await confirmAction(
        context,
        title: 'Turn off ${c.label.toLowerCase()} sharing?',
        body: 'Off means gone. What this device already sent for '
            '${c.label.toLowerCase()} is deleted from the server.',
        confirmLabel: 'Turn off and delete',
      );
      if (ok != true || !mounted) return;
    }
    try {
      final updated =
          await widget.api.setDeviceSharing(c.name, enabled: enabled);
      if (mounted) {
        setState(() {
          _future = Future.value(updated);
        });
        toast(
            context,
            enabled
                ? '${c.label} consent saved. Nothing is sent yet.'
                : '${c.label} sharing off, stored data deleted.');
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _precision(SharingCategory c, String precision) async {
    try {
      final updated =
          await widget.api.setDeviceSharing(c.name, precision: precision);
      if (mounted) {
        setState(() {
          _future = Future.value(updated);
        });
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy and this device')),
      body: FutureBuilder<DeviceSharing>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading sharing…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final sharing = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Text(
                'Consent only for now: this app cannot read your '
                'calendar, contacts, health or location yet, so '
                'turning a category on records your choice on the '
                'server and sends nothing. Each category is off '
                'until you turn it on.',
                style: PT.small,
              ),
              const Overline('Categories'),
              PRowCard(rows: [
                for (final c in sharing.categories)
                  PRow(
                    title: c.label,
                    subtitle: c.enabled
                        ? 'consent on, not sending yet, ${c.precision}, kept ${c.retention.replaceAll('_', ' ')}'
                        : 'off, nothing sent',
                    dotColor: c.enabled ? P.ok : P.inkFaint,
                    dotHollow: !c.enabled,
                    trailing: Switch(
                      value: c.enabled,
                      activeThumbColor: P.accent,
                      onChanged: (v) => _toggle(c, v),
                    ),
                  ),
              ]),
              for (final c in sharing.categories)
                if (c.name == 'location' && c.enabled) ...[
                  const Overline('Location precision'),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'area', label: Text('Area')),
                      ButtonSegment(value: 'precise', label: Text('Precise')),
                    ],
                    selected: {c.precision == 'precise' ? 'precise' : 'area'},
                    onSelectionChanged: (s) => _precision(c, s.first),
                    showSelectedIcon: false,
                  ),
                ],
            ],
          );
        },
      ),
    );
  }
}

/// File checkpoints from `GET /api/checkpoints`: review per file,
/// keep it, or revert it. Revert asks first. Committing stays a tool
/// call under approval; this screen never pushes anything.
class CheckpointsScreen extends StatefulWidget {
  final PantheonApi api;
  const CheckpointsScreen({super.key, required this.api});

  @override
  State<CheckpointsScreen> createState() => _CheckpointsScreenState();
}

class _CheckpointsScreenState extends State<CheckpointsScreen> {
  Future<List<FileCheckpoint>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.fileCheckpoints();
    });
  }

  Future<void> _keep(FileCheckpoint cp, CheckpointFile f) async {
    try {
      await widget.api.keepCheckpointFile(cp.id, f.path);
      if (mounted) {
        toast(context, 'Kept ${f.path}.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _revert(FileCheckpoint cp, CheckpointFile f) async {
    final ok = await confirmAction(
      context,
      title: 'Revert this file?',
      body: f.existed
          ? '${f.path} goes back to how it was at the checkpoint. '
              'Changes since are lost.'
          : '${f.path} did not exist at the checkpoint, so reverting '
              'removes it.',
      confirmLabel: 'Revert file',
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.revertCheckpointFile(cp.id, f.path);
      if (mounted) {
        toast(context, 'Reverted ${f.path}.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Checkpoints')),
      body: FutureBuilder<List<FileCheckpoint>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading checkpoints…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final checkpoints = snap.data!;
          if (checkpoints.isEmpty) {
            return const EmptyState(
              icon: Icons.history_rounded,
              title: 'No checkpoints yet',
              body: 'When the agent writes files, a checkpoint is saved '
                  'first so each file can be kept or reverted here.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                for (final cp in checkpoints) ...[
                  Overline(
                      '${timeAgo(cp.createdMs)}, ${cp.unreviewed} to review'),
                  PCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < cp.files.length; i++) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(cp.files[i].path,
                                          style: PT.monoSm,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis),
                                      const SizedBox(height: 2),
                                      Text(
                                        cp.files[i].kept
                                            ? 'kept'
                                            : (cp.files[i].existed
                                                ? 'changed'
                                                : 'new file'),
                                        style: PT.meta,
                                      ),
                                    ],
                                  ),
                                ),
                                if (!cp.files[i].kept) ...[
                                  TextButton(
                                    onPressed: () => _keep(cp, cp.files[i]),
                                    child: const Text('Keep'),
                                  ),
                                  TextButton(
                                    onPressed: () => _revert(cp, cp.files[i]),
                                    child: Text('Revert',
                                        style: TextStyle(color: P.err)),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (i < cp.files.length - 1)
                            const Divider(height: 1, indent: 16, endIndent: 16),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The memory graph from `GET /api/memory/graph`. Edges only ever
/// state a shared fact about two records, and the screen shows that
/// reason instead of drawing connections it cannot explain.
class MemoryGraphScreen extends StatefulWidget {
  final PantheonApi api;
  const MemoryGraphScreen({super.key, required this.api});

  @override
  State<MemoryGraphScreen> createState() => _MemoryGraphScreenState();
}

class _MemoryGraphScreenState extends State<MemoryGraphScreen> {
  Future<MemoryGraph>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.memoryGraph();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Memory graph')),
      body: FutureBuilder<MemoryGraph>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading memory…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final graph = snap.data!;
          if (graph.nodes.isEmpty) {
            return const EmptyState(
              icon: Icons.hub_outlined,
              title: 'Nothing remembered yet',
              body: 'Memory records and the facts they share show here '
                  'once the agent has something to remember.',
            );
          }
          final byKind = <String, List<dynamic>>{};
          for (final n in graph.nodes) {
            byKind.putIfAbsent(n.kind ?? 'other', () => []).add(n);
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                Text(
                  '${graph.nodes.length} records in ${graph.namespace}, '
                  '${graph.edges.length} shared facts.',
                  style: PT.small,
                ),
                for (final entry in byKind.entries) ...[
                  Overline('${entry.key}, ${entry.value.length}'),
                  PRowCard(rows: [
                    for (final n in entry.value)
                      PRow(
                        title: n.label as String,
                        subtitle: (n.preview as String).isEmpty
                            ? null
                            : n.preview as String,
                        dotColor: P.accent,
                      ),
                  ]),
                ],
                if (graph.edges.isNotEmpty) ...[
                  const Overline('Connections'),
                  PRowCard(rows: [
                    for (final e in graph.edges)
                      PRow(
                        title: '${e.from} and ${e.to}',
                        subtitle: e.why,
                        dotColor: P.ok,
                      ),
                  ]),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Run projects from `GET /api/projects`, with the project meta
/// (budget, owner, stages, next check-in) from
/// `/api/projects/:name/meta` shown and editable per project. A
/// project with no meta yet says so and offers to add it.
class ProjectsScreen extends StatefulWidget {
  final PantheonApi api;
  const ProjectsScreen({super.key, required this.api});

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  Future<List<RunProject>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.getProjects();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Projects')),
      body: FutureBuilder<List<RunProject>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading projects…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final projects = snap.data!;
          if (projects.isEmpty) {
            return const EmptyState(
              icon: Icons.folder_outlined,
              title: 'No projects yet',
              body: 'Move a session into a project and it shows up '
                  'here, with its budget, owner and next check-in.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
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
                          builder: (_) => _ProjectMetaScreen(
                              api: widget.api, project: project),
                        ),
                      ),
                    ),
                ]),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One project's meta: read from the server, edited in a sheet,
/// saved back with `PUT /api/projects/:name/meta`.
class _ProjectMetaScreen extends StatefulWidget {
  final PantheonApi api;
  final RunProject project;
  const _ProjectMetaScreen({required this.api, required this.project});

  @override
  State<_ProjectMetaScreen> createState() => _ProjectMetaScreenState();
}

class _ProjectMetaScreenState extends State<_ProjectMetaScreen> {
  Future<Map<String, dynamic>?>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.projectMeta(widget.project.name);
    });
  }

  Future<void> _edit(Map<String, dynamic>? meta) async {
    final owner = TextEditingController(text: meta?['owner']?.toString() ?? '');
    final budget = TextEditingController(
        text: meta?['budget_usd'] is num ? '${meta!['budget_usd']}' : '');
    final stages = TextEditingController(
        text: ((meta?['stages'] as List?) ?? const [])
            .map((s) => s.toString())
            .join('\n'));
    DateTime? checkin = meta?['next_checkin_ms'] is num
        ? DateTime.fromMillisecondsSinceEpoch(
            (meta!['next_checkin_ms'] as num).toInt())
        : null;
    final ok = await showPSheet<bool>(
      context,
      StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                20, 8, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                const SizedBox(height: 8),
                Text('Project details', style: PT.sectionTitle),
                const SizedBox(height: 16),
                TextField(
                  controller: owner,
                  style: PT.body,
                  decoration: const InputDecoration(hintText: 'Owner'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: budget,
                  style: PT.body,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(hintText: 'Budget in USD'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: stages,
                  style: PT.body,
                  maxLines: 4,
                  decoration:
                      const InputDecoration(hintText: 'Stages, one per line'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        checkin == null
                            ? 'No next check-in'
                            : 'Next check-in ${_fmtDate(checkin!)}',
                        style: PT.small,
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: checkin ?? DateTime.now(),
                          firstDate: DateTime.now()
                              .subtract(const Duration(days: 365)),
                          lastDate:
                              DateTime.now().add(const Duration(days: 3650)),
                        );
                        if (picked != null) {
                          setSheet(() => checkin = picked);
                        }
                      },
                      child: const Text('Pick date'),
                    ),
                    if (checkin != null)
                      TextButton(
                        onPressed: () => setSheet(() => checkin = null),
                        child: const Text('Clear'),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                GradientButton(
                    label: 'Save', onTap: () => Navigator.pop(ctx, true)),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.putProjectMeta(widget.project.name, {
        'owner': owner.text.trim(),
        'budget_usd': double.tryParse(budget.text.trim()),
        'next_checkin_ms': checkin?.millisecondsSinceEpoch,
        'stages': stages.text
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
      });
      if (mounted) {
        toast(context, 'Project details saved.');
        _load();
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  static String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.project.name)),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading project…');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final meta = snap.data;
          final stageList = ((meta?['stages'] as List?) ?? const [])
              .map((s) => s.toString())
              .toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Text(
                '${widget.project.runs.length} '
                '${widget.project.runs.length == 1 ? 'session' : 'sessions'} '
                'in this project.',
                style: PT.small,
              ),
              const Overline('Details'),
              if (meta == null)
                PCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('No details yet', style: PT.rowTitle),
                      const SizedBox(height: 4),
                      Text(
                        'Add a budget, owner, stages and a next '
                        'check-in so the project carries its context.',
                        style: PT.small,
                      ),
                    ],
                  ),
                )
              else
                PRowCard(rows: [
                  PRow(
                    title: 'Owner',
                    subtitle: (meta['owner']?.toString() ?? '').isEmpty
                        ? 'not set'
                        : meta['owner'].toString(),
                    dotColor: P.accent,
                  ),
                  PRow(
                    title: 'Budget',
                    subtitle: meta['budget_usd'] is num
                        ? '\$${(meta['budget_usd'] as num).toStringAsFixed(2)}'
                        : 'not set',
                    dotColor: P.accent,
                  ),
                  PRow(
                    title: 'Next check-in',
                    subtitle: meta['next_checkin_ms'] is num
                        ? _fmtDate(DateTime.fromMillisecondsSinceEpoch(
                            (meta['next_checkin_ms'] as num).toInt()))
                        : 'not set',
                    dotColor: P.accent,
                  ),
                  PRow(
                    title: 'Stages',
                    subtitle:
                        stageList.isEmpty ? 'none yet' : stageList.join(' · '),
                    dotColor: P.accent,
                  ),
                ]),
              const SizedBox(height: 16),
              GradientButton(
                label: meta == null ? 'Add details' : 'Edit details',
                onTap: () => _edit(meta),
              ),
            ],
          );
        },
      ),
    );
  }
}
