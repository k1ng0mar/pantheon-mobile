import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Privacy and this device: per-category sharing consent with
/// editable precision (including Off) and retention, over
/// `/api/device-sharing`.
///
/// Honest scope: the app has no calendar/contacts/health/location
/// reader yet, so a switch records consent on the server and nothing
/// is sent. Turning a category off deletes anything stored for it
/// server-side. Retention is recorded as the standing instruction;
/// the server does not expire stored device data on a timer yet, and
/// the screen says so instead of implying it does.
class PrivacyScreen extends StatefulWidget {
  final PantheonApi api;
  const PrivacyScreen({super.key, required this.api});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  Future<DeviceSharing>? _future;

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
    setState(() => _future = widget.api.deviceSharing());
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
          ? '${c.label} consent saved. Nothing is sent yet.'
          : '${c.label} sharing off, stored data deleted.',
    );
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
                'Consent only for now: this app cannot read your '
                'calendar, contacts, health or location yet, so '
                'turning a category on records your choice on the '
                'server and sends nothing. Off deletes anything '
                'stored for that category.',
                style: PT.small.copyWith(height: 1.45),
              ),
              for (final c in sharing.categories) ...[
                Overline(c.label),
                PRowCard(rows: [
                  PRow(
                    title: c.label,
                    subtitle: c.enabled
                        ? 'consent on, not sending yet, ${c.precision}, '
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
                          receipt:
                              '${c.label} kept ${label.toLowerCase()}.',
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              Text(
                'Retention is recorded as your standing instruction. '
                'The server does not expire stored device data on a '
                'timer yet; turning a category off is what deletes '
                'it today.',
                style: PT.faint.copyWith(height: 1.45),
              ),
            ],
          );
        },
      ),
    );
  }
}
