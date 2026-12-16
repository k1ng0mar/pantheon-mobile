import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/models/approval.dart';
import 'package:pantheon_mobile/models/config_doc.dart';
import 'package:pantheon_mobile/models/env_key.dart';
import 'package:pantheon_mobile/models/idea.dart';
import 'package:pantheon_mobile/models/log_tail.dart';
import 'package:pantheon_mobile/models/oauth_status.dart';
import 'package:pantheon_mobile/models/desktop_status.dart';
import 'package:pantheon_mobile/models/mcp_server.dart';
import 'package:pantheon_mobile/models/memory_entry.dart';
import 'package:pantheon_mobile/models/overview.dart';
import 'package:pantheon_mobile/models/pantheon_run.dart';
import 'package:pantheon_mobile/models/plugin.dart';
import 'package:pantheon_mobile/models/scheduled_job.dart';
import 'package:pantheon_mobile/models/schedule_template.dart';
import 'package:pantheon_mobile/models/skill.dart';
import 'package:pantheon_mobile/models/usage_stats.dart';

void main() {
  scheduledJobTests();
  test('Overview parses dashboard shape', () {
    final o = Overview.fromJson({
      'runs': {
        'total': 12,
        'by_status': {'completed': 9, 'running': 3}
      },
      'last_24h': {'cost_usd': 1.235, 'tokens': 42000},
      'approvals_pending': 2,
      'schedule': {'total': 5, 'active': 4},
    });
    expect(o.totalRuns, 12);
    expect(o.byStatus['running'], 3);
    expect(o.cost24h, 1.235);
    expect(o.tokens24h, 42000);
    expect(o.approvalsPending, 2);
    expect(o.jobsActive, 4);
  });

  test('PantheonRun parses list item shape', () {
    final r = PantheonRun.fromJson({
      'id': 'abc123',
      'status': 'awaiting_approval',
      'created_ms': 1759000000000,
      'title': 'Morning brief',
      'model': 'opus',
      'provider': 'anthropic',
      'input_tokens': 1000,
      'output_tokens': 500,
      'cost_usd': 0.045,
      'turns': 4,
      'tool_calls': 7,
      'approvals_pending': 1,
    });
    expect(r.id, 'abc123');
    expect(r.displayTitle, 'Morning brief');
    expect(r.totalTokens, 1500);
  });

  test('ToolCallRef parses the delegate child link', () {
    final linked = ToolCallRef.fromJson({
      'id': 'call_9_0',
      'name': 'delegate',
      'arguments': '{"agent":"researcher","task":"survey sources"}',
      'started_ms': 1000,
      'duration_ms': 4200,
      'child_run_id': 'run-1-sub-1',
    });
    expect(linked.childRunId, 'run-1-sub-1');
    final plain = ToolCallRef.fromJson({
      'id': 'call_1_0',
      'name': 'shell',
      'arguments': '{}',
      'child_run_id': null,
    });
    expect(plain.childRunId, isNull);
    final legacy =
        ToolCallRef.fromJson({'id': 'c', 'name': 'shell', 'arguments': ''});
    expect(legacy.childRunId, isNull);
  });

  test('Contract fields tolerate wrong-typed JSON scalars', () {
    // A backend that sends strings (or junk) for the numeric contract
    // fields must degrade those fields, never throw a TypeError.
    final call = ToolCallRef.fromJson({
      'id': 'call_1',
      'name': 'shell',
      'arguments': '{}',
      'started_ms': '1759000000000',
      'duration_ms': '4200',
      'child_run_id': 42,
    });
    expect(call.startedMs, 1759000000000);
    expect(call.durationMs, 4200);
    expect(call.childRunId, isNull);
    final item = TranscriptItem.fromJson({
      'type': 'message',
      'role': 'tool',
      'content': 'done',
      'ts_ms': '1759000001000',
      'tool_call_id': 'call_1',
      'duration_ms': true,
    });
    expect(item.tsMs, 1759000001000);
    expect(item.toolCallId, 'call_1');
    expect(item.durationMs, isNull);
    final junk = ToolCallRef.fromJson({
      'id': 'c',
      'name': 'shell',
      'arguments': '',
      'started_ms': 'soon',
    });
    expect(junk.startedMs, isNull);
  });

  test('PantheonRun untitled shows a readable name, not the id', () {
    final r = PantheonRun.fromJson({
      'id': 'abcdef123456',
      'status': 'completed',
      'created_ms': 0,
      'title': '',
    });
    expect(r.displayTitle, 'New session');
  });

  test('swarm titles never show the raw sw id', () {
    final r = PantheonRun.fromJson({
      'id': 'sw_1795124352551_2652',
      'status': 'failed',
      'created_ms': 0,
      'title': 'swarm sw_1795124352551_2652 · Code Reviewer',
    });
    expect(r.displayTitle, 'Team session · Code Reviewer');
  });

  test('PantheonRun detects the pinned home session', () {
    final byFlag = PantheonRun.fromJson({
      'id': 'abc123',
      'status': 'completed',
      'created_ms': 0,
      'is_home': true,
    });
    expect(byFlag.pinned, true);
    final byAltFlag = PantheonRun.fromJson({
      'id': 'abc123',
      'status': 'completed',
      'created_ms': 0,
      'pinned': true,
    });
    expect(byAltFlag.pinned, true);
    final byId = PantheonRun.fromJson({
      'id': 'home',
      'status': 'completed',
      'created_ms': 0,
    });
    expect(byId.pinned, true);
    final plain = PantheonRun.fromJson({
      'id': 'abc123',
      'status': 'completed',
      'created_ms': 0,
    });
    expect(plain.pinned, false);
  });

  test('Idea parses ideas list shape', () {
    final i = Idea.fromJson({
      'id': 'idea_1',
      'title': 'Morning briefing',
      'description': 'A short digest of the day ahead.',
      'includes': ['Fetch calendar events', 'Summarize in three lines'],
      'kind': 'scheduled_task',
      'status': 'pending',
      'created_day': '2026-09-30',
      'schedule': {'type': 'cron', 'expr': '0 8 * * *'},
    });
    expect(i.title, 'Morning briefing');
    expect(i.kind, IdeaKind.scheduledTask);
    expect(i.includes, hasLength(2));
    expect(i.isPending, true);
    expect(i.schedule!['expr'], '0 8 * * *');
  });

  test('Idea tolerates a sparse payload', () {
    final i = Idea.fromJson({'id': 'idea_2'});
    expect(i.kind, IdeaKind.general);
    expect(i.status, 'pending');
    expect(i.includes, isEmpty);
    expect(i.schedule, isNull);
  });

  test('Approval parses queue item shape', () {
    final a = Approval.fromJson({
      'id': 'call_1:exec:{"cmd":"ls"}',
      'run_id': 'abc123',
      'run_title': 'Morning brief',
      'run_created_ms': 1759000000000,
      'call_id': 'call_1',
      'tool': 'exec',
      'args': '{"cmd":"ls"}',
    });
    expect(a.tool, 'exec');
    expect(a.displayRun, 'Morning brief');
  });

  test('UsageStats parses totals and sections', () {
    final s = UsageStats.fromJson({
      'totals': {
        'calls': 10,
        'input_tokens': 100,
        'output_tokens': 50,
        'total_tokens': 150,
        'cost_usd': 0.5
      },
      // The dashboard emits sections as arrays of {model|day, totals}
      // (stats.rs); the model folds them into maps keyed by name.
      'by_model': [
        {
          'model': 'opus',
          'totals': {
            'calls': 10,
            'input_tokens': 100,
            'output_tokens': 50,
            'total_tokens': 150,
            'cost_usd': 0.5
          }
        }
      ],
      'by_day': <dynamic>[],
    });
    expect(s.totals.calls, 10);
    expect(s.byModel['opus']!.costUsd, 0.5);
    expect(s.byDay, isEmpty);
  });

  test('Models tolerate missing fields', () {
    expect(() => Overview.fromJson({}), returnsNormally);
    expect(() => PantheonRun.fromJson({}), returnsNormally);
    expect(() => Approval.fromJson({}), returnsNormally);
    expect(() => UsageStats.fromJson({}), returnsNormally);
  });
}

void scheduledJobTests() {
  test('ScheduledJob parses kind object shapes', () {
    final cron = ScheduledJob.fromJson({
      'id': 'job_1',
      'task': 'morning brief',
      'kind': {'type': 'cron', 'expr': '0 9 * * *'},
      'paused': false,
      'last_run_ms': 1759090000000,
      'next_fire_ms': 1759200000000,
      'overlap': 'skip',
    });
    expect(cron.kind.type, 'cron');
    expect(cron.kind.display, '0 9 * * * · server time');
    expect(cron.nextFireMs, 1759200000000);
    expect(cron.overlap, 'skip');

    final every = ScheduledJob.fromJson({
      'id': 'job_2',
      'task': 'check mail',
      'kind': {'type': 'every', 'every_ms': 3600000},
      'paused': true,
    });
    expect(every.kind.display, 'every 1h');
    expect(every.paused, isTrue);

    final manual = ScheduledJob.fromJson({
      'id': 'job_3',
      'task': 'adhoc',
      'kind': {'type': 'manual'},
      'paused': false,
    });
    expect(manual.kind.display, 'manual');
  });

  test('JobKind tolerates legacy string kind', () {
    final j = ScheduledJob.fromJson({
      'id': 'job_4',
      'task': 'x',
      'kind': 'cron',
      'paused': false,
    });
    expect(j.kind.type, 'cron');
  });

  test('MemoryEntry parses browse shape', () {
    final e = MemoryEntry.fromJson({
      'key': 'user.pref',
      'value': 'concise replies',
      'layer': 'agent',
      'namespace': 'agent:default',
      'provenance': {'source': 'chat', 'origin': 'user', 'trust': 'high'},
      'recorded_at_ms': 1759090000000,
      'score': null,
    });
    expect(e.key, 'user.pref');
    expect(e.provenanceSource, 'chat');
    expect(e.recordedAtMs, 1759090000000);
  });

  test('ConfigDoc exposes agents table', () {
    final d = ConfigDoc.fromJson({
      'path': '/data/config.toml',
      'values': {
        'model': {'provider': 'anthropic', 'model': 'opus'},
        'agents': {
          'atlas': {'display_name': 'Atlas', 'model': 'opus'}
        },
      },
      'raw': '...',
    });
    expect(d.agents['atlas']!['model'], 'opus');
  });

  test('EnvKey parses redacted shape', () {
    final k = EnvKey.fromJson({
      'key': 'OPENAI_API_KEY',
      'redacted': 'sk••••1234',
      'used_by': ['model.api_key_env'],
      'shadowed_by_process_env': false,
    });
    expect(k.redacted, 'sk••••1234');
    expect(k.usedBy, ['model.api_key_env']);
  });

  test('Skill parses list shape', () {
    final s = Skill.fromJson({
      'name': 'pdf',
      'description': 'read pdfs',
      'origin': 'bundled',
      'path': '/x',
      'enabled': false,
      'scope': 'pantheon',
    });
    expect(s.enabled, isFalse);
    expect(s.scope, 'pantheon');
  });

  test('McpServerGroup parses list shape', () {
    final g = McpServerGroup.fromJson({
      'source': 'pantheon',
      'origin': 'declaration',
      'servers': [
        {
          'name': 'fs',
          'transport': 'stdio',
          'command': 'npx',
          'args': ['-y', 'x'],
          'enabled': true,
          'readiness': 'ready',
          'approved': true,
        }
      ],
    });
    expect(g.servers.single.describe, 'npx -y x');
    expect(g.servers.single.readiness, 'ready');
  });

  test('Plugin parses list shape', () {
    final p = Plugin.fromJson({
      'kind': 'tool',
      'name': 'browser',
      'version': '0.2.0',
      'enabled': true,
      'bundled': false,
      'approved': false,
    });
    expect(p.kind, 'tool');
    expect(p.approved, isFalse);
  });

  test('ScheduleTemplate parses list shape', () {
    final t = ScheduleTemplate.fromJson({
      'name': 'brief',
      'description': 'daily brief',
      'schedule': {'type': 'cron', 'expr': '0 9 * * *'},
      'vars': [
        {'name': 'topic', 'default': 'news', 'reserved': false}
      ],
    });
    expect(t.scheduleDetail, '0 9 * * *');
    expect(t.vars.single.defaultValue, 'news');
  });

  test('LogTail parses tail shape', () {
    final l = LogTail.fromJson({
      'source': 'agent',
      'lines': ['a', 'b'],
    });
    expect(l.lines.length, 2);
    expect(l.note, isNull);
  });

  test('OAuthStatus parses provider list', () {
    final s = OAuthStatus.fromJson({
      'providers': [
        {
          'id': 'github',
          'connected': true,
          'scopes': ['read:user', 'repo'],
          'expires_at': '2099-12-01T00:00:00Z',
        },
        {
          'id': 'notion',
          'connected': false,
          'scopes': [],
          'expires_at': null,
        },
        {
          'id': 'google',
          'connected': true,
          'scopes': ['openid'],
          'expires_at': '2020-01-01T00:00:00Z',
        },
      ],
    });
    expect(s.providers.length, 3);
    // Canonical order: github, google, notion, spotify.
    expect(s.ordered.map((p) => p.id), ['github', 'google', 'notion']);
    final gh = s.ordered.first;
    expect(gh.displayName, 'GitHub');
    expect(gh.connected, isTrue);
    expect(gh.expired, isFalse);
    expect(gh.scopes, ['read:user', 'repo']);
    final google = s.ordered[1];
    expect(google.expired, isTrue);
    final notion = s.ordered[2];
    expect(notion.connected, isFalse);
    expect(notion.expiresAt, isNull);
  });

  test('OAuthStatus tolerates missing providers key', () {
    final s = OAuthStatus.fromJson({});
    expect(s.providers, isEmpty);
    expect(s.ordered, isEmpty);
  });

  test('DesktopStatus parses status shape', () {
    final d = DesktopStatus.fromJson({
      'enabled': true,
      'driver': 'cua-driver',
      'state': 'streaming',
      'installed': true,
      'approved': true,
      'streaming': true,
      'detail': 'cua-driver is approved and streaming to 2 viewer(s).',
      'next_step': 'Watch live, or take over when you need control.',
      'launch': '/home/u/.local/bin/cua-driver mcp',
      'controller': null,
      'viewers': 2,
      'taken_since': null,
    });
    expect(d.enabled, isTrue);
    expect(d.driver, 'cua-driver');
    expect(d.state, 'streaming');
    expect(d.approved, isTrue);
    expect(d.canWatch, isTrue);
    expect(d.canTakeOver, isTrue);
    expect(d.launch, endsWith('cua-driver mcp'));
    expect(d.taken, isFalse);
    expect(d.viewers, 2);
    expect(d.takenSince, isNull);
  });

  test('DesktopStatus gates watch and takeover on the approval rung', () {
    DesktopStatus rung(String state) => DesktopStatus.fromJson({
          'enabled': state != 'disabled',
          'driver': 'cua-driver',
          'state': state,
          'installed': state != 'not_installed' && state != 'disabled',
          'approved': state == 'approved' || state == 'streaming',
          'viewers': 0,
        });
    for (final state in [
      'disabled',
      'unavailable',
      'not_installed',
      'unapproved'
    ]) {
      expect(rung(state).canWatch, isFalse, reason: state);
      expect(rung(state).canTakeOver, isFalse, reason: state);
    }
    expect(rung('approved').canWatch, isTrue);
    expect(rung('approved').canTakeOver, isTrue);
  });

  test('DesktopStatus from an older backend does not guess a rung', () {
    final d = DesktopStatus.fromJson({
      'enabled': true,
      'driver': 'cua-driver',
      'controller': null,
      'viewers': 0,
      'taken_since': null,
    });
    expect(d.state, 'unknown');
    // Watching may be tried (a refusal reloads status); takeover is
    // not offered on a guess.
    expect(d.canWatch, isTrue);
    expect(d.canTakeOver, isFalse);
  });

  test('DesktopStatus reports a held lease', () {
    final d = DesktopStatus.fromJson({
      'enabled': true,
      'driver': 'cua-driver',
      'state': 'approved',
      'controller': 'phone-1',
      'viewers': 1,
      'taken_since': '2026-10-14T20:00:00Z',
    });
    expect(d.taken, isTrue);
    expect(d.controller, 'phone-1');
    expect(d.takenSince, isNotNull);
  });

  test('DesktopTakeover parses lease shape', () {
    final t = DesktopTakeover.fromJson({
      'lease_id': 'abc123',
      'expires_in_ms': 300000,
    });
    expect(t.leaseId, 'abc123');
    expect(t.expiresIn, 300000);
  });
}
