/// Models for the mobile surfaces the dashboard grew for the 92-screen
/// design: activity, background work, commitments, rooms, devices,
/// device sharing, file checkpoints, the memory graph, and the
/// per-session link, search, and media routes.
///
/// Every field here is one the backend actually sends. Where delivery
/// does not exist yet (push), the record says so and so does the UI.
library;

import 'session_title.dart';

Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};

List<Map<String, dynamic>> _maps(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is Map) e.cast<String, dynamic>()
      ]
    : const [];

List<String> _strings(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is String) e
      ]
    : const [];

int _int(Object? v) => v is num ? v.toInt() : 0;

/// One run row in the activity and background feeds.
class ActivityRun {
  final String id;
  final String status;
  final int createdMs;
  final String title;
  final String link;
  final String? agent;

  const ActivityRun({
    required this.id,
    required this.status,
    required this.createdMs,
    required this.title,
    required this.link,
    this.agent,
  });

  factory ActivityRun.fromJson(Map<String, dynamic> j) => ActivityRun(
        id: j['id']?.toString() ?? '',
        status: j['status']?.toString() ?? '',
        createdMs: _int(j['created_ms']),
        title: j['title']?.toString() ?? '',
        link: j['link']?.toString() ?? '',
        agent: j['agent']?.toString(),
      );

  String get displayTitle => readableSessionTitle(title, id: id);
}

/// One scheduled job row in the activity and background feeds.
class ActivityJob {
  final String id;
  final String task;
  final String agent;
  final bool paused;
  final int? lastRunMs;

  const ActivityJob({
    required this.id,
    required this.task,
    required this.agent,
    required this.paused,
    required this.lastRunMs,
  });

  factory ActivityJob.fromJson(Map<String, dynamic> j) => ActivityJob(
        id: j['id']?.toString() ?? '',
        task: j['task']?.toString() ?? '',
        agent: j['agent']?.toString() ?? '',
        paused: j['paused'] == true,
        lastRunMs: j['last_run_ms'] is num ? _int(j['last_run_ms']) : null,
      );
}

/// `GET /api/activity`: needs-you first, then running, finished, upcoming.
class ActivityFeed {
  final List<ActivityRun> needsYou;
  final List<ActivityRun> running;
  final List<ActivityRun> finished;
  final List<ActivityJob> upcoming;

  const ActivityFeed({
    required this.needsYou,
    required this.running,
    required this.finished,
    required this.upcoming,
  });

  factory ActivityFeed.fromJson(Map<String, dynamic> j) => ActivityFeed(
        needsYou: [
          for (final r in _maps(j['needs_you'])) ActivityRun.fromJson(r)
        ],
        running: [for (final r in _maps(j['running'])) ActivityRun.fromJson(r)],
        finished: [
          for (final r in _maps(j['finished'])) ActivityRun.fromJson(r)
        ],
        upcoming: [
          for (final r in _maps(j['upcoming'])) ActivityJob.fromJson(r)
        ],
      );

  bool get isQuiet =>
      needsYou.isEmpty &&
      running.isEmpty &&
      finished.isEmpty &&
      upcoming.isEmpty;
}

/// `GET /api/background`: live runs, turn-child processes, scheduled jobs.
class BackgroundWork {
  final List<ActivityRun> runs;
  final List<({String runId, int pid})> processes;
  final List<ActivityJob> scheduled;

  const BackgroundWork({
    required this.runs,
    required this.processes,
    required this.scheduled,
  });

  factory BackgroundWork.fromJson(Map<String, dynamic> j) => BackgroundWork(
        runs: [for (final r in _maps(j['runs'])) ActivityRun.fromJson(r)],
        processes: [
          for (final p in _maps(j['processes']))
            (runId: p['run_id']?.toString() ?? '', pid: _int(p['pid'])),
        ],
        scheduled: [
          for (final r in _maps(j['scheduled'])) ActivityJob.fromJson(r)
        ],
      );

  bool get isQuiet => runs.isEmpty && processes.isEmpty && scheduled.isEmpty;
}

/// One goal or habit from `/api/commitments`.
class Commitment {
  final String id;
  final String kind; // goal | habit
  final String title;
  final String detail;
  final String status;
  final String schedule;
  final int streak;
  final int? lastCheckinMs;
  final int createdMs;

  const Commitment({
    required this.id,
    required this.kind,
    required this.title,
    required this.detail,
    required this.status,
    required this.schedule,
    required this.streak,
    required this.lastCheckinMs,
    required this.createdMs,
  });

  factory Commitment.fromJson(Map<String, dynamic> j) => Commitment(
        id: j['id']?.toString() ?? '',
        kind: j['kind']?.toString() ?? 'goal',
        title: j['title']?.toString() ?? '',
        detail: j['detail']?.toString() ?? '',
        status: j['status']?.toString() ?? 'active',
        schedule: j['schedule']?.toString() ?? '',
        streak: _int(j['streak']),
        lastCheckinMs:
            j['last_checkin_ms'] is num ? _int(j['last_checkin_ms']) : null,
        createdMs: _int(j['created_ms']),
      );

  bool get isHabit => kind == 'habit';

  bool get checkedInToday {
    final last = lastCheckinMs;
    if (last == null) return false;
    final now = DateTime.now();
    final then = DateTime.fromMillisecondsSinceEpoch(last);
    return now.year == then.year &&
        now.month == then.month &&
        now.day == then.day;
  }
}

/// One message in a room, with who it routed to.
class RoomMessage {
  final String id;
  final String from;
  final String text;
  final List<String> routedTo;
  final int tsMs;

  const RoomMessage({
    required this.id,
    required this.from,
    required this.text,
    required this.routedTo,
    required this.tsMs,
  });

  factory RoomMessage.fromJson(Map<String, dynamic> j) => RoomMessage(
        id: j['id']?.toString() ?? '',
        from: j['from']?.toString() ?? 'you',
        text: j['text']?.toString() ?? '',
        routedTo: _strings(j['routed_to']),
        tsMs: _int(j['ts_ms']),
      );
}

/// One group room from `/api/rooms`. The store keeps messages and
/// routing only; an agent answering is a normal run, never invented
/// here, and there is no poll.
class Room {
  final String id;
  final String title;
  final String purpose;
  final List<String> members;
  final String lead;
  final String whoAnswers; // everyone | lead | automatic
  final List<RoomMessage> messages;
  final int createdMs;

  const Room({
    required this.id,
    required this.title,
    required this.purpose,
    required this.members,
    required this.lead,
    required this.whoAnswers,
    required this.messages,
    required this.createdMs,
  });

  factory Room.fromJson(Map<String, dynamic> j) => Room(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        purpose: j['purpose']?.toString() ?? '',
        members: _strings(j['members']),
        lead: j['lead']?.toString() ?? '',
        whoAnswers: j['who_answers']?.toString() ?? 'lead',
        messages: [
          for (final m in _maps(j['messages'])) RoomMessage.fromJson(m)
        ],
        createdMs: _int(j['created_ms']),
      );

  String get whoAnswersLabel => switch (whoAnswers) {
        'everyone' => 'Everyone answers',
        'automatic' => 'Automatic',
        _ => lead.isEmpty ? 'Lead answers' : '$lead answers',
      };
}

/// One registered device from `/api/devices`. Registration is stored;
/// there is no push relay yet, so [delivery] reads `registered_only`
/// and the UI labels it exactly that.
class RegisteredDevice {
  final String id;
  final String name;
  final String platform;
  final String delivery;

  /// fcm | apns | local (a local install id, not a push token).
  final String tokenKind;
  final Map<String, dynamic> preferences;
  final int createdMs;
  final int updatedMs;

  const RegisteredDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.delivery,
    this.tokenKind = 'local',
    required this.preferences,
    required this.createdMs,
    required this.updatedMs,
  });

  factory RegisteredDevice.fromJson(Map<String, dynamic> j) => RegisteredDevice(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'phone',
        platform: j['platform']?.toString() ?? '',
        delivery: j['delivery']?.toString() ?? 'registered_only',
        tokenKind: j['token_kind']?.toString() ?? 'local',
        preferences: _map(j['preferences']),
        createdMs: _int(j['created_ms']),
        updatedMs: _int(j['updated_ms']),
      );

  bool get registeredOnly => delivery == 'registered_only';
}

/// `GET /api/push/status`: whether the server can actually deliver a
/// push today, and what credential is missing when it cannot.
class PushStatus {
  final bool fcmConfigured;
  final List<String> fcmMissing;
  final bool apnsConfigured;
  final List<String> apnsMissing;
  final int devicesRegistered;
  final int devicesReachable;
  final String delivery;

  const PushStatus({
    required this.fcmConfigured,
    required this.fcmMissing,
    required this.apnsConfigured,
    required this.apnsMissing,
    required this.devicesRegistered,
    required this.devicesReachable,
    required this.delivery,
  });

  factory PushStatus.fromJson(Map<String, dynamic> j) {
    List<String> missing(String key) => [
          for (final v in (_map(j[key])['missing'] as List?) ?? [])
            v.toString(),
        ];
    return PushStatus(
      fcmConfigured: _map(j['fcm'])['configured'] == true,
      fcmMissing: missing('fcm'),
      apnsConfigured: _map(j['apns'])['configured'] == true,
      apnsMissing: missing('apns'),
      devicesRegistered: _int(j['devices_registered']),
      devicesReachable: _int(j['devices_reachable']),
      delivery: j['delivery']?.toString() ?? 'registered_only',
    );
  }

  bool get ready => delivery == 'ready';

  /// One honest line for screens: what works, what is missing.
  String get summary {
    if (ready) {
      return 'Push is ready: $devicesReachable of $devicesRegistered '
          'registered devices can receive one.';
    }
    final missing = [...fcmMissing, ...apnsMissing];
    return 'Push is registered only. '
        '${missing.isEmpty ? 'No registered device has a push token yet.' : 'Missing on the server: ${missing.join('; ')}.'} '
        'Alerts here are local notifications while the app polls.';
  }
}

/// One sharing category from `/api/device-sharing`.
class SharingCategory {
  final String name;
  final bool enabled;
  final String precision;
  final String retention;

  const SharingCategory({
    required this.name,
    required this.enabled,
    required this.precision,
    required this.retention,
  });

  String get label => switch (name) {
        'calendar' => 'Calendar',
        'contacts' => 'Contacts',
        'health' => 'Health',
        'location' => 'Location',
        _ => name,
      };
}

/// The whole `/api/device-sharing` state, in the backend's fixed order.
class DeviceSharing {
  final List<SharingCategory> categories;

  const DeviceSharing(this.categories);

  static const order = ['calendar', 'contacts', 'health', 'location'];

  factory DeviceSharing.fromJson(Map<String, dynamic> j) {
    final cats = _map(j['categories']);
    return DeviceSharing([
      for (final name in order)
        SharingCategory(
          name: name,
          enabled: _map(cats[name])['enabled'] == true,
          precision: _map(cats[name])['precision']?.toString() ??
              (name == 'location' ? 'area' : 'full'),
          retention:
              _map(cats[name])['retention']?.toString() ?? 'until_deleted',
        ),
    ]);
  }
}

/// One file in a safewrite checkpoint review.
class CheckpointFile {
  final String path;
  final bool existed;
  final bool kept;

  const CheckpointFile({
    required this.path,
    required this.existed,
    required this.kept,
  });

  factory CheckpointFile.fromJson(Map<String, dynamic> j) => CheckpointFile(
        path: j['path']?.toString() ?? '',
        existed: j['existed'] == true,
        kept: j['kept'] == true,
      );
}

/// One checkpoint from `GET /api/checkpoints`, with per-file review.
class FileCheckpoint {
  final String id;
  final int createdMs;
  final int ledgerSeq;
  final List<CheckpointFile> files;

  const FileCheckpoint({
    required this.id,
    required this.createdMs,
    required this.ledgerSeq,
    required this.files,
  });

  factory FileCheckpoint.fromJson(Map<String, dynamic> j) => FileCheckpoint(
        id: j['id']?.toString() ?? '',
        createdMs: _int(j['created_ms']),
        ledgerSeq: _int(j['ledger_seq']),
        files: [for (final f in _maps(j['files'])) CheckpointFile.fromJson(f)],
      );

  int get unreviewed => files.where((f) => !f.kept).length;
}

/// One file's checkpoint diff from
/// `GET /api/checkpoints/:id/diff?path=`: pre-image against current.
class CheckpointDiff {
  final String path;
  final bool existed;
  final bool currentExists;
  final bool binary;
  final bool truncated;
  final String diff;

  const CheckpointDiff({
    required this.path,
    required this.existed,
    required this.currentExists,
    required this.binary,
    required this.truncated,
    required this.diff,
  });

  factory CheckpointDiff.fromJson(Map<String, dynamic> j) => CheckpointDiff(
        path: j['path']?.toString() ?? '',
        existed: j['existed'] == true,
        currentExists: j['current_exists'] == true,
        binary: j['binary'] == true,
        truncated: j['truncated'] == true,
        diff: j['diff']?.toString() ?? '',
      );
}

/// `GET /api/memory/graph`: nodes, and edges that only ever state a
/// shared fact about the two records.
class MemoryGraph {
  final String namespace;
  final List<({String id, String label, String? kind, String preview})> nodes;
  final List<({String from, String to, String why})> edges;

  const MemoryGraph({
    required this.namespace,
    required this.nodes,
    required this.edges,
  });

  factory MemoryGraph.fromJson(Map<String, dynamic> j) => MemoryGraph(
        namespace: j['namespace']?.toString() ?? 'anonymous',
        nodes: [
          for (final n in _maps(j['nodes']))
            (
              id: n['id']?.toString() ?? '',
              label: n['label']?.toString() ?? '',
              kind: n['kind']?.toString(),
              preview: n['preview']?.toString() ?? '',
            ),
        ],
        edges: [
          for (final e in _maps(j['edges']))
            (
              from: e['from']?.toString() ?? '',
              to: e['to']?.toString() ?? '',
              why: e['why']?.toString() ?? '',
            ),
        ],
      );
}

/// `GET /api/runs/:id/media`: files, links, and media the session
/// actually named, derived from the ledger.
class RunMedia {
  final List<({String path, int tsMs})> media;
  final List<({String path, int tsMs})> files;
  final List<({String url, int tsMs})> links;

  const RunMedia(
      {required this.media, required this.files, required this.links});

  factory RunMedia.fromJson(Map<String, dynamic> j) => RunMedia(
        media: [
          for (final m in _maps(j['media']))
            (path: m['path']?.toString() ?? '', tsMs: _int(m['ts_ms'])),
        ],
        files: [
          for (final m in _maps(j['files']))
            (path: m['path']?.toString() ?? '', tsMs: _int(m['ts_ms'])),
        ],
        links: [
          for (final m in _maps(j['links']))
            (url: m['url']?.toString() ?? '', tsMs: _int(m['ts_ms'])),
        ],
      );

  bool get isEmpty => media.isEmpty && files.isEmpty && links.isEmpty;
}

/// One match from `GET /api/runs/:id/search?q=`.
class RunSearchMatch {
  final int seq;
  final int tsMs;
  final String text;

  const RunSearchMatch(
      {required this.seq, required this.tsMs, required this.text});

  factory RunSearchMatch.fromJson(Map<String, dynamic> j) => RunSearchMatch(
        seq: _int(j['seq']),
        tsMs: _int(j['ts_ms']),
        text: j['text']?.toString() ?? '',
      );
}
