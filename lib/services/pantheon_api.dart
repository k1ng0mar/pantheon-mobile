import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';

/// Thrown when a message is sent while a turn is already running
/// (HTTP 409 with error code TURN_IN_FLIGHT). The caller can offer to
/// queue or steer instead.
class PantheonTurnInFlightException extends PantheonApiException {
  PantheonTurnInFlightException(String body) : super(409, body);
  @override
  String toString() => 'A turn is already running in this session.';
}

/// Thrown when a run can't be retried because it's parked on an
/// approval (HTTP 409 with error code RUN_PARKED).
class PantheonRetryParkedException extends PantheonApiException {
  PantheonRetryParkedException(String body) : super(409, body);
  @override
  String toString() => 'Parked on approval, grant or deny it first.';
}

/// Thrown when a new turn is refused because the run's goal iteration
/// cap is exhausted (HTTP 409 with error code GOAL_EXHAUSTED). The
/// server's message is surfaced verbatim.
class PantheonGoalExhaustedException extends PantheonApiException {
  PantheonGoalExhaustedException(String body) : super(409, body);
  @override
  String toString() =>
      body.isEmpty ? 'The goal\'s iteration cap is exhausted.' : body;
}

class PantheonApiException implements Exception {
  final int status;
  final String body;
  PantheonApiException(this.status, this.body);
  @override
  String toString() => body.isEmpty
      ? 'Pantheon API error $status'
      : 'Pantheon API error $status: $body';
}

class PantheonAuthException extends PantheonApiException {
  PantheonAuthException() : super(401, 'unauthorized');
  @override
  String toString() => 'Wrong or missing dashboard token.';
}

/// A 404 from an endpoint the app knows but the dashboard doesn't:
/// the server is older than the app.
class PantheonStaleBackendException extends PantheonApiException {
  PantheonStaleBackendException(super.status, super.body);
  @override
  String toString() =>
      'This needs a newer dashboard, update Pantheon and try again.';
}

class PantheonUnreachableException implements Exception {
  final String message;
  PantheonUnreachableException(this.message);
  @override
  String toString() => message;
}

/// `POST /api/desktop/takeover` answered 409: another controller holds
/// the takeover lease. The body names the holder when known.
class DesktopHeldException extends PantheonApiException {
  DesktopHeldException(String body) : super(409, body);
  @override
  String toString() => body.isEmpty
      ? 'Someone else is controlling the desktop right now.'
      : 'Desktop is controlled by $body.';
}

/// How `POST /api/runs/:id/message` resolved.
enum MessageSendOutcome {
  /// The message started (or joined) a turn immediately.
  sent,

  /// A turn was in flight; the message was parked in the FIFO queue.
  queued,

  /// The running turn was redirected and the message queued behind it.
  steered,
}

class MessageSendResult {
  final MessageSendOutcome outcome;
  MessageSendResult(this.outcome);

  bool get sent => outcome == MessageSendOutcome.sent;
  bool get queued => outcome == MessageSendOutcome.queued;
  bool get steered => outcome == MessageSendOutcome.steered;
}

/// One chat-surface slash command from `GET /api/commands?surface=chat`.
class ChatCommand {
  final String name;
  final String desc;
  final String? category;

  const ChatCommand({required this.name, required this.desc, this.category});

  factory ChatCommand.fromJson(Map<String, dynamic> j) => ChatCommand(
        name: j['name']?.toString() ?? '',
        desc: j['desc']?.toString() ?? '',
        category: j['category']?.toString(),
      );

  /// Mobile-only commands that never appear in the backend registry.
  static const mobileOnly = <ChatCommand>[
    ChatCommand(name: 'cancel', desc: 'stop the running turn'),
    ChatCommand(name: 'mode', desc: 'switch plan/build: /mode [plan|build]'),
  ];

  /// Fallback curated list for dashboards that predate `GET /api/commands`
  /// (stale backend): the full mobile command set, mobile-only entries
  /// included.
  static const fallbackChatCommands = <ChatCommand>[
    ChatCommand(name: 'new', desc: 'start a new chat'),
    ChatCommand(name: 'title', desc: 'rename this session: /title <text>'),
    ChatCommand(name: 'model', desc: 'switch the default model'),
    ChatCommand(
        name: 'reasoning',
        desc: 'reasoning effort: off|minimal|low|medium|high|xhigh|max'),
    ChatCommand(name: 'todos', desc: 'session todo list'),
    ChatCommand(name: 'compress', desc: 'compress context now'),
    ChatCommand(name: 'export', desc: 'copy transcript as markdown'),
    ChatCommand(name: 'fork', desc: 'fork session at a turn: /fork [turn]'),
    ChatCommand(name: 'cancel', desc: 'stop the running turn'),
    ChatCommand(name: 'mode', desc: 'switch plan/build: /mode [plan|build]'),
    ChatCommand(name: 'clear', desc: 'clear the queued message'),
    ChatCommand(name: 'help', desc: 'list slash commands'),
    ChatCommand(name: 'approvals', desc: 'open pending approvals'),
    ChatCommand(
        name: 'approve', desc: 'approve a pending approval: /approve <n>'),
    ChatCommand(name: 'deny', desc: 'deny a pending approval: /deny <n>'),
    ChatCommand(
        name: 'steer', desc: 'redirect the running turn: /steer <text>'),
    ChatCommand(name: 'remember', desc: 'store a memory: /remember <text>'),
    ChatCommand(
        name: 'learn',
        desc: 'save a lesson for future sessions: /learn <text>'),
    ChatCommand(name: 'team', desc: 'use an agent team: /team <id> [task]'),
    ChatCommand(name: 'swarm', desc: 'launch a swarm: /swarm <task>'),
    ChatCommand(
        name: 'yank',
        desc: 'copy last answer (or its Nth code block): /yank [n]'),
    ChatCommand(name: 'history', desc: 'recent sessions'),
    ChatCommand(name: 'runs', desc: 'recent sessions'),
    ChatCommand(name: 'stats', desc: 'usage stats'),
    ChatCommand(name: 'sessions', desc: 'session list'),
    ChatCommand(name: 'resume', desc: 'resume a session: /resume <id>'),
    ChatCommand(name: 'undo', desc: 'drop the last turn: /undo'),
    ChatCommand(name: 'reset', desc: 'reset the session transcript: /reset'),
    ChatCommand(
        name: 'checkpoint', desc: 'save a checkpoint: /checkpoint [name]'),
    ChatCommand(name: 'checkpoints', desc: 'list saved checkpoints'),
    ChatCommand(name: 'restore', desc: 'restore a checkpoint: /restore <name>'),
    ChatCommand(
        name: 'goal',
        desc: 'run goal: /goal [text] | /goal clear | /goal iterations <n>'),
    ChatCommand(name: 'btw', desc: 'start a background task: /btw <prompt>'),
    ChatCommand(name: 'bg', desc: 'background tasks: /bg [id]'),
  ];

  /// The mobile curated list: the backend's chat commands plus the
  /// mobile-only ones, deduped by name (a backend entry always wins).
  static List<ChatCommand> mergeWithMobile(List<ChatCommand> backend) {
    final seen = <String>{for (final c in backend) c.name};
    return [
      ...backend,
      for (final c in mobileOnly)
        if (!seen.contains(c.name)) c,
    ];
  }
}

/// HTTP client for the Pantheon dashboard API
/// (`pantheon dashboard --bind 0.0.0.0 --port 7171`).
class PantheonApi {
  PantheonApi({required this.baseUrl, required this.token});

  final String baseUrl;
  final String token;

  /// Fired after every successful `PUT /api/config`, so widgets showing
  /// profile-dependent state (avatars, active names) can re-resolve
  /// without a restart. Static so a PUT through one api instance
  /// notifies listeners holding any other instance.
  static final _configChanged = StreamController<void>.broadcast();

  /// Stream of config-change notifications (see [_configChanged]).
  static Stream<void> get configChanged => _configChanged.stream;

  static const _timeout = Duration(seconds: 15);

  Map<String, String> get _headers => {'x-pantheon-token': token};

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base$path').replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _get(String path,
      [Map<String, String>? query]) async {
    http.Response res;
    try {
      res = await http
          .get(_uri(path, query), headers: _headers)
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    return _decode(res, path);
  }

  Future<Map<String, dynamic>> _post(String path,
      [Map<String, dynamic>? body]) async {
    http.Response res;
    try {
      res = await http
          .post(_uri(path),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body ?? {}))
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    return _decode(res, path);
  }

  Future<Map<String, dynamic>> _put(String path,
      [Map<String, dynamic>? body]) async {
    http.Response res;
    try {
      res = await http
          .put(_uri(path),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body ?? {}))
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    return _decode(res, path);
  }

  Future<Map<String, dynamic>> _delete(String path) async {
    http.Response res;
    try {
      res = await http.delete(_uri(path), headers: _headers).timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    return _decode(res, path);
  }

  Future<Map<String, dynamic>> _patch(String path,
      [Map<String, dynamic>? body]) async {
    http.Response res;
    try {
      res = await http
          .patch(_uri(path),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body ?? {}))
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    return _decode(res, path);
  }

  /// Raw-bytes GET for download endpoints (config export, run export).
  Future<List<int>> _getBytes(String path, [Map<String, String>? query]) async {
    http.Response res;
    try {
      res = await http
          .get(_uri(path, query), headers: _headers)
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    if (res.statusCode == 401) throw PantheonAuthException();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PantheonApiException(res.statusCode, _serverMessage(res.body));
    }
    return res.bodyBytes;
  }

  Map<String, dynamic> _decode(http.Response res, String path) {
    if (res.statusCode == 401) throw PantheonAuthException();
    if (res.statusCode == 404 && _isNewRunEndpoint(path)) {
      // New run-control endpoints (rewind/reset/checkpoints/restore/
      // goal/btw/background-tasks): a 404 carrying the dashboard's
      // machine error code means the resource is missing (unknown run,
      // unknown checkpoint, CHECKPOINT_NOT_FOUND); a codeless 404
      // means the backend predates the endpoint.
      if (_serverCode(res.body) != null) {
        throw PantheonApiException(res.statusCode, _serverMessage(res.body));
      }
      throw PantheonStaleBackendException(
          res.statusCode, _serverMessage(res.body));
    }
    if (res.statusCode == 404 && _isNewEndpoint(path)) {
      throw PantheonStaleBackendException(
          res.statusCode, _serverMessage(res.body));
    }
    if (res.statusCode == 409) {
      final msg = _serverMessage(res.body);
      switch (_serverCode(res.body)) {
        case 'TURN_IN_FLIGHT':
          throw PantheonTurnInFlightException(msg);
        case 'RUN_PARKED':
          throw PantheonRetryParkedException(msg);
        case 'GOAL_EXHAUSTED':
          throw PantheonGoalExhaustedException(msg);
        default:
          throw PantheonApiException(res.statusCode, msg);
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PantheonApiException(res.statusCode, _serverMessage(res.body));
    }
    final v = jsonDecode(res.body);
    return v is Map ? v.cast<String, dynamic>() : {'value': v};
  }

  /// Endpoints added after the app's first release: a 404 from one of
  /// these almost always means the dashboard is older than the app, not
  /// that the resource is missing.
  static bool _isNewEndpoint(String path) {
    return path.contains('/api/link-preview') ||
        path.contains('/api/browser/') ||
        path.contains('/api/oauth/status') ||
        path.contains('/api/desktop/') ||
        path.contains('/api/logins') ||
        path.contains('/api/plugins/import') ||
        path.contains('/api/projects') ||
        path.contains('/retry') ||
        path.contains('/kill') ||
        path.contains('/pin') ||
        path.contains('/archive') ||
        path.contains('/project') ||
        path.contains('/api/approvals/grants') ||
        path.contains('/api/commands') ||
        path.contains('/api/health') ||
        path.contains('/api/voice/') ||
        RegExp(r'/api/runs/[^/]+/queue/\d+').hasMatch(path);
  }

  /// The run-control endpoints (rewind/reset/checkpoints/restore/goal/
  /// btw/background-tasks). Unlike [_isNewEndpoint], these 404 with a
  /// machine error code for genuinely missing resources (unknown run,
  /// CHECKPOINT_NOT_FOUND), so the 404 handler only treats a codeless
  /// 404 as a stale backend.
  static bool _isNewRunEndpoint(String path) {
    return RegExp(r'/api/runs/[^/]+/'
                r'(rewind|reset|checkpoints|restore|goal|btw|background-tasks|link|search|media)$')
            .hasMatch(path) ||
        path.contains('/api/background-tasks/') ||
        path == '/api/activity' ||
        path == '/api/background' ||
        path == '/api/memory/graph' ||
        path.startsWith('/api/commitments') ||
        path.startsWith('/api/rooms') ||
        path.startsWith('/api/devices') ||
        path.startsWith('/api/device-sharing') ||
        path.startsWith('/api/device-data/') ||
        path.startsWith('/api/push/') ||
        path.startsWith('/api/checkpoints');
  }

  /// The dashboard wraps errors as {"ok": false, "error": {"code": "...",
  /// "message": "..."}}, extract the machine code for typed 409 handling.
  static String? _serverCode(String body) {
    try {
      final v = jsonDecode(body);
      if (v is Map) {
        final err = v['error'];
        if (err is Map && err['code'] is String) {
          return err['code'] as String;
        }
      }
    } catch (_) {}
    return null;
  }

  /// The dashboard wraps errors as {"ok": false, "error": {"code": "...",
  /// "message": "..."}}, surface the real message instead of a raw body dump.
  static String _serverMessage(String body) {
    try {
      final v = jsonDecode(body);
      if (v is Map) {
        final err = v['error'];
        if (err is Map && err['message'] is String) {
          return err['message'] as String;
        }
        if (v['message'] is String) return v['message'] as String;
      }
    } catch (_) {}
    return body.length > 200 ? '${body.substring(0, 200)}...' : body;
  }

  Future<Overview> overview() async =>
      Overview.fromJson(await _get('/api/overview'));

  Future<GatewayStatus> gatewayStatus() async =>
      GatewayStatus.fromJson(await _get('/api/gateway/status'));

  /// `GET /api/health/channels`: per-channel health the gateway
  /// daemon reports (connected/degraded/dead, last error, last
  /// successful poll). Empty when no daemon has reported a channel.
  Future<List<ChannelHealth>> channelHealth() async {
    final j = await _get('/api/health/channels');
    final list = (j['channels'] as List?) ?? [];
    return [
      for (final c in list)
        if (c is Map) ChannelHealth.fromJson(c.cast<String, dynamic>()),
    ];
  }

  // ------------------------------------------------------------------
  // Health
  // ------------------------------------------------------------------

  /// System health: prefers `GET /api/health` (`pantheon.health/v1`). When
  /// the dashboard predates the endpoint its 404 surfaces as
  /// [PantheonStaleBackendException] and a report is composed client-side
  /// from existing endpoints instead. Anything that cannot actually be
  /// checked becomes `unknown`/`skipped`, never a fake `healthy`.
  Future<HealthReport> healthReport() async {
    try {
      return HealthReport.fromJson(await _get('/api/health'));
    } on PantheonStaleBackendException {
      return _composeHealthFallback();
    }
  }

  HealthCheck _hcPass(String id, String summary,
          {String details = '',
          String impact = '',
          String remediation = '',
          String severity = 'info'}) =>
      HealthCheck(
          id: id,
          status: 'passed',
          severity: severity,
          summary: summary,
          details: details,
          impact: impact,
          remediation: remediation,
          durationNs: 0);

  HealthCheck _hcFail(String id, String summary,
          {String severity = 'warning',
          String details = '',
          String impact = '',
          String remediation = ''}) =>
      HealthCheck(
          id: id,
          status: 'failed',
          severity: severity,
          summary: summary,
          details: details,
          impact: impact,
          remediation: remediation,
          durationNs: 0);

  HealthCheck _hcSkip(String id, String summary) => HealthCheck(
      id: id,
      status: 'skipped',
      severity: 'info',
      summary: summary,
      details: '',
      impact: '',
      remediation: '',
      durationNs: 0);

  HealthIssue _hIssue(
          {required String id,
          required String subsystem,
          required String severity,
          required String title,
          required String detail,
          required String hint}) =>
      HealthIssue(
          id: id,
          subsystem: subsystem,
          severity: severity,
          title: title,
          detail: detail,
          hint: hint);

  /// critical failure -> down; any failure -> review; a pass and no
  /// failures -> healthy; otherwise (all skipped / not applicable) ->
  /// unknown.
  HealthStatus _rollUp(List<HealthCheck> checks) {
    if (checks.any((c) => c.failed && c.severity == 'critical')) {
      return HealthStatus.down;
    }
    if (checks.any((c) => c.failed)) return HealthStatus.review;
    if (checks.any((c) => c.passed)) return HealthStatus.healthy;
    return HealthStatus.unknown;
  }

  SubsystemHealth _unknownSubsystem(
          String id, String title, String subtitle, String reason) =>
      SubsystemHealth(
          id: id,
          title: title,
          subtitle: subtitle,
          status: HealthStatus.unknown,
          checks: [_hcSkip('$id.unreachable', reason)]);

  HealthStatus _overallOf(List<SubsystemHealth> subsystems) {
    if (subsystems.any((s) => s.status == HealthStatus.down)) {
      return HealthStatus.down;
    }
    if (subsystems.any((s) => s.status == HealthStatus.review)) {
      return HealthStatus.review;
    }
    if (subsystems.any((s) => s.status == HealthStatus.unknown)) {
      return HealthStatus.unknown;
    }
    return HealthStatus.healthy;
  }

  Future<HealthReport> _composeHealthFallback() async {
    final issues = <HealthIssue>[];
    final subsystems = <SubsystemHealth>[
      await _fbRuntime(issues),
      await _fbProviders(issues),
      await _fbMemory(issues),
      await _fbTools(issues),
      await _fbSecurity(issues),
      await _fbConfig(issues),
    ];
    final overall = _overallOf(subsystems);
    final core = subsystems.firstWhere((s) => s.id == 'runtime',
        orElse: () => _unknownSubsystem(
            'runtime', 'Runtime & execution', '', 'unreachable'));
    final n = issues.length;
    final summary = n == 0
        ? (overall == HealthStatus.healthy
            ? 'All subsystems healthy.'
            : 'Some subsystems could not be checked.')
        : '$n ${n == 1 ? 'issue needs' : 'issues need'} attention.';
    return HealthReport(
      schema: 'pantheon.health/v1',
      generatedAt: DateTime.now().toUtc().toIso8601String(),
      overall: overall,
      summary: summary,
      coreRuntimeStatus: core.status,
      coreRuntimeLabel: core.status.label,
      issueCount: n,
      subsystems: subsystems,
      issues: issues,
    );
  }

  Future<SubsystemHealth> _fbRuntime(List<HealthIssue> issues) async {
    const id = 'runtime';
    final checks = <HealthCheck>[];
    try {
      final gw = await gatewayStatus();
      if (gw.running) {
        checks.add(_hcPass('$id.gateway', 'Gateway service is running',
            details: 'Detected: ${gw.detected}'
                '${gw.installed == null ? '' : ', installed: ${gw.installed}'}'));
      } else {
        checks.add(_hcFail('$id.gateway', 'Gateway service is not running',
            severity: 'critical',
            impact: 'Scheduled jobs and the always-on service are down.',
            remediation: 'Restart the gateway from More → Gateway.'));
        issues.add(_hIssue(
            id: '$id.gateway',
            subsystem: id,
            severity: 'error',
            title: 'Gateway is not running',
            detail: 'The always-on gateway service is stopped.',
            hint: 'Restart it from More → Gateway.'));
      }
    } catch (_) {
      return _unknownSubsystem(
          id,
          'Runtime & execution',
          'Engine, lifecycle, recovery',
          'Gateway status could not be reached.');
    }
    try {
      final o = await overview();
      checks.add(_hcPass('$id.api', 'Dashboard API is reachable',
          details: '${o.totalRuns} runs recorded.'));
    } catch (_) {
      checks.add(_hcSkip('$id.api', 'Dashboard overview is unreachable.'));
    }
    return SubsystemHealth(
        id: id,
        title: 'Runtime & execution',
        subtitle: 'Engine, lifecycle, recovery',
        status: _rollUp(checks),
        checks: checks);
  }

  Future<SubsystemHealth> _fbProviders(List<HealthIssue> issues) async {
    const id = 'providers';
    const excluded = {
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
    String? s(Object? v) => v is String && v.isNotEmpty ? v : null;
    final checks = <HealthCheck>[];
    late ConfigDoc doc;
    try {
      doc = await getConfig();
    } catch (_) {
      return _unknownSubsystem(
          id,
          'Models & providers',
          'Authentication, connectivity, routing',
          'Config could not be loaded.');
    }
    Set<String> keySet = {};
    try {
      keySet = (await envKeys()).map((k) => k.key).toSet();
    } catch (_) {
      // Key presence then degrades to "unknown" per slot below.
    }
    final keysLoaded = keySet.isNotEmpty;
    var slots = 0;
    for (final entry in doc.values.entries) {
      if (entry.value is! Map) continue;
      final section = entry.key.toString();
      if (excluded.contains(section)) continue;
      final m = (entry.value as Map).cast<String, dynamic>();
      final provider = s(m['provider']);
      final model = s(m['model']);
      if (provider == null && model == null) continue;
      slots++;
      final slotId = section.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      final label = section == 'model'
          ? 'Default'
          : section.replaceAll('_', ' ').toUpperCase();
      final env = s(m['api_key_env']);
      if (env == null) {
        checks.add(_hcPass('$id.$slotId.key',
            '$label: no credential required by configuration'));
      } else if (!keysLoaded) {
        checks.add(_hcSkip('$id.$slotId.key',
            '$label: credential $env could not be verified (key list unreachable).'));
      } else if (keySet.contains(env)) {
        checks.add(_hcPass(
            '$id.$slotId.key', '$label: credential $env is configured'));
      } else {
        checks.add(_hcFail(
            '$id.$slotId.key', '$label: credential $env is not configured',
            severity: 'warning',
            impact: 'Requests through ${provider ?? model} may fail.',
            remediation: 'Add $env under More → Keys.'));
        issues.add(_hIssue(
            id: '$id.$slotId.key',
            subsystem: id,
            severity: 'warning',
            title: 'Provider credential missing',
            detail:
                'The $label model slot expects \$$env, which is not configured.',
            hint: 'Add it under More → Keys.'));
      }
    }
    if (slots == 0) {
      checks.add(_hcFail('$id.slots', 'No model providers configured',
          severity: 'error',
          impact: 'The agent has no model to run on.',
          remediation: 'Configure a provider under More → Models.'));
      issues.add(_hIssue(
          id: '$id.slots',
          subsystem: id,
          severity: 'error',
          title: 'No model providers configured',
          detail:
              'No model slots with a provider or model were found in config.',
          hint: 'Configure one under More → Models.'));
    }
    checks.add(_hcSkip('$id.auth_probe',
        'Live authentication probe requires a newer dashboard (GET /api/health).'));
    return SubsystemHealth(
        id: id,
        title: 'Models & providers',
        subtitle: 'Authentication, connectivity, routing',
        status: _rollUp(checks),
        checks: checks);
  }

  Future<SubsystemHealth> _fbMemory(List<HealthIssue> issues) async {
    const id = 'memory';
    try {
      await memoryEntries(limit: 1);
      return SubsystemHealth(
          id: id,
          title: 'Memory & storage',
          subtitle: 'SQLite, migrations, retrieval',
          status: HealthStatus.healthy,
          checks: [
            _hcPass('$id.reachable', 'Memory store is reachable'),
            _hcSkip('$id.migrations',
                'Migration state requires a newer dashboard (GET /api/health).'),
          ]);
    } catch (_) {
      return _unknownSubsystem(
          id,
          'Memory & storage',
          'SQLite, migrations, retrieval',
          'Memory store could not be reached.');
    }
  }

  Future<SubsystemHealth> _fbTools(List<HealthIssue> issues) async {
    const id = 'tools';
    final checks = <HealthCheck>[];
    late List<McpServerGroup> groups;
    late List<String> pending;
    try {
      final res = await mcpServers();
      groups = res.groups;
      pending = res.pending;
    } catch (_) {
      return _unknownSubsystem(
          id,
          'Tools & integrations',
          'Availability, dependencies, permissions',
          'MCP servers could not be loaded.');
    }
    var servers = 0;
    for (final g in groups) {
      for (final s in g.servers) {
        servers++;
        final sid = '$id.${s.name.replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';
        if (!s.enabled) {
          checks.add(HealthCheck(
              id: '$sid.disabled',
              status: 'not_applicable',
              severity: 'info',
              summary: '${s.name}: disabled',
              details: '',
              impact: '',
              remediation: '',
              durationNs: 0));
          continue;
        }
        if (!s.approved) {
          checks.add(_hcFail(sid, '${s.name}: awaiting approval',
              severity: 'warning',
              remediation: 'Approve it under More → Tools & MCP.'));
          issues.add(_hIssue(
              id: '$sid.approval',
              subsystem: id,
              severity: 'warning',
              title: 'MCP server awaiting approval',
              detail: '${s.name} is enabled but not approved.',
              hint: 'Approve it under More → Tools & MCP.'));
        }
        if (s.readiness == 'ready') {
          checks.add(_hcPass(sid, '${s.name}: ready'));
        } else {
          checks.add(_hcFail(sid, '${s.name}: readiness ${s.readiness}',
              severity: 'warning',
              remediation: 'Check More → Tools & MCP, or reload MCP servers.'));
          issues.add(_hIssue(
              id: '$sid.readiness',
              subsystem: id,
              severity: 'warning',
              title: 'MCP server not ready',
              detail: '${s.name} reports readiness "${s.readiness}".',
              hint: 'Check More → Tools & MCP.'));
        }
      }
    }
    for (final p in pending) {
      issues.add(_hIssue(
          id: '$id.pending.${p.replaceAll(RegExp(r'[^a-z0-9]+'), '_')}',
          subsystem: id,
          severity: 'warning',
          title: 'MCP server awaiting approval',
          detail: '$p is pending approval.',
          hint: 'Approve it under More → Tools & MCP.'));
    }
    if (servers == 0) {
      checks.add(_hcSkip('$id.none', 'No MCP servers configured.'));
    }
    return SubsystemHealth(
        id: id,
        title: 'Tools & integrations',
        subtitle: 'Availability, dependencies, permissions',
        status: _rollUp(checks),
        checks: checks);
  }

  Future<SubsystemHealth> _fbSecurity(List<HealthIssue> issues) async {
    const id = 'security';
    final checks = <HealthCheck>[];
    try {
      final o = await overview();
      if (o.approvalsPending > 0) {
        final n = o.approvalsPending;
        checks.add(_hcPass('$id.approvals',
            '$n ${n == 1 ? 'approval is' : 'approvals are'} waiting for your decision'));
        issues.add(_hIssue(
            id: '$id.approvals',
            subsystem: id,
            severity: 'info',
            title: 'Approvals waiting',
            detail:
                '$n ${n == 1 ? 'approval is' : 'approvals are'} waiting for your decision.',
            hint: 'Review them under More → Approvals.'));
      } else {
        checks.add(_hcPass('$id.approvals', 'No approvals pending'));
      }
    } catch (_) {
      checks
          .add(_hcSkip('$id.approvals', 'Approval queue could not be loaded.'));
    }
    try {
      final doc = await getConfig();
      final hasPolicy =
          doc.values['policy'] is Map || doc.values['permissions'] is Map;
      if (hasPolicy) {
        checks.add(_hcPass('$id.policy', 'Policy section present in config'));
      } else {
        checks.add(_hcFail('$id.policy', 'No policy section in config',
            severity: 'warning',
            remediation: 'Review the policy section under More → Configs.'));
        issues.add(_hIssue(
            id: '$id.policy',
            subsystem: id,
            severity: 'warning',
            title: 'No policy section',
            detail: 'config.toml has no [policy] or [permissions] section.',
            hint: 'Review it under More → Configs.'));
      }
    } catch (_) {
      checks.add(_hcSkip('$id.policy', 'Config could not be loaded.'));
    }
    checks.add(_hcSkip('$id.advisories',
        'Dependency advisories require a newer dashboard (GET /api/health).'));
    return SubsystemHealth(
        id: id,
        title: 'Security',
        subtitle: 'Policy, permissions, dependencies',
        status: _rollUp(checks),
        checks: checks);
  }

  Future<SubsystemHealth> _fbConfig(List<HealthIssue> issues) async {
    const id = 'config';
    try {
      final doc = await getConfig();
      return SubsystemHealth(
          id: id,
          title: 'Configuration',
          subtitle: 'Schema, paths, deprecated settings',
          status: HealthStatus.healthy,
          checks: [
            _hcPass('$id.loaded', 'Config document loaded', details: doc.path),
            _hcSkip('$id.deprecated',
                'Deprecated-setting scan requires a newer dashboard (GET /api/health).'),
          ]);
    } catch (_) {
      return _unknownSubsystem(id, 'Configuration',
          'Schema, paths, deprecated settings', 'Config could not be loaded.');
    }
  }

  Future<List<PantheonRun>> runs(
      {String? q, String? status, String? agent, int limit = 100}) async {
    final query = <String, String>{'limit': '$limit'};
    if (q != null && q.isNotEmpty) query['q'] = q;
    if (status != null && status.isNotEmpty) query['status'] = status;
    if (agent != null && agent.isNotEmpty) query['agent'] = agent;
    final j = await _get('/api/runs', query);
    final list = (j['runs'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => PantheonRun.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<PantheonRun> runDetail(String id) async =>
      PantheonRun.fromJson(await _get('/api/runs/${Uri.encodeComponent(id)}'));

  Future<List<Approval>> approvals() async {
    final j = await _get('/api/approvals');
    final list = (j['approvals'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Approval.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// Grant or deny a pending approval. `id` is the scope string from [Approval.id].
  /// On grant, `mode` names a tier from the approval's `available_tiers`
  /// (`once`/`session`/`always`); absent or null sends the plain
  /// once-grant body, matching the dashboard default.
  Future<void> decideApproval(String id, bool grant, {String? mode}) async {
    final path =
        '/api/approvals/${Uri.encodeComponent(id)}/${grant ? 'grant' : 'deny'}';
    if (grant && mode != null) {
      await _post(path, {'mode': mode});
    } else {
      await _post(path);
    }
  }

  /// Edit a parked call's arguments before deciding. The backend
  /// canonicalises and re-classifies the edited args and refuses
  /// policy-denied calls; saving does not grant. Returns the new
  /// approval id and the capabilities the edited call requires.
  Future<({String id, List<String> capabilities})> editApproval(
      String id, String args) async {
    final j = await _post(
        '/api/approvals/${Uri.encodeComponent(id)}/edit', {'args': args});
    return (
      id: j['id']?.toString() ?? '',
      capabilities: [
        for (final c in (j['capabilities'] as List?) ?? []) c.toString()
      ],
    );
  }

  /// Standing ("always") grants: `GET /api/approvals/grants`.
  /// Throws [PantheonStaleBackendException] on dashboards that predate
  /// approval tiers.
  Future<List<StandingGrant>> standingGrants() async {
    final j = await _get('/api/approvals/grants');
    final list = (j['grants'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => StandingGrant.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// Revoke one standing grant: `DELETE /api/approvals/grants/:id`.
  /// Revocation is instant on the server, the next identical call
  /// parks for approval again.
  Future<void> revokeGrant(int id) async {
    await _delete('/api/approvals/grants/$id');
  }

  Future<UsageStats> stats({int days = 30}) async =>
      UsageStats.fromJson(await _get('/api/stats', {'days': '$days'}));

  /// Dashboards already known to predate `GET /api/commands`, by base
  /// URL, so opening a session does not re-ask (or re-toast) each time.
  static final Set<String> _commandsMissingFor = {};

  /// Chat-appropriate slash commands: `GET /api/commands?surface=chat` →
  /// `{"commands": [{name, desc, category}]}` (a bare list is accepted
  /// too). A dashboard that predates the endpoint silently gets the
  /// hardcoded curated list instead of an upgrade toast on every
  /// session open.
  Future<List<ChatCommand>> chatCommands() async {
    if (_commandsMissingFor.contains(baseUrl)) {
      return ChatCommand.fallbackChatCommands;
    }
    Map<String, dynamic> j;
    try {
      j = await _get('/api/commands', {'surface': 'chat'});
    } on PantheonStaleBackendException {
      _commandsMissingFor.add(baseUrl);
      return ChatCommand.fallbackChatCommands;
    }
    final raw = j['commands'];
    final list = raw is List
        ? raw
        : (j['value'] is List ? j['value'] as List : const []);
    return list
        .whereType<Map>()
        .map((e) => ChatCommand.fromJson(e.cast<String, dynamic>()))
        .where((c) => c.name.isNotEmpty)
        .toList();
  }

  Future<List<ScheduledJob>> scheduleJobs() async {
    final j = await _get('/api/schedule/jobs');
    final list = (j['jobs'] as List?) ?? [];
    return list.whereType<Map>().map((e) {
      final envelope = e.cast<String, dynamic>();
      final job = envelope['job'];
      if (job is Map) {
        // Envelope: {"job": {...}, "last_run": ms|null,
        // "next_fire_ms": ms|null} (schedule.rs:68-84).
        return ScheduledJob.fromJson(
            Map<String, dynamic>.of(job.cast<String, dynamic>())
              ..['last_run'] = envelope['last_run']
              ..['next_fire_ms'] = envelope['next_fire_ms']);
      }
      // Flat job object (older backends).
      return ScheduledJob.fromJson(envelope);
    }).toList();
  }

  // ------------------------------------------------------------------
  // Chat: create a run, send a message into a running one.
  // ------------------------------------------------------------------

  /// Start a new run with an opening message. Returns the created run
  /// (same shape as `GET /api/runs/:id`).
  Future<PantheonRun> createRun(
      {required String message, String? title, String? agent}) async {
    final body = <String, dynamic>{'message': message};
    if (title != null && title.isNotEmpty) body['title'] = title;
    if (agent != null && agent.isNotEmpty) body['agent'] = agent;
    return PantheonRun.fromJson(await _post('/api/runs', body));
  }

  /// Send a follow-up message into a run.
  ///
  /// - 200 → [MessageSendOutcome.sent]: the turn was admitted.
  /// - 202 with `queued: true` → [MessageSendOutcome.queued]: a turn was
  ///   in flight and the message was parked in the FIFO queue.
  /// - 202 with `steered: true` → [MessageSendOutcome.steered]: the
  ///   running turn was redirected and the message queued behind it.
  /// - 409 TURN_IN_FLIGHT → [PantheonTurnInFlightException] when neither
  ///   `queue` nor `steer` was requested.
  Future<MessageSendResult> sendRunMessage(String runId, String message,
      {bool queue = false,
      bool steer = false,
      List<String> attachments = const []}) async {
    final body = <String, dynamic>{'message': message};
    if (queue) body['queue'] = true;
    if (steer) body['steer'] = true;
    if (attachments.isNotEmpty) body['attachments'] = attachments;
    final j =
        await _post('/api/runs/${Uri.encodeComponent(runId)}/message', body);
    if (j['steered'] == true) {
      return MessageSendResult(MessageSendOutcome.steered);
    }
    if (j['queued'] == true) {
      return MessageSendResult(MessageSendOutcome.queued);
    }
    return MessageSendResult(MessageSendOutcome.sent);
  }

  /// Cooperatively interrupt the running turn, if any.
  Future<void> cancelRun(String id) async {
    await _post('/api/runs/${Uri.encodeComponent(id)}/cancel');
  }

  /// Cooperative pause: the turn parks at its next boundary.
  /// Returns the run status (`paused`, or `running` while the pause
  /// is still landing at a boundary).
  Future<String> pauseRun(String id) async {
    final j = await _post('/api/runs/${Uri.encodeComponent(id)}/pause');
    return j['status']?.toString() ?? '';
  }

  /// Resume a paused run; the backend spawns the resume turn.
  Future<void> resumeRun(String id) async {
    await _post('/api/runs/${Uri.encodeComponent(id)}/resume');
  }

  /// Hard-stop the running turn: force-terminates the turn process
  /// (TERM, a short grace, then KILL). Unlike [cancelRun], the turn
  /// does not wind down cooperatively. 409 when no turn is in flight.
  Future<void> killRun(String id) async {
    await _post('/api/runs/${Uri.encodeComponent(id)}/kill');
  }

  /// Drop the queued follow-up message, if any.
  Future<void> clearQueue(String id) async {
    await _delete('/api/runs/${Uri.encodeComponent(id)}/queue');
  }

  /// Drop one queued message by its FIFO index.
  Future<void> deleteQueueItem(String id, int index) async {
    await _delete('/api/runs/${Uri.encodeComponent(id)}/queue/$index');
  }

  /// Replace the text of one queued message by its FIFO index.
  Future<void> editQueueItem(String id, int index, String text) async {
    await _patch(
        '/api/runs/${Uri.encodeComponent(id)}/queue/$index', {'text': text});
  }

  /// Retry a failed turn: the server replays the last user message as a
  /// new turn. Throws [PantheonTurnInFlightException] when a turn is
  /// already running, [PantheonRetryParkedException] when the run is
  /// parked on an approval.
  Future<void> retryRun(String id) async {
    await _post('/api/runs/${Uri.encodeComponent(id)}/retry');
  }

  /// Answer a parked `ask_user` question and resume the turn.
  Future<void> answerInput(String id, String callId, String answer) async {
    await _post('/api/runs/${Uri.encodeComponent(id)}/input',
        {'call_id': callId, 'answer': answer});
  }

  /// Submit an agent-native UI action.
  ///
  /// Posts to the existing `POST /api/runs/:id/ui-action` endpoint,
  /// which delegates to `Session::submit_ui_action`. All authorization,
  /// revision validation, replay protection, and capability checks stay
  /// server-side; this method only transports the submission and maps
  /// the response.
  ///
  /// Response contract (`pantheon-dashboard/src/ui_actions.rs`):
  /// - 200 `{outcome: 'executed', result}`, tool ran.
  /// - 200 `{outcome: 'decided', approved}`, approval recorded.
  /// - 409 `{error: {code: UI_STALE|UI_REPLAY|UI_UNKNOWN|UI_BAD_ACTION}}`
  /// - 422 `{error: {code: UI_TOOL_DENIED}}`, action valid, tool refused.
  ///
  /// Timeouts are rethrown as [PantheonUnreachableException] without a
  /// verdict: the request may already have executed server-side, so
  /// callers must reconcile via transcript polling rather than
  /// blindly retrying with a fresh nonce.
  Future<UiSubmitResult> submitUiAction(
      String runId, UiActionSubmission sub) async {
    http.Response res;
    try {
      res = await http
          .post(
            _uri('/api/runs/${Uri.encodeComponent(runId)}/ui-action'),
            headers: {..._headers, 'Content-Type': 'application/json'},
            body: jsonEncode(sub.toJson()),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    if (res.statusCode == 401) throw PantheonAuthException();
    Map<String, dynamic>? body;
    try {
      final v = jsonDecode(res.body);
      if (v is Map) body = v.cast<String, dynamic>();
    } catch (_) {}
    final code = _serverCode(res.body);
    final message = _serverMessage(res.body);
    if (res.statusCode == 200 && body != null) {
      switch (body['outcome']) {
        case 'executed':
          return UiSubmitResult.executed(body['result'] as String?);
        case 'decided':
          return UiSubmitResult.decided(body['approved'] == true);
      }
      return UiSubmitResult.error('Unexpected response.', res.statusCode);
    }
    if (res.statusCode == 409) {
      // UI_STALE: the document moved under the submission, refresh and
      // re-render. UI_REPLAY: this nonce already executed (idempotent);
      // refresh to see the result. UI_UNKNOWN/UI_BAD_ACTION: the client
      // sent a bad reference, surface as an error, not a stale refresh.
      switch (code) {
        case 'UI_STALE':
        case 'UI_REPLAY':
          return UiSubmitResult.stale(message);
        default:
          return UiSubmitResult.error(
              message.isEmpty ? 'Invalid action.' : message, res.statusCode);
      }
    }
    if (res.statusCode == 422 && code == 'UI_TOOL_DENIED') {
      return UiSubmitResult.denied(message, res.statusCode);
    }
    throw PantheonApiException(res.statusCode, message);
  }

  /// Rename a session.
  Future<void> renameRun(String id, String title) async {
    await _put('/api/runs/${Uri.encodeComponent(id)}/title', {'title': title});
  }

  /// Switch the session's agent mode ("plan" | "build"). Returns the
  /// effective mode.
  Future<String> setRunMode(String id, String mode) async {
    final j = await _post(
        '/api/runs/${Uri.encodeComponent(id)}/mode', {'mode': mode});
    return j['mode'] as String? ?? mode;
  }

  /// Compress the session's context now. Returns a human summary built
  /// from the backend's {"before","after","changed","unknown_window"}
  /// report (runs.rs:737-743).
  Future<String> compressRun(String id, {String? focus}) async {
    final j = await _post('/api/runs/${Uri.encodeComponent(id)}/compress',
        focus == null ? null : {'focus': focus});
    final before = (j['before'] as num?)?.toInt();
    final after = (j['after'] as num?)?.toInt();
    if (before == null) return 'Context compressed.';
    if (j['unknown_window'] == true) {
      return 'Context compressed (model window unknown).';
    }
    if (j['changed'] != true) {
      return 'Context already fits, no compression needed.';
    }
    if (after != null && before > 0 && after <= before) {
      final pct = (100 * (before - after) / before).round();
      return 'Context compressed: $before → $after tokens ($pct% smaller).';
    }
    return 'Context compressed.';
  }

  /// Fork the run at user turn [turn] (1-based; null = latest) into a
  /// brand-new run. Returns the new run's detail.
  Future<PantheonRun> forkRun(String id, {int? turn}) async {
    final body = <String, dynamic>{};
    if (turn != null) body['turn'] = turn;
    final j = await _post('/api/runs/${Uri.encodeComponent(id)}/fork', body);
    final newId = j['run_id'] as String?;
    if (newId == null || newId.isEmpty) {
      throw PantheonApiException(500, 'Fork returned no run_id.');
    }
    return runDetail(newId);
  }

  /// Download the session transcript as markdown bytes.
  Future<List<int>> exportRun(String id) => _getBytes(
      '/api/runs/${Uri.encodeComponent(id)}/export', {'format': 'markdown'});

  /// Delete a run from the ledger.
  Future<void> deleteRun(String id) async {
    await _delete('/api/runs/${Uri.encodeComponent(id)}');
  }

  /// Pin or unpin a run (`POST /api/runs/:id/pin {"pinned": bool}`).
  Future<void> pinRun(String id, bool pinned) async {
    await _post('/api/runs/${Uri.encodeComponent(id)}/pin', {'pinned': pinned});
  }

  /// Archive or unarchive a run (`POST /api/runs/:id/archive
  /// {"archived": bool}`). Archived runs leave the list unless
  /// `include_archived=1`.
  Future<void> archiveRun(String id, bool archived) async {
    await _post(
        '/api/runs/${Uri.encodeComponent(id)}/archive', {'archived': archived});
  }

  /// Move a run into a project (`POST /api/runs/:id/project
  /// {"project": name|null}`).
  Future<void> setRunProject(String id, String? project) async {
    await _post(
        '/api/runs/${Uri.encodeComponent(id)}/project', {'project': project});
  }

  /// List run projects (`GET /api/projects [{name, runs}]`).
  Future<List<RunProject>> getProjects() async {
    final j = await _get('/api/projects');
    final list = (j['projects'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => RunProject.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  // ------------------------------------------------------------------
  // Rewind / checkpoints / goal / background tasks: the runtime's
  // turn-control constructs, exposed over the dashboard API.
  // ------------------------------------------------------------------

  /// Rewind the last finished turn: `POST /api/runs/:id/rewind` →
  /// `{"ok": true, "rewound_turn_id", "draft"}`. 409 TURN_IN_FLIGHT
  /// when a turn is running or an approval is pending; 400 NO_TURN
  /// when there is nothing to rewind; 404 on an unknown run.
  Future<RewindResult> rewindRun(String id) async {
    final j = await _post('/api/runs/${Uri.encodeComponent(id)}/rewind');
    return RewindResult.fromJson(j);
  }

  /// Reset the run's transcript: `POST /api/runs/:id/reset` →
  /// `{"ok": true, "canceled"}`. 409 when the run is already terminal;
  /// 404 on an unknown run.
  Future<ResetResult> resetRun(String id) async {
    final j = await _post('/api/runs/${Uri.encodeComponent(id)}/reset');
    return ResetResult.fromJson(j);
  }

  /// `GET /api/runs/:id/checkpoints` →
  /// `{"checkpoints": [{"name", "turn_no", "restorable"}]}`.
  Future<List<Checkpoint>> runCheckpoints(String id) async {
    final j = await _get('/api/runs/${Uri.encodeComponent(id)}/checkpoints');
    final list = (j['checkpoints'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Checkpoint.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// Save a checkpoint: `POST /api/runs/:id/checkpoints` with
  /// `{"name"}` (empty or omitted → the server auto-names) →
  /// `{"ok": true, "name", "turn_no"}`. 400 on a bad name or no turn;
  /// 409 CHECKPOINT_EXISTS.
  Future<Checkpoint> createCheckpoint(String id, {String? name}) async {
    final body = <String, dynamic>{};
    final n = name?.trim();
    if (n != null && n.isNotEmpty) body['name'] = n;
    final j =
        await _post('/api/runs/${Uri.encodeComponent(id)}/checkpoints', body);
    return Checkpoint.fromJson(j);
  }

  /// Restore a checkpoint: `POST /api/runs/:id/restore` with
  /// `{"name"}` → `{"ok": true, "name", "rewound_to_turn"}`.
  /// 404 CHECKPOINT_NOT_FOUND; 409 TURN_IN_FLIGHT.
  Future<RestoreResult> restoreCheckpoint(String id, String name) async {
    final j = await _post(
        '/api/runs/${Uri.encodeComponent(id)}/restore', {'name': name});
    return RestoreResult.fromJson(j);
  }

  /// `GET /api/runs/:id/goal` →
  /// `{"goal": null | {"text", "iterations_used", "max_iterations"}}`.
  Future<RunGoal?> runGoal(String id) async {
    final j = await _get('/api/runs/${Uri.encodeComponent(id)}/goal');
    final g = j['goal'];
    if (g is! Map) return null;
    return RunGoal.fromJson(g.cast<String, dynamic>());
  }

  /// Set, clear, or retune the run goal. Exactly one of [text] (set,
  /// resets the iteration count), [clear] (clear), [maxIterations]
  /// (retune) should be given; the response's goal is returned when the
  /// backend includes one. 404 NO_GOAL when retuning with no goal set.
  Future<RunGoal?> setRunGoal(String id,
      {String? text, bool clear = false, int? maxIterations}) async {
    final body = <String, dynamic>{};
    if (clear) {
      body['clear'] = true;
    } else if (maxIterations != null) {
      body['max_iterations'] = maxIterations;
    } else if (text != null) {
      body['text'] = text;
    }
    final j = await _post('/api/runs/${Uri.encodeComponent(id)}/goal', body);
    final g = j['goal'];
    if (g is! Map) return null;
    return RunGoal.fromJson(g.cast<String, dynamic>());
  }

  /// Start a by-the-way background task: `POST /api/runs/:id/btw`
  /// with `{"prompt"}` → 202 `{"ok": true, "task": {...}}`.
  /// 400 on an empty prompt.
  Future<BackgroundTask> startBackgroundTask(String id, String prompt) async {
    final j = await _post(
        '/api/runs/${Uri.encodeComponent(id)}/btw', {'prompt': prompt});
    final t = j['task'];
    if (t is Map) {
      return BackgroundTask.fromJson(t.cast<String, dynamic>());
    }
    throw PantheonApiException(500, 'Background task start returned no task.');
  }

  /// `GET /api/runs/:id/background-tasks` →
  /// `{"tasks": [{"id", "status", "label", "run_id", "elapsed_s"}]}`.
  Future<List<BackgroundTask>> backgroundTasks(String id) async {
    final j =
        await _get('/api/runs/${Uri.encodeComponent(id)}/background-tasks');
    final list = (j['tasks'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => BackgroundTask.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// `GET /api/background-tasks/:task_id` → the task with `output`
  /// (null while the task is still running).
  Future<BackgroundTask> backgroundTask(String taskId) async {
    final j =
        await _get('/api/background-tasks/${Uri.encodeComponent(taskId)}');
    return BackgroundTask.fromJson(j);
  }

  // ------------------------------------------------------------------
  // Session todos
  // ------------------------------------------------------------------

  Future<List<TodoItem>> getTodos(String id) async {
    final j = await _get('/api/runs/${Uri.encodeComponent(id)}/todos');
    final list = (j['todos'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => TodoItem.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<void> saveTodos(String id, List<TodoItem> todos) async {
    await _put('/api/runs/${Uri.encodeComponent(id)}/todos',
        {'todos': todos.map((t) => t.toJson()).toList()});
  }

  // ------------------------------------------------------------------
  // Memory
  // ------------------------------------------------------------------

  Future<List<MemoryEntry>> memoryEntries({String? q, int limit = 200}) async {
    final query = <String, String>{'limit': '$limit'};
    if (q != null && q.isNotEmpty) query['q'] = q;
    final j = await _get('/api/memory', query);
    final list = (j['records'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => MemoryEntry.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<MemoryEntry> addMemory({required String text, String? kind}) async {
    final body = <String, dynamic>{'text': text};
    if (kind != null && kind.isNotEmpty) body['kind'] = kind;
    final j = await _post('/api/memory', body);
    final entry = j['entry'];
    if (entry is Map) {
      return MemoryEntry.fromJson(entry.cast<String, dynamic>());
    }
    if (j['key'] is String) {
      // Backend returns the flat entry (201, memory.rs:171-184).
      return MemoryEntry.fromJson(j);
    }
    return MemoryEntry(
        key: text.length > 40 ? '${text.substring(0, 40)}...' : text,
        value: text);
  }

  // ------------------------------------------------------------------
  // Config
  // ------------------------------------------------------------------

  Future<ConfigDoc> getConfig() async =>
      ConfigDoc.fromJson(await _get('/api/config'));

  Future<List<ConfigField>> configSchema() async {
    final j = await _get('/api/config/schema');
    final list = (j['fields'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => ConfigField.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// Apply dotted-path changes, e.g. {"model.provider": "openai"}.
  /// Returns the changed paths.
  Future<List<String>> putConfig(Map<String, dynamic> changes) async {
    final j = await _put('/api/config', {'changes': changes, 'confirm': true});
    final changed = (j['changed'] as List?) ?? [];
    _configChanged.add(null);
    return changed.map((e) => e.toString()).toList();
  }

  Future<void> importConfig(String toml) async {
    await _post('/api/config/import', {'toml': toml, 'confirm': true});
  }

  /// Persona files for an agent profile: SOUL.md / USER.md / AGENTS.md
  /// contents. Returns `{soul: {path, content}, user: {...}, agents: {...}}`;
  /// a missing file reports `{path: null, content: ""}`.
  Future<Map<String, dynamic>> profileFiles(String name) async {
    final j = await _get('/api/profiles/${Uri.encodeComponent(name)}/files');
    return j.cast<String, dynamic>();
  }

  /// Write one persona file for an agent profile. `file` is one of
  /// `soul`, `user`, `agents`. Creates the file under the profile's
  /// directory when the profile declares no path for it.
  Future<void> saveProfileFile(String name, String file, String content) async {
    await _put('/api/profiles/${Uri.encodeComponent(name)}/files',
        {'file': file, 'content': content});
  }

  /// Delete an agent profile and its settings. The backend answers 409
  /// when the profile is currently active.
  Future<void> deleteProfile(String name) async {
    await _delete('/api/profiles/${Uri.encodeComponent(name)}');
  }

  // ------------------------------------------------------------------
  // Voice providers / voices
  // ------------------------------------------------------------------

  /// What voice setup this install already has (the Server option)
  /// plus the STT/TTS provider catalogs with key presence by name.
  Future<VoiceProviders> voiceProviders() async =>
      VoiceProviders.fromJson(await _get('/api/voice/providers'));

  /// A TTS provider's pickable voices: fetched live server-side with
  /// the stored key where the provider has a list API, the fixed set
  /// where it does not. Throws with the server's message (e.g. the
  /// env var to set) when no key is configured yet.
  Future<ProviderVoiceList> providerVoices(String provider) async =>
      ProviderVoiceList.fromJson(
          await _get('/api/voice/voices/${Uri.encodeComponent(provider)}'));

  // ------------------------------------------------------------------
  // Env / keys
  // ------------------------------------------------------------------

  Future<List<EnvKey>> envKeys() async {
    final j = await _get('/api/env');
    final list = (j['keys'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => EnvKey.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<void> putEnv(String key, String value) async {
    await _put('/api/env', {
      'upserts': {key: value},
      'confirm': true,
    });
  }

  Future<void> deleteEnv(String key) async {
    await _delete('/api/env/${Uri.encodeComponent(key)}');
  }

  // ------------------------------------------------------------------
  // Website logins
  // ------------------------------------------------------------------

  /// `GET /api/logins` → masked entries. Passwords are never returned.
  Future<List<LoginEntry>> listLogins() async {
    final j = await _get('/api/logins');
    final list = (j['logins'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => LoginEntry.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// `POST /api/logins` with `{site, username, password, confirm}`.
  Future<LoginEntry> createLogin(
      String site, String username, String password) async {
    final j = await _post('/api/logins', {
      'site': site,
      'username': username,
      'password': password,
      'confirm': true,
    });
    final entry = j['login'];
    if (entry is Map) {
      return LoginEntry.fromJson(entry.cast<String, dynamic>());
    }
    // Fall back to a refresh if the shape is unexpected.
    final all = await listLogins();
    return all.firstWhere((e) => e.site == site && e.username == username,
        orElse: () => LoginEntry(id: '', site: site, username: username));
  }

  /// `PUT /api/logins/:id` with any of `{site, username, password}`.
  /// The password key is only sent when it changed.
  Future<void> updateLogin(String id,
      {String? site, String? username, String? password}) async {
    final body = <String, dynamic>{'confirm': true};
    if (site != null) body['site'] = site;
    if (username != null) body['username'] = username;
    if (password != null && password.isNotEmpty) body['password'] = password;
    await _put('/api/logins/${Uri.encodeComponent(id)}', body);
  }

  /// `DELETE /api/logins/:id`.
  Future<void> deleteLogin(String id) async {
    await _delete('/api/logins/${Uri.encodeComponent(id)}');
  }

  // ------------------------------------------------------------------
  // Logs
  // ------------------------------------------------------------------

  Future<LogTail> logs(
      {String source = 'agent',
      int tail = 200,
      String? level,
      String? grep}) async {
    final query = <String, String>{'source': source, 'tail': '$tail'};
    if (level != null && level.isNotEmpty) query['level'] = level;
    if (grep != null && grep.isNotEmpty) query['grep'] = grep;
    return LogTail.fromJson(await _get('/api/logs', query));
  }

  // ------------------------------------------------------------------
  // Skills
  // ------------------------------------------------------------------

  Future<List<Skill>> skills() async {
    final j = await _get('/api/skills');
    final list = (j['skills'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Skill.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// Toggle a skill; returns the new enabled state.
  Future<bool> toggleSkill(String name) async {
    final j = await _post('/api/skills/${Uri.encodeComponent(name)}/toggle');
    return j['enabled'] as bool? ?? true;
  }

  Future<void> importSkill(String url) async {
    await _post('/api/skills/import', {'url': url, 'confirm': true});
  }

  /// Import every SKILL.md under a GitHub repo (optional subpath).
  Future<void> importSkillRepo(String repo, {String? subpath}) async {
    final body = <String, dynamic>{'repo': repo, 'confirm': true};
    final s = subpath?.trim();
    if (s != null && s.isNotEmpty) body['subpath'] = s;
    await _post('/api/skills/import', body);
  }

  /// Import a skill from an uploaded local `.md`/`.zip` file. [uploadId]
  /// comes from [uploadAttachment].
  Future<void> importSkillUpload(String uploadId) async {
    await _post('/api/skills/import', {'upload': uploadId, 'confirm': true});
  }

  /// `/learn`: distill a lesson into a reusable skill
  /// (`POST /api/skills/learn`), not a memory note. Returns the skill name.
  Future<String> learnSkill(String text, {String? name}) async {
    final body = <String, dynamic>{'text': text};
    final n = name?.trim();
    if (n != null && n.isNotEmpty) body['name'] = n;
    final res = await _post('/api/skills/learn', body);
    final skillName = res['name'];
    return skillName == null ? 'skill' : skillName.toString();
  }

  Future<void> deleteSkill(String name) async {
    await _delete('/api/skills/${Uri.encodeComponent(name)}');
  }

  // ------------------------------------------------------------------
  // MCP
  // ------------------------------------------------------------------

  /// Returns (groups, pendingApproval, note).
  Future<({List<McpServerGroup> groups, List<String> pending, String? note})>
      mcpServers() async {
    final j = await _get('/api/mcp/servers');
    final list = (j['servers'] as List?) ?? [];
    final groups = list
        .whereType<Map>()
        .map((e) => McpServerGroup.fromJson(e.cast<String, dynamic>()))
        .toList();
    final pending =
        (j['pending_approval'] as List?)?.map((e) => e.toString()).toList() ??
            [];
    return (groups: groups, pending: pending, note: j['note'] as String?);
  }

  Future<void> addMcpServer(Map<String, dynamic> server) async {
    await _post('/api/mcp/servers', {...server, 'confirm': true});
  }

  Future<void> deleteMcpServer(String name) async {
    await _delete('/api/mcp/servers/${Uri.encodeComponent(name)}');
  }

  Future<Map<String, dynamic>> testMcpServer(String name) async {
    return await _post('/api/mcp/servers/${Uri.encodeComponent(name)}/test');
  }

  Future<void> setMcpServerEnabled(String name, bool enabled) async {
    await _post(
        '/api/mcp/servers/${Uri.encodeComponent(name)}/${enabled ? 'enable' : 'disable'}');
  }

  Future<void> reloadMcp() async {
    await _post('/api/mcp/reload');
  }

  /// Approve a server stuck in `pending_approval`. The backend requires
  /// an explicit confirmation.
  Future<void> approveMcpServer(String name) async {
    await _post('/api/mcp/servers/${Uri.encodeComponent(name)}/approve',
        {'confirm': true});
  }

  // ------------------------------------------------------------------
  // Plugins
  // ------------------------------------------------------------------

  Future<List<Plugin>> plugins() async {
    final j = await _get('/api/plugins');
    final list = (j['plugins'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Plugin.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<void> approvePlugin(String kind, String name) async {
    await _post(
        '/api/plugins/${Uri.encodeComponent(kind)}/${Uri.encodeComponent(name)}/approve');
  }

  Future<void> disablePlugin(String kind, String name) async {
    await _post(
        '/api/plugins/${Uri.encodeComponent(kind)}/${Uri.encodeComponent(name)}/disable');
  }

  /// `POST /api/plugins/import`, `{url, ref?}` →
  /// `{name, kind, version, detected_capabilities, approval_required: true}`.
  /// Imported plugins land UNAPPROVED; the user must approve before loading.
  /// A 404 (endpoint not landed yet) surfaces as PantheonStaleBackendException
  /// via [_isNewEndpoint].
  Future<Map<String, dynamic>> importPlugin(
      {required String url, String? ref}) async {
    final body = <String, dynamic>{'url': url};
    final r = ref?.trim();
    if (r != null && r.isNotEmpty) body['ref'] = r;
    return await _post('/api/plugins/import', body);
  }

  // ------------------------------------------------------------------
  // Gateway
  // ------------------------------------------------------------------

  Future<void> restartGateway() async {
    await _post('/api/gateway/restart', {'confirm': true});
  }

  // ------------------------------------------------------------------
  // Nightly repair loop
  // ------------------------------------------------------------------

  /// `GET /api/nightly/status`, enable state, reason, next/last run.
  Future<NightlyStatus> nightlyStatus() async =>
      NightlyStatus.fromJson(await _get('/api/nightly/status'));

  /// `POST /api/nightly/enabled`, `{enabled, confirm: true}`. Returns
  /// the fresh status document.
  Future<NightlyStatus> setNightlyEnabled(bool enabled) async =>
      NightlyStatus.fromJson(await _post(
          '/api/nightly/enabled', {'enabled': enabled, 'confirm': true}));

  // ------------------------------------------------------------------
  // Design studios (the Artifacts tab)
  // ------------------------------------------------------------------

  /// `GET /api/design` -> the design studios with their artboards and the
  /// gate state of each. An install with no design history returns [].
  Future<List<DesignStudio>> designStudios() async {
    try {
      final j = await _get('/api/design');
      final list = (j['studios'] as List?) ?? [];
      return list
          .whereType<Map>()
          .map((e) => DesignStudio.fromJson(e.cast<String, dynamic>()))
          .toList();
    } on PantheonApiException catch (e) {
      // A dashboard old enough not to have /api/design has no studios to
      // show; treat that the same as an empty history, not an error.
      if (e.status == 404) return const [];
      rethrow;
    }
  }

  // ------------------------------------------------------------------
  // Agent templates
  // ------------------------------------------------------------------

  /// `GET /api/agent-templates` -> the bundled template list. An older
  /// dashboard without the route returns an empty list, and the screen
  /// falls back to its own bundled copies.
  Future<List<AgentTemplate>> agentTemplates() async {
    try {
      final j = await _get('/api/agent-templates');
      final list = (j['templates'] as List?) ?? [];
      return list
          .whereType<Map>()
          .map((e) => AgentTemplate.fromJson(e.cast<String, dynamic>()))
          .toList();
    } on PantheonApiException catch (e) {
      if (e.status == 404) return const [];
      rethrow;
    }
  }

  // ------------------------------------------------------------------
  // Ideas (proposed by the nightly pass)
  // ------------------------------------------------------------------

  /// `GET /api/ideas` → the idea list.
  Future<List<Idea>> ideas() async {
    final j = await _get('/api/ideas');
    final list = (j['ideas'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Idea.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// `POST /api/ideas/:id/accept`, the user wants this done.
  Future<void> acceptIdea(String id) async {
    await _post('/api/ideas/${Uri.encodeComponent(id)}/accept');
  }

  /// `POST /api/ideas/:id/dismiss`, the user isn't interested.
  Future<void> dismissIdea(String id) async {
    await _post('/api/ideas/${Uri.encodeComponent(id)}/dismiss');
  }

  /// `POST /api/ideas/:id/feedback`, `{"signal":"more"|"less"}`.
  Future<void> feedbackIdea(String id, String signal) async {
    await _post(
        '/api/ideas/${Uri.encodeComponent(id)}/feedback', {'signal': signal});
  }

  // ------------------------------------------------------------------
  // Uploads (chat attachments)
  // ------------------------------------------------------------------

  /// `POST /api/uploads`, `{name, mime, data: base64}` → the stored
  /// upload record. The returned id rides `sendRunMessage` as an
  /// attachment so the agent can read the file.
  ///
  /// Pass a dedicated [client] to make the upload abortable: closing it
  /// fails the in-flight request with [http.ClientException].
  Future<UploadRecord> uploadAttachment({
    required String name,
    required String mime,
    required List<int> bytes,
    http.Client? client,
  }) async {
    final body = {
      'name': name,
      'mime': mime,
      'data': base64Encode(bytes),
    };
    if (client == null) {
      return UploadRecord.fromJson(await _post('/api/uploads', body));
    }
    http.Response res;
    try {
      res = await client
          .post(_uri('/api/uploads'),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body))
          .timeout(_timeout);
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } on http.ClientException {
      rethrow;
    } catch (e) {
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    return UploadRecord.fromJson(_decode(res, '/api/uploads'));
  }

  /// `GET /api/uploads`: every stored upload, newest first. An older
  /// dashboard without the list route returns an empty list.
  Future<List<UploadRecord>> uploadList() async {
    try {
      final j = await _get('/api/uploads');
      final list = (j['uploads'] as List?) ?? [];
      return list
          .whereType<Map>()
          .map((e) => UploadRecord.fromJson(e.cast<String, dynamic>()))
          .toList();
    } on PantheonApiException catch (e) {
      if (e.status == 404) return const [];
      rethrow;
    }
  }

  /// `GET /api/uploads/:id`, raw bytes of a stored upload, for
  /// attachment thumbnails and opening sent files.
  Future<List<int>> downloadUpload(String id) =>
      _getBytes('/api/uploads/${Uri.encodeComponent(id)}');

  // ------------------------------------------------------------------
  // Link previews
  // ------------------------------------------------------------------

  /// `GET /api/link-preview?url=`, Open Graph / title / image metadata
  /// for a URL (SSRF-guarded server-side). Returns null when the page
  /// has nothing usable or the lookup fails; never throws, so chat
  /// rendering stays safe.
  Future<LinkPreview?> fetchLinkPreview(String url) async {
    try {
      final j = await _get('/api/link-preview', {'url': url});
      final preview = LinkPreview.fromJson(j);
      return preview.usable ? preview : null;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------------
  // Voice notes
  // ------------------------------------------------------------------

  /// `POST /agui/voice/transcribe`, base64 audio → transcript text.
  /// Throws [PantheonApiException] carrying the server's message on
  /// failure (unconfigured STT, backend error, audio too large).
  Future<String> transcribeAudio(List<int> bytes) async {
    final j = await _post('/agui/voice/transcribe', {
      'audio': base64Encode(bytes),
    });
    final t = j['transcript'];
    if (t is! String || t.trim().isEmpty) {
      throw PantheonApiException(502, 'Transcription came back empty.');
    }
    return t;
  }

  // ------------------------------------------------------------------
  // Schedule: full CRUD + trigger + templates
  // ------------------------------------------------------------------

  /// Create returns an envelope `{ok, job, last_run, next_fire_ms}`:
  /// unwrap `job` and fold the envelope timing into it.
  Future<ScheduledJob> createJob(Map<String, dynamic> body) async {
    return _jobFromEnvelope(await _post('/api/schedule/jobs', body));
  }

  Future<ScheduledJob> updateJob(String id, Map<String, dynamic> body) async {
    return _jobFromEnvelope(
        await _put('/api/schedule/jobs/${Uri.encodeComponent(id)}', body));
  }

  ScheduledJob _jobFromEnvelope(Map<String, dynamic> j) {
    final raw = j['job'];
    final jobJson = raw is Map
        ? Map<String, dynamic>.from(raw.cast<String, dynamic>())
        : <String, dynamic>{};
    jobJson.putIfAbsent('last_run', () => j['last_run']);
    jobJson.putIfAbsent('next_fire_ms', () => j['next_fire_ms']);
    return ScheduledJob.fromJson(jobJson);
  }

  Future<void> deleteJob(String id) async {
    await _delete('/api/schedule/jobs/${Uri.encodeComponent(id)}');
  }

  Future<void> triggerJob(String id) async {
    await _post('/api/schedule/jobs/${Uri.encodeComponent(id)}/trigger');
  }

  Future<List<ScheduleTemplate>> scheduleTemplates() async {
    final j = await _get('/api/schedule/templates');
    final list = (j['templates'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => ScheduleTemplate.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<void> createTemplate(Map<String, dynamic> body) async {
    await _post('/api/schedule/templates', body);
  }

  Future<void> deleteTemplate(String name) async {
    await _delete('/api/schedule/templates/${Uri.encodeComponent(name)}');
  }

  /// Browser tool backend status (`GET /api/browser/status`). When
  /// `session` is given, `last_activity` narrates that session's latest
  /// browser action (agent tool call or take-control gesture).
  Future<BrowserStatus> browserStatus({String? session}) async {
    final q = session == null || session.isEmpty
        ? ''
        : '?session=${Uri.encodeQueryComponent(session)}';
    final j = await _get('/api/browser/status$q');
    return BrowserStatus.fromJson(j);
  }

  /// Forward an input action to a browser session
  /// (`POST /api/browser/input`). `action` is one of `tap` ({x, y}),
  /// `type` ({text}), `scroll` ({dx, dy}), `press` ({key}), `navigate`
  /// ({url}), `back`, `forward`, `reload`; `session` is optional.
  Future<void> browserInput(Map<String, dynamic> body) async {
    await _post('/api/browser/input', body);
  }

  /// Stop the browser agent's session server-side
  /// (`POST /api/browser/stop`), unlike disconnecting the stream,
  /// which only closes the local view.
  Future<void> browserStop({String? session}) async {
    await _post('/api/browser/stop', {
      if (session != null && session.isNotEmpty) 'session': session,
    });
  }

  // ------------------------------------------------------------------
  // OAuth connectors: local-first token status (`GET /api/oauth/status`).
  // The OAuth dance itself stays on the host (`pantheon oauth login
  // <app>`); the app only reads status and shows login guidance.
  // ------------------------------------------------------------------

  /// OAuth provider connection states (`GET /api/oauth/status` →
  /// `{providers: [{id, connected, scopes, expires_at}]}`).
  Future<OAuthStatus> oauthStatus() async {
    final j = await _get('/api/oauth/status');
    return OAuthStatus.fromJson(j);
  }

  // ------------------------------------------------------------------
  // Bot Screen: desktop watch + takeover (`pantheon-dashboard/src/
  // desktop.rs`). Frames stream over WebSocket (see
  // [DesktopStreamClient]); these are the control endpoints.
  // ------------------------------------------------------------------

  /// Bot Screen desktop status (`GET /api/desktop/status` →
  /// `{enabled, driver, state, installed, approved, streaming, detail,
  /// next_step, launch, controller, viewers, taken_since}`).
  Future<DesktopStatus> desktopStatus() async {
    final j = await _get('/api/desktop/status');
    return DesktopStatus.fromJson(j);
  }

  /// Approve the configured desktop driver (`POST /api/desktop/approve`
  /// `{confirm: true}`). The backend approves only the driver from its
  /// own config; this sends no name and no command. Call only after
  /// the approval card showed the status `launch` line and the user
  /// confirmed. A driver that cannot start on the host fails the
  /// handshake server-side and records nothing.
  Future<void> desktopApprove() async {
    await _post('/api/desktop/approve', {'confirm': true});
  }

  /// Take over the desktop (`POST /api/desktop/takeover` →
  /// `{lease_id, expires_in}`). Throws [DesktopHeldException] when
  /// another controller holds the lease (HTTP 409).
  Future<DesktopTakeover> desktopTakeover() async {
    try {
      final j = await _post('/api/desktop/takeover');
      return DesktopTakeover.fromJson(j);
    } on PantheonApiException catch (e) {
      if (e.status == 409) throw DesktopHeldException(e.body);
      rethrow;
    }
  }

  /// Extend a takeover lease (`POST /api/desktop/heartbeat`).
  /// Call roughly every 10s while controlling; a lapsed heartbeat
  /// lets someone else claim the lease.
  Future<void> desktopHeartbeat(String leaseId) async {
    await _post('/api/desktop/heartbeat', {'lease_id': leaseId});
  }

  /// Forward one input action under a live lease
  /// (`POST /api/desktop/input`). `action` is one of `click` ({x, y}),
  /// `type` ({text}), `press` ({key}), `scroll` ({dx, dy}),
  /// `drag` ({x1, y1, x2, y2}); the lease id rides in `lease_id`.
  Future<void> desktopInput(Map<String, dynamic> body) async {
    await _post('/api/desktop/input', body);
  }

  /// Release the takeover lease (`POST /api/desktop/release` →
  /// `{summary}`): the human's actions narrated back into the run.
  /// Returns the summary text (may be empty).
  Future<String> desktopRelease(String leaseId) async {
    final j = await _post('/api/desktop/release', {'lease_id': leaseId});
    return j['summary'] as String? ?? '';
  }

  // ------------------------------------------------------------------
  // Swarm: split a task across N subagents or picked profiles, with an
  // optional judge ruling whether the work is done.
  // ------------------------------------------------------------------

  /// `POST /api/swarm` → 201 `{"swarm_id","run_id","agents":[...]}`.
  /// 400 on bad input. [mode] is `"count"` or `"profiles"`.
  Future<Map<String, dynamic>> createSwarm({
    required String task,
    required String mode,
    int? subagentCount,
    List<String>? profiles,
    required bool judge,
  }) async {
    final body = <String, dynamic>{'task': task, 'mode': mode, 'judge': judge};
    if (subagentCount != null) body['subagent_count'] = subagentCount;
    if (profiles != null) body['profiles'] = profiles;
    return await _post('/api/swarm', body);
  }

  /// `GET /api/swarm/status?swarm=<id>` → task, status, round, per-agent
  /// statuses, and the judge verdict (null until judged).
  /// 404 when the swarm is unknown.
  Future<Map<String, dynamic>> swarmStatus(String id) async {
    return await _get('/api/swarm/status', {'swarm': id});
  }

  /// `GET /api/swarm/transcript?swarm=<id>&agent=<name>` → the agent's
  /// live transcript. 404 when the swarm or agent is unknown.
  Future<Map<String, dynamic>> swarmTranscript(String id, String agent) async {
    return await _get('/api/swarm/transcript', {'swarm': id, 'agent': agent});
  }

  /// `GET /api/swarm/transcript?swarm=<id>` (no agent) → the combined
  /// transcript: every agent's output headed by name, run id, status,
  /// and role, plus the staged execution log for team runs.
  Future<Map<String, dynamic>> swarmCombinedTranscript(String id) async {
    return await _get('/api/swarm/transcript', {'swarm': id});
  }

  /// `POST /api/swarm/<id>/retry` → 200 `{"swarm_id","round"}`.
  /// The backend takes no feedback body: the next round carries the
  /// judge's notes, so nothing is sent here.
  /// 400 when the max round is reached or there is nothing to retry.
  Future<Map<String, dynamic>> retrySwarm(String id) async {
    return await _post('/api/swarm/${Uri.encodeComponent(id)}/retry', {});
  }

  // ------------------------------------------------------------------
  // Expert teams & experts: pre-built teams of agents (and standalone
  // experts) whose `use` endpoints spawn a working session.
  // ------------------------------------------------------------------

  /// `GET /api/teams` → `{"teams": [...]}` (a bare list is accepted too).
  /// The teams `use` endpoint lives on the dashboard worker; the app
  /// codes defensively until its exact shape lands.
  Future<List<Team>> getTeams() async {
    final j = await _get('/api/teams');
    final list = (j['teams'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Team.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// `GET /api/teams/:id` → one team with its member roster.
  Future<Team> getTeam(String id) async {
    final j = await _get('/api/teams/${Uri.encodeComponent(id)}');
    return Team.fromJson(j);
  }

  /// `POST /api/teams/:id/use` with `{}` or `{"task": "..."}` →
  /// `{"ok": true, "swarm_id": ...}`. Spawns the swarm session and
  /// returns its id.
  Future<String> useTeam(String id, {String? task}) async {
    final j = await useTeamFull(id, task: task);
    return _sessionIdOf(j);
  }

  /// Full `POST /api/teams/:id/use` response: `swarm_id` plus `run_id`
  /// (the lead's coordination run, the single user-facing run).
  Future<Map<String, dynamic>> useTeamFull(String id, {String? task}) async {
    final body = <String, dynamic>{};
    if (task != null && task.isNotEmpty) body['task'] = task;
    return await _post('/api/teams/${Uri.encodeComponent(id)}/use', body);
  }

  /// `GET /api/experts` → `{"experts": [...]}` (a bare list accepted too).
  Future<List<Expert>> getExperts() async {
    final j = await _get('/api/experts');
    final list = (j['experts'] as List?) ?? [];
    return list
        .whereType<Map>()
        .map((e) => Expert.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// `POST /api/experts/:id/use` → `{"ok": true, ...}`. Spawns the
  /// expert's session and returns the new session id.
  Future<String> useExpert(String id) async {
    final j = await _post('/api/experts/${Uri.encodeComponent(id)}/use', {});
    return _sessionIdOf(j);
  }

  /// Read the spawned session id defensively: the contract says
  /// `swarm_id` (fallback `id`); `run_id` / `session_id` are accepted
  /// too in case the sibling backend varies the key.
  String _sessionIdOf(Map<String, dynamic> j) {
    for (final k in ['run_id', 'swarm_id', 'session_id', 'id']) {
      final v = j[k]?.toString();
      if (v != null && v.isNotEmpty) return v;
    }
    throw PantheonApiException(500, 'Use returned no session id.');
  }

  // ------------------------------------------------------------------
  // Mobile surfaces: activity, background, commitments, rooms,
  // devices, sharing, checkpoints, memory graph, session extras.
  // ------------------------------------------------------------------

  /// `GET /api/activity`: needs-you, running, finished, upcoming.
  Future<ActivityFeed> activity() async =>
      ActivityFeed.fromJson(await _get('/api/activity'));

  /// `GET /api/background`: live runs, processes, scheduled jobs.
  Future<BackgroundWork> backgroundWork() async =>
      BackgroundWork.fromJson(await _get('/api/background'));

  /// `GET /api/runs/:id/link`: the `pantheon://session/<id>` deep link.
  Future<String> runLink(String id) async {
    final j = await _get('/api/runs/${Uri.encodeComponent(id)}/link');
    return j['link']?.toString() ?? 'pantheon://session/$id';
  }

  /// `GET /api/runs/:id/search?q=`: matches inside one session.
  Future<List<RunSearchMatch>> runSearch(String id, String q) async {
    final j =
        await _get('/api/runs/${Uri.encodeComponent(id)}/search', {'q': q});
    final list = (j['matches'] as List?) ?? [];
    return [
      for (final m in list)
        if (m is Map) RunSearchMatch.fromJson(m.cast<String, dynamic>()),
    ];
  }

  /// `GET /api/runs/:id/media`: files, links, media named in the session.
  Future<RunMedia> runMedia(String id) async => RunMedia.fromJson(
      await _get('/api/runs/${Uri.encodeComponent(id)}/media'));

  /// `GET /api/memory/graph`: memory nodes and shared-kind edges.
  Future<MemoryGraph> memoryGraph({String? namespace}) async =>
      MemoryGraph.fromJson(await _get('/api/memory/graph',
          namespace == null ? null : {'namespace': namespace}));

  Future<List<Commitment>> commitments() async {
    final j = await _get('/api/commitments');
    final list = (j['commitments'] as List?) ?? [];
    return [
      for (final c in list)
        if (c is Map) Commitment.fromJson(c.cast<String, dynamic>()),
    ];
  }

  Future<Commitment> createCommitment({
    required String kind,
    required String title,
    String detail = '',
    String schedule = '',
  }) async =>
      Commitment.fromJson(await _post('/api/commitments', {
        'kind': kind,
        'title': title,
        'detail': detail,
        'schedule': schedule,
      }));

  Future<Commitment> updateCommitment(String id,
          {String? title,
          String? detail,
          String? status,
          String? schedule}) async =>
      Commitment.fromJson(
          await _put('/api/commitments/${Uri.encodeComponent(id)}', {
        if (title != null) 'title': title,
        if (detail != null) 'detail': detail,
        if (status != null) 'status': status,
        if (schedule != null) 'schedule': schedule,
      }));

  Future<void> deleteCommitment(String id) async {
    await _delete('/api/commitments/${Uri.encodeComponent(id)}');
  }

  /// Habit check-in: same day counts once, consecutive days extend.
  Future<Commitment> checkinCommitment(String id) async => Commitment.fromJson(
      await _post('/api/commitments/${Uri.encodeComponent(id)}/checkin'));

  Future<List<Room>> rooms() async {
    final j = await _get('/api/rooms');
    final list = (j['rooms'] as List?) ?? [];
    return [
      for (final r in list)
        if (r is Map) Room.fromJson(r.cast<String, dynamic>()),
    ];
  }

  Future<Room> createRoom({
    required String title,
    String purpose = '',
    List<String> members = const [],
    String lead = '',
    String whoAnswers = 'lead',
  }) async =>
      Room.fromJson(await _post('/api/rooms', {
        'title': title,
        'purpose': purpose,
        'members': members,
        'lead': lead,
        'who_answers': whoAnswers,
      }));

  Future<Room> room(String id) async =>
      Room.fromJson(await _get('/api/rooms/${Uri.encodeComponent(id)}'));

  Future<void> deleteRoom(String id) async {
    await _delete('/api/rooms/${Uri.encodeComponent(id)}');
  }

  /// Post to a room. Mentions route; the reply itself is a normal run.
  Future<RoomMessage> postRoomMessage(String id, String text,
          {String from = 'you'}) async =>
      RoomMessage.fromJson(await _post(
          '/api/rooms/${Uri.encodeComponent(id)}/messages',
          {'text': text, 'from': from}));

  /// `GET /api/devices`: registered devices, each with the delivery
  /// it can honestly claim (`registered_only`, `fcm_ready`,
  /// `apns_ready`).
  Future<List<RegisteredDevice>> devices() async {
    final j = await _get('/api/devices');
    final list = (j['devices'] as List?) ?? [];
    return [
      for (final d in list)
        if (d is Map) RegisteredDevice.fromJson(d.cast<String, dynamic>()),
    ];
  }

  Future<RegisteredDevice> registerDevice({
    required String pushToken,
    String name = 'phone',
    String platform = '',
    String tokenKind = 'local',
    Map<String, dynamic>? preferences,
  }) async =>
      RegisteredDevice.fromJson(await _post('/api/devices', {
        'push_token': pushToken,
        'name': name,
        'platform': platform,
        'token_kind': tokenKind,
        'preferences': preferences ?? {},
      }));

  /// `GET /api/push/status`: relay configuration and reachability.
  Future<PushStatus> pushStatus() async =>
      PushStatus.fromJson(await _get('/api/push/status'));

  /// `POST /api/device-data/<category>`: upload one consented
  /// category. The server refuses (403) when sharing is off.
  Future<Map<String, dynamic>> uploadDeviceData(
          String category, Map<String, dynamic> payload) =>
      _post('/api/device-data/${Uri.encodeComponent(category)}', payload);

  Future<void> deleteDevice(String id) async {
    await _delete('/api/devices/${Uri.encodeComponent(id)}');
  }

  /// `GET /api/device-commands`: what the agent queued for this phone
  /// to apply. `commands` (oldest first) must be executed and acked,
  /// `failed` is informational and must never be executed or re-acked.
  Future<Map<String, dynamic>> deviceCommands() => _get('/api/device-commands');

  /// `POST /api/device-commands/<id>/ack`: report one attempted
  /// command. `ok` false carries the reason; ack each command once.
  Future<void> ackDeviceCommand(String id, bool ok, {String? error}) => _post(
      '/api/device-commands/${Uri.encodeComponent(id)}/ack',
      {'ok': ok, if (error != null) 'error': error});

  Future<DeviceSharing> deviceSharing() async =>
      DeviceSharing.fromJson(await _get('/api/device-sharing'));

  /// Update one sharing category. Turning it off deletes its data
  /// server-side; the caller confirms before calling this.
  Future<DeviceSharing> setDeviceSharing(
    String category, {
    bool? enabled,
    String? precision,
    String? retention,
  }) async =>
      DeviceSharing.fromJson(await _put('/api/device-sharing', {
        category: {
          if (enabled != null) 'enabled': enabled,
          if (precision != null) 'precision': precision,
          if (retention != null) 'retention': retention,
        },
      }));

  /// `GET /api/checkpoints`: safewrite checkpoints with per-file review.
  Future<List<FileCheckpoint>> fileCheckpoints() async {
    final j = await _get('/api/checkpoints');
    final list = (j['checkpoints'] as List?) ?? [];
    return [
      for (final c in list)
        if (c is Map) FileCheckpoint.fromJson(c.cast<String, dynamic>()),
    ];
  }

  /// Unified diff of one checkpoint file against its current state.
  Future<CheckpointDiff> checkpointFileDiff(String id, String path) async {
    final j = await _get(
        '/api/checkpoints/${Uri.encodeComponent(id)}/diff', {'path': path});
    return CheckpointDiff.fromJson(j);
  }

  Future<void> keepCheckpointFile(String id, String path) async {
    await _post('/api/checkpoints/${Uri.encodeComponent(id)}/keep-file',
        {'path': path});
  }

  /// Revert one file to the checkpoint. Destructive; caller confirms.
  Future<List<String>> revertCheckpointFile(String id, String path) async {
    final j = await _post(
        '/api/checkpoints/${Uri.encodeComponent(id)}/revert-file',
        {'path': path});
    final restored = (j['restored'] as List?) ?? [];
    return [for (final r in restored) r.toString()];
  }

  /// Project meta: budget, stages, owner, next check-in.
  Future<Map<String, dynamic>?> projectMeta(String name) async {
    try {
      return await _get('/api/projects/${Uri.encodeComponent(name)}/meta');
    } on PantheonApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> putProjectMeta(
          String name, Map<String, dynamic> body) =>
      _put('/api/projects/${Uri.encodeComponent(name)}/meta', body);
}
