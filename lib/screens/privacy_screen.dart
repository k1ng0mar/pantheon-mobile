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

  static const _retentions = <(String, String)>[
    ('until_deleted', 'Until deleted'),
    ('30_days', '30 days'),
    ('90_days', '90 days'),
    ('session_only', 'Session only'),
  ];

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
      if (mounted) setState(() => _syncResults = results);
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// Precision choices per category. Off is a real precision the
  /// backend accepts; picking it also turns the category off (with
  /// the same delete confirm), because "enabled but off" would be a
  /// lie in both directions.
  List<(String, String)> _precisionsFor(SharingCategory c) =>
      c.name == 'location'
          ? const [('off', 'Off'), ('area', 'Area'), ('precise', 'Precise')]
          : const [('off', 'Off'), ('full', 'Full')];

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

  String _retentionLabel(String value) {
    for (final (v, label) in _retentions) {
      if (v == value) return label;
    }
    return value.replaceAll('_', ' ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy and this device')),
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
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Text(
                'A category that is on is read on this phone and '
                'sent to your server when you sync. Health has no '
                'reader in this build yet. Off deletes anything '
                'stored for that category.',
                style: PT.small.copyWith(height: 1.45),
              ),
              const SizedBox(height: 12),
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
              for (final c in sharing.categories) ...[
                Overline(c.label),
                PRowCard(rows: [
                  PRow(
                    title: c.label,
                    subtitle: c.enabled
                        ? c.name == 'health'
                            ? 'consent on, no reader yet, nothing sent'
                            : 'on, ${c.precision}, '
                                'kept ${_retentionLabel(c.retention).toLowerCase()}'
                        : 'off, nothing sent',
                    dotColor: c.enabled ? P.ok : P.inkFaint,
                    dotHollow: !c.enabled,
                    onTap: () => _toggle(c, !c.enabled),
                    trailing: Switch(
                      value: c.enabled,
                      activeThumbColor: P.accent,
                      onChanged: (v) => _toggle(c, v),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Text('Precision', style: PT.meta),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: [
                    for (final (value, label) in _precisionsFor(c))
                      ButtonSegment(value: value, label: Text(label)),
                  ],
                  selected: {
                    c.enabled
                        ? (c.precision == 'off'
                            ? _precisionsFor(c).last.$1
                            : c.precision)
                        : 'off',
                  },
                  onSelectionChanged: (s) => _precision(c, s.first),
                  showSelectedIcon: false,
                ),
                const SizedBox(height: 10),
                Text('Keep for', style: PT.meta),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (value, label) in _retentions)
                      SegTab(
                        label: label,
                        selected: c.retention == value,
                        onTap: () => _apply(
                          c,
                          () => widget.api
                              .setDeviceSharing(c.name, retention: value),
                          receipt: '${c.label} kept ${label.toLowerCase()}.',
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              Text(
                'The server expires stored device data on its '
                'daily retention pass, per the choice above. '
                'Session only expires a day after it arrives. '
                'Turning a category off deletes it immediately.',
                style: PT.faint.copyWith(height: 1.45),
              ),
            ],
          );
        },
      ),
    );
  }
}
