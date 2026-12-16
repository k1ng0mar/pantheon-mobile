import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/notification_service.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';

/// Notifications (design 58): what is allowed to interrupt you.
/// Persisted locally and consulted by [NotificationService] before
/// every local notification: master switch, per-event toggles, quiet
/// hours (approvals exempt), per-session mute, and sound. Delivery
/// is local notifications only, observed while the app polls; the
/// server push relay state is shown from `/api/push/status`, and
/// this build registers no push token.
class NotificationsScreen extends StatelessWidget {
  final PantheonApi api;

  const NotificationsScreen({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferences.instance;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text('Notifications', style: PT.sectionTitle.copyWith(fontSize: 24)),
          const SizedBox(height: 2),
          Text('What is allowed to interrupt you',
              style: PT.small.copyWith(color: P.inkMuted)),
          const SizedBox(height: 24),
          ValueListenableBuilder<bool>(
            valueListenable: prefs.notificationsEnabled,
            builder: (_, enabled, __) => _card([
              _switchRow(
                'Notifications',
                'Master switch for all alerts',
                enabled,
                prefs.setNotificationsEnabled,
              ),
            ]),
          ),
          _sectionHead('Notify me when'),
          _card([
            _eventRow(prefs.notifApprovalParked, prefs.setNotifApprovalParked,
                'An agent needs approval', 'Approve or deny from the banner'),
            _eventRow(prefs.notifRunCompleted, prefs.setNotifRunCompleted,
                'A run finishes', 'Teams and long jobs, not every reply'),
            _eventRow(prefs.notifRunFailed, prefs.setNotifRunFailed,
                'Something fails', 'With the fix, when there is one'),
            _eventRow(
                prefs.notifMorningBrief,
                prefs.setNotifMorningBrief,
                'Morning brief is ready',
                'When a scheduled morning brief reports back'),
            _eventRow(
                prefs.notifScheduleResults,
                prefs.setNotifScheduleResults,
                'Scheduled task results',
                'When a cron or scheduled run reports back'),
            _eventRow(prefs.notifNightlyRepair, prefs.setNotifNightlyRepair,
                'Nightly repair reports', 'What the nightly loop fixed'),
          ]),
          _sectionHead('Lock screen'),
          _card([
            _plainRow(
              'Live progress',
              'Step and elapsed for running work, in the app',
              trailing: Text('in-app only',
                  style: PT.label.copyWith(color: P.inkMuted)),
            ),
            _quietHoursRow(context),
          ]),
          _sectionHead('More'),
          _card([
            ValueListenableBuilder<bool>(
              valueListenable: prefs.notifSoundEnabled,
              builder: (_, sound, __) => _switchRow(
                'Notification sound',
                'Tone choice arrives with the delivery path',
                sound,
                prefs.setNotifSoundEnabled,
              ),
            ),
            InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => _MutedSessionsScreen(api: api)),
              ),
              child: _plainRow(
                'Muted sessions',
                'Sessions that never fire notifications',
                trailing: ValueListenableBuilder<Set<String>>(
                  valueListenable: prefs.mutedSessions,
                  builder: (_, muted, __) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${muted.length} muted',
                          style: PT.label.copyWith(fontSize: 15)),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: P.inkMuted),
                    ],
                  ),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 20),
          TonalButton(
            label: 'Send a test notification',
            onTap: () async {
              final service = NotificationService.instance;
              if (!service.shouldNotify(
                  event: NotificationService.eventApprovalParked)) {
                toast(context,
                    'Notifications are off above, so a test would not show.');
                return;
              }
              await service.notify(
                event: NotificationService.eventApprovalParked,
                title: 'Pantheon test',
                body: 'Notifications are reaching this device.',
              );
              if (context.mounted) {
                actionReceipt(context, 'Test notification sent.');
              }
            },
          ),
          const SizedBox(height: 20),
          FutureBuilder<PushStatus>(
            future: api.pushStatus(),
            builder: (_, snap) => Text(
              snap.hasData
                  ? snap.data!.summary
                  : snap.hasError
                      ? 'Push status unavailable from this server.'
                      : 'Checking push status…',
              style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Quiet hours hold back reports, never approvals. Session '
            'mutes and the sound toggle are checked before anything '
            'fires.',
            style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _sectionHead(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 30, 0, 12),
        child: Text(text, style: PT.sectionTitle.copyWith(fontSize: 23)),
      );

  Widget _card(List<Widget> rows) {
    return PCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _plainRow(String title, String subtitle, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: PT.rowTitle
                        .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(subtitle, style: PT.small.copyWith(color: P.inkMuted)),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing,
          ],
        ],
      ),
    );
  }

  Widget _switchRow(String title, String subtitle, bool value,
      Future<void> Function(bool) setter) {
    return _plainRow(
      title,
      subtitle,
      trailing: Switch(
        value: value,
        activeTrackColor: P.accent,
        onChanged: setter,
      ),
    );
  }

  Widget _eventRow(ValueNotifier<bool> notifier,
      Future<void> Function(bool) setter, String title, String subtitle) {
    return ValueListenableBuilder<bool>(
      valueListenable: notifier,
      builder: (_, v, __) => _switchRow(title, subtitle, v, setter),
    );
  }

  Widget _quietHoursRow(BuildContext context) {
    final prefs = AppPreferences.instance;
    return InkWell(
      onTap: () => _quietHoursSheet(context),
      child: ValueListenableBuilder<bool>(
        valueListenable: prefs.quietHoursEnabled,
        builder: (_, enabled, __) => ValueListenableBuilder<int>(
          valueListenable: prefs.quietStartMin,
          builder: (_, start, __) => ValueListenableBuilder<int>(
            valueListenable: prefs.quietEndMin,
            builder: (_, end, __) => _plainRow(
              'Quiet hours',
              enabled
                  ? 'Approvals still come through'
                  : 'Off. Reports can arrive any time',
              trailing: Text(
                '${_fmt24(start)} to ${_fmt24(end)}',
                style: PT.label.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: enabled ? P.ink : P.inkFaint),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _fmt24(int mins) =>
      '${(mins ~/ 60).toString().padLeft(2, '0')}:'
      '${(mins % 60).toString().padLeft(2, '0')}';

  Future<void> _quietHoursSheet(BuildContext context) async {
    final prefs = AppPreferences.instance;
    await showPSheet<void>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('Quiet hours', style: PT.sectionTitle),
              const SizedBox(height: 4),
              Text(
                  'Reports wait until morning. Approvals still come '
                  'through.',
                  style: PT.small.copyWith(color: P.inkMuted)),
              const SizedBox(height: 16),
              ValueListenableBuilder<bool>(
                valueListenable: prefs.quietHoursEnabled,
                builder: (_, enabled, __) => _card([
                  _switchRow('Quiet hours', 'Hold reports overnight', enabled,
                      prefs.setQuietHoursEnabled),
                  InkWell(
                    onTap: () => _pickTime(context, true),
                    child: ValueListenableBuilder<int>(
                      valueListenable: prefs.quietStartMin,
                      builder: (_, mins, __) => _plainRow(
                        'Start',
                        'Reports stop interrupting',
                        trailing: Text(_fmt24(mins),
                            style: PT.label.copyWith(
                                fontSize: 16, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => _pickTime(context, false),
                    child: ValueListenableBuilder<int>(
                      valueListenable: prefs.quietEndMin,
                      builder: (_, mins, __) => _plainRow(
                        'End',
                        'Reports come through again',
                        trailing: Text(_fmt24(mins),
                            style: PT.label.copyWith(
                                fontSize: 16, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _pickTime(BuildContext context, bool isStart) async {
    final prefs = AppPreferences.instance;
    final cur = isStart ? prefs.quietStartMin.value : prefs.quietEndMin.value;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
    );
    if (t == null) return;
    final mins = t.hour * 60 + t.minute;
    if (isStart) {
      await prefs.setQuietStartMin(mins);
    } else {
      await prefs.setQuietEndMin(mins);
    }
  }
}

/// Pick which sessions never fire notifications.
class _MutedSessionsScreen extends StatelessWidget {
  final PantheonApi api;

  const _MutedSessionsScreen({required this.api});

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferences.instance;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Muted sessions'),
      ),
      body: FutureBuilder<List<PantheonRun>>(
        future: api.runs(limit: 200),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingState(label: 'Loading sessions...');
          }
          if (snap.hasError) {
            return ErrorState(
                message: '${snap.error}',
                onRetry: () => (context as Element).markNeedsBuild());
          }
          final runs = snap.data ?? [];
          if (runs.isEmpty) {
            return const EmptyState(
              icon: Icons.notifications_off_outlined,
              title: 'No sessions',
              body: 'Sessions you mute will be listed here.',
            );
          }
          return ValueListenableBuilder<Set<String>>(
            valueListenable: prefs.mutedSessions,
            builder: (_, muted, __) => ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                PCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < runs.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, indent: 18, endIndent: 18),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 13),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(runs[i].displayTitle,
                                        style: PT.rowTitle.copyWith(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                    Text(
                                      runs[i].id.length > 8
                                          ? runs[i].id.substring(0, 8)
                                          : runs[i].id,
                                      style: PT.meta,
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: muted.contains(runs[i].id),
                                activeTrackColor: P.accent,
                                onChanged: (v) =>
                                    prefs.setSessionMuted(runs[i].id, v),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
