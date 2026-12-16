import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Gateways (design 19): where your agents can be reached. One card
/// per channel the daemon reports, health on the right, the last
/// error and last successful poll in plain words. A degraded channel
/// gets the pink card and a Test endpoint button that re-reads the
/// daemon's report. Add a gateway (design 51) proves a server
/// address before any credential is typed.
class GatewayScreen extends StatefulWidget {
  final PantheonApi api;

  const GatewayScreen({super.key, required this.api});

  @override
  State<GatewayScreen> createState() => _GatewayScreenState();
}

class _GatewayScreenState extends State<GatewayScreen> {
  Future<(GatewayStatus, List<ChannelHealth>)>? _future;
  bool _restarting = false;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = () async {
        final g = await widget.api.gatewayStatus();
        List<ChannelHealth> channels;
        try {
          channels = await widget.api.channelHealth();
        } catch (_) {
          channels = const [];
        }
        return (g, channels);
      }();
    });
  }

  Future<void> _testEndpoint() async {
    if (_testing) return;
    setState(() => _testing = true);
    try {
      final channels = await widget.api.channelHealth();
      if (!mounted) return;
      final bad = channels.where((c) => c.state != 'connected').length;
      toast(
        context,
        channels.isEmpty
            ? 'No channel has reported yet.'
            : bad == 0
                ? 'Every channel is healthy.'
                : '$bad channel${bad == 1 ? '' : 's'} still not healthy.',
      );
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _restart() async {
    final ok = await confirmAction(
      context,
      title: 'Restart the gateway?',
      body: 'The always-on service (chat surfaces, scheduled tasks) '
          'will restart. In-flight deliveries may be interrupted.',
      confirmLabel: 'Restart',
    );
    if (!ok || !mounted) return;
    setState(() => _restarting = true);
    try {
      await widget.api.restartGateway();
      if (!mounted) return;
      toast(context, 'Gateway restart requested.');
      await Future.delayed(const Duration(seconds: 2));
      if (mounted) _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  void _addGateway() {
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => _AddGatewayScreen(api: widget.api)));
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
      body: FutureBuilder<(GatewayStatus, List<ChannelHealth>)>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(child: CircularProgressIndicator(color: P.accent));
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load gateway status',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: _load,
            );
          }
          final (g, channels) = snap.data!;
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text('Gateways',
                          style: PT.screenTitle.copyWith(fontSize: 34)),
                    ),
                    Material(
                      color: P.accent,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _addGateway,
                        child: const SizedBox(
                          width: 46,
                          height: 46,
                          child: Icon(Icons.add_rounded,
                              color: Colors.white, size: 24),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Where your agents can be reached. Health and '
                  'recent traffic at a glance.',
                  style: PT.body.copyWith(color: P.inkMuted),
                ),
                const SizedBox(height: 20),
                _daemonCard(g),
                const SizedBox(height: 14),
                if (channels.isEmpty)
                  PCard(
                    child: Text(
                      'No channel has reported yet. When the gateway '
                      'daemon connects one, its health shows here.',
                      style: PT.small,
                    ),
                  )
                else
                  for (final c in channels) ...[
                    _channelCard(c),
                    const SizedBox(height: 14),
                  ],
                const SizedBox(height: 2),
                TonalButton(label: 'Add a gateway', onTap: _addGateway),
                const SizedBox(height: 12),
                GradientButton(
                  label: _restarting ? 'Restarting...' : 'Restart gateway',
                  icon: Icons.refresh_rounded,
                  onTap: _restarting ? null : _restart,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _daemonCard(GatewayStatus g) {
    return PCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: g.running ? P.handled : P.tonal,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text('G',
                style: PT.sectionTitle
                    .copyWith(color: g.running ? P.onHandled : P.ink)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Agent gateway',
                    style: PT.rowTitle
                        .copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  [
                    'detected · ${g.detected}',
                    if (g.installed != null) g.installed!,
                  ].join(' · '),
                  style: PT.small.copyWith(color: P.inkMuted),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Text(
            g.running ? 'Running' : 'Not running',
            style: PT.label
                .copyWith(fontSize: 15, color: g.running ? P.ok : P.err),
          ),
        ],
      ),
    );
  }

  Widget _channelCard(ChannelHealth c) {
    final degraded = c.stale || c.state != 'connected';
    final healthColor = c.stale
        ? P.warn
        : switch (c.state) {
            'connected' => P.ok,
            'degraded' => P.err,
            'dead' => P.err,
            _ => P.inkMuted,
          };
    final lines = <String>[
      if (c.consecutiveFailures > 0)
        '${c.consecutiveFailures} failures in a row',
      c.lastSuccessMs == null
          ? 'No successful poll yet'
          : 'Last ok ${timeAgo(c.lastSuccessMs!)}',
      if (c.lastError != null) c.lastError!,
    ];
    final card = PCard(
      padding: const EdgeInsets.all(18),
      color: degraded ? P.err.withValues(alpha: 0.06) : null,
      borderColor: degraded ? P.err.withValues(alpha: 0.25) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: degraded ? P.surface : P.handled,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  c.name.isEmpty ? '?' : c.name.substring(0, 1).toUpperCase(),
                  style: PT.sectionTitle
                      .copyWith(color: degraded ? P.ink : P.onHandled),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.name,
                        style: PT.rowTitle.copyWith(
                            fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      c.stale ? 'Report is stale' : 'Chat surface',
                      style: PT.small.copyWith(color: P.inkMuted),
                    ),
                  ],
                ),
              ),
              Text(c.label,
                  style: PT.label.copyWith(fontSize: 15, color: healthColor)),
            ],
          ),
          const SizedBox(height: 14),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(line,
                  style: PT.small.copyWith(
                      color: degraded
                          ? P.err.withValues(alpha: 0.85)
                          : P.inkMuted)),
            ),
          if (degraded) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: TonalButton(
                label: _testing ? 'Testing...' : 'Test endpoint',
                onTap: _testing ? null : _testEndpoint,
              ),
            ),
          ],
        ],
      ),
    );
    return card;
  }
}

/// Add a gateway (design 51): type a server address, prove a
/// Pantheon dashboard answers there with no credential involved,
/// then sign in. The probe is the public shell asset, the same
/// first stage as Check connection. Switching this phone to the
/// new server is not wired from here (this screen gets no reconnect
/// callback), so a verified sign-in says so plainly instead of
/// pretending the switch happened.
class _AddGatewayScreen extends StatefulWidget {
  final PantheonApi api;
  const _AddGatewayScreen({required this.api});

  @override
  State<_AddGatewayScreen> createState() => _AddGatewayScreenState();
}

class _AddGatewayScreenState extends State<_AddGatewayScreen> {
  final _address = TextEditingController();
  final _token = TextEditingController();
  bool _testing = false;
  bool _signingIn = false;
  String? _error;
  ({String base, int ms})? _reachable;
  bool _showSignIn = false;
  bool _verified = false;

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  String? get _base {
    var text = _address.text.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return text.endsWith('/') ? text.substring(0, text.length - 1) : text;
  }

  Future<void> _test() async {
    final base = _base;
    if (base == null) {
      setState(() => _error = 'Enter a server address, like '
          'pantheon.tailnet.ts.net or https://host:port.');
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _reachable = null;
      _showSignIn = false;
      _verified = false;
    });
    final sw = Stopwatch()..start();
    try {
      final res = await http
          .get(Uri.parse('$base/manifest.json'))
          .timeout(const Duration(seconds: 10));
      sw.stop();
      if (!mounted) return;
      if (res.statusCode < 400) {
        setState(() => _reachable = (base: base, ms: sw.elapsedMilliseconds));
      } else {
        setState(() =>
            _error = 'That address answered with ${res.statusCode}. A Pantheon '
                'dashboard should answer there. Check the address and port.');
      }
    } on TimeoutException {
      if (mounted) {
        setState(() =>
            _error = 'That address did not answer in time. Check it is up and '
                'reachable from this phone.');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            _error = 'Could not reach that address from this phone. Check the '
                'address, and that the server is up.');
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _signIn() async {
    final base = _reachable?.base;
    final token = _token.text.trim();
    if (base == null || token.isEmpty) {
      setState(() => _error = 'The dashboard token is needed to sign in.');
      return;
    }
    setState(() {
      _signingIn = true;
      _error = null;
    });
    try {
      final res = await http.get(
        Uri.parse('$base/api/overview'),
        headers: {'x-pantheon-token': token},
      ).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (res.statusCode < 400) {
        setState(() => _verified = true);
      } else {
        setState(() =>
            _error = 'That token was not accepted (${res.statusCode}). Nothing '
                'was saved.');
      }
    } catch (_) {
      if (mounted) {
        setState(
            () => _error = 'Sign-in could not be checked. Nothing was saved.');
      }
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reachable = _reachable;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text('Add a gateway',
                            style: PT.screenTitle.copyWith(fontSize: 34)),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded,
                            size: 24, color: P.inkSecondary),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Prove the destination before you type any '
                    'credentials.',
                    style: PT.body.copyWith(color: P.inkMuted),
                  ),
                  const SizedBox(height: 28),
                  Text('Server address',
                      style: PT.rowTitle
                          .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _address,
                          style: PT.body,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: InputDecoration(
                            hintText: 'pantheon.tailnet.ts.net',
                            filled: true,
                            fillColor: P.surface,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 18),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(color: P.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(color: P.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(color: P.accent, width: 2),
                            ),
                          ),
                          onSubmitted: (_) => _test(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        height: 58,
                        child: TonalButton(
                          label: _testing ? 'Testing' : 'Test',
                          onTap: _testing ? null : _test,
                        ),
                      ),
                    ],
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    PCard(
                      color: P.err.withValues(alpha: 0.06),
                      borderColor: P.err.withValues(alpha: 0.25),
                      padding: const EdgeInsets.all(18),
                      child: Text(_error!,
                          style: PT.small
                              .copyWith(color: P.err.withValues(alpha: 0.9))),
                    ),
                  ],
                  if (reachable != null) ...[
                    const SizedBox(height: 20),
                    PCard(
                      color: P.ok.withValues(alpha: 0.07),
                      borderColor: P.ok.withValues(alpha: 0.3),
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.check_rounded, size: 20, color: P.ok),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text('Pantheon is reachable',
                                    style: PT.rowTitle.copyWith(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _kv('Server', Uri.parse(reachable.base).host),
                          const Divider(height: 25),
                          _kv('Answered in', '${reachable.ms} ms',
                              valueColor: P.ok),
                          const Divider(height: 25),
                          _kv('Sign-in', 'Token, checked next'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'This is the server that will hold your keys and '
                      'memory. If it is not yours, stop here.',
                      style: PT.small.copyWith(color: P.inkMuted),
                    ),
                  ],
                  if (_showSignIn && reachable != null) ...[
                    const SizedBox(height: 24),
                    Text('Dashboard token',
                        style: PT.rowTitle.copyWith(
                            fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _token,
                      obscureText: true,
                      style: PT.body,
                      decoration: const InputDecoration(
                        hintText: 'Sent to that server only, to check it',
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 18, vertical: 18),
                      ),
                      onSubmitted: (_) => _signIn(),
                    ),
                    if (_verified) ...[
                      const SizedBox(height: 16),
                      PCard(
                        color: P.ok.withValues(alpha: 0.07),
                        borderColor: P.ok.withValues(alpha: 0.3),
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'Sign-in verified for ${reachable.base}. '
                          'Switching this phone to that server happens '
                          'in Settings, under Check connection. Nothing '
                          'has been switched yet.',
                          style: PT.small,
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 20),
                  Text(
                    'Channels like Telegram and Discord are set up on '
                    'the server, where their credentials live. Once '
                    'the daemon reports one, it appears under '
                    'Gateways with its health.',
                    style: PT.small.copyWith(color: P.inkMuted),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GradientButton(
                    label: _showSignIn
                        ? (_signingIn ? 'Checking...' : 'Check sign-in')
                        : 'Continue to sign in',
                    onTap: reachable == null || _signingIn
                        ? null
                        : _showSignIn
                            ? _signIn
                            : () => setState(() => _showSignIn = true),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: Text('Back to my gateway',
                        style: PT.label.copyWith(color: P.inkMuted)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String label, String value, {Color? valueColor}) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: PT.small.copyWith(color: P.inkMuted)),
        ),
        Text(value, style: PT.label.copyWith(fontSize: 15, color: valueColor)),
      ],
    );
  }
}
