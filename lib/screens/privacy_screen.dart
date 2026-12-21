import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/device_data_sync.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/states.dart';
import 'voice_screen.dart';

/// Privacy and this device: per-category sharing consent with
/// editable precision (including Off) and retention, over
/// `/api/device-sharing`.
///
/// Consent lives on the server. Calendar, contacts and location are
/// read on this phone and uploaded only when their switch is on and
/// the user taps Sync now (or turns the switch on); health has no
/// reader in this build and says so. Turning a category off deletes
/// anything stored for it server-side. The server expires stored
/// data on its daily retention pass, per the retention picked here.
class PrivacyScreen extends StatefulWidget {
  final PantheonApi api;
  const PrivacyScreen({super.key, required this.api});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  Future<DeviceSharing>? _future;
  List<DeviceSyncResult> _syncResults = const [];
  bool _syncing = false;
  bool _callOpen = false; // a queued voice command already opened VoiceScreen

  static const _retentions = <(String, String)>[
    ('7_days', '7 days'),
    ('30_days', '30 days'),
    ('until_deleted', 'Until deleted'),
  ];

  static const _subtitles = <String, String>{
    'calendar': 'Event titles and times, next 14 days',
    'contacts': 'Names only, for people memories',
    'health': 'Sleep and steps, daily totals',
    'location': 'Area only, checked when a brief runs',
  };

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

  Future<void> _apply(
      SharingCategory c, Future<DeviceSharing> Function() update,
      {String? receipt}) async {
    try {
      final updated = await update();
      if (!mounted) return;
      setState(() => _future = Future.value(updated));
      if (receipt != null) actionReceipt(context, receipt);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _toggle(SharingCategory c, bool enabled) async {
    if (!enabled) {
      final ok = await confirmAction(
        context,
        title: 'Turn off ${c.label.toLowerCase()} sharing?',
        body: 'Off means gone. What this device already sent for '
            '${c.label.toLowerCase()} is deleted from the server.',
        confirmLabel: 'Turn off and delete',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    await _apply(
      c,
      () => widget.api.setDeviceSharing(c.name, enabled: enabled),
      receipt: enabled
          ? '${c.label} consent saved.'
          : '${c.label} sharing off, stored data deleted.',
    );
    if (enabled && mounted) await _sync();
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final results = await DeviceDataSync(widget.api).sync();
      final drained = await _drain();
      if (mounted) {
        setState(() => _syncResults = [
              ...results,
              if (drained != null &&
                  (drained.applied > 0 || drained.failed > 0))
                DeviceSyncResult(
                  'calendar',
                  drained.failed > 0 ? 'failed' : 'sent',
                  drained.detail,
                ),
            ]);
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// Apply the agent's queued commands after the upload pass. Best
  /// effort: a queue problem must never disturb the sync above.
  /// Null when the queue itself could not be fetched.
  Future<DrainResult?> _drain() async {
    try {
      return await DeviceDataSync(widget.api, requestCall: _requestCall)
          .drainCommands();
    } catch (_) {
      return null;
    }
  }

  /// Open the live call for a queued voice command. Returns false,
  /// so the command is acked as failed, when a call is already open
  /// or the navigation fails. The push is never awaited: opening the
  /// screen must not hold up the rest of the queue.
  Future<bool> _requestCall(String reason) async {
    // shortcut: only counts calls opened here, which is all the drain
    // can see; it runs while this screen is on top
    if (!mounted || _callOpen) return false;
    try {
      _callOpen = true;
      Navigator.of(context)
          .push(MaterialPageRoute(
            builder: (_) => VoiceScreen(api: widget.api, reason: reason),
          ))
          .whenComplete(() => _callOpen = false);
      return true;
    } catch (_) {
      _callOpen = false;
      return false;
    }
  }

  Future<void> _precision(SharingCategory c, String precision) async {
    if (precision == 'off') {
      await _toggle(c, false);
      return;
    }
    await _apply(
      c,
      () => widget.api
          .setDeviceSharing(c.name, enabled: true, precision: precision),
      receipt: '${c.label} precision: $precision.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('On this device'),
            Text('What this phone shares with your server',
                style: PT.meta.copyWith(color: P.inkSecondary)),
          ],
        ),
      ),
      body: FutureBuilder<DeviceSharing>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(stage: 'Loading sharing choices');
          }
          if (snap.hasError) {
            return ErrorState(message: snap.error.toString(), onRetry: _load);
          }
          final sharing = snap.data!;
          final location =
              sharing.categories.where((c) => c.name == 'location').firstOrNull;
          final retention = sharing.categories.isEmpty
              ? '30_days'
              : sharing.categories.first.retention;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              Text(
                'Each category names exactly what it sends. Nothing '
                'leaves the phone without its toggle on.',
                style: PT.body.copyWith(color: P.inkSecondary, height: 1.5),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  border: Border.all(color: P.border),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < sharing.categories.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(sharing.categories[i].label,
                                      style: PT.rowTitle.copyWith(
                                          fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  Text(
                                    _subtitles[sharing.categories[i].name] ??
                                        sharing.categories[i].label,
                                    style: PT.small
                                        .copyWith(color: P.inkSecondary),
                                  ),
                                  if (sharing.categories[i].name == 'health')
                                    Text('No reader in this build yet',
                                        style: PT.meta
                                            .copyWith(color: P.inkFaint)),
                                ],
                              ),
                            ),
                            Switch(
                              value: sharing.categories[i].enabled,
                              activeTrackColor: P.accent,
                              onChanged: (v) =>
                                  _toggle(sharing.categories[i], v),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (location != null) ...[
                const SizedBox(height: 28),
                Text('Location precision',
                    style: PT.label.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                SegmentedPill<String>(
                  options: const [
                    ('precise', 'Precise'),
                    ('area', 'Area'),
                    ('off', 'Off'),
                  ],
                  value: location.enabled ? location.precision : 'off',
                  onChanged: (v) => _precision(location, v),
                ),
                const SizedBox(height: 14),
                Text(
                  'Area means city level, enough for weather and travel '
                  'time. Precise is there if you ever want it, off '
                  'until you pick it.',
                  style: PT.body.copyWith(color: P.inkSecondary, height: 1.5),
                ),
              ],
              const SizedBox(height: 28),
              Text('Keep shared data for',
                  style: PT.label.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              SegmentedPill<String>(
                options: _retentions,
                value: _retentions.any((r) => r.$1 == retention)
                    ? retention
                    : 'until_deleted',
                onChanged: (v) async {
                  for (final c in sharing.categories) {
                    await widget.api
                        .setDeviceSharing(c.name, retention: v)
                        .catchError((_) => sharing);
                  }
                  _load();
                },
              ),
              const SizedBox(height: 14),
              Text(
                'Sharing goes to your server and stops there. Turning '
                'a category off deletes what it already sent.',
                style: PT.body.copyWith(color: P.inkSecondary, height: 1.5),
              ),
              const SizedBox(height: 16),
              TonalButton(
                label: _syncing ? 'Syncing…' : 'Sync now',
                onTap: _syncing ? null : _sync,
              ),
              for (final r in _syncResults)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${r.label}: ${r.detail}',
                      style: PT.meta.copyWith(height: 1.4)),
                ),
              const SizedBox(height: 28),
              GradientButton(
                label: 'Save and continue',
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          );
        },
      ),
    );
  }
}
