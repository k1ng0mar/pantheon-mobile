import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/models.dart';
import 'screens/activity_screen.dart';
import 'screens/app_lock_screen.dart';
import 'screens/appearance_screen.dart';
import 'screens/approvals_screen.dart';
import 'screens/browser_screen.dart';
import 'screens/capabilities_screen.dart';
import 'screens/check_connection_screen.dart';
import 'screens/config_screen.dart';
import 'screens/connect_screen.dart';
import 'screens/desktop_screen.dart';
import 'screens/experts_screen.dart';
import 'screens/gateway_screen.dart';
import 'screens/health_screen.dart';
import 'screens/home_screen.dart';
import 'screens/ideas_screen.dart';
import 'screens/keys_screen.dart';
import 'screens/logins_screen.dart';
import 'screens/logs_screen.dart';
import 'screens/mcp_screen.dart';
import 'screens/memory_screen.dart';
import 'screens/mobile_surfaces_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/models_screen.dart';
import 'screens/nightly_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/oauth_screen.dart';
import 'screens/plugins_screen.dart';
import 'screens/privacy_screen.dart';
import 'screens/profiles_screen.dart';
import 'screens/sessions_screen.dart';
import 'screens/session_detail_screen.dart';
import 'screens/schedule_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/share_inbox_screen.dart';
import 'screens/skills_screen.dart';
import 'screens/stats_screen.dart';
import 'screens/swarm_screen.dart';
import 'screens/voice_settings_screen.dart';
import 'services/app_lock.dart';
import 'services/app_preferences.dart';
import 'services/native_bridge.dart';
import 'services/notification_service.dart';
import 'services/pantheon_api.dart';
import 'services/settings_store.dart';
import 'widgets/in_app_banner.dart';
import 'widgets/new_chat_sheet.dart';
import 'widgets/temple_mark.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const PantheonApp());
}

class PantheonApp extends StatefulWidget {
  const PantheonApp({super.key});

  @override
  State<PantheonApp> createState() => _PantheonAppState();
}

class _PantheonAppState extends State<PantheonApp> with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();

  /// App-lock gate: locked on launch and after backgrounding whenever
  /// a PIN is set. Unlocking clears it for this foregrounding only.
  bool _locked = false;
  bool _backgrounded = false;
  final _store = SettingsStore();
  final _prefs = AppPreferences.instance;
  ConnectionSettings? _settings;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prefs.appearance.addListener(_onAppearanceChanged);
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      if (AppLock.instance.enabled.value && !_locked) {
        setState(() => _locked = true);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefs.appearance.removeListener(_onAppearanceChanged);
    super.dispose();
  }

  void _onAppearanceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _boot() async {
    final s = await _store.load();
    await _prefs.init();
    await AppLock.instance.init();
    if (AppLock.instance.enabled.value && mounted) {
      setState(() => _locked = true);
    }
    // Brief branded beat so the splash reads as intentional, not a flash.
    await Future.delayed(const Duration(milliseconds: 600));
    if (mounted) {
      setState(() {
        _settings = s;
        _loading = false;
      });
    }
    if (s.isComplete) unawaited(_registerDevice(s));
  }

  /// Register this install with the server on start, connect and
  /// reconnect. This build has no FCM/APNs token source (no Firebase
  /// project config, no APNs entitlement), so the token slot carries
  /// a stable local install id, kind `local`, and the server record
  /// stays 'registered only' even when its relay is configured.
  /// Silent on failure: an older dashboard without the endpoint must
  /// not block using the app.
  Future<void> _registerDevice(ConnectionSettings settings) async {
    try {
      final id = await _prefs.deviceInstallId();
      await PantheonApi(baseUrl: settings.baseUrl, token: settings.token)
          .registerDevice(
        pushToken: 'local:$id',
        tokenKind: 'local',
        name: 'phone',
        platform: defaultTargetPlatform.name,
        preferences: {
          'notifications': _prefs.notificationsEnabled.value,
          'approval_parked': _prefs.notifApprovalParked.value,
          'schedule_results': _prefs.notifScheduleResults.value,
          'nightly_repair': _prefs.notifNightlyRepair.value,
          'morning_brief': _prefs.notifMorningBrief.value,
        },
      );
    } catch (_) {}
  }

  /// Drop every pushed route. Sign-out and reconnect both change
  /// which server the app talks to; a pushed screen still holding
  /// the old api must not survive either one.
  void _popToRoot() {
    InAppBanner.dismiss();
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  Future<void> _onConnected(String baseUrl, String token) async {
    await _store.save(baseUrl, token);
    // Reconnecting from Settings: the pushed Settings and Connect
    // routes hold the old connection, so they go before the shell
    // rebuilds on the new one. A first connect has nothing pushed.
    _popToRoot();
    if (mounted) {
      setState(() {
        _settings = ConnectionSettings(baseUrl: baseUrl, token: token);
      });
    }
    unawaited(
        _registerDevice(ConnectionSettings(baseUrl: baseUrl, token: token)));
  }

  Future<void> _onSignOut() async {
    _popToRoot();
    await _store.clear();
    if (mounted) {
      setState(() => _settings = const _EmptySettings());
    }
  }

  @override
  Widget build(BuildContext context) {
    // Resolve the live brightness, select the palette + custom colors,
    // then build both theme variants so they read this frame's values.
    final themeMode = _prefs.themeMode.value;
    final platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final brightness = themeMode == ThemeMode.system
        ? platformBrightness
        : (themeMode == ThemeMode.light ? Brightness.light : Brightness.dark);
    final compact = _prefs.compactDensity.value;
    P.apply(brightness);
    P.setCustomColors(
      accent: _prefs.customAccent.value,
      bg: _prefs.customBg.value,
      surface: _prefs.customSurface.value,
      tonal: _prefs.customTonal.value,
    );
    final lightTheme = pantheonTheme(Brightness.light, compact: compact);
    final darkTheme = pantheonTheme(Brightness.dark, compact: compact);
    // pantheonTheme() re-applies its own brightness; restore the live one.
    P.apply(brightness);
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Pantheon',
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      debugShowCheckedModeBanner: false,
      builder: (ctx, child) {
        final mq = MediaQuery.of(ctx);
        return MediaQuery(
          data: mq.copyWith(
              textScaler: TextScaler.linear(_prefs.textScale.value)),
          child: Stack(
            children: [
              child!,
              if (_locked)
                Positioned.fill(
                  child: AppLockScreen(
                    onUnlocked: () => setState(() => _locked = false),
                  ),
                ),
            ],
          ),
        );
      },
      home: _loading
          ? const _Splash()
          : (_settings != null && _settings!.isComplete)
              ? (_prefs.onboardingDone.value
                  ? MainShell(
                      // A new connection gets a fresh shell: no watcher
                      // state, tab or api instance from the old server.
                      key: ValueKey(
                          '${_settings!.baseUrl}|${_settings!.token.hashCode}'),
                      settings: _settings!,
                      onSignOut: _onSignOut,
                      onReconnect: (api) =>
                          _onConnected(api.baseUrl, api.token),
                    )
                  : OnboardingScreen(
                      api: PantheonApi(
                          baseUrl: _settings!.baseUrl, token: _settings!.token),
                      onDone: () => setState(() {}),
                    ))
              : ConnectScreen(onConnected: _onConnected),
    );
  }
}

class _EmptySettings extends ConnectionSettings {
  const _EmptySettings() : super(baseUrl: '', token: '');
}

/// Splash from the design: flat temple mark, letterspaced wordmark.
class _Splash extends StatefulWidget {
  const _Splash();

  @override
  State<_Splash> createState() => _SplashState();
}

class _SplashState extends State<_Splash> {
  bool _in = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => mounted ? setState(() => _in = true) : null);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = AppPreferences.instance.reduceMotion.value;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const TempleMark(size: 150),
        const SizedBox(height: 26),
        // Left pad cancels the trailing letterspacing so the
        // wordmark sits optically centred.
        Padding(
          padding: const EdgeInsets.only(left: 6.6),
          child: Text('PANTHEON',
              style: PT.screenTitle.copyWith(fontSize: 30, letterSpacing: 6.6)),
        ),
        const SizedBox(height: 14),
        Text('Connecting to your server…',
            style: PT.small.copyWith(color: P.inkMuted)),
      ],
    );
    if (reduceMotion) {
      return Scaffold(body: Center(child: content));
    }
    return Scaffold(
      body: Center(
        child: AnimatedScale(
          scale: _in ? 1 : 0.92,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _in ? 1 : 0,
            duration: const Duration(milliseconds: 400),
            child: content,
          ),
        ),
      ),
    );
  }
}

class MainShell extends StatefulWidget {
  final ConnectionSettings settings;
  final VoidCallback onSignOut;
  final void Function(PantheonApi api) onReconnect;

  const MainShell({
    super.key,
    required this.settings,
    required this.onSignOut,
    required this.onReconnect,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;
  late PantheonApi _api;
  final _pendingApprovals = ValueNotifier<int>(0);

  /// Approvals watcher: polls the approvals list so a pending approval
  /// surfaces an in-app banner even when the Approvals screen (now in
  /// the More hub) isn't open. First poll seeds the seen set; later
  /// polls banner only for newly parked approvals.
  Timer? _approvalWatch;
  StreamSubscription<SharedPayload>? _shareSub;
  final Set<String> _seenApprovalIds = {};
  bool _approvalWatchSeeded = false;

  /// Schedule and nightly ingress for the same watcher, checked
  /// every fourth tick. First sight seeds; a newer last-run after
  /// that is a result worth a local notification.
  int _watchTick = 0;
  final Map<String, int> _seenJobRuns = {};
  bool _jobsSeeded = false;
  int? _seenNightlyRunMs;

  /// Runs that reached `finished`, tracked by id rather than timestamp: a
  /// run's createdMs never moves, so the advance pattern the scheduled
  /// jobs use would never fire here. Set-difference against the feed is
  /// what actually detects a transition.
  final Set<String> _finishedIds = {};
  bool _finishedSeeded = false;

  @override
  void initState() {
    super.initState();
    _api = PantheonApi(
        baseUrl: widget.settings.baseUrl, token: widget.settings.token);
    _approvalWatch = Timer.periodic(const Duration(seconds: 15), (_) {
      _watchApprovals();
      if (++_watchTick % 4 == 0) _watchBackgroundEvents();
    });
    _watchApprovals();
    _watchBackgroundEvents();
    // Share target: a cold-start share and warm shares both land in
    // the share inbox, where the user picks the destination session.
    _shareSub = NativeBridge.instance.shares.listen(_openShareInbox);
    NativeBridge.instance.initialShare().then((payload) {
      if (payload != null && mounted) _openShareInbox(payload);
    });
  }

  void _openShareInbox(SharedPayload payload) {
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ShareInboxScreen(
        api: _api,
        payload: payload,
        pendingApprovals: _pendingApprovals,
      ),
    ));
  }

  @override
  void didUpdateWidget(MainShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.baseUrl != widget.settings.baseUrl ||
        oldWidget.settings.token != widget.settings.token) {
      _api = PantheonApi(
          baseUrl: widget.settings.baseUrl, token: widget.settings.token);
      // Nothing seen on the old server counts as seen on the new one.
      _seenApprovalIds.clear();
      _approvalWatchSeeded = false;
      _seenJobRuns.clear();
      _jobsSeeded = false;
      _seenNightlyRunMs = null;
      _pendingApprovals.value = 0;
      _watchApprovals();
      _watchBackgroundEvents();
    }
  }

  @override
  void dispose() {
    _approvalWatch?.cancel();
    _shareSub?.cancel();
    _pendingApprovals.dispose();
    super.dispose();
  }

  /// Poll the approvals list: keep the badge fresh (Later approvals
  /// do not count), and raise an in-app banner plus a local
  /// notification for newly parked approvals, so an approval reaches
  /// the user even when the Waiting screen is not open. Silent on
  /// failure, the next tick retries.
  Future<void> _watchApprovals() async {
    try {
      final list = await _api.approvals();
      if (!mounted) return;
      final prefs = AppPreferences.instance;
      _pendingApprovals.value =
          prefs.visibleApprovalCount(list.map((a) => a.id));
      if (!_approvalWatchSeeded) {
        // Later approvals stay unseen on purpose: when Later runs
        // out, they surface like a fresh approval.
        _seenApprovalIds
            .addAll(list.where((a) => !prefs.isLater(a.id)).map((a) => a.id));
        _approvalWatchSeeded = true;
        return;
      }
      for (final a in list) {
        if (prefs.isLater(a.id)) continue;
        if (_seenApprovalIds.add(a.id)) {
          unawaited(NotificationService.instance.notify(
            event: NotificationService.eventApprovalParked,
            sessionId: a.runId.isNotEmpty ? a.runId : null,
            approvalId: a.id,
            title: 'Approval needed',
            body: '${a.displayRun} is parked waiting for your decision.',
          ));
          InAppBanner.showApproval(
            title: 'Approval needed',
            body: '${a.displayRun} is parked waiting for your decision.',
            sessionId: a.runId.isNotEmpty ? a.runId : null,
            onApprove: () => _decideFromBanner(a, true),
            onDeny: () => _decideFromBanner(a, false),
            onOpen: () {
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ApprovalsScreen(
                      api: _api, pendingApprovals: _pendingApprovals)));
            },
            onTap: () {
              InAppBanner.dismiss();
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ApprovalsScreen(
                      api: _api, pendingApprovals: _pendingApprovals)));
            },
          );
        }
      }
    } catch (_) {}
  }

  /// Banner Approve/Deny: decide in place (once-tier when offered),
  /// then refresh the badge from the server list.
  Future<void> _decideFromBanner(Approval a, bool grant) async {
    try {
      await _api.decideApproval(a.id, grant,
          mode: grant && a.availableTiers.contains('once') ? 'once' : null);
      _seenApprovalIds.remove(a.id);
      await _watchApprovals();
    } catch (_) {
      // The approval still waits in the inbox; the next poll banners
      // nothing new, and Waiting shows the real state.
    }
  }

  /// Scheduled results and nightly reports: poll the jobs list and
  /// the nightly status, notify when a last-run moves past the seed.
  /// A job that reads as a morning brief uses its own toggle.
  Future<void> _watchBackgroundEvents() async {
    try {
      final jobs = await _api.scheduleJobs();
      if (!mounted) return;
      for (final job in jobs) {
        final last = job.lastRunMs;
        if (last == null) continue;
        final seen = _seenJobRuns[job.id];
        _seenJobRuns[job.id] = last;
        if (!_jobsSeeded || seen == null || last <= seen) continue;
        final brief =
            RegExp(r'morning|brief', caseSensitive: false).hasMatch(job.task);
        unawaited(NotificationService.instance.notify(
          event: brief
              ? NotificationService.eventMorningBrief
              : NotificationService.eventScheduleResults,
          sessionId: job.id,
          title: brief ? 'Morning brief' : 'Scheduled task finished',
          body: job.task,
        ));
      }
      _jobsSeeded = true;
    } catch (_) {}
    try {
      final nightly = await _api.nightlyStatus();
      if (!mounted) return;
      final seen = _seenNightlyRunMs;
      _seenNightlyRunMs = nightly.lastRunMs;
      if (seen != null && nightly.lastRunMs > seen) {
        unawaited(NotificationService.instance.notify(
          event: NotificationService.eventNightlyRepair,
          title: 'Nightly repair report',
          body: nightly.lastSummary.isEmpty
              ? 'The nightly pass finished.'
              : nightly.lastSummary,
        ));
      }
    } catch (_) {}
    // A run that reached `finished` deserves the same treatment as a parked
    // approval: an in-app banner plus a local notification, so it lands
    // whether or not any particular screen is open.
    try {
      final feed = await _api.activity();
      if (!mounted) return;
      final now = feed.finished.map((r) => r.id).toSet();
      if (_finishedSeeded) {
        for (final run in feed.finished) {
          if (_finishedIds.contains(run.id)) continue;
          _finishedIds.add(run.id);
          final lower = run.status.toLowerCase();
          final failed = lower.contains('fail');
          final canceled = !failed && lower.contains('cancel');
          final label = failed
              ? 'Run failed'
              : canceled
                  ? 'Run canceled'
                  : 'Run finished';
          final event = failed
              ? NotificationService.eventRunFailed
              : NotificationService.eventRunCompleted;
          unawaited(NotificationService.instance.notify(
            event: event,
            sessionId: run.id,
            title: label,
            body: run.displayTitle,
          ));
          InAppBanner.show(
            event: event,
            title: label,
            body: run.displayTitle,
            sessionId: run.id,
            onTap: () {
              InAppBanner.dismiss();
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SessionDetailScreen(
                  api: _api,
                  runId: run.id,
                  pendingApprovals: _pendingApprovals,
                ),
              ));
            },
          );
        }
      }
      _finishedSeeded = true;
      // Keep the set bounded: forget anything the feed no longer reports,
      // so a long-lived session does not accumulate every run it ever saw.
      _finishedIds.removeWhere((id) => !now.contains(id));
    } catch (_) {}
  }

  void _onReconnect(PantheonApi api) {
    widget.onReconnect(api);
    setState(() => _api = api);
  }

  void _openMore() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MoreTab(
        api: _api,
        settings: widget.settings,
        onSignOut: widget.onSignOut,
        onReconnect: _onReconnect,
        pendingApprovals: _pendingApprovals,
      ),
    ));
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SettingsScreen(
        api: _api,
        settings: widget.settings,
        onSignOut: widget.onSignOut,
        onReconnect: _onReconnect,
        onOpenMore: _openMore,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    // Tabs: Today, Chats, Tasks, Settings, plus the separate Ask
    // circle. Agents (profiles) stay reachable from Today and More.
    final pages = [
      HomeScreen(
        api: _api,
        pendingApprovals: _pendingApprovals,
        onOpenMore: _openMore,
        onOpenSettings: _openSettings,
      ),
      SessionsScreen(
        api: _api,
        pendingApprovals: _pendingApprovals,
        onOpenSettings: _openSettings,
      ),
      // Ask is an action, not a page: the centre tab opens the new
      // chat sheet and never becomes the selected tab.
      const SizedBox.shrink(),
      ScheduleScreen(api: _api),
      SettingsScreen(
        api: _api,
        settings: widget.settings,
        onSignOut: widget.onSignOut,
        onReconnect: _onReconnect,
        onOpenMore: _openMore,
      ),
    ];
    return Scaffold(
      body: Stack(
        children: [
          IndexedStack(index: _tab, children: pages),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: InAppBannerHost(),
          ),
        ],
      ),
      bottomNavigationBar: _NyxTabBar(
        index: _tab,
        pendingApprovals: _pendingApprovals,
        onTap: (i) {
          if (i == 2) {
            showNewChatSheet(context, _api, agentName: 'Pantheon');
            return;
          }
          setState(() => _tab = i);
        },
      ),
    );
  }
}

/// Floating light pill bar with a separate purple circular Ask
/// button beside it, per Umar's nav reference: the pill holds
/// Today, Chats, Tasks, Settings; the active tab is a black pill
/// with icon and label, inactive tabs are grey icon over label.
/// Ask sits outside the pill in its own reserved space, so it can
/// never cover a tab. The badge means approvals waiting and sits
/// on Today, where the needs-you queue lives.
class _NyxTabBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  final ValueNotifier<int> pendingApprovals;

  const _NyxTabBar({
    required this.index,
    required this.onTap,
    required this.pendingApprovals,
  });

  @override
  Widget build(BuildContext context) {
    const tabs = [
      (0, _TabDef(Icons.home_outlined, Icons.home_rounded, 'Today')),
      (
        1,
        _TabDef(Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded,
            'Chats')
      ),
      (3, _TabDef(Icons.schedule_outlined, Icons.schedule_rounded, 'Tasks')),
      (4, _TabDef(Icons.settings_outlined, Icons.settings_rounded, 'Settings')),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Container(
                height: 66,
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: P.tabBar,
                  borderRadius: BorderRadius.circular(P.tabBarRadius),
                  border: Border.all(color: P.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: P.isDark ? 0.45 : 0.10),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const inactiveWidth = 48.0;
                    final activeWidth =
                        constraints.maxWidth - inactiveWidth * 3;
                    return Row(
                      children: [
                        for (final (i, def) in tabs)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            width: i == index ? activeWidth : inactiveWidth,
                            child: _tabButton(def, i),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 12),
            _askButton(),
          ],
        ),
      ),
    );
  }

  Widget _askButton() {
    return Semantics(
      button: true,
      label: 'Ask, new chat',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(2),
        child: Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: P.accentFill,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: P.accentFill.withValues(alpha: 0.32),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_rounded, size: 22, color: Colors.white),
              Text('Ask',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      height: 1.1)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabButton(_TabDef def, int i) {
    final active = i == index;
    return Semantics(
      button: true,
      selected: active,
      label: def.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(i),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: active ? 44 : 52,
              padding: EdgeInsets.symmetric(horizontal: active ? 10 : 1),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: active ? P.handled : Colors.transparent,
              ),
              child: active
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(def.activeIcon,
                            size: 19, weight: 1.8, color: P.onHandled),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            def.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: PT.bodyFamily,
                              color: P.onHandled,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(def.icon,
                            size: 22, weight: 1.6, color: P.inkMuted),
                        const SizedBox(height: 2),
                        Text(
                          def.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: PT.bodyFamily,
                            color: P.inkMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          ),
                        ),
                      ],
                    ),
            ),
            if (i == 0)
              Positioned(
                top: -2,
                right: active ? 12 : 2,
                child: ValueListenableBuilder<int>(
                  valueListenable: pendingApprovals,
                  builder: (_, pending, __) => pending == 0
                      ? const SizedBox.shrink()
                      : Container(
                          constraints:
                              const BoxConstraints(minWidth: 18, minHeight: 18),
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: P.accentFill,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text('$pending',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800)),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabDef {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const _TabDef(this.icon, this.activeIcon, this.label);
}

/// The More hub: the full control plane, tasks, profiles, models,
/// memory, skills, plugins, MCP, configs, keys, logs, gateway, and
/// app settings. Reached from Today and Settings; the tab bar's
/// destinations are the design's Today, Chats, Agents, Settings.
class MoreTab extends StatelessWidget {
  final PantheonApi api;
  final ConnectionSettings settings;
  final VoidCallback onSignOut;
  final void Function(PantheonApi api) onReconnect;
  final ValueNotifier<int> pendingApprovals;

  const MoreTab({
    super.key,
    required this.api,
    required this.settings,
    required this.onSignOut,
    required this.onReconnect,
    required this.pendingApprovals,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(P.pagePadding, 8, P.pagePadding, 24),
        children: [
          const _HubSection('Control'),
          ValueListenableBuilder<int>(
            valueListenable: pendingApprovals,
            builder: (context, pending, _) => _hubCard(
              context,
              icon: Icons.rule_outlined,
              title: 'Waiting',
              subtitle: pending > 0
                  ? '$pending waiting on you'
                  : 'Approvals and questions',
              trailing: pending > 0
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: P.err,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text('$pending',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    )
                  : null,
              onTap: () => _push(
                  context,
                  ApprovalsScreen(
                      api: api, pendingApprovals: pendingApprovals)),
            ),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.bolt_outlined,
            title: 'Activity',
            subtitle: 'Needs you, running, finished, coming up',
            onTap: () => _push(context,
                ActivityScreen(api: api, pendingApprovals: pendingApprovals)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.bedtime_outlined,
            title: 'Background work',
            subtitle: 'Live runs, processes, scheduled jobs',
            onTap: () => _push(context,
                BackgroundScreen(api: api, pendingApprovals: pendingApprovals)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.flag_outlined,
            title: 'Commitments',
            subtitle: 'Goals, habits, streaks',
            onTap: () => _push(context, CommitmentsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.folder_outlined,
            title: 'Projects',
            subtitle: 'Run projects, budget, owner, check-ins',
            onTap: () => _push(context, ProjectsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.groups_outlined,
            title: 'Rooms',
            subtitle: 'Shared threads, mentions, who answers',
            onTap: () => _push(context, RoomsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.history_rounded,
            title: 'Checkpoints',
            subtitle: 'Review changed files, keep or revert',
            onTap: () => _push(context, CheckpointsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.schedule_outlined,
            title: 'Tasks',
            subtitle: 'Scheduled jobs, triggers, templates',
            onTap: () => _push(context, ScheduleScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.hub_outlined,
            title: 'Gateway',
            subtitle: 'Always-on service status and restart',
            onTap: () => _push(context, GatewayScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.nights_stay_outlined,
            title: 'Nightly repair',
            subtitle: 'Repair loop status and toggle',
            onTap: () => _push(context, NightlyScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.alt_route_outlined,
            title: 'Swarm',
            subtitle: 'Split a task across subagents',
            onTap: () => _push(context, SwarmScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.groups_outlined,
            title: 'Experts',
            subtitle: 'Pre-built teams of agents',
            onTap: () => _push(context, ExpertsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.lightbulb_outlined,
            title: 'Ideas',
            subtitle: 'Nightly-generated suggestions',
            onTap: () => _push(context, IdeasScreen(api: api)),
          ),
          const _HubSection('Runtime'),
          _hubCard(
            context,
            icon: Icons.person_outline_rounded,
            title: 'Profiles',
            subtitle: 'Agent identities',
            onTap: () => _push(context, ProfilesScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.smart_toy_outlined,
            title: 'Models',
            subtitle: 'Default and auxiliary models',
            onTap: () => _push(context, ModelsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.psychology_outlined,
            title: 'Memory',
            subtitle: 'Long-term memory browser',
            onTap: () => _push(context, MemoryScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.hub_outlined,
            title: 'Memory graph',
            subtitle: 'Records and the facts they share',
            onTap: () => _push(context, MemoryGraphScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.extension_outlined,
            title: 'Skills',
            subtitle: 'Install, toggle, import',
            onTap: () => _push(context, SkillsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.widgets_outlined,
            title: 'Plugins',
            subtitle: 'Tool plugins and hooks',
            onTap: () => _push(context, PluginsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.cable_outlined,
            title: 'Tools & MCP',
            subtitle: 'MCP servers, health, reload',
            onTap: () => _push(context, McpScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.extension_outlined,
            title: 'Capabilities',
            subtitle: 'Skills, plugins and MCP, searched together',
            onTap: () => _push(context, CapabilitiesScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.web_asset_outlined,
            title: 'Browser',
            subtitle: 'Live session stream and take-control',
            onTap: () => _push(context, BrowserScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.desktop_windows_outlined,
            title: 'Bot Screen',
            subtitle: 'Watch the desktop, take over for auth walls',
            onTap: () => _push(context, DesktopScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.apps_outlined,
            title: 'Connected apps',
            subtitle: 'OAuth status for GitHub, Google, Notion, Spotify',
            onTap: () => _push(context, OAuthScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.mic_outlined,
            title: 'Voice',
            subtitle: 'Live mode, STT and TTS providers',
            onTap: () => _push(context, VoiceSettingsScreen(api: api)),
          ),
          const _HubSection('System'),
          _hubCard(
            context,
            icon: Icons.wifi_find_rounded,
            title: 'Check connection',
            subtitle: 'Server, sign-in, live link',
            onTap: () => _push(context,
                CheckConnectionScreen(api: api, onReconnect: onReconnect)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.monitor_heart_outlined,
            title: 'Health',
            subtitle: 'System status and diagnostics',
            onTap: () => _push(
                context, HealthScreen(api: api, onReconnect: onReconnect)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.tune_rounded,
            title: 'Configs',
            subtitle: 'config.toml editor and schema',
            onTap: () => _push(context, ConfigScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.key_outlined,
            title: 'Keys',
            subtitle: '.env API key manager',
            onTap: () => _push(context, KeysScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.web_outlined,
            title: 'Website logins',
            subtitle: 'Browser sign-in credentials',
            onTap: () => _push(context, LoginsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.terminal_rounded,
            title: 'Logs',
            subtitle: 'Agent, errors, gateway tails',
            onTap: () => _push(context, LogsScreen(api: api)),
          ),
          const _HubSection('App'),
          _hubCard(
            context,
            icon: Icons.palette_outlined,
            title: 'Appearance',
            subtitle: 'Theme, text size, density',
            onTap: () => _push(context, const AppearanceScreen()),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.notifications_outlined,
            title: 'Notifications',
            subtitle: 'Run and schedule alerts',
            onTap: () => _push(context, NotificationsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.bar_chart_outlined,
            title: 'Usage',
            subtitle: 'Cost and tokens by model and day',
            onTap: () => _push(context, StatsScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.devices_outlined,
            title: 'Devices',
            subtitle: 'Registered devices, push registered only',
            onTap: () => _push(context, DevicesScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.lock_outline_rounded,
            title: 'Privacy and this device',
            subtitle: 'Sharing choices, nothing sent yet',
            onTap: () => _push(context, PrivacyScreen(api: api)),
          ),
          const SizedBox(height: 12),
          _hubCard(
            context,
            icon: Icons.settings_outlined,
            title: 'Settings',
            subtitle: 'Connection, sign out, about',
            onTap: () => _push(
              context,
              SettingsScreen(
                api: api,
                settings: settings,
                onSignOut: onSignOut,
                onReconnect: onReconnect,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  Widget _hubCard(BuildContext context,
      {required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      Widget? trailing}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(P.r16),
        splashColor: P.accentSoft,
        child: Container(
          padding: const EdgeInsets.all(P.cardPadding),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(P.r16),
            border: Border.all(color: P.border),
          ),
          child: Row(
            children: [
              Container(
                width: P.tileSize,
                height: P.tileSize,
                decoration: BoxDecoration(
                  color: P.accentSoft,
                  borderRadius: BorderRadius.circular(P.tileRadius),
                ),
                child: Icon(icon, color: P.accent, size: 22, weight: 1.6),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: PT.rowTitle),
                    const SizedBox(height: 2),
                    Text(subtitle, style: PT.meta),
                  ],
                ),
              ),
              if (trailing != null) ...[
                trailing,
                const SizedBox(width: 8),
              ],
              Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section header inside the More hub.
class _HubSection extends StatelessWidget {
  final String text;

  const _HubSection(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 22, 0, 8),
      child: Text(text.toUpperCase(), style: PT.overline),
    );
  }
}
