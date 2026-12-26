import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../widgets/profile_scope_title.dart';
import '../theme.dart';
import '../widgets/attention_slot.dart';
import '../widgets/home_composer.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/states.dart';
import '../widgets/temple_mark.dart';
import 'activity_screen.dart';
import 'command_palette_screen.dart';
import 'config_screen.dart';
import 'keys_screen.dart';
import 'models_screen.dart';
import 'voice_settings_screen.dart';
import 'library_screen.dart';
import 'approvals_screen.dart';
import 'experts_screen.dart';
import 'nightly_screen.dart';
import 'notifications_screen.dart';
import 'profiles_screen.dart';
import 'schedule_screen.dart';
import 'session_detail_screen.dart';

/// Home is the state of the work, not a dashboard: what was handled,
/// what needs your yes, what is running. The night-shift card appears
/// here only when nightly ran or needs a decision, never on quiet
/// days, and the badge count means approvals waiting, nothing else.
class HomeScreen extends StatefulWidget {
  final PantheonApi api;
  final ValueNotifier<int> pendingApprovals;

  /// Opens the full More hub and the Settings hub. Tasks and More
  /// left the tab bar for the design's destinations, so Today keeps
  /// both reachable.
  final VoidCallback? onOpenMore;
  final VoidCallback? onOpenSettings;

  const HomeScreen({
    super.key,
    required this.api,
    required this.pendingApprovals,
    this.onOpenMore,
    this.onOpenSettings,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeData {
  final Overview overview;
  final ActivityFeed feed;
  final NightlyStatus? nightly;
  final List<PantheonRun> recent;
  const _HomeData(this.overview, this.feed, this.nightly, this.recent);
}

class _HomeScreenState extends State<HomeScreen> {
  Future<_HomeData>? _future;

  /// Bell badge: needs-you entries newer than the persisted seen mark.
  /// Its own notifier because the AppBar sits outside the FutureBuilder,
  /// so a plain field would not rebuild it when the feed lands.
  final ValueNotifier<int> _unread = ValueNotifier(0);
  List<ActivityRun> _needsYou = const [];

  /// Vertical room the pinned composer needs, so the list scrolls clear
  /// of it instead of hiding content behind it.
  static const _composerLift = 68.0;

  @override
  void initState() {
    super.initState();
    ProfileScope.instance.load();
    ProfileScope.instance.scope.addListener(_load);
    // A newly parked approval must break the quiet state at once.
    widget.pendingApprovals.addListener(_onPendingChanged);
    _load();
  }

  @override
  void dispose() {
    ProfileScope.instance.scope.removeListener(_load);
    widget.pendingApprovals.removeListener(_onPendingChanged);
    _unread.dispose();
    super.dispose();
  }

  void _onPendingChanged() {
    if (mounted) setState(() {});
  }

  void _load() {
    setState(() {
      _future = () async {
        final overview = await widget.api.overview();
        // The badge is owned by the shell watcher, which excludes
        // Later approvals. The overview count includes them, so it
        // must not overwrite the badge here.
        ActivityFeed feed;
        try {
          feed = await widget.api.activity();
        } catch (_) {
          // Older dashboard without the activity route: home still
          // shows the overview and recent sessions, honestly empty.
          feed = const ActivityFeed(
              needsYou: [], running: [], finished: [], upcoming: []);
        }
        NightlyStatus? nightly;
        try {
          nightly = await widget.api.nightlyStatus();
        } catch (_) {
          nightly = null;
        }
        // Scope filters the whole home feed, not just recent runs.
        bool inScope(String? agent) => ProfileScope.instance.includes(agent);
        feed = ActivityFeed(
          needsYou: feed.needsYou.where((r) => inScope(r.agent)).toList(),
          running: feed.running.where((r) => inScope(r.agent)).toList(),
          finished: feed.finished.where((r) => inScope(r.agent)).toList(),
          upcoming: feed.upcoming.where((j) => inScope(j.agent)).toList(),
        );
        final recent = await widget.api
            .runs(limit: 6, agent: ProfileScope.instance.scope.value);
        _needsYou = feed.needsYou;
        final seen = await AppPreferences.instance.notificationSeenMs();
        _unread.value = feed.needsYou.where((r) => r.createdMs > seen).length;
        return _HomeData(overview, feed, nightly, recent);
      }();
    });
  }

  /// Opening the list is acknowledging it: mark everything currently
  /// needing attention as seen, then clear the badge before navigating so
  /// it never lags a frame behind the screen the user just opened.
  Future<void> _openNotifications() async {
    var newest = 0;
    for (final r in _needsYou) {
      if (r.createdMs > newest) newest = r.createdMs;
    }
    if (newest > 0) {
      await AppPreferences.instance.setNotificationSeenMs(newest);
    }
    _unread.value = 0;
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => NotificationsScreen(api: widget.api)));
  }

  Widget _bell(int unread) => Stack(
        clipBehavior: Clip.none,
        children: [
          IconButton(
            icon: Icon(Icons.notifications_none_rounded,
                color: P.inkSecondary, weight: 1.6),
            tooltip: 'Notifications',
            onPressed: _openNotifications,
          ),
          if (unread > 0)
            Positioned(
              right: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: P.accent,
                  borderRadius: BorderRadius.circular(999),
                ),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                alignment: Alignment.center,
                child: Text(
                  unread > 99 ? '99+' : '$unread',
                  style: PT.small.copyWith(
                      color: Colors.white,
                      fontSize: 10,
                      height: 1.1,
                      fontWeight: FontWeight.w700),
                ),
              ),
            ),
        ],
      );

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommandPaletteScreen(
        api: widget.api,
        pendingApprovals: widget.pendingApprovals,
        settings: [
          PaletteSetting(
            title: 'Models',
            subtitle: 'Provider, fallbacks, approval mode, keys',
            icon: Icons.smart_toy_outlined,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ModelsScreen(api: widget.api))),
          ),
          PaletteSetting(
            title: 'Voice',
            subtitle: 'Live mode, STT and TTS providers',
            icon: Icons.mic_outlined,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => VoiceSettingsScreen(api: widget.api))),
          ),
          PaletteSetting(
            title: 'Configs',
            subtitle: 'config.toml editor and schema',
            icon: Icons.tune_rounded,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ConfigScreen(api: widget.api))),
          ),
          PaletteSetting(
            title: 'Keys',
            subtitle: '.env API key manager',
            icon: Icons.key_outlined,
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => KeysScreen(api: widget.api))),
          ),
        ],
      ),
    ));
  }

  void _openRun(String id) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SessionDetailScreen(
          api: widget.api,
          runId: id,
          pendingApprovals: widget.pendingApprovals),
    ));
  }

  /// A deck prompt is a head start, not a new decision: it opens the same
  /// new-chat sheet the quiet home uses, already carrying the prompt.
  void _startSuggestion(String prompt) => showNewChatSheet(context, widget.api,
      agentName: 'Pantheon', initialMessage: prompt);

  /// The composer's avatar: the full path, where the agent and the run's
  /// title are chosen before anything starts.
  void _pickAgent() =>
      showNewChatSheet(context, widget.api, agentName: 'Pantheon');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ProfileScopeTitle(api: widget.api),
        actions: [
          ValueListenableBuilder<int>(
            valueListenable: _unread,
            builder: (context, unread, _) => _bell(unread),
          ),
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: P.inkSecondary),
            onPressed: _load,
          ),
        ],
      ),
      body: FutureBuilder<_HomeData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return _skeleton();
          }
          if (snap.hasError) {
            // Offline, from the design: name it, say what is safe,
            // offer retry and server settings. No last-synced state
            // is claimed; this screen holds no cache to show.
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              isError: true,
              title: 'Your server is unreachable',
              body: 'Nothing new can load until the connection is '
                  'back. Agents may still be working on the server.',
              ctaLabel: 'Retry connection',
              onCta: _load,
              secondaryCtaLabel:
                  widget.onOpenSettings != null ? 'Server settings' : null,
              onSecondaryCta: widget.onOpenSettings,
            );
          }
          final data = snap.data!;
          final feed = data.feed;
          // Needs you is for this week. Older failures group into
          // one stale row instead of posing as fresh work.
          final weekAgo = DateTime.now().millisecondsSinceEpoch -
              const Duration(days: 7).inMilliseconds;
          final recentNeeds =
              feed.needsYou.where((r) => r.createdMs >= weekAgo).toList();
          final staleNeeds =
              feed.needsYou.where((r) => r.createdMs < weekAgo).toList();
          final quiet = feed.needsYou.isEmpty &&
              feed.running.isEmpty &&
              feed.finished.isEmpty &&
              data.recent.isEmpty &&
              widget.pendingApprovals.value == 0 &&
              !NightShiftCard.show(data.nightly);
          if (quiet) {
            return RefreshIndicator(
              onRefresh: () async => _load(),
              color: P.accent,
              backgroundColor: P.surface,
              child: _quietHome(data),
            );
          }
          return Stack(
            children: [
              Positioned.fill(
                child: RefreshIndicator(
                  onRefresh: () async => _load(),
                  color: P.accent,
                  backgroundColor: P.surface,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(P.pagePadding, 4,
                        P.pagePadding, P.tabBarClearance + _composerLift),
                    children: [
                      GestureDetector(
                        onTap: _openSearch,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: P.tonal,
                            borderRadius: BorderRadius.circular(P.fieldRadius),
                          ),
                          child: Row(children: [
                            Icon(Icons.search_rounded,
                                size: 19, color: P.inkMuted, weight: 1.6),
                            const SizedBox(width: 10),
                            Text('Search sessions, commands, memory…',
                                style: PT.body.copyWith(
                                    color: P.inkMuted,
                                    fontSize: 14,
                                    height: 1.25)),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 12),
                      AttentionSlot(
                        approvals: widget.pendingApprovals.value,
                        recent: recentNeeds,
                        stale: staleNeeds.length,
                        onOpenApprovals: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ApprovalsScreen(
                                api: widget.api,
                                pendingApprovals: widget.pendingApprovals),
                          ),
                        ),
                        onOpenActivity: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ActivityScreen(
                                api: widget.api,
                                pendingApprovals: widget.pendingApprovals),
                          ),
                        ),
                        onOpenRun: _openRun,
                        onStartSuggestion: _startSuggestion,
                      ),
                      const SizedBox(height: 12),
                      _handledCard(data),
                      const SizedBox(height: 12),
                      PCard(
                        padding: const EdgeInsets.all(P.cardPadding),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) =>
                                    LibraryScreen(api: widget.api))),
                        child: Row(
                          children: [
                            Icon(Icons.local_library_outlined,
                                color: P.accent, size: 22),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Library', style: PT.rowTitle),
                                  const SizedBox(height: 2),
                                  Text('Memory, skills, plugins, experts.',
                                      style: PT.small),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded,
                                color: P.inkFaint),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      PRowCard(rows: [
                        PRow(
                          title: 'Agents',
                          subtitle: 'Profiles, everyone working for you',
                          dotColor: P.accent,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      ProfilesScreen(api: widget.api))),
                        ),
                        if (widget.onOpenMore != null)
                          PRow(
                            title: 'More',
                            subtitle: 'Activity, runtime, system, the full hub',
                            dotColor: P.inkFaint,
                            onTap: widget.onOpenMore,
                          ),
                      ]),
                      if (NightShiftCard.show(data.nightly)) ...[
                        const SizedBox(height: 12),
                        NightShiftCard(
                          status: data.nightly!,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      NightlyScreen(api: widget.api))),
                        ),
                      ],
                      if (feed.running.isNotEmpty) ...[
                        _sectionHeader('Now'),
                        PRowCard(rows: [
                          for (final r in feed.running.take(5))
                            PRow(
                              title: r.displayTitle,
                              subtitle: runStatusLabel(r.status),
                              supporting: timeAgo(r.createdMs),
                              dotColor: runStatusColor(r.status),
                              onTap: () => _openRun(r.id),
                            ),
                        ]),
                      ],
                      _sectionHeader('Recent sessions'),
                      if (data.recent.isEmpty)
                        PCard(
                            child: Text(
                                'No sessions yet. Tap Ask and give the agent '
                                'something small.',
                                style: PT.small))
                      else
                        PRowCard(rows: [
                          for (final s in data.recent)
                            PRow(
                              title: s.displayTitle,
                              subtitle: (s.lastActivity?.isNotEmpty ?? false)
                                  ? s.lastActivity!
                                  : '${s.turns} turns, ${s.toolCalls} tool calls',
                              dotColor: runStatusColor(s.status),
                              onTap: () => _openRun(s.id),
                            ),
                        ]),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: P.pagePadding,
                right: P.pagePadding,
                bottom: 12,
                child: HomeComposer(
                  api: widget.api,
                  onPickAgent: _pickAgent,
                  onSent: _load,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Section header as the design sets it: Clash 20, 22 above, 4
  /// below, not an uppercase overline.
  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 22, 0, 4),
      child: Text(text, style: PT.sectionTitle),
    );
  }

  /// Connected and quiet, from the design's empty screen: the app
  /// icon, one honest sentence, three first moves, one CTA. Counts
  /// behind it are real; this only renders when everything is empty.
  Widget _quietHome(_HomeData data) {
    void newChat() =>
        showNewChatSheet(context, widget.api, agentName: 'Pantheon');
    return Stack(
      children: [
        Positioned.fill(
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(P.pagePadding, 8, P.pagePadding,
                P.tabBarClearance + _composerLift),
            children: [
              const SizedBox(height: 40),
              const Center(child: TempleAppIcon(size: 64)),
              const SizedBox(height: 22),
              Text('Connected. Quiet in here.',
                  style: PT.screenTitle, textAlign: TextAlign.center),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'Your server is up and no agent is working yet. Start a '
                  'chat, or hand a preset team its first job.',
                  style: PT.sub.copyWith(height: 1.55),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 34),
              PRowCard(rows: [
                PRow(
                  title: 'Chat with your agent',
                  subtitle: 'Ask anything, it remembers',
                  onTap: newChat,
                ),
                PRow(
                  title: 'Try a team',
                  subtitle: 'Preset teams of agents, ready to run',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ExpertsScreen(api: widget.api))),
                ),
                PRow(
                  title: 'Schedule a job',
                  subtitle: 'A morning brief is a good first one',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ScheduleScreen(api: widget.api))),
                ),
                if (widget.onOpenMore != null)
                  PRow(
                    title: 'More',
                    subtitle: 'Activity, runtime, system, the full hub',
                    onTap: widget.onOpenMore,
                  ),
              ]),
              const SizedBox(height: 20),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: newChat,
                  borderRadius: BorderRadius.circular(P.buttonRadius),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: P.accentFill,
                      borderRadius: BorderRadius.circular(P.buttonRadius),
                    ),
                    child: Text('Start your first chat',
                        style: PT.label
                            .copyWith(color: Colors.white, fontSize: 15)),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: P.pagePadding,
          right: P.pagePadding,
          bottom: 12,
          child: HomeComposer(
            api: widget.api,
            onPickAgent: _pickAgent,
            onSent: _load,
          ),
        ),
      ],
    );
  }

  /// The handled card: black in light, purple in dark. Counts come
  /// from the overview and the activity feed, so they reconcile.
  Widget _handledCard(_HomeData data) {
    final ov = data.overview;
    final finished = data.feed.finished.length;
    final running = data.feed.running.length;
    return Container(
      padding: const EdgeInsets.all(P.cardPadding),
      decoration: BoxDecoration(
        color: P.handled,
        borderRadius: BorderRadius.circular(P.r16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            finished == 0 && running == 0
                ? 'Connected. Quiet in here.'
                : 'Handled, and still going.',
            style: PT.cardTitle.copyWith(color: P.onHandled, fontSize: 20),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _stat('$finished', 'finished recently'),
              _stat('$running', 'running now'),
              ValueListenableBuilder<int>(
                valueListenable: widget.pendingApprovals,
                builder: (_, pending, __) =>
                    _stat('$pending', 'waiting on you'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '${ov.totalRuns} runs total, ${money(ov.cost24h)} in the '
            'last day, ${ov.jobsActive} of ${ov.jobsTotal} scheduled '
            'jobs active.',
            style: PT.small.copyWith(color: P.onHandled.withValues(alpha: 0.8)),
          ),
        ],
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: TextStyle(
                fontFamily: PT.displayFamily,
                fontSize: 32,
                fontWeight: FontWeight.w600,
                color: P.onHandled,
                height: 1.1,
              )),
          Text(label,
              style:
                  PT.faint.copyWith(color: P.onHandled.withValues(alpha: 0.7))),
        ],
      ),
    );
  }

  Widget _skeleton() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          P.pagePadding, 24, P.pagePadding, P.tabBarClearance),
      children: const [
        Shimmer(width: 220, height: 20, radius: 8),
        SizedBox(height: 16),
        SkeletonCard(lines: 3),
        SizedBox(height: 12),
        SkeletonCard(),
        SizedBox(height: 12),
        SkeletonCard(),
      ],
    );
  }
}
