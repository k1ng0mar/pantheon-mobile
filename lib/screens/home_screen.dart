import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import '../widgets/attention_slot.dart';
import '../widgets/home_composer.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/states.dart';
import '../widgets/temple_mark.dart';
import 'activity_screen.dart';
import 'approvals_screen.dart';
import 'notifications_screen.dart';
import 'session_detail_screen.dart';
import 'sessions_screen.dart';
import 'voice_screen.dart';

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

  /// Time-of-day greeting for the home hero, per the mockup.
  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Morning';
    if (h < 17) return 'Afternoon';
    if (h < 21) return 'Evening';
    return 'Night';
  }

  void _openSessions() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SessionsScreen(
            api: widget.api,
            pendingApprovals: widget.pendingApprovals,
            onOpenSettings: widget.onOpenSettings,
          )));

  void _openVoice() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => VoiceScreen(api: widget.api)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.forum_outlined, color: P.ink),
          tooltip: 'Sessions',
          onPressed: _openSessions,
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.graphic_eq_rounded,
                color: P.inkSecondary, weight: 1.6),
            tooltip: 'Live voice',
            onPressed: _openVoice,
          ),
          ValueListenableBuilder<int>(
            valueListenable: _unread,
            builder: (context, unread, _) => _bell(unread),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(gradient: P.homeGradient),
        child: FutureBuilder<_HomeData>(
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
            final headerInset =
                MediaQuery.of(context).padding.top + kToolbarHeight;
            return Stack(
              children: [
                Positioned.fill(
                  child: RefreshIndicator(
                    onRefresh: () async => _load(),
                    color: P.accent,
                    backgroundColor: P.surface,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(0, headerInset + 110, 0,
                          P.tabBarClearance + _composerLift + 24),
                      children: [
                        const Center(child: TempleMark(size: 72)),
                        const SizedBox(height: 26),
                        Text(_greeting(),
                            style: PT.screenTitle, textAlign: TextAlign.center),
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'What are we building today?',
                            style: PT.sub.copyWith(height: 1.55),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 170),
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
                    onVoice: _openVoice,
                    onSent: _load,
                  ),
                ),
              ],
            );
          },
        ),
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
