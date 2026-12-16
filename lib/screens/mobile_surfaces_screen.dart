import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/device_data_sync.dart';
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
                if (existing != null) ...[
                  const SizedBox(height: 10),
                  TonalButton(
                    label: 'Delete',
                    onTap: () {
                      Navigator.pop(ctx, false);
                      _delete(existing);
                    },
                  ),
                ],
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
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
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
          final goals = all.where((c) => !c.isHabit).toList();
          final habits = all.where((c) => c.isHabit).toList();
          String summary(List<Commitment> cs, String noun) {
            final active = cs.where((c) => c.status == 'active').length;
            final queued = cs.where((c) => c.status == 'queued').length;
            final paused = cs.where((c) => c.status == 'paused').length;
            final done = cs.where((c) => c.status == 'done').length;
            return [
              '$noun, $active active',
              if (queued > 0) '$queued queued',
              if (paused > 0) '$paused paused',
              if (done > 0) '$done done',
            ].join(', ');
          }

          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 96),
              children: [
                Text('Commitments',
                    style: PT.screenTitle.copyWith(fontSize: 34)),
                const SizedBox(height: 8),
                Text(
                  'Goals and habits kept in focus for you.',
                  style: PT.body.copyWith(color: P.inkMuted),
                ),
                if (all.isEmpty) ...[
                  const SizedBox(height: 32),
                  EmptyState(
                    icon: Icons.flag_outlined,
                    title: 'No commitments yet',
                    body: 'Goals and habits you set here stay in focus '
                        'for the agent. Habits build a streak when you '
                        'check in.',
                    ctaLabel: 'Add one',
                    onCta: _add,
                  ),
                ],
                if (goals.isNotEmpty) ...[
                  _sectionHead(summary(goals, 'Goals')),
                  for (final c in goals) ...[
                    _goalCard(c),
                    const SizedBox(height: 14),
                  ],
                ],
                if (habits.isNotEmpty) ...[
                  _sectionHead(summary(habits, 'Habits')),
                  PCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < habits.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, indent: 18, endIndent: 18),
                          _habitRow(habits[i]),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Tap a habit to edit it, long-press to delete. '
                    'Nothing here nags without a reason.',
                    style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _sectionHead(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 28, 0, 12),
        child: Text(text, style: PT.sectionTitle.copyWith(fontSize: 23)),
      );

  /// Pace from what the server actually records: status, streak, and
  /// last check-in. No invented progress percentage, so no bar.
  String _paceLabel(Commitment c) {
    if (c.status == 'done') return 'Done';
    if (c.status == 'paused') return 'Paused';
    if (c.status == 'queued') return 'Queued';
    if (c.isHabit) {
      if (c.checkedInToday) return 'On pace';
      final last = c.lastCheckinMs;
      if (last == null) return 'Not started';
      final days = DateTime.now()
          .difference(DateTime.fromMillisecondsSinceEpoch(last))
          .inDays;
      return days <= 1 ? 'Due today' : 'Off pace';
    }
    return 'Active';
  }

  Color _paceColor(Commitment c) {
    final label = _paceLabel(c);
    if (label == 'On pace' || label == 'Done') return P.ok;
    if (label == 'Off pace' || label == 'Due today') return P.err;
    return P.inkMuted;
  }

  String _detailLine(Commitment c) {
    final parts = <String>[
      if (c.detail.isNotEmpty) c.detail,
      if (c.schedule.isNotEmpty) c.schedule,
      if (c.isHabit && c.checkedInToday) 'done today',
      if (c.isHabit && c.streak > 0) '${c.streak} day streak',
      if (c.isHabit && !c.checkedInToday && c.lastCheckinMs != null)
        'last check-in ${timeAgo(c.lastCheckinMs!)}',
      if (!c.isHabit && c.createdMs != 0) 'started ${timeAgo(c.createdMs)}',
    ];
    return parts.join(', ');
  }

  Widget _goalCard(Commitment c) {
    return PCard(
      padding: const EdgeInsets.all(18),
      onTap: () => _editSheet(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(c.title,
                    style: PT.rowTitle
                        .copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Text(_paceLabel(c),
                  style: PT.label.copyWith(fontSize: 15, color: _paceColor(c))),
            ],
          ),
          if (_detailLine(c).isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(_detailLine(c), style: PT.small.copyWith(color: P.inkMuted)),
          ],
        ],
      ),
    );
  }

  Widget _habitRow(Commitment c) {
    final done = c.checkedInToday;
    return InkWell(
      onTap: () => _editSheet(c),
      onLongPress: () => _delete(c),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          children: [
            GestureDetector(
              onTap: done ? null : () => _checkin(c),
              child: Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: done ? P.accent : P.borderStrong, width: 2),
                ),
                child: done
                    ? Icon(Icons.check_rounded, size: 18, color: P.accent)
                    : null,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.title,
                      style: PT.rowTitle
                          .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                  if (_detailLine(c).isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(_detailLine(c),
                        style: PT.small.copyWith(color: P.inkMuted)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(_paceLabel(c),
                style: PT.label.copyWith(fontSize: 14, color: _paceColor(c))),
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
                      supporting: r.members.isEmpty
                          ? null
                          : r.members.map((m) => '@$m').join(' '),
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

  /// Who the next message is addressed to. Mentions are how the room
  /// routes, so selected recipients are written into the message as
  /// @name; @all addresses everyone.
  final Set<String> _recipients = {};

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final raw = _text.text.trim();
    if (raw.isEmpty || _busy) return;
    final mentions = [
      for (final r in _recipients)
        if (!raw.contains('@$r')) '@$r',
    ];
    final text = mentions.isEmpty ? raw : '${mentions.join(' ')} $raw';
    setState(() => _busy = true);
    try {
      await widget.api.postRoomMessage(_room.id, text);
      final fresh = await widget.api.room(_room.id);
      if (mounted) {
        setState(() {
          _room = fresh;
          _text.clear();
          _recipients.clear();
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
          if (_room.members.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('To', style: PT.meta),
                  for (final m in _room.members)
                    PillChip(
                      label: _recipients.contains(m) ? '@$m ✕' : '@$m',
                      selected: _recipients.contains(m),
                      onTap: () => setState(() {
                        _recipients.remove('all');
                        _recipients.contains(m)
                            ? _recipients.remove(m)
                            : _recipients.add(m);
                      }),
                    ),
                  PillChip(
                    label: _recipients.contains('all') ? '@all ✕' : '@all',
                    selected: _recipients.contains('all'),
                    onTap: () => setState(() {
                      if (_recipients.contains('all')) {
                        _recipients.remove('all');
                      } else {
                        _recipients
                          ..clear()
                          ..add('all');
                      }
                    }),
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

/// Registered devices from `/api/devices`, with the relay state from
/// `/api/push/status`. A record is labelled by what it can actually
/// receive; this screen never claims a notification was delivered.
class DevicesScreen extends StatefulWidget {
  final PantheonApi api;
  const DevicesScreen({super.key, required this.api});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  Future<List<RegisteredDevice>>? _future;
  Future<PushStatus>? _push;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.devices();
      _push = widget.api.pushStatus();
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
                    FutureBuilder<PushStatus>(
                      future: _push,
                      builder: (_, snap) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            snap.hasData && snap.data!.ready
                                ? 'Push relay ready'
                                : 'Push is registered only',
                            style: PT.rowTitle,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            snap.hasData
                                ? snap.data!.summary
                                : snap.hasError
                                    ? 'This server does not report push '
                                        'status (older dashboard). '
                                        'Nothing here claims delivery.'
                                    : 'Checking the server relay…',
                            style: PT.small,
                          ),
                        ],
                      ),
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
/// `/api/device-sharing`. Calendar, contacts and location are read
/// and uploaded when their switch is on; health has no reader yet.
/// Turning a category off deletes anything stored for it, and the
/// screen says so first.
class DeviceSharingScreen extends StatefulWidget {
  final PantheonApi api;
  const DeviceSharingScreen({super.key, required this.api});

  @override
  State<DeviceSharingScreen> createState() => _DeviceSharingScreenState();
}

class _DeviceSharingScreenState extends State<DeviceSharingScreen> {
  Future<DeviceSharing>? _future;
  bool _syncing = false;
  List<DeviceSyncResult> _syncResults = const [];

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final results = await DeviceDataSync(widget.api).sync();
      if (mounted) setState(() => _syncResults = results);
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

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
                ? '${c.label} consent saved.'
                : '${c.label} sharing off, stored data deleted.');
        if (enabled) {
          final results = await DeviceDataSync(widget.api).sync();
          if (mounted) {
            final mine = results.where((r) => r.category == c.name);
            if (mine.isNotEmpty) {
              toast(context, '${c.label}: ${mine.first.detail}');
            }
          }
        }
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
                'A category that is on is read on this phone and '
                'sent to your server. Health has no reader in this '
                'build yet. Each category is off until you turn '
                'it on.',
                style: PT.small,
              ),
              const SizedBox(height: 12),
              TonalButton(
                label: _syncing ? 'Syncing…' : 'Sync now',
                onTap: _syncing ? null : _sync,
              ),
              for (final r in _syncResults)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${r.label}: ${r.detail}', style: PT.meta),
                ),
              const Overline('Categories'),
              PRowCard(rows: [
                for (final c in sharing.categories)
                  PRow(
                    title: c.label,
                    subtitle: c.enabled
                        ? c.name == 'health'
                            ? 'consent on, no reader yet, nothing sent'
                            : 'on, ${c.precision}, kept ${c.retention.replaceAll('_', ' ')}'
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

  /// Kind filter: All, or one node kind the server reported.
  String _filter = 'All';
  String? _selectedId;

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
          final kinds = <String>{
            for (final n in graph.nodes) n.kind ?? 'other',
          }.toList()
            ..sort();
          final visible = _filter == 'All'
              ? graph.nodes
              : graph.nodes
                  .where((n) => (n.kind ?? 'other') == _filter)
                  .toList();
          final visibleIds = visible.map((n) => n.id).toSet();
          final edges = graph.edges
              .where((e) =>
                  visibleIds.contains(e.from) && visibleIds.contains(e.to))
              .toList();
          final selected =
              visible.where((n) => n.id == _selectedId).firstOrNull;
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                Text(
                  '${graph.nodes.length} records in ${graph.namespace}, '
                  '${graph.edges.length} shared facts. Tap a node.',
                  style: PT.small,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    PillChip(
                      label: 'All types',
                      selected: _filter == 'All',
                      onTap: () => setState(() => _filter = 'All'),
                    ),
                    for (final k in kinds)
                      PillChip(
                        label: k,
                        selected: _filter == k,
                        onTap: () => setState(() => _filter = k),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _GraphCanvas(
                  nodes: visible,
                  edges: edges,
                  selectedId: _selectedId,
                  onTapNode: (id) => setState(() => _selectedId = id),
                ),
                if (selected != null) ...[
                  const Overline('Selected'),
                  PCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(selected.label, style: PT.rowTitle),
                        const SizedBox(height: 4),
                        Text(
                          [
                            selected.kind ?? 'other',
                            if (selected.preview.isNotEmpty) selected.preview,
                          ].join(' · '),
                          style: PT.small.copyWith(height: 1.5),
                        ),
                        for (final e in graph.edges.where((e) =>
                            e.from == selected.id || e.to == selected.id))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'Linked to ${e.from == selected.id ? e.to : e.from}: ${e.why}',
                              style: PT.meta,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (edges.isNotEmpty) ...[
                  const Overline('Connections'),
                  PRowCard(rows: [
                    for (final e in edges)
                      PRow(
                        title: '${e.from} and ${e.to}',
                        subtitle: e.why,
                        dotColor: P.ok,
                        onTap: () => setState(() => _selectedId = e.from),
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

/// Deterministic node canvas: nodes on a ring (largest first at the
/// centre when there are many), edges as lines. Positions are layout
/// only; every edge drawn is a shared fact the server reported.
class _GraphCanvas extends StatelessWidget {
  final List<({String id, String label, String? kind, String preview})> nodes;
  final List<({String from, String to, String why})> edges;
  final String? selectedId;
  final ValueChanged<String> onTapNode;

  const _GraphCanvas({
    required this.nodes,
    required this.edges,
    required this.selectedId,
    required this.onTapNode,
  });

  Map<String, Offset> _positions(Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 34;
    final pos = <String, Offset>{};
    for (var i = 0; i < nodes.length; i++) {
      if (nodes.length == 1) {
        pos[nodes[i].id] = centre;
      } else {
        final angle = -math.pi / 2 + (2 * math.pi * i / nodes.length);
        // Alternate radii so labels do not collide on dense graphs.
        final r = nodes.length > 10 && i.isOdd ? radius * 0.62 : radius;
        pos[nodes[i].id] =
            centre + Offset(math.cos(angle) * r, math.sin(angle) * r);
      }
    }
    return pos;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 320,
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.r16),
        border: Border.all(color: P.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, 320);
          final pos = _positions(size);
          return GestureDetector(
            onTapDown: (details) {
              String? best;
              var bestDist = 44.0;
              for (final e in pos.entries) {
                final d = (e.value - details.localPosition).distance;
                if (d < bestDist) {
                  bestDist = d;
                  best = e.key;
                }
              }
              if (best != null) onTapNode(best);
            },
            child: CustomPaint(
              size: size,
              painter: _GraphPainter(
                nodes: nodes,
                edges: edges,
                positions: pos,
                selectedId: selectedId,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _GraphPainter extends CustomPainter {
  final List<({String id, String label, String? kind, String preview})> nodes;
  final List<({String from, String to, String why})> edges;
  final Map<String, Offset> positions;
  final String? selectedId;

  _GraphPainter({
    required this.nodes,
    required this.edges,
    required this.positions,
    required this.selectedId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final edgePaint = Paint()
      ..color = P.accent.withValues(alpha: 0.35)
      ..strokeWidth = 1.4;
    for (final e in edges) {
      final a = positions[e.from];
      final b = positions[e.to];
      if (a != null && b != null) canvas.drawLine(a, b, edgePaint);
    }
    for (final n in nodes) {
      final c = positions[n.id];
      if (c == null) continue;
      final selected = n.id == selectedId;
      canvas.drawCircle(
        c,
        selected ? 13 : 10,
        Paint()..color = selected ? P.accent : P.accentSoft,
      );
      canvas.drawCircle(
        c,
        selected ? 13 : 10,
        Paint()
          ..color = P.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2.4 : 1.4,
      );
      final label =
          n.label.length > 18 ? '${n.label.substring(0, 18)}…' : n.label;
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: P.ink,
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 110);
      tp.paint(canvas, c + Offset(-tp.width / 2, 14));
    }
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
      old.nodes != nodes ||
      old.edges != edges ||
      old.selectedId != selectedId ||
      old.positions != positions;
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
