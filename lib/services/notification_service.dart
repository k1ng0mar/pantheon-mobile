import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'app_preferences.dart';
import 'pantheon_api.dart';
import 'settings_store.dart';

/// Local-notification delivery for the app's alertable events.
///
/// Every emission goes through [notify], which consults the stored
/// notification preferences *before* showing anything: the master
/// switch, the per-event toggle, quiet hours ([AppPreferences.isQuietNow]),
/// and per-session mute ([AppPreferences.isSessionMuted]). Nothing fires
/// when the user has not opted in.
///
/// Call sites are the event ingress points: the run poller in the
/// session detail screen (run completed / failed, approval parked)
/// and the app shell watcher in main.dart (new parked approvals,
/// scheduled task results including the morning brief, and nightly
/// repair reports), so alerts fire even when no screen is open on
/// them. Delivery is local only while the app runs; there is no push
/// relay yet. Quiet hours never suppress an approval: a parked run
/// is waiting on a person, not reporting news.
///
/// Approval notifications also carry Grant and Deny buttons, so a
/// decision can be made from the shade without opening the app.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  /// Event kinds, matching the toggles on the notifications screen.
  static const eventRunCompleted = 'run_completed';
  static const eventRunFailed = 'run_failed';
  static const eventApprovalParked = 'approval_parked';
  static const eventScheduleResults = 'schedule_results';
  static const eventNightlyRepair = 'nightly_repair';
  static const eventMorningBrief = 'morning_brief';

  /// Button ids on the approval-parked notification, echoed back in
  /// [NotificationResponse.actionId].
  static const _grantAction = 'pantheon_grant';
  static const _denyAction = 'pantheon_deny';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> _ensureInit() async {
    if (_ready) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings();
    const settings = InitializationSettings(android: android, iOS: ios);
    await _plugin.initialize(
      settings,
      // Grant and Deny must not open the app, so the plugin runs them
      // in a background isolate of its own.
      onDidReceiveBackgroundNotificationResponse: _onShadeAction,
    );
    _ready = true;
  }

  bool _eventEnabled(AppPreferences prefs, String event) {
    switch (event) {
      case eventRunCompleted:
        return prefs.notifRunCompleted.value;
      case eventRunFailed:
        return prefs.notifRunFailed.value;
      case eventApprovalParked:
        return prefs.notifApprovalParked.value;
      case eventScheduleResults:
        return prefs.notifScheduleResults.value;
      case eventNightlyRepair:
        return prefs.notifNightlyRepair.value;
      case eventMorningBrief:
        return prefs.notifMorningBrief.value;
      default:
        return false;
    }
  }

  /// Preference gate shared by every delivery path: master switch,
  /// per-event toggle, quiet hours, per-session mute. Returns false
  /// when nothing should be shown.
  bool shouldNotify({required String event, String? sessionId}) {
    final prefs = AppPreferences.instance;
    if (!prefs.notificationsEnabled.value) return false;
    if (!_eventEnabled(prefs, event)) return false;
    // Quiet hours hold back reports, never approvals.
    if (event != eventApprovalParked && prefs.isQuietNow()) return false;
    if (sessionId != null && prefs.isSessionMuted(sessionId)) return false;
    return true;
  }

  /// Show a local notification for [event] unless a preference suppresses
  /// it. [sessionId] is the run id, used for per-session mute; null when
  /// the event is not tied to a session. [approvalId] is the parked
  /// approval behind an approval-parked event: it rides in the payload
  /// so the shade buttons can decide it later. Without an id the
  /// notification is plain, with no buttons to press.
  Future<void> notify({
    required String event,
    String? sessionId,
    String? approvalId,
    required String title,
    required String body,
  }) async {
    if (!shouldNotify(event: event, sessionId: sessionId)) return;
    final prefs = AppPreferences.instance;
    final sound = prefs.notifSoundEnabled.value;
    await _ensureInit();
    final actions = event == eventApprovalParked && approvalId != null
        ? <AndroidNotificationAction>[
            // Not cancelled by the platform: a decision the API never
            // accepted must stay in the shade for a retry.
            AndroidNotificationAction(_grantAction, 'Grant',
                cancelNotification: false),
            AndroidNotificationAction(_denyAction, 'Deny',
                cancelNotification: false),
          ]
        : null;
    await _plugin.show(
      _idFor(event, sessionId),
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          'pantheon_events',
          'Pantheon events',
          channelDescription: 'Run, approval, schedule and nightly alerts',
          playSound: sound,
          enableVibration: sound,
          actions: actions,
        ),
        iOS: DarwinNotificationDetails(presentSound: sound),
      ),
      payload: approvalId,
    );
  }

  /// What a shade button asks for: the approval id from the payload and
  /// whether to grant it. Null for any other action, and for ours when
  /// the payload carries no id.
  static ({String approvalId, bool grant})? decisionFor(
      NotificationResponse response) {
    final grant = response.actionId == _grantAction;
    if (!grant && response.actionId != _denyAction) return null;
    final id = response.payload;
    if (id == null || id.isEmpty) return null;
    return (approvalId: id, grant: grant);
  }

  /// Shade button handler. The plugin runs it in a background isolate,
  /// which has no app state, so it reloads the stored connection
  /// settings and posts the decision itself. Anything that throws
  /// (dashboard unreachable, token refused) is dropped: the approval
  /// still waits on the server and the notification keeps its buttons.
  @pragma('vm:entry-point')
  static Future<void> _onShadeAction(NotificationResponse response) async {
    final decision = decisionFor(response);
    if (decision == null) return;
    try {
      final settings = await SettingsStore().load();
      if (!settings.isComplete) return;
      final api =
          PantheonApi(baseUrl: settings.baseUrl, token: settings.token);
      await api.decideApproval(decision.approvalId, decision.grant);
      if (response.id != null) {
        await instance._plugin.cancel(response.id!);
      }
    } catch (_) {}
  }

  /// Stable notification id per event+session so repeats replace rather
  /// than stack.
  int _idFor(String event, String? sessionId) =>
      (event.hashCode ^ (sessionId?.hashCode ?? 0)) & 0x7fffffff;
}
