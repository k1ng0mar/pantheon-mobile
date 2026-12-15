import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';

/// Staged connection check: server access, sign-in, live link. Each
/// stage says what it proved; a failure carries its diagnosis and fix
/// under it, not in a log file. Test again re-runs the stages, and the
/// server URL can be edited and re-tested before it is saved.
class CheckConnectionScreen extends StatefulWidget {
  final PantheonApi api;

  /// Called with the new api after an edited URL passes the check.
  /// Null = edit is shown read-only with where to change it.
  final void Function(PantheonApi api)? onReconnect;

  const CheckConnectionScreen({super.key, required this.api, this.onReconnect});

  @override
  State<CheckConnectionScreen> createState() => _CheckConnectionScreenState();
}

enum StageState { pending, running, passed, failed, skipped }

class ConnectionStage {
  final String title;
  StageState state = StageState.pending;
  String detail = '';
  String fix = '';

  ConnectionStage(this.title);
}

/// Plain-language diagnosis for a failed probe. Pure for tests.
({String detail, String fix}) diagnoseConnection({
  required String stage,
  int? status,
  bool timedOut = false,
  bool unreachable = false,
}) {
  if (timedOut) {
    return (
      detail: 'No answer within the time limit.',
      fix: 'The server may be asleep, busy, or on another network. '
          'Check it is running, then test again.'
    );
  }
  if (unreachable) {
    return (
      detail: 'Nothing answered at that address.',
      fix: 'Check the URL and port, that Pantheon is running there, '
          'and that this phone can reach that network (same Wi-Fi or '
          'your tailnet).'
    );
  }
  if (status == 401 || status == 403) {
    return (
      detail: 'The server answered but rejected the token.',
      fix: 'Copy a fresh dashboard token from the server and paste '
          'it under Edit server URL.'
    );
  }
  if (status == 404) {
    return (
      detail: 'That route does not exist on this server.',
      fix: 'The server is probably older than this app. Update '
          'Pantheon on the server, then test again.'
    );
  }
  if (status != null && status >= 500) {
    return (
      detail: 'The server answered with an error ($status).',
      fix: 'Pantheon is up but unhappy. Check its logs on the '
          'server, then test again.'
    );
  }
  return (
    detail: 'Unexpected answer${status == null ? '' : ' ($status)'}.',
    fix: 'Test again; if it keeps happening, check the server logs.'
  );
}

class _CheckConnectionScreenState extends State<CheckConnectionScreen> {
  late List<ConnectionStage> _stages;
  bool _running = false;
  bool _editing = false;
  bool _savingEdit = false;
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  String? _editError;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = widget.api.baseUrl;
    _tokenCtrl.text = widget.api.token;
    _resetStages();
    _run(widget.api.baseUrl, widget.api.token);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _resetStages() {
    _stages = [
      ConnectionStage('Server access'),
      ConnectionStage('Sign-in'),
      ConnectionStage('Live link'),
    ];
  }

  String get _host {
    final uri = Uri.tryParse(widget.api.baseUrl);
    return uri == null || uri.host.isEmpty ? widget.api.baseUrl : uri.host;
  }

  Future<({int status, int ms})> _probe(
      String baseUrl, String path, String? token) async {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final sw = Stopwatch()..start();
    final res = await http
        .get(Uri.parse('$base$path'),
            headers: token == null ? null : {'x-pantheon-token': token})
        .timeout(const Duration(seconds: 10));
    sw.stop();
    return (status: res.statusCode, ms: sw.elapsedMilliseconds);
  }

  Future<void> _run(String baseUrl, String token) async {
    if (_running) return;
    setState(() {
      _running = true;
      _resetStages();
    });
    // Stage 1: server access, the public shell asset proves a Pantheon
    // dashboard answers at this address (no token involved).
    var ok = await _stage(0, () async {
      final r = await _probe(baseUrl, '/manifest.json', null);
      if (r.status >= 400) return r;
      return r;
    }, passDetail: (r) => 'Pantheon answers, ${r.ms} ms');
    // Stage 2: sign-in, an authed route proves the token.
    if (ok) {
      ok = await _stage(1, () => _probe(baseUrl, '/api/overview', token),
          passDetail: (r) => 'Token accepted, ${r.ms} ms');
    } else {
      _skipFrom(1);
    }
    // Stage 3: live link, health proves the runtime behind the API.
    if (ok) {
      await _stage(2, () => _probe(baseUrl, '/api/health', token),
          passDetail: (r) => 'Runtime health answering, ${r.ms} ms');
    } else if (_stages[1].state == StageState.failed) {
      _skipFrom(2);
    }
    if (mounted) setState(() => _running = false);
  }

  void _skipFrom(int index) {
    setState(() {
      for (var i = index; i < _stages.length; i++) {
        _stages[i].state = StageState.skipped;
        _stages[i].detail = 'Not checked, an earlier stage failed.';
      }
    });
  }

  Future<bool> _stage(
    int index,
    Future<({int status, int ms})> Function() probe, {
    required String Function(({int status, int ms}) r) passDetail,
  }) async {
    setState(() => _stages[index].state = StageState.running);
    try {
      final r = await probe();
      if (!mounted) return false;
      final passed = r.status < 400;
      setState(() {
        final stage = _stages[index];
        stage.state = passed ? StageState.passed : StageState.failed;
        if (passed) {
          stage.detail = passDetail(r);
          stage.fix = '';
        } else {
          final d = diagnoseConnection(stage: stage.title, status: r.status);
          stage.detail = d.detail;
          stage.fix = d.fix;
        }
      });
      return passed;
    } on TimeoutException {
      return _failStage(index, timedOut: true);
    } catch (_) {
      return _failStage(index, unreachable: true);
    }
  }

  bool _failStage(int index,
      {bool timedOut = false, bool unreachable = false}) {
    if (!mounted) return false;
    setState(() {
      final stage = _stages[index];
      stage.state = StageState.failed;
      final d = diagnoseConnection(
          stage: stage.title, timedOut: timedOut, unreachable: unreachable);
      stage.detail = d.detail;
      stage.fix = d.fix;
    });
    return false;
  }

  bool get _allPassed => _stages.every((s) => s.state == StageState.passed);
  bool get _anyFailed => _stages.any((s) => s.state == StageState.failed);

  Future<void> _testAndSaveEdit() async {
    final url = _urlCtrl.text.trim();
    final token = _tokenCtrl.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      setState(() => _editError = 'Enter a full http(s) server URL.');
      return;
    }
    if (token.isEmpty) {
      setState(() => _editError = 'The dashboard token is needed too.');
      return;
    }
    setState(() {
      _savingEdit = true;
      _editError = null;
    });
    await _run(url, token);
    if (!mounted) return;
    setState(() => _savingEdit = false);
    if (_allPassed) {
      if (widget.onReconnect != null) {
        widget.onReconnect!.call(PantheonApi(baseUrl: url, token: token));
        toast(context, 'Connected to the new server URL.');
      } else {
        toast(context, 'That address passes. Save it in Settings to switch.');
      }
      setState(() => _editing = false);
    } else {
      setState(
          () => _editError = 'That address did not pass, so nothing was saved. '
              'The stage above says why.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Check connection')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Text(_host, style: PT.monoSm),
          const SizedBox(height: 4),
          Text(
            _running
                ? 'Checking each stage in order…'
                : _allPassed
                    ? 'Everything checks out.'
                    : _anyFailed
                        ? 'Something is down. The fix sits under the '
                            'failed stage.'
                        : 'Each stage says what it proved.',
            style: PT.small,
          ),
          const SizedBox(height: 16),
          PCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < _stages.length; i++) ...[
                  _stageRow(_stages[i]),
                  if (i < _stages.length - 1)
                    const Divider(height: 1, indent: 52, endIndent: 16),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: GradientButton(
                  label: _running ? 'Checking...' : 'Test again',
                  onTap: _running
                      ? null
                      : () => _run(widget.api.baseUrl, widget.api.token),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TonalButton(
                  label: _editing ? 'Hide editor' : 'Edit server URL',
                  onTap: () => setState(() => _editing = !_editing),
                ),
              ),
            ],
          ),
          if (_editing) ...[
            const SizedBox(height: 16),
            if (widget.onReconnect == null)
              PCard(
                child: Text(
                  'This screen can test a new address, but saving it '
                  'happens in Settings, where the connection lives.',
                  style: PT.small,
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              style: PT.body.copyWith(fontSize: 14),
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                  labelText: 'Server URL',
                  hintText: 'http://192.168.1.10:7171'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tokenCtrl,
              obscureText: true,
              style: PT.body.copyWith(fontSize: 14),
              decoration: const InputDecoration(labelText: 'Dashboard token'),
            ),
            if (_editError != null) ...[
              const SizedBox(height: 8),
              Text(_editError!, style: PT.small.copyWith(color: P.err)),
            ],
            const SizedBox(height: 14),
            GradientButton(
              label: _savingEdit ? 'Testing...' : 'Test and save',
              onTap: (_savingEdit || _running) ? null : _testAndSaveEdit,
            ),
          ],
        ],
      ),
    );
  }

  Widget _stageRow(ConnectionStage stage) {
    final (icon, color) = switch (stage.state) {
      StageState.passed => (Icons.check_circle_rounded, P.ok),
      StageState.failed => (Icons.error_rounded, P.err),
      StageState.running => (Icons.hourglass_top_rounded, P.accent),
      StageState.skipped => (Icons.remove_circle_outline_rounded, P.inkFaint),
      StageState.pending => (Icons.circle_outlined, P.inkFaint),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (stage.state == StageState.running)
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: P.accent),
            )
          else
            Icon(icon, size: 22, color: color),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(stage.title, style: PT.rowTitle),
                if (stage.detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(stage.detail, style: PT.small),
                ],
                if (stage.fix.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(stage.fix,
                      style: PT.small.copyWith(color: P.inkSecondary)),
                ],
              ],
            ),
          ),
          if (stage.state == StageState.passed)
            StatusChip(label: 'ok', color: P.ok),
        ],
      ),
    );
  }
}
