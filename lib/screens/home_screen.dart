import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import '../widgets/attention_slot.dart';
import '../widgets/home_composer.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/pantheon_icons.dart';
import '../widgets/states.dart';
import '../widgets/temple_mark.dart';
import 'activity_screen.dart';
import 'approvals_screen.dart';
import 'notifications_screen.dart';
import 'session_detail_screen.dart';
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

  /// Opens the shell's sessions sidebar.
  final VoidCallback? onOpenSidebar;

  const HomeScreen({
    super.key,
    required this.api,
    required this.pendingApprovals,
    this.onOpenMore,
    this.onOpenSettings,
    this.onOpenSidebar,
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

  /// Vertical room the pinned deck and composer need, so the list
  /// scrolls clear of them instead of hiding content behind them.
  static const _deckGap = 20.0;
  static const _tabBarHeight = 80.0;
  static const _deckHeight = 84.0; // two 37dp chip rows + 10dp gap
  static const _composerHeight = 54.0;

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

  Widget _bell(int unread) => IconButton(
        tooltip: 'Notifications',
        onPressed: _openNotifications,
        icon: Stack(
          clipBehavior: Clip.none,
          children: [
            Transform.translate(
              offset: const Offset(0, 1.5),
              child: BellIcon(
                  color: P.isDark ? P.inkSecondary : const Color(0xFF14101E)),
            ),
            // The mockup's badge is a small purple dot tucked into the
            // bell's top-right corner, not a count.
            if (unread > 0)
              Positioned(
                left: 16.4,
                top: 4.0,
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: const BoxDecoration(
                    color: P.accentFill,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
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

  /// Time-of-day greeting for the home hero, per the mockup.
  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Morning';
    if (h < 17) return 'Afternoon';
    if (h < 21) return 'Evening';
    return 'Night';
  }

  /// Opens the shared new-chat sheet, where the agent and the run's
  /// title are chosen (the composer avatar's tap target).
  void _pickAgent() =>
      showNewChatSheet(context, widget.api, agentName: 'Pantheon');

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
        toolbarHeight: 67,
        leadingWidth: 63,
        leading: IconButton(
          icon:
              HamburgerIcon(color: P.isDark ? P.ink : const Color(0xFF14101E)),
          tooltip: 'Sessions',
          onPressed: widget.onOpenSidebar,
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 7.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: WaveformIcon(
                      color:
                          P.isDark ? P.inkSecondary : const Color(0xFF14101E)),
                  tooltip: 'Live voice',
                  onPressed: _openVoice,
                ),
                const SizedBox(width: 2.5),
                ValueListenableBuilder<int>(
                  valueListenable: _unread,
                  builder: (context, unread, _) => _bell(unread),
                ),
              ],
            ),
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
            return LayoutBuilder(builder: (context, constraints) {
              final height = constraints.maxHeight;
              // The hero sits at the mockup's 23.2% line. The deck and
              // composer sit just above the purple tab bar, meeting the
              // mockup's 588 / 635 / 692dp rows; the obligation card
              // (when something needs you) anchors above the deck so it
              // can never collide with the suggestion pills.
              final bottomInset = MediaQuery.of(context).padding.bottom;
              final bottomClearance = bottomInset + _tabBarHeight + 6.0;
              const stackHeight = _deckHeight + _deckGap + _composerHeight;
              final hasAttention = widget.pendingApprovals.value > 0 ||
                  recentNeeds.isNotEmpty ||
                  staleNeeds.isNotEmpty;
              final heroTop = height * 0.232;
              final bottomPad =
                  bottomClearance + stackHeight + (hasAttention ? 150.0 : 24.0);
              return Stack(
                children: [
                  Positioned.fill(
                    child: RefreshIndicator(
                      onRefresh: () async => _load(),
                      color: P.accent,
                      backgroundColor: P.surface,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(0, heroTop, 0, bottomPad),
                        children: [
                          const Center(child: TempleMark(size: 84)),
                          const SizedBox(height: 19),
                          Text(_greeting(),
                              style: PT.heroGreeting,
                              textAlign: TextAlign.center),
                          const SizedBox(height: 15),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'What are we building today?',
                              style: PT.heroSubtitle,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: P.pagePadding,
                    right: P.pagePadding,
                    bottom: bottomClearance + stackHeight + 16,
                    child: AttentionSlot(
                      approvals: widget.pendingApprovals.value,
                      recent: recentNeeds,
                      stale: staleNeeds.length,
                      showSuggestions: false,
                      onOpenApprovals: () =>
                          Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => ApprovalsScreen(
                            api: widget.api,
                            pendingApprovals: widget.pendingApprovals),
                      )),
                      onOpenActivity: () =>
                          Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => ActivityScreen(
                            api: widget.api,
                            pendingApprovals: widget.pendingApprovals),
                      )),
                      onOpenRun: _openRun,
                      onStartSuggestion: _startSuggestion,
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: bottomClearance,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SuggestionDeck(onStart: _startSuggestion),
                        const SizedBox(height: _deckGap),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: P.pagePadding),
                          child: HomeComposer(
                            api: widget.api,
                            onPickAgent: _pickAgent,
                            onVoice: _openVoice,
                            onSent: _load,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            });
          },
        ),
      ),
    );
  }

  /// The home loading state: the real layout's shape with Shimmer fills
  /// (temple, greeting, subtitle, one card, suggestion deck, composer),
  /// so data landing does not rearrange the page.
  Widget _skeleton() {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final bottomClearance = bottomInset + _tabBarHeight + 6.0;
    const stackHeight = _deckHeight + _deckGap + _composerHeight;
    return Stack(
      children: [
        Positioned.fill(
          child: ListView(
            physics: const NeverScrollableScrollPhysics(),
            padding:
                EdgeInsets.fromLTRB(0, 120, 0, bottomClearance + stackHeight),
            children: [
              const Center(
                child: Shimmer(width: 84, height: 84, radius: 42),
              ),
              const SizedBox(height: 19),
              Center(
                child: Shimmer(width: 150, height: 30, radius: 10),
              ),
              const SizedBox(height: 15),
              Center(
                child: Shimmer(width: 220, height: 16, radius: 8),
              ),
            ],
          ),
        ),
        Positioned(
          left: P.pagePadding,
          right: P.pagePadding,
          bottom: bottomClearance + stackHeight + 16,
          child: const SkeletonCard(lines: 1),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: bottomClearance,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Two shimmer chip rows standing in for the deck.
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 2; i++) ...[
                    if (i > 0) const SizedBox(width: 11),
                    Shimmer(width: 96, height: 37, radius: 999),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 2; i++) ...[
                    if (i > 0) const SizedBox(width: 11),
                    Shimmer(width: 96, height: 37, radius: 999),
                  ],
                ],
              ),
              const SizedBox(height: _deckGap),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: P.pagePadding),
                child: Shimmer(
                  width: double.infinity,
                  height: 54,
                  radius: 27,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
