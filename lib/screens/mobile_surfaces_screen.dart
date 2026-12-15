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

  Future<void> _add() async {
    final title = TextEditingController();
    final detail = TextEditingController();
    var kind = 'goal';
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
                Text('New commitment', style: PT.sectionTitle),
                const SizedBox(height: 16),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'goal', label: Text('Goal')),
                    ButtonSegment(value: 'habit', label: Text('Habit')),
                  ],
                  selected: {kind},
                  onSelectionChanged: (s) => setSheet(() => kind = s.first),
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
                const SizedBox(height: 16),
                GradientButton(
                    label: 'Add', onTap: () => Navigator.pop(ctx, true)),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty || !mounted) return;
    try {
      await widget.api.createCommitment(
          kind: kind, title: title.text.trim(), detail: detail.text.trim());
      if (mounted) {
        toast(context, 'Commitment added.');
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
                      'Registration is stored on your server. There is no '
                      'push relay yet, so nothing here claims delivery. '
                      'Alerts in this app are local notifications while '
                      'it polls.',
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
/// `/api/device-sharing`. Turning a category off deletes what it
/// already sent, and the screen says so before it happens.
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
                ? '${c.label} sharing on.'
                : '${c.label} sharing off, data deleted.');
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
                'On this device, shared with your server. Each category '
                'is off until you turn it on.',
                style: PT.small,
              ),
              const Overline('Categories'),
              PRowCard(rows: [
                for (final c in sharing.categories)
                  PRow(
                    title: c.label,
                    subtitle: c.enabled
                        ? 'on, ${c.precision}, kept ${c.retention.replaceAll('_', ' ')}'
                        : 'off',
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
